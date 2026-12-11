#!/usr/bin/env bash

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
# =============================================================================
#  MINIMAL — Stepping away: lock, idle, sleep and the lid
# =============================================================================
#  lock-prep            lock.sh, as the screen locks: pause media players and
#                       stop a screen recording (saved, not lost). An idle
#                       lock leaves music playing; Super+L, the lid and sleep
#                       pause it.
#  idle-lock            hypridle's lock timeout: lock, marked as an idle lock.
#  before-sleep         hypridle's before_sleep_cmd: pause media and stop a
#                       recording even when the screen is already locked
#                       (players resume after waking otherwise), then lock.
#  sleep-when-quiet suspend|hibernate
#                       hypridle's sleep timeouts: sleep now, or as soon as
#                       nothing plays sound any more (music left playing
#                       behind an idle lock is not cut off).
#  cancel-sleep         hypridle on-resume and restarts: stop waiting to sleep.
#  audio-playing        exit 0 while an app is playing sound.
#  pause-media          pause every playing media player.
#  lid close|open       Lid switch. Closed with another display in use, the
#                       built-in panel is switched off instead of locking you
#                       out; opening brings it back. Otherwise closing locks.
#  check                OK/FAIL/NOTE lines for self-check.sh.
# =============================================================================
set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)


# Bounded so a hung player, PulseAudio or compositor can never stall a lock or
# use up logind's few seconds before sleep.
bounded() {
    local seconds=$1; shift
    if have timeout; then timeout "$seconds" "$@"; else "$@"; fi
}

# Private state: the user's runtime directory, never a shared /tmp.
if [[ -n ${XDG_RUNTIME_DIR:-} && -d $XDG_RUNTIME_DIR && ! -L $XDG_RUNTIME_DIR && -O $XDG_RUNTIME_DIR ]]; then
    STATE_DIR=$XDG_RUNTIME_DIR/minimal
else
    STATE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/minimal/away
fi
ensure_state() { (umask 077; mkdir -p -- "$STATE_DIR") 2>/dev/null; }
IDLE_MARK=$STATE_DIR/idle-lock
# A lock on the way to sleep or a closed lid makes no sound (lock.sh reads
# it): the tone would be cut off by the suspend, or play into a shut laptop.
QUIET_MARK=$STATE_DIR/quiet-lock
mark_quiet_lock() { ensure_state && date +%s > "$QUIET_MARK" 2>/dev/null; }
PANEL_STATE=$STATE_DIR/lid-panel.json
POLL=${MINIMAL_AWAY_POLL:-20}

pause_media() {
    have playerctl || return 0
    bounded 3 playerctl --all-players pause >/dev/null 2>&1 || true
}

# The shell saves the file and shows where it went. Without an answering
# shell, SIGTERM still makes wf-recorder finish the file properly.
stop_recording() {
    pgrep -x wf-recorder >/dev/null 2>&1 || return 0
    local answer=
    if [[ -x $SCRIPT_DIR/qs-ipc.sh ]]; then
        answer=$(bounded 4 "$SCRIPT_DIR/qs-ipc.sh" call capture stop 2>/dev/null) || answer=
    fi
    case $answer in
        *RECORDING_STOP_REQUESTED*|*RECORDING_NOT_ACTIVE*) ;;
        *) pkill -TERM -x wf-recorder >/dev/null 2>&1 || true ;;
    esac
}

# A playing stream is an uncorked sink input. Paused players cork theirs (or
# close them), so this is "something is making sound", from any app.
audio_playing() {
    have pactl || return 1
    local streams
    streams=$(LC_ALL=C bounded 5 pactl list sink-inputs 2>/dev/null) || return 1
    [[ $streams == *"Corked: no"* ]]
}

lock_session() {
    if have loginctl && loginctl lock-session >/dev/null 2>&1; then
        return 0
    fi
    # No logind session to signal: start the locker directly.
    setsid -f "$SCRIPT_DIR/lock.sh" >/dev/null 2>&1 || true
}

