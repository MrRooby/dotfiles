#!/usr/bin/env python3
"""
Pinecil V2 over Bluetooth LE, for waybar (custom/pinecil) and its Quickshell
popup (waybar-tooltips/modules/Pinecil.qml).

    pinecil.py          run the daemon (sway execs it)
    pinecil.py bar      waybar's exec: one line of JSON per update, with an
                        empty text, which hides the module, while no iron is
                        connected
    pinecil.py demo     the daemon with a simulated iron instead of BlueZ, to
                        try the module and the popup without one

The iron (IronOS with BLE set to "On" or "Read only" in Advanced settings)
advertises as Pinecil-XXXXXXX with the bulk service UUID below. While none is
connected the daemon scans for that UUID for SCAN_FOR seconds every
SCAN_EVERY, connects when one shows up, and reads the bulk live
characteristic once a second: IronOS has no BLE notifications yet, so polling
is the only way. Nothing is ever written, so "Read only" is enough.

Bulk live data is 14 x uint32, little-endian (IronOS ble_handlers.cpp):

     0 tip °C               5 power source          10 raw tip µV
     1 set point °C         6 tip resistance Ω×10   11 hall sensor
     2 input V×10           7 uptime, 0.1 s         12 operating mode
     3 handle °C×10         8 last movement, 0.1 s  13 estimated W×10
     4 power, PWM level     9 highest set point °C

Clients connect to $XDG_RUNTIME_DIR/pinecil.sock and get the whole state as
one JSON line right away and again after every change, history included:

    {"status": "connected", "name": "Pinecil-...", "address": "...",
     "firmware": "v2.23...", "live": {"tip": 318, "set": 320, ...},
     "history": {"tip": [...], "set": [...], "watts": [...]}}

status is "searching" or "connecting" while there is no iron, and live is
null then. history holds one sample per POLL, oldest first.

Needs python3-dbus and python3-gobject, both in a stock Fedora install.
"""

import json
import math
import os
import random
import socket
import struct
import sys
import time
from collections import deque

from gi.repository import GLib

SOCK = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "pinecil.sock")

BULK_SVC = "9eae1000-9d0d-48c5-aa55-33e27f9bc533"
BULK_LIVE = "9eae1001-9d0d-48c5-aa55-33e27f9bc533"
BULK_BUILD = "9eae1003-9d0d-48c5-aa55-33e27f9bc533"

POLL = 1          # s between reads
HISTORY = 300     # samples kept for the charts: 5 min at POLL
SCAN_EVERY = 15   # s between scans while no iron is connected
SCAN_FOR = 3      # s per scan; the iron advertises several times a second
READ_ERRORS = 3   # failed reads in a row before giving the connection up

ICON = "\U000f0238"  # md-fire

# operating mode -> name, and the class the bar and the popup colour it by:
# soldering (heating), idle (heater off), sleeping, runaway
MODES = {
    0: ("Home", "idle"),
    1: ("Soldering", "soldering"),
    3: ("Sleeping", "sleeping"),
    4: ("Settings", "idle"),
    5: ("Debug", "idle"),
    6: ("Profile", "soldering"),
    7: ("Adjusting", "soldering"),
    8: ("PD debug", "idle"),
    9: ("Thermal runaway", "runaway"),
    10: ("Starting", "idle"),
    11: ("CJC calibration", "idle"),
    12: ("Starting", "idle"),
    13: ("Starting", "idle"),
    14: ("Hibernating", "sleeping"),
}

# 2 is PD with the VBUS mod, 3 is plain PD
SOURCES = {0: "DC", 1: "QC", 2: "USB-PD", 3: "USB-PD"}


def log(*args):
    print("pinecil:", *args, file=sys.stderr, flush=True)


def decode(v) -> dict:
    """The bulk live words, in display units."""
    mode, mode_class = MODES.get(v[12], ("Mode %d" % v[12], "idle"))
    return {
        "tip": v[0],
        "set": v[1],
        "vin": v[2] / 10,
        "handle": v[3] / 10,
        "pwm": v[4],
        "source": SOURCES.get(v[5], "?"),
        "tip_res": v[6] / 10,
        "uptime": v[7] / 10,
        # seconds since the accelerometer last saw the iron move
        "still": max(0, v[7] - v[8]) / 10,
        "max": v[9],
        "raw_uv": v[10],
        "hall": v[11],
        "mode": v[12],
        "mode_name": mode,
        "mode_class": mode_class,
        "watts": v[13] / 10,
    }


# ---- state and the socket --------------------------------------------------


