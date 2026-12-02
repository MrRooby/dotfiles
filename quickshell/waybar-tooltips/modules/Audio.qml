// pulseaudio#output + pulseaudio#input: a small PipeWire mixer.
//
//   Output / Input   volume and mute of the default device, and every other
//                    device underneath: a click makes it the default
//   Apps             every stream that is playing, with its own volume
//   Event sounds     the narrow column on the side: which event sounds may
//                    play, one switch per group (EventSounds.qml)
//
// Devices, streams and volumes are live from Quickshell's PipeWire service;
// nothing is polled.

import QtQuick
import Quickshell
import Quickshell.Services.Pipewire
import qs

Row {
	id: view

	property string align: "right"
	readonly property bool ready: Pipewire.ready

	readonly property var sink: Pipewire.defaultAudioSink
	readonly property var source: Pipewire.defaultAudioSource

	// audio devices and playback streams, in a stable order
	readonly property var nodes: Pipewire.nodes.values.filter(n => n.audio)
		.sort((a, b) => a.id - b.id)
	readonly property var sinks: nodes.filter(n => !n.isStream && n.isSink)
	readonly property var sources: nodes.filter(n => !n.isStream && !n.isSink)
	// (speech-dispatcher keeps a silent dummy stream open for good)
	readonly property var streams: nodes.filter(n => n.isStream && n.isSink
		&& n.name !== "speech-dispatcher-dummy")

	readonly property int mixerW: 320

	// one colour per part: output in the accent, input green, apps magenta,
	// anything muted red
	readonly property color outTint: Theme.accent
	readonly property color inTint: Theme.ok
	readonly property color appTint: Theme.color("pp-turbo", Theme.accent)
	readonly property color mutedTint: Theme.color("dirty-red", Theme.crit)

	spacing: 12

	// volume, mute and properties are only there for tracked nodes
	PwObjectTracker {
		objects: view.nodes
	}

	// the description without the sound card in front and "(Stereo)" behind:
	// "Renoir/Cezanne HDMI/DP Audio Controller HDMI / DisplayPort 1 Output
	// [EV2335W] (Stereo)" -> "HDMI / DisplayPort 1 Output [EV2335W]"
	function desc(n) {
		const d = n.description || n.nickname || n.name;
		return d.replace(/^.*\bController\s+(?=\S)/, "").replace(/\s*\(Stereo\)$/, "");
	}
	function app(n) {
		return n.properties["application.name"] || n.description || n.name;
	}
	function pct(n) {
		return n?.audio ? Math.round(n.audio.volume * 100) : 0;
	}

	// One device kind: headline, the default's fader, the devices to pick from
	component Section: Column {
		id: section

		property string title: ""
		property var node: null       // the default device
		property var devices: []
		property bool input: false
		property var icons: []        // [muted, low, mid, high]
		property color tint: Theme.accent

		readonly property bool muted: node?.audio?.muted ?? false
		readonly property int level: view.pct(node)

		signal picked(var node)

		width: view.mixerW
		spacing: 6

		Headline {
			text: section.title
			note: !section.node ? "none" : section.muted ? "muted" : section.level + "%"
			color: section.tint
			noteColor: !section.node ? Theme.dim : section.muted ? view.mutedTint : section.tint
		}

		Row {
			visible: section.node !== null
			width: parent.width
			spacing: 10

			// the icon is the mute switch
			Label {
				id: icon
				width: 18
				anchors.verticalCenter: parent.verticalCenter
				font.pixelSize: Theme.headSize - 4
				text: section.muted ? section.icons[0]
					: section.icons[1 + Math.min(2, Math.floor(section.level / 34))]
				color: iconHover.hovered ? Theme.fg : section.muted ? view.mutedTint : section.tint

				HoverHandler {
					id: iconHover
					cursorShape: Qt.PointingHandCursor
				}
				TapHandler {
					onTapped: section.node.audio.muted = !section.muted
				}
			}
			Fader {
				width: parent.width - icon.width - parent.spacing
				anchors.verticalCenter: parent.verticalCenter
				value: section.node?.audio?.volume ?? 0
				fill: section.muted ? view.mutedTint : section.tint
				onMoved: v => section.node.audio.volume = v
			}
		}

		Column {
			width: parent.width

			Repeater {
				model: section.devices

				Rectangle {
					id: row
					required property var modelData
					readonly property bool current: modelData === section.node

					width: section.width
					height: name.implicitHeight + 6
					color: rowHover.hovered && !current
						? Qt.rgba(section.tint.r, section.tint.g, section.tint.b, 0.2) : "transparent"

					Label {
						id: dot
						x: 4
						anchors.verticalCenter: parent.verticalCenter
						text: row.current ? "\u{f012f}" : "\u{f0130}"
						color: row.current ? section.tint : Theme.dim
					}
					Label {
						id: name
						anchors.left: dot.right
						anchors.leftMargin: 8
						anchors.right: parent.right
						anchors.rightMargin: 4
						anchors.verticalCenter: parent.verticalCenter
						elide: Text.ElideRight
						text: view.desc(row.modelData)
						font.bold: row.current
						color: row.current ? Theme.fg : Theme.dim
					}

					HoverHandler {
						id: rowHover
						cursorShape: row.current ? Qt.ArrowCursor : Qt.PointingHandCursor
					}
					TapHandler {
						onTapped: section.picked(row.modelData)
					}
				}
			}
		}
	}

	// ---- mixer ------------------------------------------------------------

	Column {
		id: mixer
		width: view.mixerW
		spacing: 7

		Section {
			title: "Output"
			node: view.sink
			devices: view.sinks
			icons: ["\u{f075f}", "\u{f057f}", "\u{f0580}", "\u{f057e}"]
			tint: view.outTint
			onPicked: n => Pipewire.preferredDefaultAudioSink = n
		}

		Rule { width: parent.width }

		Section {
			title: "Input"
			input: true
			node: view.source
			devices: view.sources
			icons: ["\u{f036d}", "\u{f036c}", "\u{f036c}", "\u{f036c}"]
			tint: view.inTint
			onPicked: n => Pipewire.preferredDefaultAudioSource = n
		}

		Rule {
			visible: view.streams.length > 0
			width: parent.width
		}

		Column {
			visible: view.streams.length > 0
			width: parent.width
			spacing: 4

			Label {
				text: "Apps"
				color: view.appTint
				font.pixelSize: Theme.chipSize
				font.bold: true
			}

			Repeater {
				model: view.streams

				Item {
					id: stream
					required property var modelData
					readonly property bool muted: modelData.audio?.muted ?? false

					width: mixer.width
					implicitHeight: 18

					// the name is the mute switch
					Label {
						width: 110
						anchors.verticalCenter: parent.verticalCenter
						elide: Text.ElideRight
						text: view.app(stream.modelData)
						color: stream.muted ? Theme.dim : Theme.fg

						HoverHandler { cursorShape: Qt.PointingHandCursor }
						TapHandler {
							onTapped: stream.modelData.audio.muted = !stream.muted
						}
					}
					Fader {
						x: 120
						width: parent.width - 120 - 44
						anchors.verticalCenter: parent.verticalCenter
						value: stream.modelData.audio?.volume ?? 0
						fill: stream.muted ? view.mutedTint : view.appTint
						onMoved: v => stream.modelData.audio.volume = v
					}
					Label {
						anchors.right: parent.right
						anchors.verticalCenter: parent.verticalCenter
						text: stream.muted ? "mute" : view.pct(stream.modelData) + "%"
						font.bold: true
						color: stream.muted ? view.mutedTint : view.appTint
					}
				}
			}
		}
	}

	// ---- event sounds, the smaller column on the side -----------------------

	Rectangle {
		width: 1
		height: Math.max(mixer.implicitHeight, sounds.implicitHeight)
		color: Theme.dim
		opacity: 0.35
	}

	EventSounds {
		id: sounds
	}
}
