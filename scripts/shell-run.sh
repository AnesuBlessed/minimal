#!/usr/bin/env bash

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
# =============================================================================
#  MINIMAL — run the shell and bring it back if it dies
# =============================================================================
# Hyprland starts this instead of Quickshell itself. Quickshell relaunches
# itself after a hard crash when its crash reporter is built in, but not when
# it exits with an error (for example after the compositor drops it), and not
# on builds without the reporter; then the Island, pop-ups and every Super-key
# panel stayed gone until the next login.
#
# Rules:
#   - a deliberate stop is left alone: a clean exit, SIGTERM (pkill,
#     minimal-update), SIGINT, or SIGHUP (the session ending);
#   - anything else restarts the shell after a second;
#   - `-n` makes a restart quit at once when another instance of this
#     configuration is already running (minimal-update starts its own), so
#     there are never two shells;
#   - three failures within two minutes end the retries:
#       1. right after an update (scripts/rollback.sh pending) the update is
#          undone by itself: the checkout and binaries go back to the
#          version before, and the shell starts again;
#       2. otherwise safe mode starts (safe/shell.qml): a small shell that
#          shares no code with the real one, with the clock, workspaces,
#          battery, Try again, Undo last update, a report and the power
#          actions. "Try again" ends it and the real shell gets a fresh
#          start; if even safe mode keeps failing, a notification is left;
#   - a new version whose shell keeps running for a minute is confirmed
#     (no automatic undo after that; minimal-update --rollback still works);
#   - when Hyprland itself is gone there is nothing to restart into.
#
# Each restart is logged to ~/.local/state/minimal/shell-restarts.log and,
# when systemd is there, to the journal (journalctl --user -t minimal-shell).
set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
state=$(state_home)/minimal
log=$state/shell-restarts.log
quickshell=${MINIMAL_QUICKSHELL:-quickshell}
delay=${MINIMAL_SHELL_RESTART_DELAY:-1}
window=120
limit=3
confirm_after=${MINIMAL_SHELL_CONFIRM_AFTER:-60}

