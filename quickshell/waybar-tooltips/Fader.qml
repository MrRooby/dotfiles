// A horizontal slider: dim trough, fill and a thin handle. Drag, click or
// scroll it; it does not hold the value itself, it asks for one.
//   value          0..1, what is shown
//   fill           colour of the filled part and the handle
//   moved(value)   the value the pointer asks for, 0..1

import QtQuick

Item {
	id: fader

	property real value: 0
	property color fill: Theme.accent
	signal moved(real value)

	readonly property real shown: Math.max(0, Math.min(1, value))

	implicitHeight: 14

	Rectangle {
		anchors.verticalCenter: parent.verticalCenter
		width: parent.width
		height: 6
		color: Theme.dim
		opacity: 0.18
	}
	Rectangle {
		anchors.verticalCenter: parent.verticalCenter
		width: parent.width * fader.shown
		height: 6
		color: fader.fill
	}
	Rectangle {
		x: Math.round((parent.width - width) * fader.shown)
		width: 3
		height: parent.height
		color: area.containsMouse || area.pressed ? Theme.fg : fader.fill
	}

	MouseArea {
		id: area
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor

		function ask(x) {
			fader.moved(Math.max(0, Math.min(1, x / width)));
		}
		onPressed: mouse => ask(mouse.x)
		onPositionChanged: mouse => { if (pressed) ask(mouse.x); }
		// 5% a wheel notch; a touchpad's small deltas add up to the same
		onWheel: wheel => fader.moved(Math.max(0, Math.min(1, fader.shown + wheel.angleDelta.y / 120 * 0.05)))
	}
}
