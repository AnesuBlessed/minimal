#!/bin/sh
# lock-confirm.sh — the lock screen's Restart and Shut down buttons.
#
# Anyone at the machine can press these without the password, and one stray
# click used to end the whole session. The first click only arms the button:
# its icon turns to the wallpaper accent and the caption above the row asks
# for a second click. A second click on the same button within WINDOW_MS
# runs the action. Clicks closer together than GAP_MS (a double-click or a
# bounce) do not confirm, so a deliberate second click is always needed.
# lock-status.sh reads the same file to draw the armed state.
#
# Usage: lock-confirm.sh reboot|poweroff
#        lock-confirm.sh state   print the armed action, or nothing

ARM="${XDG_RUNTIME_DIR:-/tmp}/zenith-lock-arm"
WINDOW_MS=3000
GAP_MS=400

now_ms() {
    # GNU date has %N; anything else falls back to whole seconds.
    n=$(date +%s%3N 2>/dev/null)
    case $n in
        ''|*[!0-9]*) echo $(( $(date +%s) * 1000 )) ;;
        *) echo "$n" ;;
    esac
}

# Print the armed action if the arm is still valid; age in ms goes to AGE.
armed() {
    [ -r "$ARM" ] || return 1
    read -r action at < "$ARM" 2>/dev/null || return 1
    case $action in reboot|poweroff) ;; *) return 1 ;; esac
    case $at in ''|*[!0-9]*) return 1 ;; esac
    AGE=$(( $(now_ms) - at ))
    [ "$AGE" -ge 0 ] && [ "$AGE" -le "$WINDOW_MS" ] || return 1
    printf '%s\n' "$action"
}

case "${1:-}" in
    state)
        armed || true
        ;;
    reboot|poweroff)
        if [ "$(armed)" = "$1" ]; then
            # armed ran in a subshell; measure the age again here.
            read -r _ at < "$ARM"
            if [ $(( $(now_ms) - at )) -ge "$GAP_MS" ]; then
                rm -f "$ARM"
                exec systemctl "$1"
            fi
            # Too quick to be a confirmation: keep the first click's arm.
            exit 0
        fi
        (umask 077; printf '%s %s\n' "$1" "$(now_ms)" > "$ARM")
        ;;
    *)
        echo "usage: $0 reboot|poweroff|state" >&2
        exit 1
        ;;
esac