hyprland_alive() {
    [[ -z ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && return 0
    local base=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hypr signature attempt
    if [[ -z ${WAYLAND_DISPLAY:-} ]] || ! have hyprctl || ! have jq; then
        [[ -S $base/$HYPRLAND_INSTANCE_SIGNATURE/.socket.sock ]]
        return
    fi
    # A compositor abort leaves its sockets behind. Give start-hyprland a
    # moment to replace it, without attaching to a different login.
    for attempt in 1 2 3 4 5; do
        (( attempt == 1 )) || sleep 1
        signature=$(timeout 2 hyprctl -j instances 2>/dev/null |
            jq -r --arg display "${WAYLAND_DISPLAY##*/}" '
                [.[] | select(.wl_socket == $display) | .instance] |
                if length == 1 then .[0] else empty end' 2>/dev/null) || continue
        [[ $signature =~ ^[[:alnum:]_-]+$ && -S $base/$signature/.socket.sock ]] || continue
        if [[ $signature != "$HYPRLAND_INSTANCE_SIGNATURE" ]]; then
            export HYPRLAND_INSTANCE_SIGNATURE=$signature
            failures=()
            note "reconnected to a replacement Hyprland on $WAYLAND_DISPLAY"
        fi
        return 0
    done
    return 1
}

note() {
    have logger && logger -t minimal-shell -- "$*" 2>/dev/null
    mkdir -p -- "$state" 2>/dev/null || return 0
    printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$log" 2>/dev/null || true
    # Keep the log short: the last 200 restarts are plenty.
    if (( $(wc -l < "$log" 2>/dev/null || echo 0) > 400 )); then
        tail -n 200 -- "$log" > "$log.tmp" 2>/dev/null && mv -f -- "$log.tmp" "$log"
    fi
}
notify() { # urgency, title, body
    notify-send -a Minimal -u "$1" -i dialog-warning "$2" "$3" >/dev/null 2>&1 || true
}

child=0 confirm=0
stop_confirm() { (( confirm > 0 )) && kill "$confirm" 2>/dev/null; confirm=0; }

# The shell and safe mode run in their own session/process group (see
# minimal_exec_shell). Signal the whole tree, give it a short chance to
# close cleanly, escalate if it ignores TERM, then reap the leader and clear
# any descendants left in the group. Passing the pid explicitly lets the
# same helper clean up after a crash as well as an intentional stop.
stop_child() {
    local pid=${1:-0} i state
    (( pid > 0 )) || return 0
    kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
    for ((i = 0; i < 20; i++)); do
        state=
        [[ -r /proc/$pid/stat ]] && state=$(awk '{print $3}' "/proc/$pid/stat" 2>/dev/null)
        [[ -z $state || $state == Z ]] && break
        sleep 0.05
    done
    if [[ -n $state && $state != Z ]]; then
        kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
    fi
    wait "$pid" 2>/dev/null || true
    # The leader is gone; anything still in its process group is an orphan
    # (a helper, monitor, player or decoder). Close it too.
    kill -TERM -- "-$pid" 2>/dev/null || return 0
    for ((i = 0; i < 20; i++)); do
        kill -0 -- "-$pid" 2>/dev/null || return 0
        sleep 0.05
    done
    kill -KILL -- "-$pid" 2>/dev/null || true
}

# Stopping this script stops the shell tree with it.
trap 'stop_confirm; stop_child "$child"; child=0; exit 0' TERM INT HUP

# Too many failures in the window? Records this one either way.
failures=()
too_many() {
    local now at recent=()
    now=$(date +%s)
    for at in "${failures[@]}"; do
        (( now - at < window )) && recent+=("$at")
    done
    failures=("${recent[@]}" "$now")
    (( ${#failures[@]} > limit ))
}

# Safe mode until "Try again" (returns 0). Returns 2 when the session ends,
# 1 when safe mode itself cannot run.
safe_mode() {
    local reason=$1 status safe_failures=0
    while :; do
        MINIMAL_SAFE_ROOT=$root MINIMAL_SAFE_REASON=$reason \
            minimal_exec_shell "$quickshell" "$root/safe" &
        child=$!
        wait "$child"
        status=$?
        stop_child "$child"
        child=0
        case $status in
            0) note "safe mode: trying the shell again"; return 0 ;;
            129|130|143) return 2 ;;
        esac
        hyprland_alive || return 2
        safe_failures=$((safe_failures + 1))
        if (( safe_failures >= limit )); then
            note "safe mode stopped too (last exit $status)"
            notify critical "The shell keeps stopping" \
                "Even safe mode would not start. Run minimal-doctor in a terminal, or minimal-update --rollback. Details: ~/.local/state/minimal/shell-restarts.log"
            return 1
        fi
        sleep "$delay"
    done
}

while :; do
    minimal_exec_shell "$quickshell" "$root" &
    child=$!
    # A new version that keeps running for a minute is confirmed.
    if bash "$root/scripts/rollback.sh" pending 2>/dev/null; then
        # Its sleep goes with it when the timer is stopped.
        (
            trap 'kill "$nap" 2>/dev/null; exit 0' TERM
            sleep "$confirm_after" & nap=$!
            wait "$nap" && kill -0 "$child" 2>/dev/null && bash "$root/scripts/rollback.sh" confirm
        ) >/dev/null 2>&1 &
        confirm=$!
    fi
    wait "$child"
    status=$?
    stop_child "$child"
    child=0
    stop_confirm
    case $status in
        0|129|130|143) exit 0 ;;   # clean, SIGHUP, SIGINT, SIGTERM: on purpose
    esac
    sleep "$delay"
    previous_signature=${HYPRLAND_INSTANCE_SIGNATURE:-}
    hyprland_alive || exit 0
    [[ $previous_signature == "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] || continue
    if ! too_many; then
        # A boot ID distinguishes a shell recovery from a machine reboot.
        boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)
        available=$(awk '/^MemAvailable:/ {print int($2/1024)}' /proc/meminfo 2>/dev/null)
        note "restarted after exit $status (boot $boot, available ${available:-?} MiB)"
        continue
    fi
    failures=()
    if bash "$root/scripts/rollback.sh" pending 2>/dev/null; then
        if result=$(bash "$root/scripts/rollback.sh" shell 2>&1); then
            note "the new version's shell would not start (last exit $status); ${result##*$'\n'}"
            notify normal "Update undone" \
                "The new version's shell would not start, so Minimal went back to the previous one. minimal-update will skip that version until a fixed one is out."
            continue
        fi
        note "could not undo the update: ${result//$'\n'/ }"
    fi
    note "safe mode after $limit restarts in ${window}s (last exit $status)"
    safe_mode "It stopped $((limit + 1)) times within two minutes (last exit code $status)."
    case $? in
        0) ;;
        2) exit 0 ;;
        *) exit 1 ;;
    esac
done