class Hub:
    """The state, its history, and the clients it goes out to."""

    def __init__(self):
        self.state = {"status": "searching", "name": None, "address": None,
                      "firmware": None, "live": None}
        self.history = {k: deque(maxlen=HISTORY) for k in ("tip", "set", "watts")}
        self.clients = {}

    def listen(self):
        # one daemon: if the socket answers, another one is running
        probe = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            probe.connect(SOCK)
            sys.exit("pinecil: already running")
        except OSError:
            pass
        finally:
            probe.close()
        try:
            os.unlink(SOCK)
        except FileNotFoundError:
            pass
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(SOCK)
        os.chmod(SOCK, 0o600)
        srv.listen(8)
        self.srv = srv
        GLib.io_add_watch(srv.fileno(), GLib.PRIORITY_DEFAULT, GLib.IO_IN, self.accept)

    def accept(self, *_):
        conn, _ = self.srv.accept()
        # a client that stops reading is dropped rather than left to stall
        # the loop
        conn.settimeout(0.5)
        fd = conn.fileno()
        self.clients[fd] = conn
        GLib.io_add_watch(fd, GLib.PRIORITY_DEFAULT,
                          GLib.IO_IN | GLib.IO_HUP | GLib.IO_ERR, self.readable)
        self.send(fd, self.line())
        return True

    def readable(self, fd, *_):
        # clients only listen; anything readable is EOF or noise
        conn = self.clients.get(fd)
        try:
            if conn is not None and conn.recv(256):
                return True
        except OSError:
            pass
        self.drop(fd)
        return False

    def drop(self, fd):
        conn = self.clients.pop(fd, None)
        if conn is not None:
            conn.close()

    def send(self, fd, data):
        try:
            self.clients[fd].sendall(data)
        except (OSError, KeyError):
            self.drop(fd)

    def line(self) -> bytes:
        d = dict(self.state)
        d["history"] = {k: list(v) for k, v in self.history.items()}
        return (json.dumps(d, separators=(",", ":")) + "\n").encode()

    def publish(self):
        data = self.line()
        for fd in list(self.clients):
            self.send(fd, data)

    def update(self, **kw):
        self.state.update(kw)
        self.publish()

    def reset(self):
        for v in self.history.values():
            v.clear()

    def sample(self, live, publish=True):
        self.state["live"] = live
        self.history["tip"].append(live["tip"])
        self.history["set"].append(live["set"])
        self.history["watts"].append(live["watts"])
        if publish:
            self.publish()


# ---- BlueZ -------------------------------------------------------------------


