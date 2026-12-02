// Which event sounds may play, one switch per group: the narrow side column
// of the Audio popup, in small type. The state is waybar/scripts/sounds.sh's
// (flag files in ~/.local/state/sounds/off) and every click goes through the
// script; the players look at the flags themselves before each sound.
//
// The play mark at the end of a row tests the group: one of its sounds,
// the next one on every click, whether the group is switched on or not.

import QtQuick
import Quickshell
import Quickshell.Io

Column {
	id: view

	readonly property string script: Quickshell.env("HOME") + "/.config/waybar/scripts/sounds.sh"

	// { group: on } from `sounds.sh list`; everything counts as on until then
	property var groupsOn: ({})
	readonly property bool allOn: groupsOn.all !== false

	readonly property int textSize: Theme.fontSize - 1

	readonly property color red: Theme.color("dirty-red", Theme.crit)

	// each group in a colour of its own while it is on
	readonly property var groups: [
		{ id: "claude",   icon: "\u{f09d1}", label: "Claude Code",    tint: Theme.accent },
		{ id: "charger",  icon: "\u{f06a5}", label: "Charger",        tint: Theme.ok },
		{ id: "battery",  icon: "\u{f0083}", label: "Battery low",    tint: Theme.warm },
		{ id: "devices",  icon: "\u{f0553}", label: "USB / monitors", tint: Theme.color("sapphire", Theme.accent) },
		{ id: "auth",     icon: "\u{f0237}", label: "Login / lock",   tint: Theme.color("pp-turbo", Theme.accent) },
		{ id: "shutdown", icon: "\u{f0425}", label: "Shutdown",       tint: view.red }
	]

	width: 138
	spacing: 3

	Process {
		id: lister
		command: [view.script, "list"]
		running: true
		stdout: StdioCollector {
			onStreamFinished: {
				const s = {};
				for (const line of text.trim().split("\n")) {
					const p = line.split(" ");
					if (p.length === 2)
						s[p[0]] = p[1] === "on";
				}
				view.groupsOn = s;
			}
		}
	}
	Process {
		id: toggler
		onExited: lister.running = true
	}

	function toggle(group) {
		if (toggler.running)
			return;
		// shown at once; the list that follows the script confirms it
		const s = Object.assign({}, groupsOn);
		s[group] = !(s[group] ?? true);
		groupsOn = s;
		toggler.command = [script, "toggle", group];
		toggler.running = true;
	}

	// a row that is a switch: bright when on, dim when off
	component Switch: Rectangle {
		id: sw

		property string group: ""
		property string icon: ""
		property string label: ""
		property color tint: Theme.accent
		property bool testable: false
		readonly property bool on: view.groupsOn[group] ?? true

		width: view.width
		height: 19
		color: swHover.hovered ? Qt.rgba(tint.r, tint.g, tint.b, 0.2) : "transparent"

		Label {
			id: glyph
			x: 3
			width: 14
			anchors.verticalCenter: parent.verticalCenter
			text: sw.icon
			font.pixelSize: view.textSize + 1
			color: sw.on || sw.group === "all" ? sw.tint : Theme.dim
		}
		Label {
			anchors.left: glyph.right
			anchors.leftMargin: 6
			anchors.right: hit.right
			anchors.verticalCenter: parent.verticalCenter
			elide: Text.ElideRight
			text: sw.label
			font.pixelSize: view.textSize
			font.strikeout: !sw.on
			color: sw.on ? Theme.fg : Theme.dim
		}

		HoverHandler {
			id: swHover
			cursorShape: Qt.PointingHandCursor
		}

		// the switch is the row up to the play mark, so a test is not a toggle
		Item {
			id: hit
			anchors.left: parent.left
			anchors.right: test.visible ? test.left : parent.right
			height: parent.height

			TapHandler {
				onTapped: view.toggle(sw.group)
			}
		}

		Label {
			id: test
			visible: sw.testable
			anchors.right: parent.right
			width: 18
			height: parent.height
			horizontalAlignment: Text.AlignHCenter
			verticalAlignment: Text.AlignVCenter
			text: "\u{f040a}"
			font.pixelSize: view.textSize + 2
			color: testHover.hovered ? Theme.fg : swHover.hovered ? sw.tint : Theme.dim

			HoverHandler { id: testHover }
			TapHandler {
				onTapped: Quickshell.execDetached([view.script, "test", sw.group])
			}
		}
	}

	Label {
		text: "Event sounds"
		color: Theme.accent
		font.pixelSize: Theme.chipSize
		font.bold: true
	}

	// "all" silences every group, each of which keeps its own switch under it
	Switch {
		group: "all"
		icon: view.allOn ? "\u{f057e}" : "\u{f075f}"
		label: view.allOn ? "All on" : "All muted"
		// the one switch that is coloured when off too: red while it mutes
		tint: view.allOn ? Theme.ok : view.red
	}

	Rule { width: parent.width }

	Column {
		opacity: view.allOn ? 1 : 0.45

		Repeater {
			model: view.groups

			Switch {
				required property var modelData
				group: modelData.id
				icon: modelData.icon
				label: modelData.label
				tint: modelData.tint
				testable: true
			}
		}
	}
}
