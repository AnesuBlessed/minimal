#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — a notification with an "Open" button
# =============================================================================
#   notify-open.sh <target> <app> <icon> <title> <body> [button label]
#
# Shows the card and, when its button is pressed, opens <target> (a web
# address, file or folder) with xdg-open. An ignored card opens nothing.
# Used by the shell's AlertService, e.g. for Wi-Fi that needs a sign-in page.
# =============================================================================
set -uo pipefail

(( $# >= 5 )) || { echo "usage: notify-open.sh <target> <app> <icon> <title> <body> [label]" >&2; exit 2; }
target=$1 app=$2 icon=$3 title=$4 body=$5 label=${6:-Open}

command -v notify-send >/dev/null 2>&1 || exit 0
answer=$(timeout 120 notify-send -a "$app" -i "$icon" -t 60000 \
    -A open="$label" -w -- "$title" "$body" 2>/dev/null) || answer=
[[ $answer == open ]] || exit 0
exec xdg-open "$target"
