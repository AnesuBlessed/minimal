#!/bin/sh
# lock-confirm.sh — the lock screen's power buttons.
#
# Anyone at the machine can press these without the password, and one stray
# click used to end the whole session. Restart and Shut down therefore need
# two clicks: the first only arms the button (its icon turns to the wallpaper
# accent and the caption above the row asks for a second click). A second
# click on the same button within WINDOW_MS of arming runs the action. A
# click less than GAP_MS after the previous one (a double-click or a bounce)
# never confirms; it only moves the "last click" time on. Sleep and Log out
# run at once, and clear any arm so it cannot be confirmed later.
# lock-status.sh reads the same file to draw the armed state.
#
# State: one line "action armed_ms last_ms" in a private per-user file:
# $XDG_RUNTIME_DIR when it is a real directory owned by this user, otherwise
# ~/.cache/minimal (never a shared /tmp path another user could plant).
#
# Usage: lock-confirm.sh suspend|logout|reboot|poweroff
#        lock-confirm.sh state   print the armed action, or nothing
#        lock-confirm.sh clear   forget any arm
#        lock-confirm.sh path    print the arm file's path

WINDOW_MS=3000
GAP_MS=400
# Test hooks: tests widen both so slow CI runners cannot flake.
case ${MINIMAL_LOCK_CONFIRM_WINDOW_MS:-} in
    ''|*[!0-9]*) ;;
    *) WINDOW_MS=$MINIMAL_LOCK_CONFIRM_WINDOW_MS ;;
esac
case ${MINIMAL_LOCK_CONFIRM_GAP_MS:-} in
    ''|*[!0-9]*) ;;
    *) GAP_MS=$MINIMAL_LOCK_CONFIRM_GAP_MS ;;
esac

arm_path() {
    # lock.sh works this out once and exports it to hyprlock's commands.
    if [ -n "${MINIMAL_LOCK_ARM:-}" ]; then
        printf '%s\n' "$MINIMAL_LOCK_ARM"
        return
    fi
    d=${XDG_RUNTIME_DIR:-}
    if [ -n "$d" ] && [ -d "$d" ] && [ ! -L "$d" ] \
            && [ "$(stat -c %u -- "$d" 2>/dev/null)" = "$(id -u)" ]; then
        printf '%s/minimal-lock-arm\n' "$d"
    else
        printf '%s/.cache/minimal/lock-arm\n' "$HOME"
    fi
}
ARM=$(arm_path)

now_ms() {
    # Test hook: a fixed clock. CI machines can step their wall clock while
    # syncing time, which made timestamp comparisons flaky.
    case ${MINIMAL_LOCK_CONFIRM_NOW_MS:-} in
        ''|*[!0-9]*) ;;
        *) echo "$MINIMAL_LOCK_CONFIRM_NOW_MS"; return ;;
    esac
    # GNU date has %N; anything else falls back to whole seconds.
    n=$(date +%s%3N 2>/dev/null)
    case $n in
        ''|*[!0-9]*) echo $(( $(date +%s) * 1000 )) ;;
        *) echo "$n" ;;
    esac
}

# Read the arm into ACTION/ARMED_AT/LAST_AT and LINE; fail if malformed.
read_arm() {
    [ -f "$1" ] && [ ! -L "$1" ] || return 1
    LINE=
    read -r LINE < "$1" 2>/dev/null || [ -n "$LINE" ] || return 1
    # shellcheck disable=SC2086 # split the line into its three fields
    set -- $LINE
    [ "$#" = 3 ] || return 1
    case $1 in reboot|poweroff) ;; *) return 1 ;; esac
    case $2$3 in ''|*[!0-9]*) return 1 ;; esac
    ACTION=$1 ARMED_AT=$2 LAST_AT=$3
}

# Replace the arm atomically: never write through a planted symlink.
write_arm() {
    dir=$(dirname -- "$ARM")
    (umask 077; mkdir -p -- "$dir") || return 1
    tmp=$(umask 077; mktemp "$dir/.lock-arm.XXXXXX") || return 1
    printf '%s %s %s\n' "$1" "$2" "$3" > "$tmp" && mv -f -- "$tmp" "$ARM" \
        || { rm -f -- "$tmp"; return 1; }
}

clear_arm() { rm -f -- "$ARM"; }

valid_age() {  # $1 = now
    age=$(( $1 - ARMED_AT ))
    [ "$age" -ge 0 ] && [ "$age" -le "$WINDOW_MS" ]
}

case "${1:-}" in
    state)
        [ -e "$ARM" ] || exit 0
        if read_arm "$ARM" && valid_age "$(now_ms)"; then
            printf '%s\n' "$ACTION"
        else
            # Expired or malformed: remove it so the labels stop polling,
            # unless a new click replaced it in the meantime.
            seen=$LINE
            read -r LINE < "$ARM" 2>/dev/null
            [ "$LINE" = "$seen" ] && clear_arm
        fi
        ;;
    clear)
        clear_arm
        ;;
    path)
        printf '%s\n' "$ARM"
        ;;
    suspend)
        clear_arm
        exec systemctl suspend
        ;;
    logout)
        clear_arm
        exec "$(dirname -- "$0")/sessionctl.sh" logout
        ;;
    reboot|poweroff)
        now=$(now_ms)
        if read_arm "$ARM" && [ "$ACTION" = "$1" ] && valid_age "$now"; then
            if [ $(( now - LAST_AT )) -lt "$GAP_MS" ]; then
                # Too quick to be a deliberate second click.
                write_arm "$1" "$ARMED_AT" "$now"
                exit 0
            fi
            # Claim the arm with an atomic rename so two overlapping clicks
            # can never both run the action, then check what was claimed.
            claimed="$ARM.claim.$$"
            mv -- "$ARM" "$claimed" 2>/dev/null || exit 0
            expected=$LINE
            if read_arm "$claimed" && [ "$LINE" = "$expected" ]; then
                rm -f -- "$claimed"
                exec systemctl "$1"
            fi
            rm -f -- "$claimed"
            exit 0
        fi
        write_arm "$1" "$now" "$now"
        ;;
    *)
        echo "usage: $0 suspend|logout|reboot|poweroff|state|clear|path" >&2
        exit 1
        ;;
esac