class Ble:
    """Finds the iron, keeps it connected and polls it."""

    def __init__(self, hub):
        import dbus
        import dbus.mainloop.glib

        dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
        self.dbus = dbus
        self.bus = dbus.SystemBus()
        self.hub = hub

        self.dev = None        # object path of the iron while there is one
        self.live_char = None
        self.reading = False
        self.errors = 0
        self.scanning = None   # adapter path while a scan of ours runs
        self.watchdog = None
        self.poller = None

        self.bus.add_signal_receiver(
            self.on_added, bus_name="org.bluez",
            dbus_interface="org.freedesktop.DBus.ObjectManager",
            signal_name="InterfacesAdded")
        self.bus.add_signal_receiver(
            self.on_props, bus_name="org.bluez",
            dbus_interface="org.freedesktop.DBus.Properties",
            signal_name="PropertiesChanged", path_keyword="path")

        GLib.timeout_add_seconds(SCAN_EVERY, self.scan_tick)
        GLib.idle_add(self.start)

    # -- helpers

    def iface(self, path, name):
        return self.dbus.Interface(self.bus.get_object("org.bluez", path), name)

    def objects(self):
        try:
            return self.iface("/", "org.freedesktop.DBus.ObjectManager").GetManagedObjects()
        except self.dbus.DBusException as e:
            log("bluez:", e.get_dbus_message())
            return {}

    def props(self, path):
        try:
            return self.iface(path, "org.freedesktop.DBus.Properties").GetAll("org.bluez.Device1")
        except self.dbus.DBusException:
            return None

    @staticmethod
    def is_pinecil(props) -> bool:
        uuids = [str(u).lower() for u in props.get("UUIDs", [])]
        return BULK_SVC in uuids or str(props.get("Name", "")).startswith("Pinecil")

    # -- finding it

    def start(self):
        # already connected, e.g. after a restart of this daemon
        for path, ifaces in self.objects().items():
            dev = ifaces.get("org.bluez.Device1")
            if dev and dev.get("Connected") and self.is_pinecil(dev):
                self.found(str(path), dev)
                return False
        self.scan_tick()
        return False

    def scan_tick(self):
        if self.dev is None and self.scanning is None:
            self.start_scan()
        return True

    def start_scan(self):
        adapter = next((str(p) for p, i in self.objects().items()
                        if "org.bluez.Adapter1" in i
                        and i["org.bluez.Adapter1"].get("Powered")), None)
        if adapter is None:
            return
        a = self.iface(adapter, "org.bluez.Adapter1")
        try:
            a.SetDiscoveryFilter(self.dbus.Dictionary({
                "UUIDs": self.dbus.Array([BULK_SVC], signature="s"),
                "Transport": "le",
            }, signature="sv"))
            a.StartDiscovery()
        except self.dbus.DBusException as e:
            log("scan:", e.get_dbus_message())
            return
        self.scanning = adapter
        GLib.timeout_add_seconds(SCAN_FOR, lambda: self.stop_scan() and False)

    def stop_scan(self):
        if self.scanning is None:
            return
        try:
            self.iface(self.scanning, "org.bluez.Adapter1").StopDiscovery()
        except self.dbus.DBusException:
            pass
        self.scanning = None

    # A device turns up as InterfacesAdded the first time it is seen, and
    # as an RSSI change when BlueZ already knew it; either means it is
    # advertising right now. Devices BlueZ only remembers carry no RSSI.

    def on_added(self, path, ifaces):
        dev = ifaces.get("org.bluez.Device1")
        if dev and self.dev is None and "RSSI" in dev and self.is_pinecil(dev):
            self.found(str(path), dev)

    def on_props(self, iface, changed, invalidated, path=None):
        if iface != "org.bluez.Device1":
            return
        if self.dev is not None:
            if path != self.dev:
                return
            if "Connected" in changed and not changed["Connected"]:
                self.lost("disconnected")
            elif changed.get("ServicesResolved") and self.live_char is None:
                self.resolved()
            return
        if "RSSI" in changed:
            props = self.props(path)
            if props and self.is_pinecil(props):
                self.found(path, props)

    # -- connecting

    def found(self, path, props):
        self.stop_scan()
        self.dev = path
        self.hub.update(status="connecting",
                        name=str(props.get("Name", "")) or None,
                        address=str(props.get("Address", "")) or None)
        if props.get("Connected") and props.get("ServicesResolved"):
            self.resolved()
            return
        log("connecting to", props.get("Name", path))
        self.watchdog = GLib.timeout_add_seconds(30, self.connect_timeout)
        self.iface(path, "org.bluez.Device1").Connect(
            reply_handler=self.on_connect,
            error_handler=lambda e: self.lost("connect: " + str(e.get_dbus_message())),
            timeout=30)

    def on_connect(self):
        props = self.props(self.dev) if self.dev else None
        if props and props.get("ServicesResolved") and self.live_char is None:
            self.resolved()

    def connect_timeout(self):
        self.watchdog = None
        self.lost("no services after 30 s", disconnect=True)
        return False

    def resolved(self):
        if self.watchdog is not None:
            GLib.source_remove(self.watchdog)
            self.watchdog = None
        chars = {}
        for path, ifaces in self.objects().items():
            c = ifaces.get("org.bluez.GattCharacteristic1")
            if c and str(path).startswith(self.dev + "/"):
                chars[str(c["UUID"]).lower()] = str(path)
        if BULK_LIVE not in chars:
            self.lost("no bulk live characteristic, not IronOS?", disconnect=True)
            return
        self.live_char = chars[BULK_LIVE]
        self.errors = 0
        self.hub.reset()
        self.hub.update(status="connected")
        log("connected")

        if BULK_BUILD in chars:
            self.iface(chars[BULK_BUILD], "org.bluez.GattCharacteristic1").ReadValue(
                self.dbus.Dictionary({}, signature="sv"),
                reply_handler=lambda v: self.hub.update(
                    firmware=bytes(v).split(b"\0")[0].decode("ascii", "replace").strip() or None),
                error_handler=lambda e: None, timeout=5)

        self.poller = GLib.timeout_add(int(POLL * 1000), self.poll)
        self.poll()

    # -- polling

    def poll(self):
        if self.live_char is None:
            self.poller = None
            return False
        if not self.reading:
            self.reading = True
            self.iface(self.live_char, "org.bluez.GattCharacteristic1").ReadValue(
                self.dbus.Dictionary({}, signature="sv"),
                reply_handler=self.on_live, error_handler=self.on_read_error,
                timeout=3)
        return True

    def on_live(self, value):
        self.reading = False
        if self.live_char is None:
            return
        data = bytes(value)
        if len(data) < 56:
            return self.on_read_error(None)
        self.errors = 0
        self.hub.sample(decode(struct.unpack_from("<14I", data)))

    def on_read_error(self, e):
        self.reading = False
        self.errors += 1
        if self.errors >= READ_ERRORS:
            why = e.get_dbus_message() if e is not None else "short reads"
            self.lost("read: " + str(why), disconnect=True)

    # -- losing it

    def lost(self, why, disconnect=False):
        if self.dev is None:
            return
        log(why)
        for src in (self.watchdog, self.poller):
            if src is not None:
                GLib.source_remove(src)
        self.watchdog = self.poller = None
        dev, self.dev = self.dev, None
        self.live_char = None
        self.reading = False
        if disconnect:
            self.iface(dev, "org.bluez.Device1").Disconnect(
                reply_handler=lambda: None, error_handler=lambda e: None)
        self.hub.update(status="searching", name=None, address=None,
                        firmware=None, live=None)


