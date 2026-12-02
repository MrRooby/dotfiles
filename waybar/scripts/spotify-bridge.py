#!/usr/bin/env python3
"""
What MPRIS cannot do for Spotify -- the heart -- between the Mpris popup
(Quickshell, waybar-tooltips/modules/Mpris.qml) and a Spicetify extension
inside the Spotify client (spicetify/Extensions/waybar-bridge.js).

    spotify-bridge.py               -> run the bridge (sway execs it)
    spotify-bridge.py send <cmd>    -> pass a command to Spotify: toggle-like

Two sides:

  Spotify   HTTP on 127.0.0.1:PORT, only for requests whose Origin is the
            Spotify client's, so a web page in a browser can neither read nor
            drive it. The extension long-polls GET /poll for the next command
            and POSTs /state ({"uri": ..., "liked": bool}) when the heart or
            the track changes.
  local     a unix socket in $XDG_RUNTIME_DIR/spotify-bridge/, one command
            per connection.

The state goes to $XDG_RUNTIME_DIR/spotify-bridge/state as JSON with a
"time"; the popup watches that file. No state file (or a stale one) means
the extension is not there, and the popup leaves the heart out.

Standard library only.
"""

import json
import os
import queue
import socket
import socketserver
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = 47823
ORIGIN = "https://xpui.app.spotify.com"
COMMANDS = {"toggle-like"}

DIR = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "spotify-bridge")
SOCK = os.path.join(DIR, "cmd.sock")
STATE = os.path.join(DIR, "state")

# commands for the extension; one at a time is plenty
commands: "queue.Queue[str]" = queue.Queue(maxsize=8)


def write_state(data: dict) -> None:
    data["time"] = int(time.time())
    tmp = STATE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f)
    os.replace(tmp, STATE)


class Http(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def allowed(self) -> bool:
        if self.headers.get("Origin") == ORIGIN:
            return True
        self.send_response(403)
        self.end_headers()
        return False

    def cors(self) -> None:
        self.send_header("Access-Control-Allow-Origin", ORIGIN)
        self.send_header("Access-Control-Allow-Methods", "GET, POST")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")

    def do_OPTIONS(self):
        if not self.allowed():
            return
        self.send_response(204)
        self.cors()
        self.end_headers()

    def do_GET(self):
        if not self.allowed():
            return
        if self.path != "/poll":
            self.send_response(404)
            self.end_headers()
            return
        # long poll: answer when a command comes, or empty after a while so
        # the extension notices a bridge that went away
        try:
            cmd = commands.get(timeout=25)
        except queue.Empty:
            cmd = ""
        body = json.dumps({"cmd": cmd}).encode()
        self.send_response(200)
        self.cors()
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if not self.allowed():
            return
        if self.path != "/state":
            self.send_response(404)
            self.end_headers()
            return
        try:
            n = min(int(self.headers.get("Content-Length") or 0), 4096)
            data = json.loads(self.rfile.read(n) or b"{}")
            write_state({"uri": str(data.get("uri") or ""), "liked": bool(data.get("liked"))})
            code = 204
        except (ValueError, OSError):
            code = 400
        self.send_response(code)
        self.cors()
        self.end_headers()


class Local(socketserver.StreamRequestHandler):
    def handle(self):
        cmd = self.rfile.readline(64).decode(errors="replace").strip()
        if cmd in COMMANDS:
            try:
                commands.put_nowait(cmd)
                self.wfile.write(b"ok\n")
            except queue.Full:
                self.wfile.write(b"busy\n")
        else:
            self.wfile.write(b"unknown\n")


class LocalServer(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


def send(cmd: str) -> int:
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(2)
            s.connect(SOCK)
            s.sendall(cmd.encode() + b"\n")
            print(s.recv(64).decode().strip())
        return 0
    except OSError as e:
        print(f"bridge not running: {e}", file=sys.stderr)
        return 1


def serve() -> int:
    os.makedirs(DIR, mode=0o700, exist_ok=True)
    try:
        http = ThreadingHTTPServer(("127.0.0.1", PORT), Http)
    except OSError:
        return 0  # one bridge per session: the port is taken, one runs
    http.daemon_threads = True
    if os.path.exists(SOCK):
        os.unlink(SOCK)
    local = LocalServer(SOCK, Local)
    os.chmod(SOCK, 0o600)
    # the old state is about a client that may be gone
    if os.path.exists(STATE):
        os.unlink(STATE)
    threading.Thread(target=local.serve_forever, daemon=True).start()
    http.serve_forever()
    return 0


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "send":
        sys.exit(send(sys.argv[2]))
    if len(sys.argv) == 1:
        sys.exit(serve())
    print("usage: spotify-bridge.py [send toggle-like]", file=sys.stderr)
    sys.exit(2)
