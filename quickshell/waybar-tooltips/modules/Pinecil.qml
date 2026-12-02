// custom/pinecil: the Pinecil V2 soldering iron over Bluetooth LE.
//
// Straight from the pinecil.py daemon (~/.config/waybar/scripts), the same
// source the bar reads. It holds the connection and polls the iron once a
// second; its socket answers every connection with the whole state as one
// JSON line, then another after each sample, including the last 5 min of
// tip temperature, set point and power for the charts. pinecil.py's
// docstring lists the fields.

import QtQuick
import Quickshell
import Quickshell.Io
import qs

Column {
	id: view

	readonly property string align: "right"

	property var d: null          // last state from the daemon
	property bool offline: false  // socket missing or the daemon went away
	property bool timedOut: false
	readonly property bool ready: d !== null || offline || timedOut

	readonly property var live: !offline && d?.status === "connected" ? d.live : null
	readonly property var hist: d?.history ?? ({ tip: [], set: [], watts: [] })

	// the mode in colour: heating in the accent, heater off dim, a thermal
	// runaway in red
	readonly property string modeClass: live?.mode_class ?? "idle"
	readonly property color modeColor: modeClass === "soldering" ? Theme.accent
		: modeClass === "runaway" ? Theme.crit : Theme.dim
	readonly property string modeIcon: ({
		"soldering": "\u{f0238}",  // md-fire
		"sleeping": "\u{f04b2}",   // md-sleep
		"runaway": "\u{f0026}"     // md-alert
	})[modeClass] ?? "\u{f02dc}"   // md-home

	// chart scales: round steps above the highest value shown
	readonly property int tempTop: scaleTop([...hist.tip, ...hist.set], 100, 50)
	readonly property int wattTop: scaleTop(hist.watts, 10, 10)

	width: 330
	spacing: 7

	function scaleTop(values, floor, step) {
		let m = floor;
		for (const v of values)
			if (v > m)
				m = v;
		return Math.ceil(m / step) * step;
	}

	// "48s", "3m 48s", "1h 05m"
	function duration(s) {
		s = Math.floor(s);
		const pad = n => String(n).padStart(2, "0");
		if (s >= 3600)
			return Math.floor(s / 3600) + "h " + pad(Math.floor(s % 3600 / 60)) + "m";
		if (s >= 60)
			return Math.floor(s / 60) + "m " + pad(s % 60) + "s";
		return s + "s";
	}

	Socket {
		id: sock
		path: Quickshell.env("XDG_RUNTIME_DIR") + "/pinecil.sock"
		connected: true

		onConnectionStateChanged: view.offline = !connected
		onError: view.offline = true

		parser: SplitParser {
			onRead: line => {
				try {
					view.d = JSON.parse(line);
					view.offline = false;
				} catch (e) {}
			}
		}
	}

	// the daemon may start (or restart) while the popup is open
	Timer {
		interval: 2000
		running: view.offline
		repeat: true
		onTriggered: sock.connected = true
	}

	// never keep the popup hidden for long
	Timer {
		interval: 300
		running: true
		onTriggered: view.timedOut = true
	}

	// ---- view -------------------------------------------------------------

	Label {
		visible: !view.live
		text: view.offline ? "pinecil.py is not running" : "No Pinecil connected"
		color: Theme.dim
	}

	// headline: tip temperature, set point, mode
	Item {
		visible: !!view.live
		width: parent.width
		implicitHeight: tip.implicitHeight

		Label {
			id: tip
			text: (view.live?.tip ?? 0) + "°C"
			color: view.modeClass === "runaway" ? Theme.crit : Theme.fg
			font.pixelSize: Theme.headSize
			font.bold: true
		}
		Label {
			anchors.left: tip.right
			anchors.leftMargin: 8
			anchors.baseline: tip.baseline
			text: "→ " + (view.live?.set ?? 0) + "°C"
			color: Theme.dim
		}
		Chip {
			anchors.right: parent.right
			anchors.verticalCenter: tip.verticalCenter
			icon: view.modeIcon
			text: view.live?.mode_name ?? ""
			tint: view.modeColor
		}
	}

	// ---- charts

	Item {
		visible: !!view.live
		width: parent.width
		implicitHeight: tempLabel.implicitHeight
		Label { id: tempLabel; text: "Temperature"; color: Theme.dim }
		// legend, in the lines' colours
		Row {
			anchors.right: parent.right
			spacing: 6
			Label { text: "tip"; color: Theme.accent; font.bold: true }
			Label { text: "·"; color: Theme.dim }
			Label { text: "set point ┄"; color: Theme.dim }
		}
	}
	Chart {
		visible: !!view.live
		width: parent.width
		implicitHeight: 64
		count: 300
		max: view.tempTop
		topText: view.tempTop + "°"
		lines: [
			{ values: view.hist.set, color: Theme.dim, dashed: true },
			{ values: view.hist.tip, color: Theme.accent }
		]
	}

	Item {
		visible: !!view.live
		width: parent.width
		implicitHeight: powerLabel.implicitHeight
		Label { id: powerLabel; text: "Power"; color: Theme.dim }
		Label {
			anchors.right: parent.right
			text: (view.live?.watts ?? 0).toFixed(1) + " W"
			font.bold: true
		}
	}
	Chart {
		visible: !!view.live
		width: parent.width
		implicitHeight: 44
		count: 300
		max: view.wattTop
		topText: view.wattTop + " W"
		lines: [{ values: view.hist.watts, color: Theme.warm, fill: true }]
	}
	Label {
		visible: !!view.live
		width: parent.width
		horizontalAlignment: Text.AlignRight
		text: "last 5 min"
		color: Theme.dim
		font.pixelSize: Theme.fontSize - 2
	}

	Rule { visible: !!view.live; width: parent.width }

	// live figures, dim label / bright value
	Grid {
		visible: !!view.live
		columns: 2
		columnSpacing: 16
		rowSpacing: 3

		Label { text: "Input"; color: Theme.dim }
		Label {
			font.bold: true
			text: (view.live?.vin ?? 0).toFixed(1) + " V  ·  " + (view.live?.source ?? "?")
		}
		Label { text: "Handle"; color: Theme.dim }
		Label {
			font.bold: true
			text: (view.live?.handle ?? 0).toFixed(1) + " °C"
		}
		Label { text: "Tip"; color: Theme.dim }
		Label {
			font.bold: true
			text: (view.live?.tip_res ?? 0).toFixed(1) + " Ω  ·  max " + (view.live?.max ?? 0) + " °C"
		}
		Label { text: "Still for"; color: Theme.dim }
		Label {
			font.bold: true
			text: view.duration(view.live?.still ?? 0)
		}
		Label { text: "Uptime"; color: Theme.dim }
		Label {
			font.bold: true
			text: view.duration(view.live?.uptime ?? 0)
		}
	}

	Rule { visible: !!view.live; width: parent.width }

	// the iron itself
	Grid {
		visible: !!view.live
		columns: 2
		columnSpacing: 16
		rowSpacing: 3

		Label { text: "Name"; color: Theme.dim }
		Label {
			font.bold: true
			text: view.d?.name ?? "-"
		}
		Label { text: "Firmware"; color: Theme.dim }
		Label {
			font.bold: true
			text: view.d?.firmware ?? "-"
		}
		Label { text: "Address"; color: Theme.dim }
		CopyLabel {
			text: view.d?.address ?? "-"
		}
	}
}
