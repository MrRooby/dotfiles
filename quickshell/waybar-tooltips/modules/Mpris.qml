// mpris: a small player remote for whatever plays -- Spotify, YouTube in
// Firefox, anything on MPRIS.
//
//   cover, title, artist, album; a click on the title raises the player
//   seek bar with times (drag or click)
//   shuffle, previous, play/pause, next, repeat, and the heart for Spotify
//   the player's own volume
//   with more than one player, chips to pick which one this controls
//
// Everything but the heart is plain MPRIS (Quickshell.Services.Mpris), each
// control only shown when the player says it can. The heart is Spotify's
// alone and MPRIS has no word for it: a Spicetify extension inside the
// client (dotfiles spicetify/Extensions/waybar-bridge.js) reports it through
// ~/.config/waybar/scripts/spotify-bridge.py, which writes
// $XDG_RUNTIME_DIR/spotify-bridge/state and passes toggle-like back. No
// fresh state file: no heart.
//
// The player is the one picked here, else the first one playing, else the
// first one; playerctld is skipped, it only mirrors another player.

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import qs

Column {
	id: view

	property string align: "right"

	// players appear asynchronously on the bus: give them a moment, but
	// show right away once one is there
	property bool settled: false
	readonly property bool ready: settled || player !== null

	readonly property var players: Mpris.players.values.filter(p => !p.dbusName.endsWith(".playerctld"))
	property string pickedName: ""
	readonly property var player: players.find(p => p.dbusName === pickedName)
		?? players.find(p => p.isPlaying) ?? players[0] ?? null
	readonly property bool playing: player?.isPlaying ?? false
	readonly property bool isSpotify: player?.dbusName.endsWith(".spotify") ?? false

	readonly property color playTint: Theme.ok
	readonly property color pauseTint: Theme.warm
	readonly property color heartTint: Theme.color("red", Theme.crit)
	readonly property color modeTint: Theme.color("sapphire", Theme.accent)

	readonly property int artSize: 84

	width: 360
	spacing: 8

	Timer {
		interval: 250
		running: true
		onTriggered: view.settled = true
	}

	// MPRIS does not announce the position as it moves: ask for it
	Timer {
		interval: 500
		repeat: true
		running: view.playing && (view.player?.positionSupported ?? false)
		onTriggered: view.player.positionChanged()
	}

	// ---- Spotify's heart, through spotify-bridge.py ---------------------------

	readonly property string bridge: Quickshell.env("HOME") + "/.config/waybar/scripts/spotify-bridge.py"
	property var heart: null       // { uri, liked, time } from the bridge
	property bool heartPending: false
	// the extension answers every 25 s at the latest; older than that, it is gone
	readonly property bool heartKnown: isSpotify && heart !== null
		&& Date.now() / 1000 - heart.time < 60
		&& (player?.metadata["mpris:trackid"] ?? "").replace(/^\/com\/spotify\/track\//, "spotify:track:")
			=== heart.uri

	FileView {
		path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/spotify-bridge/state"
		watchChanges: true
		printErrors: false
		onFileChanged: reload()
		onLoaded: {
			try {
				view.heart = JSON.parse(text());
			} catch (e) {
				view.heart = null;
			}
			view.heartPending = false;
		}
		onLoadFailed: view.heart = null
	}
	Process {
		id: liker
		command: [view.bridge, "send", "toggle-like"]
		onExited: code => { if (code !== 0) view.heartPending = false; }
	}
	function toggleLike() {
		if (liker.running || !heartKnown)
			return;
		heartPending = true;
		liker.running = true;
	}

	// ---- helpers ------------------------------------------------------------

	function clock(s) {
		if (!(s >= 0) || !isFinite(s))
			return "-:--";
		s = Math.floor(s);
		const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, sec = String(s % 60).padStart(2, "0");
		return h > 0 ? h + ":" + String(m).padStart(2, "0") + ":" + sec : m + ":" + sec;
	}

	// a round-ish icon button
	component Button: Rectangle {
		id: btn

		property string icon: ""
		property color tint: Theme.fg
		property bool active: true      // lit (shuffle on, liked, ...)
		property bool big: false
		signal clicked()

		implicitWidth: big ? 40 : 30
		implicitHeight: big ? 40 : 30
		radius: width / 2
		color: btnHover.hovered ? Qt.rgba(tint.r, tint.g, tint.b, big ? 0.35 : 0.2)
			: big ? Qt.rgba(tint.r, tint.g, tint.b, 0.18) : "transparent"
		border.width: big ? 2 : 0
		border.color: tint

		Label {
			anchors.centerIn: parent
			text: btn.icon
			font.pixelSize: btn.big ? 22 : 17
			color: btn.active ? btn.tint : Theme.dim
		}
		HoverHandler {
			id: btnHover
			cursorShape: Qt.PointingHandCursor
		}
		TapHandler {
			onTapped: btn.clicked()
		}
	}

	// ---- nothing ------------------------------------------------------------

	Label {
		visible: view.player === null
		text: "Nothing playing"
		color: Theme.dim
	}

	// ---- which player ---------------------------------------------------------

	Flow {
		visible: view.players.length > 1
		width: parent.width
		spacing: 6

		Repeater {
			model: view.players

			Chip {
				id: chip
				required property var modelData
				readonly property bool current: modelData === view.player
				text: modelData.identity || modelData.dbusName.replace(/^org\.mpris\.MediaPlayer2\./, "")
				icon: modelData.isPlaying ? "\u{f040a}" : "\u{f03e4}"
				tint: current ? Theme.accent : Theme.dim
				opacity: current || chipHover.hovered ? 1 : 0.6

				HoverHandler {
					id: chipHover
					cursorShape: Qt.PointingHandCursor
				}
				TapHandler {
					onTapped: view.pickedName = chip.modelData.dbusName
				}
			}
		}
	}

	// ---- track ----------------------------------------------------------------

	Row {
		visible: view.player !== null
		width: parent.width
		spacing: 12

		Rectangle {
			width: view.artSize
			height: view.artSize
			color: Qt.rgba(Theme.dim.r, Theme.dim.g, Theme.dim.b, 0.15)
			border.width: 1
			border.color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.5)

			Label {
				anchors.centerIn: parent
				visible: art.status !== Image.Ready
				text: "\u{f075a}"
				font.pixelSize: 34
				color: Theme.dim
			}
			Image {
				id: art
				anchors.fill: parent
				anchors.margins: 1
				source: view.player?.trackArtUrl ?? ""
				sourceSize.width: view.artSize * 2
				sourceSize.height: view.artSize * 2
				fillMode: Image.PreserveAspectCrop
				asynchronous: true
				cache: true
			}
		}

		Column {
			width: parent.width - view.artSize - parent.spacing
			anchors.verticalCenter: parent.verticalCenter
			spacing: 3

			Label {
				width: parent.width
				text: view.playing ? "Playing" : view.player?.playbackState === MprisPlaybackState.Paused ? "Paused" : "Stopped"
				color: view.playing ? view.playTint : view.pauseTint
				font.pixelSize: Theme.chipSize
				font.bold: true
			}
			Label {
				id: title
				width: parent.width
				wrapMode: Text.Wrap
				maximumLineCount: 2
				elide: Text.ElideRight
				text: view.player?.trackTitle || "-"
				font.pixelSize: Theme.fontSize + 3
				font.bold: true
				color: titleHover.hovered && view.player?.canRaise ? Theme.accent : Theme.fg

				HoverHandler {
					id: titleHover
					cursorShape: view.player?.canRaise ? Qt.PointingHandCursor : Qt.ArrowCursor
				}
				TapHandler {
					onTapped: if (view.player?.canRaise) view.player.raise()
				}
			}
			Label {
				width: parent.width
				elide: Text.ElideRight
				text: view.player?.trackArtist || ""
				visible: text !== ""
				color: Theme.accent
				font.bold: true
			}
			Label {
				width: parent.width
				elide: Text.ElideRight
				text: view.player?.trackAlbum || ""
				visible: text !== ""
				color: Theme.dim
			}
		}
	}

	// ---- seek -----------------------------------------------------------------

	Column {
		visible: view.player !== null && (view.player?.lengthSupported ?? false) && view.player.length > 0
		width: parent.width
		spacing: 2

		Fader {
			width: parent.width
			value: view.player ? view.player.position / view.player.length : 0
			fill: view.playing ? view.playTint : view.pauseTint
			onMoved: v => {
				if (view.player?.canSeek)
					view.player.position = v * view.player.length;
			}
		}
		Item {
			width: parent.width
			implicitHeight: posLabel.implicitHeight

			Label {
				id: posLabel
				text: view.clock(view.player?.position)
				color: Theme.dim
			}
			Label {
				anchors.right: parent.right
				text: view.clock(view.player?.length)
				color: Theme.dim
			}
		}
	}

	// ---- controls ---------------------------------------------------------------

	Item {
		visible: view.player !== null
		width: parent.width
		implicitHeight: 40

		Row {
			anchors.centerIn: parent
			spacing: 10

			Button {
				anchors.verticalCenter: parent.verticalCenter
				visible: view.player?.shuffleSupported ?? false
				icon: "\u{f049d}"
				tint: view.modeTint
				active: view.player?.shuffle ?? false
				onClicked: view.player.shuffle = !view.player.shuffle
			}
			Button {
				anchors.verticalCenter: parent.verticalCenter
				icon: "\u{f04ae}"
				opacity: view.player?.canGoPrevious ? 1 : 0.35
				onClicked: if (view.player.canGoPrevious) view.player.previous()
			}
			Button {
				anchors.verticalCenter: parent.verticalCenter
				big: true
				icon: view.playing ? "\u{f03e4}" : "\u{f040a}"
				tint: view.playing ? view.pauseTint : view.playTint
				opacity: view.player?.canTogglePlaying ? 1 : 0.35
				onClicked: if (view.player.canTogglePlaying) view.player.togglePlaying()
			}
			Button {
				anchors.verticalCenter: parent.verticalCenter
				icon: "\u{f04ad}"
				opacity: view.player?.canGoNext ? 1 : 0.35
				onClicked: if (view.player.canGoNext) view.player.next()
			}
			Button {
				anchors.verticalCenter: parent.verticalCenter
				visible: view.player?.loopSupported ?? false
				readonly property int loop: view.player?.loopState ?? MprisLoopState.None
				icon: loop === MprisLoopState.Track ? "\u{f0458}" : loop === MprisLoopState.Playlist ? "\u{f0456}" : "\u{f0457}"
				tint: view.modeTint
				active: loop !== MprisLoopState.None
				// none -> playlist -> track -> none, like the players' own button
				onClicked: view.player.loopState = loop === MprisLoopState.None ? MprisLoopState.Playlist
					: loop === MprisLoopState.Playlist ? MprisLoopState.Track : MprisLoopState.None
			}
			Button {
				anchors.verticalCenter: parent.verticalCenter
				visible: view.heartKnown
				icon: view.heart?.liked ? "\u{f02d1}" : "\u{f02d5}"
				tint: view.heartTint
				active: view.heart?.liked ?? false
				opacity: view.heartPending ? 0.5 : 1
				onClicked: view.toggleLike()
			}
		}
	}

	// ---- the player's own volume --------------------------------------------------

	Row {
		visible: view.player !== null && (view.player?.volumeSupported ?? false)
		width: parent.width
		spacing: 10

		Label {
			id: volIcon
			width: 18
			anchors.verticalCenter: parent.verticalCenter
			text: "\u{f057e}"
			font.pixelSize: 15
			color: Theme.accent
		}
		Fader {
			width: parent.width - volIcon.width - volPct.width - 2 * parent.spacing
			anchors.verticalCenter: parent.verticalCenter
			value: view.player?.volume ?? 0
			onMoved: v => view.player.volume = v
		}
		Label {
			id: volPct
			width: 34
			horizontalAlignment: Text.AlignRight
			anchors.verticalCenter: parent.verticalCenter
			text: Math.round((view.player?.volume ?? 0) * 100) + "%"
			color: Theme.accent
			font.bold: true
		}
	}
}