idle_lock_pending() {
    [[ -f $IDLE_MARK && ! -L $IDLE_MARK ]] || return 1
    local at now
    read -r at < "$IDLE_MARK" 2>/dev/null || at=
    rm -f -- "$IDLE_MARK"
    now=$(date +%s)
    [[ $at =~ ^[0-9]+$ ]] && (( now >= at && now - at <= 15 ))
}

cancel_sleep() {
    local file pid cmdline
    for file in "$STATE_DIR"/sleep-wait-*.pid; do
        [[ -f $file && ! -L $file ]] || continue
        read -r pid < "$file" 2>/dev/null || pid=
        # Only ever signal our own waiter, never a recycled pid.
        cmdline=
        [[ $pid =~ ^[0-9]+$ ]] && cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
        if [[ $cmdline == *"awayctl.sh sleep-when-quiet"* ]]; then
            kill "$pid" 2>/dev/null || true
        fi
        rm -f -- "$file"
    done
}

sleep_when_quiet() {
    local mode=$1 pidfile waited=false
    [[ $mode == suspend || $mode == hibernate ]] || { echo "awayctl: bad sleep mode '$mode'" >&2; return 2; }
    ensure_state || return 1
    pidfile=$STATE_DIR/sleep-wait-$mode.pid
    printf '%s\n' "$$" > "$pidfile"
    # shellcheck disable=SC2064 # expand the path now
    trap "rm -f -- '$pidfile'" EXIT
    trap 'exit 0' TERM INT
    while audio_playing; do
        waited=true
        sleep "$POLL" &
        wait $! || true
    done
    # After waiting, sleep only if the screen is still locked: someone who
    # came back and unlocked meanwhile is using the computer.
    if $waited && ! pgrep -x hyprlock >/dev/null 2>&1; then
        return 0
    fi
    rm -f -- "$pidfile"
    trap - EXIT
    exec systemctl "$mode"
}

# Displays in use: extended ones only (Hyprland leaves mirrored and disabled
# outputs out of `monitors`).
internal_panel_re='^(eDP|LVDS|DSI)'

lid_close() {
    local monitors panel others name
    if have hyprctl && have jq && monitors=$(bounded 4 hyprctl -j monitors 2>/dev/null); then
        panel=$(jq -c --arg re "$internal_panel_re" \
            '[.[]? | select(.name | test($re))][0] // empty' <<<"$monitors" 2>/dev/null) || panel=
        others=$(jq --arg re "$internal_panel_re" \
            '[.[]? | select((.name | test($re)) | not)] | length' <<<"$monitors" 2>/dev/null) || others=0
        name=$(jq -r '.name // empty' <<<"${panel:-null}" 2>/dev/null) || name=
        if [[ -n $panel && $others =~ ^[0-9]+$ ]] && (( others > 0 )) \
                && [[ $name =~ ^[A-Za-z0-9._:-]{1,64}$ ]] && ensure_state; then
            printf '%s\n' "$panel" > "$PANEL_STATE"
            if [[ $(bounded 4 hyprctl eval "hl.monitor({ output = \"$name\", disabled = true })" 2>/dev/null \
                    | tr -d '\r\n') == ok ]]; then
                return 0
            fi
            rm -f -- "$PANEL_STATE"
        fi
    fi
    mark_quiet_lock
    exec "$SCRIPT_DIR/lock.sh"
}

