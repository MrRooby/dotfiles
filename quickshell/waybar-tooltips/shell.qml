// Interactive tooltips for waybar modules.
//
//   qs -c waybar-tooltips
//
// waybar (a build of PR #5312, see ~/.config/waybar/scripts/waybar-run.sh)
// runs a module's on-enter / on-leave commands, which send one line each to
// $XDG_RUNTIME_DIR/waybar-tooltips.sock:
//
//   enter <Name> <output> <x> <width>
//       "enter Cpu DP-2 905 60": show modules/Cpu.qml under the bar on DP-2,
//       centred on the module at x 905..965 (from the bar's left edge). x and
//       width come from WAYBAR_MODULE_X / WAYBAR_MODULE_WIDTH, a local patch
//       on top of the PR build; without them the module's `align` is used.
//   leave
//
// The popup opens straight under the bar and stays while the pointer is on
// the module or on the popup, so it can be read, selected and clicked.
//
// Each popup is one file in modules/, created when it opens and destroyed
// when it closes. Shared pieces live next to this file: Theme (singleton:
// palette from waybar's current-theme.css), Label, Meter, Rule, Chip,
// CopyLabel. A module may expose `property bool ready`; the popup waits for
// it, so a module can take its first sample before showing. It may also set
// `property string align` ("left" / "right") to sit at that end of the bar.
//
// A middle click (pressing the scroll wheel) on a popup pins it: it moves to
// a window of its own, with a double frame, until it is middle-clicked again
// (or closed like any window). That window is an ordinary sway window --
// floating, sticky, never focused, see the waybar-tooltip-pinned rules in
// sway/config -- so Super+drag moves it like any other. One pin at a time:
// pinning another popup replaces it, and hovering the pinned module opens no
// second copy of it. A module that follows Popup.output can declare
// `property string pinOutput`; the pinned copy gets the output it was pinned
// on there, so it stays on that screen's data while Popup.output follows the
// hover. A module can opt out of pinning with `property bool pinnable: false`.
// The socket also takes "pin <Name> [output] [x]" and "unpin".
//
// tools/check.sh <Name> loads one module without a window and reports errors.

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
	id: root

	// what the last enter reported
	property string module: ""
	property string output: ""
	property int modX: -1    // -1: no position, fall back to align
	property int modW: 0

	property bool overModule: false
	property bool overPopup: false
	property bool open: false

	// Opening is instant; closing waits a few ms only so the pointer can
	// cross from waybar onto the popup (leave arrives before enter).
	onOverModuleChanged: sync()
	onOverPopupChanged: sync()
	function sync() {
		if (overModule || overPopup) {
			closeTimer.stop();
			open = true;
		} else {
			closeTimer.restart();
		}
	}
	Timer {
		id: closeTimer
		interval: 80
		onTriggered: root.open = root.overModule || root.overPopup
	}

	SocketServer {
		active: true
		path: Quickshell.env("XDG_RUNTIME_DIR") + "/waybar-tooltips.sock"
		handler: Socket {
			parser: SplitParser {
				onRead: line => {
					const p = line.trim().split(/\s+/);
					if (p[0] === "enter" && p.length >= 2 && /^[A-Z]\w*$/.test(p[1])) {
						root.module = p[1];
						root.output = p[2] ?? "";
						Popup.output = root.output;
						const x = parseInt(p[3]);
						root.modX = Number.isFinite(x) && x >= 0 ? x : -1;
						root.modW = parseInt(p[4]) || 0;
						root.overModule = true;
					} else if (p[0] === "leave") {
						root.overModule = false;
					} else if (p[0] === "pin" && p.length >= 2 && /^[A-Z]\w*$/.test(p[1])) {
						root.pinAt(p[1], p[2] ?? root.output, parseInt(p[3]) || 0);
					} else if (p[0] === "unpin") {
						root.pinnedModule = "";
					}
				}
			}
		}
	}

	// the output the bar that sent the enter sits on; first screen if the
	// name is missing or unknown
	readonly property var screen: Quickshell.screens.find(s => s.name === output)
		?? Quickshell.screens[0]

	// the pinned popup: what it shows, and where it was when it was pinned
	property string pinnedModule: ""
	property string pinnedOutput: ""
	property real pinnedLeft: 0

	function pin() {
		pinAt(module, output, popup.margins.left);
	}
	function pinAt(name, out, left) {
		pinnedOutput = out;
		pinnedLeft = left;
		// where tools/place-pinned.sh, run by sway as the window maps, puts it
		pinPlace.setText(out + " " + Math.round(left) + "\n");
		pinnedModule = name;
	}
	FileView {
		id: pinPlace
		path: Quickshell.env("XDG_RUNTIME_DIR") + "/waybar-tooltips-pin"
		blockWrites: true
		printErrors: false
	}

	// the hover popup, a layer surface under the bar. It gives way to the
	// pinned one once that has its content up, so pinning swaps windows
	// without a blink
	PanelWindow {
		id: popup

		screen: root.screen
		visible: hoverBox.active && hoverBox.contentReady

		// top-left anchored, zone 0: the compositor puts it right under
		// waybar's exclusive zone. Centred on the module when waybar said
		// where it is, kept on screen; otherwise at the end of the bar the
		// module asks for (`property string align`: "left", "right",
		// default "center")
		readonly property string align: hoverBox.item?.align ?? "center"
		anchors.top: true
		anchors.left: true
		exclusiveZone: 0
		margins.left: Math.max(0, Math.min(root.screen.width - implicitWidth,
			root.modX >= 0 ? root.modX + root.modW / 2 - implicitWidth / 2
			: align === "left" ? 0
			: align === "right" ? root.screen.width - implicitWidth
			: (root.screen.width - implicitWidth) / 2))
		WlrLayershell.layer: WlrLayer.Overlay
		WlrLayershell.namespace: "waybar-tooltip"

		implicitWidth: hoverBox.implicitWidth
		implicitHeight: hoverBox.implicitHeight
		color: "transparent"

		// a window that goes away under the pointer may never hear it leave
		onVisibleChanged: if (!visible) root.overPopup = false

		Box {
			id: hoverBox
			module: root.module
			active: root.open && root.module !== ""
				&& !(root.module === root.pinnedModule && pinnedBox.contentReady)
			onHoveredChanged: root.overPopup = hovered
			onPinToggled: root.pin()
		}
	}

	// the pinned popup: an ordinary floating sway window titled
	// waybar-tooltip-pinned. sway/config makes it floating, sticky,
	// borderless and never focused, and runs tools/place-pinned.sh as it
	// maps, which moves it under the bar where the hover popup was
	FloatingWindow {
		id: pinned

		title: "waybar-tooltip-pinned"
		visible: pinnedBox.active && pinnedBox.contentReady
		implicitWidth: pinnedBox.implicitWidth
		implicitHeight: pinnedBox.implicitHeight
		minimumSize: Qt.size(implicitWidth, implicitHeight)
		maximumSize: Qt.size(implicitWidth, implicitHeight)
		color: Theme.bg

		// closed from sway (Super+Shift+Q): unpin
		onVisibleChanged: if (!visible && pinnedBox.active && pinnedBox.contentReady)
			root.pinnedModule = ""

		Box {
			id: pinnedBox
			module: root.pinnedModule
			active: root.pinnedModule !== ""
			pinnedCopy: true
			output: root.pinnedOutput
			onPinToggled: root.pinnedModule = ""
		}
	}

	// The popup itself: the framed box and the module in it. A middle click
	// pins / unpins.
	component Box: Rectangle {
		id: box

		property string module: ""
		property bool active: false       // create the module
		property bool pinnedCopy: false   // this is the pinned one
		property string output: ""        // the pinned one's output, for pinOutput

		readonly property var item: content.item
		readonly property bool pinnable: item?.pinnable ?? true
		readonly property bool contentReady: content.status === Loader.Ready
			&& (content.item?.ready ?? true)
		readonly property alias hovered: hover.hovered
		signal pinToggled()

		implicitWidth: content.implicitWidth + 20
		implicitHeight: content.implicitHeight + 16
		color: Theme.bg
		border.color: Theme.accent
		border.width: 2

		HoverHandler { id: hover }

		TapHandler {
			enabled: box.pinnable
			acceptedButtons: Qt.MiddleButton
			onTapped: box.pinToggled()
		}

		Loader {
			id: content
			x: 10
			y: 8
			// created on open, destroyed on close, so nothing polls while
			// no popup is up
			active: box.active
			source: box.module !== "" ? Qt.resolvedUrl("modules/" + box.module + ".qml") : ""
			onLoaded: if (box.pinnedCopy && item.pinOutput !== undefined) item.pinOutput = box.output
		}

		// pinned: a second, inner line makes the frame double. It runs in
		// the padding, between the border and the module
		Rectangle {
			visible: box.pinnedCopy
			anchors.fill: parent
			anchors.margins: 4
			color: "transparent"
			border.color: Theme.accent
			border.width: 1
		}
	}
}
