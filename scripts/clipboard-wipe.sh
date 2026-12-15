#!/usr/bin/env bash

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
# =============================================================================
#  MINIMAL — Clear the clipboard history (Super+Shift+C), after asking
# =============================================================================
#  The shortcut sits next to Super+C, and wiping cannot be undone, so it asks
#  first: a notification card with a "Clear all" button (or a dialog when the
#  notification server cannot show buttons). Nothing is deleted without a yes.
# =============================================================================
set -uo pipefail

notify() { have notify-send && notify-send -a Minimal -t 2500 "Clipboard" "$1" >/dev/null 2>&1; }

have cliphist || exit 0
count=$(cliphist list 2>/dev/null | wc -l)
count=${count//[!0-9]/}
count=${count:-0}
if (( count == 0 )); then
    notify "Clipboard history is already empty"
    exit 0
fi
items="$count saved item"; (( count == 1 )) || items+="s"

answer=
if have notify-send && grep -q -- '--action' < <(notify-send --help 2>&1); then
    # The card stays answerable for a while; an ignored card means "keep".
    answer=$(timeout 30 notify-send -a Minimal -t 10000 -A clear="Clear all" -w \
        "Clear clipboard history?" "$items will be deleted. This cannot be undone." 2>/dev/null) || answer=
elif have zenity; then
    zenity --question --title="Clear clipboard history" \
        --text="Delete $items? This cannot be undone." \
        --ok-label="Clear all" --cancel-label="Keep" 2>/dev/null && answer=clear
fi

[[ $answer == clear ]] || exit 0
if cliphist wipe 2>/dev/null; then
    notify "Clipboard history cleared ($items)"
else
    notify "Could not clear the clipboard history"
    exit 1
fi