lid_open() {
    local saved name width height rate x y scale transform mode
    if [[ -f $PANEL_STATE && ! -L $PANEL_STATE ]] && have jq && have hyprctl; then
        saved=$(cat -- "$PANEL_STATE" 2>/dev/null) || saved=
        rm -f -- "$PANEL_STATE"
        IFS=$'\t' read -r name width height rate x y scale transform < <(jq -r \
            '[.name, .width, .height, .refreshRate, .x, .y, .scale, .transform] | map(tostring) | @tsv' \
            <<<"$saved" 2>/dev/null) || name=
        if [[ ${name:-} =~ ^[A-Za-z0-9._:-]{1,64}$ && $width =~ ^[0-9]+$ && $height =~ ^[0-9]+$ \
                && $rate =~ ^[0-9]+([.][0-9]+)?$ && $x =~ ^-?[0-9]+$ && $y =~ ^-?[0-9]+$ \
                && $scale =~ ^[0-9]+([.][0-9]+)?$ && $transform =~ ^[0-7]$ ]]; then
            mode=$(LC_ALL=C printf '%sx%s@%.2fHz' "$width" "$height" "$rate")
            bounded 4 hyprctl eval "hl.monitor({ output = \"$name\", mode = \"$mode\", position = \"${x}x${y}\", scale = $scale, transform = $transform, disabled = false })" \
                >/dev/null 2>&1 || true
        fi
    fi
    have hyprctl && bounded 4 hyprctl dispatch 'hl.dsp.dpms({ action = "on" })' >/dev/null 2>&1
    return 0
}

check() {
    local config=${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hypridle.conf idle wallpaper
    if have playerctl; then
        echo "OK locking pauses media players (playerctl)"
    else
        echo "FAIL playerctl is missing, so locking cannot pause media: run minimal-update"
    fi
    if grep -q 'awayctl' "$SCRIPT_DIR/lock.sh" 2>/dev/null; then
        echo "OK locking stops and saves a screen recording"
    else
        echo "FAIL the lock screen does not pause media: run minimal-update"
    fi
    idle=$(cat -- "$config" 2>/dev/null) || idle=
    if ! pgrep -x hypridle >/dev/null 2>&1; then
        echo "FAIL hypridle is not running: no idle lock, screen-off or sleep (log out and in)"
    fi
    if [[ $idle == *"awayctl.sh before-sleep"* ]]; then
        echo "OK media pauses before sleep, even when the screen is already locked"
    elif [[ -n $idle ]]; then
        echo "NOTE your own idle config does not pause media before sleep (Settings > Idle restores Minimal's)"
    fi
    if [[ $idle == *"awayctl.sh idle-lock"* ]]; then
        echo "OK an idle lock keeps music playing; Super+L, the lid and sleep pause it"
    fi
    if [[ $idle == *"sleep-when-quiet"* ]]; then
        echo "OK sleep waits for music to stop"
    fi
    wallpaper=$(pgrep -ax mpvpaper 2>/dev/null) || wallpaper=
    wallpaper=${wallpaper%%$'\n'*}
    if [[ -n $wallpaper ]]; then
        if [[ $wallpaper == *" -p "* && $wallpaper == *hwdec* ]]; then
            echo "OK video wallpaper pauses while hidden and decodes on the GPU"
        else
            echo "FAIL the video wallpaper started before the update and decodes all the time: pick it again in Super+W"
        fi
    fi
    if compgen -G "$STATE_DIR/sleep-wait-*.pid" >/dev/null; then
        echo "NOTE sleep is waiting for sound to stop"
    fi
}

case "${1:-}" in
    check)
        check
        ;;
    lock-prep)
        idle_lock_pending || pause_media
        stop_recording
        ;;
    idle-lock)
        ensure_state && date +%s > "$IDLE_MARK"
        lock_session
        ;;
    before-sleep)
        rm -f -- "$IDLE_MARK"
        mark_quiet_lock
        pause_media
        stop_recording &
        lock_session
        wait
        ;;
    sleep-when-quiet)
        sleep_when_quiet "${2:-}"
        ;;
    cancel-sleep)
        cancel_sleep
        ;;
    audio-playing)
        audio_playing
        ;;
    pause-media)
        pause_media
        ;;
    lid)
        case "${2:-}" in
            close) lid_close ;;
            open) lid_open ;;
            *) echo "Usage: awayctl.sh lid close|open" >&2; exit 2 ;;
        esac
        ;;
    *)
        echo "Usage: awayctl.sh {lock-prep|idle-lock|before-sleep|sleep-when-quiet suspend|hibernate|cancel-sleep|audio-playing|pause-media|lid close|open|check}" >&2
        exit 2
        ;;
esac
