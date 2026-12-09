#!/usr/bin/env bash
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
#   - three failures within two minutes stop the retries with a notification
#     instead of looping on a broken update;
#   - when Hyprland itself is gone there is nothing to restart into.
#
# Each restart is logged to ~/.local/state/minimal/shell-restarts.log.
set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
state=${XDG_STATE_HOME:-$HOME/.local/state}/minimal
log=$state/shell-restarts.log
quickshell=${MINIMAL_QUICKSHELL:-quickshell}
delay=${MINIMAL_SHELL_RESTART_DELAY:-1}
window=120
limit=3

hyprland_alive() {
    [[ -z ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && return 0
    local dir=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hypr/$HYPRLAND_INSTANCE_SIGNATURE
    [[ -S $dir/.socket.sock ]]
}

note() {
    mkdir -p -- "$state" 2>/dev/null || return 0
    printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$log" 2>/dev/null || true
    # Keep the log short: the last 200 restarts are plenty.
    if (( $(wc -l < "$log" 2>/dev/null || echo 0) > 400 )); then
        tail -n 200 -- "$log" > "$log.tmp" 2>/dev/null && mv -f -- "$log.tmp" "$log"
    fi
}

child=0
# Stopping this script stops the shell with it.
trap '[[ $child -gt 0 ]] && kill -TERM "$child" 2>/dev/null; exit 0' TERM INT HUP

failures=()
while :; do
    "$quickshell" -n -p "$root" &
    child=$!
    wait "$child"
    status=$?
    child=0
    case $status in
        0|129|130|143) exit 0 ;;   # clean, SIGHUP, SIGINT, SIGTERM: on purpose
    esac
    sleep "$delay"
    hyprland_alive || exit 0
    now=$(date +%s)
    recent=()
    for at in "${failures[@]}"; do
        (( now - at < window )) && recent+=("$at")
    done
    failures=("${recent[@]}" "$now")
    if (( ${#failures[@]} > limit )); then
        note "stopped after $limit restarts in ${window}s (last exit $status)"
        notify-send -a Minimal -u critical -i dialog-error "The shell keeps stopping" \
            "Minimal stopped restarting it. Log out and back in, or run minimal-update. Details: ~/.local/state/minimal/shell-restarts.log" \
            >/dev/null 2>&1 || true
        exit 1
    fi
    note "restarted after exit $status"
done
