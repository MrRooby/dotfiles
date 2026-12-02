// A small line chart of recent samples: newest at the right edge, oldest to
// the left, so a short history grows in from the right.
//   lines    [{ values: [...], color, fill, dashed }], drawn in order;
//            fill shades the area under the line, dashed is for a
//            reference (a set point, a limit)
//   min/max  the scale
//   count    samples across the full width
//   topText  the scale's top value, shown small in the top-left corner

import QtQuick

Item {
	id: chart

	property var lines: []
	property real min: 0
	property real max: 100
	property int count: 300
	property string topText: ""

	implicitHeight: 56

	Rectangle {
		anchors.fill: parent
		color: Theme.dim
		opacity: 0.08
	}

	// quarter lines
	Repeater {
		model: 3
		Rectangle {
			required property int index
			width: chart.width
			height: 1
			y: Math.round(chart.height * (index + 1) / 4)
			color: Theme.dim
			opacity: 0.12
		}
	}

	Canvas {
		id: canvas
		anchors.fill: parent

		onPaint: {
			const ctx = getContext("2d");
			ctx.reset();
			const w = width, h = height;
			const span = Math.max(1e-6, chart.max - chart.min);
			const step = w / Math.max(1, chart.count - 1);
			const y = v => h - 1 - (Math.max(chart.min, Math.min(chart.max, v)) - chart.min) / span * (h - 2);

			for (const l of chart.lines) {
				const vs = (l.values ?? []).slice(-chart.count);
				if (vs.length < 2)
					continue;
				const x0 = w - (vs.length - 1) * step;
				const trace = () => {
					ctx.beginPath();
					ctx.moveTo(x0, y(vs[0]));
					for (let i = 1; i < vs.length; i++)
						ctx.lineTo(x0 + i * step, y(vs[i]));
				};
				const color = String(l.color ?? Theme.accent);

				if (l.fill) {
					trace();
					ctx.lineTo(w, h);
					ctx.lineTo(x0, h);
					ctx.closePath();
					ctx.globalAlpha = 0.22;
					ctx.fillStyle = color;
					ctx.fill();
				}

				trace();
				ctx.globalAlpha = l.dashed ? 0.6 : 1;
				ctx.strokeStyle = color;
				ctx.lineWidth = l.dashed ? 1 : 1.5;
				ctx.lineJoin = "round";
				if (ctx.setLineDash)
					ctx.setLineDash(l.dashed ? [4, 3] : []);
				ctx.stroke();
			}
		}
	}

	// on a patch of background, so a line running along the top does not
	// cross it
	Rectangle {
		visible: chart.topText !== ""
		x: 2
		y: 2
		width: scaleLabel.implicitWidth + 4
		height: scaleLabel.implicitHeight
		color: Theme.bg
		opacity: 0.85
	}
	Label {
		id: scaleLabel
		visible: chart.topText !== ""
		x: 4
		y: 2
		text: chart.topText
		color: Theme.dim
		font.pixelSize: Theme.fontSize - 2
	}

	onLinesChanged: canvas.requestPaint()
	onMinChanged: canvas.requestPaint()
	onMaxChanged: canvas.requestPaint()
	onWidthChanged: canvas.requestPaint()
	onHeightChanged: canvas.requestPaint()
	Connections {
		target: Theme
		function onPaletteChanged() { canvas.requestPaint(); }
	}
}
