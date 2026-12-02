#!/usr/bin/env bash
#
# Which event sounds may play: the switches in the side column of the Audio
# popup (Quickshell, waybar-tooltips/EventSounds.qml).
#
#   sounds.sh toggle [group]   -> flip a group (default: all)
#   sounds.sh list             -> "<group> on|off" per line, for the popup
#   sounds.sh test <group>     -> play one of the group's sounds, switched
#                                 off or not; each call plays the group's next
#
# A silenced group is an empty file in ~/.local/state/sounds/off named after
# it; "all" silences every group. The players look there themselves before
# each sound, so a switch takes effect at once with nothing to restart:
#
#   claude    ~/.claude/sounds/play-random.sh (Claude Code hooks)
#   charger   event-sounds.sh connect, disconnect
#   battery   event-sounds.sh battery-low, battery-critical
#   devices   event-sounds.sh usb-in, usb-out, display-in, display-out
#   auth      event-sounds.sh fingerprint, fingerprint-wrong, password, lock
#   shutdown  event-sounds.sh shutdown

set -uo pipefail

OFF="${XDG_STATE_HOME:-$HOME/.local/state}/sounds/off"
NAMES=(claude charger battery devices auth shutdown)

# what test plays, in turn. Events that share a file with one already here
# (display-in/-out, password) are left out.
declare -A EVENTS=(
	[charger]="connect disconnect"
	[battery]="battery-low battery-critical"
	[devices]="usb-in usb-out"
	[auth]="fingerprint fingerprint-wrong lock"
	[shutdown]="shutdown"
)

is_off() { [ -e "$OFF/$1" ]; }

case "${1:-}" in
	toggle)
		g=${2:-all}
		[[ " all ${NAMES[*]} " == *" $g "* ]] || { echo "unknown group: $g" >&2; exit 2; }
		mkdir -p "$OFF"
		if is_off "$g"; then rm -f "$OFF/$g"; else : >"$OFF/$g"; fi
		;;
	list)
		for g in all "${NAMES[@]}"; do
			if is_off "$g"; then echo "$g off"; else echo "$g on"; fi
		done
		;;
	test)
		g=${2:-}
		export SOUNDS_FORCE=1   # the players' way past the switches
		if [ "$g" = claude ]; then
			exec ~/.claude/sounds/play-random.sh </dev/null
		fi
		[[ -n $g && -v EVENTS[$g] ]] || { echo "unknown group: $g" >&2; exit 2; }
		read -ra ev <<<"${EVENTS[$g]}"
		# where the group's last test left off
		turn="${XDG_RUNTIME_DIR:-/tmp}/sounds-test-$g"
		i=$(cat "$turn" 2>/dev/null) || i=0
		[[ $i =~ ^[0-9]+$ ]] || i=0
		echo $(((i + 1) % ${#ev[@]})) >"$turn"
		exec ~/.config/sway/scripts/event-sounds.sh play "${ev[i % ${#ev[@]}]}"
		;;
	*)
		echo "usage: ${0##*/} toggle [group] | list | test <group>" >&2
		exit 2
		;;
esac