# ---- demo --------------------------------------------------------------------


class Demo:
    """A simulated iron: soldering at 320 °C with joints that pull the tip
    down, then a minute of sleep at 150 °C, round and round."""

    def __init__(self, hub):
        self.hub = hub
        self.t = 0
        self.tip = 25.0
        self.moved = 0
        hub.state.update(status="connected", name="Pinecil-DEMO",
                         address="00:11:22:33:44:55", firmware="v2.23 demo")
        for _ in range(HISTORY):   # start with full charts
            self.tick(publish=False)
        GLib.timeout_add(int(POLL * 1000), self.tick)

    def tick(self, publish=True):
        self.t += POLL
        phase = self.t % 180
        sleeping = phase >= 120
        target = 150 if sleeping else 320
        if not sleeping:
            self.moved = self.t
        load = 14 if (not sleeping and phase % 20 < 3) else 0  # a joint
        watts = max(0.0, min(65.0, (target - self.tip) * 1.6 + 3 + load * 1.5))
        self.tip += watts * 0.12 - load * 0.9 - (self.tip - 25) * 0.012
        self.tip += random.uniform(-0.6, 0.6)
        mode = 3 if sleeping else 1
        v = (round(self.tip), target, 201, 286 + round(math.sin(self.t / 60) * 6),
             round(watts * 2), 3, 62, self.t * 10, self.moved * 10, 450,
             round(self.tip * 39), 12, mode, round(watts * 10))
        self.hub.sample(decode(v), publish)
        return True


# ---- waybar ------------------------------------------------------------------


def bar_line(d) -> str:
    live = d.get("live")
    if d.get("status") != "connected" or not live:
        return json.dumps({"text": ""})
    # three columns, so the module keeps its width from 25 to 450 °C
    return json.dumps({
        "text": "%s %3d°C" % (ICON, live["tip"]),
        "class": live["mode_class"],
    }, ensure_ascii=False)


def bar():
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        s.connect(SOCK)
    except OSError:
        # no daemon: hidden, and waybar runs this again after the module's
        # restart-interval
        print(json.dumps({"text": ""}), flush=True)
        return
    last = None
    for line in s.makefile("r", encoding="utf-8"):
        try:
            out = bar_line(json.loads(line))
        except (ValueError, KeyError, TypeError):
            continue
        if out != last:
            print(out, flush=True)
            last = out
    print(json.dumps({"text": ""}), flush=True)


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "bar":
        bar()
        return
    if cmd not in ("", "demo"):
        sys.exit(__doc__)
    hub = Hub()
    hub.listen()
    if cmd == "demo":
        Demo(hub)
    else:
        Ble(hub)
    loop = GLib.MainLoop()
    # sway's TERM at logout: leave no socket behind
    try:
        import gi
        gi.require_version("GLibUnix", "2.0")
        from gi.repository import GLibUnix
        signal_add = GLibUnix.signal_add
    except (ImportError, ValueError):   # PyGObject before GLib 2.80
        signal_add = GLib.unix_signal_add
    for sig in (15, 2):   # SIGTERM, SIGINT
        signal_add(GLib.PRIORITY_DEFAULT, sig, loop.quit)
    try:
        loop.run()
    finally:
        try:
            os.unlink(SOCK)
        except OSError:
            pass


if __name__ == "__main__":
    main()
