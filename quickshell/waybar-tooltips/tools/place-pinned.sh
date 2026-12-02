#!/bin/sh
#
# Put a pinned waybar popup where its hover popup was. sway runs this from
# the waybar-tooltip-pinned for_window rule (sway/config) as the window maps;
# shell.qml writes "<output> <x>" to $XDG_RUNTIME_DIR/waybar-tooltips-pin
# just before. x is from the output's left edge, y 0 is right under the bar.

read -r out x < "${XDG_RUNTIME_DIR:-/tmp}/waybar-tooltips-pin" || exit 0
c='[title="^waybar-tooltip-pinned$"]'

# fails harmlessly when it already sits on that output
swaymsg -q "$c move container to output $out" 2>/dev/null
swaymsg -q "$c move position $x 0"
