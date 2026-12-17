#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Idle Policy Helper (hypridle)
# =============================================================================
#  Protocol (consumed by services/IdleService.qml):
#    status                     -> MANAGED=true|false, INHIBITED=true|false
#    apply <dim> <lock> <displayOff> <suspend> <hibernate> <dimPercent>
#    remove
#  All timeouts are seconds. A timeout of 0 disables that listener.
#
#  Keep Awake is written as a managed config with no listener blocks. That
#  state must survive a shell restart: `status` reports INHIBITED=true for it,
#  so the toggle comes back on instead of claiming the normal policy runs.
# =============================================================================
set -euo pipefail

cmd="${1:-}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
CONFIG="$CONFIG_HOME/hypr/hypridle.conf"
MARKER="# MINIMAL-MANAGED-IDLE"

# A second Wayland login or a headless preview can share our uid.
# Match both parts of the Wayland socket path before signalling a process.
idle_in_session() {
    local pid=$1 entry runtime="" display="" name
    [[ -n ${WAYLAND_DISPLAY:-} && -n ${XDG_RUNTIME_DIR:-} ]] || return 1
    IFS= read -r name < "/proc/$pid/comm" || return 1
    [[ $name == hypridle ]] || return 1
    while IFS= read -r -d '' entry; do
        case $entry in
            XDG_RUNTIME_DIR=*) runtime=${entry#*=} ;;
            WAYLAND_DISPLAY=*) display=${entry#*=} ;;
        esac
    done < "/proc/$pid/environ"
    [[ $runtime == "$XDG_RUNTIME_DIR" && $display == "$WAYLAND_DISPLAY" ]]
}

restart_idle() {
    local unit="$CONFIG_HOME/systemd/user/minimal-hypridle.service"
    local supervised=false pid manager_pid
    # A sleep waiting for music to stop belongs to the old policy.
    "$(dirname -- "${BASH_SOURCE[0]}")/awayctl.sh" cancel-sleep >/dev/null 2>&1 || true
    if [[ -f $unit ]] && systemctl --user is-active --quiet minimal-hypridle.service 2>/dev/null; then
        manager_pid=$(systemctl --user show -p MainPID --value minimal-hypridle.service 2>/dev/null) || return 1
        [[ $manager_pid =~ ^[1-9][0-9]*$ ]] || return 1
        if idle_in_session "$manager_pid" 2>/dev/null; then
            systemctl --user stop minimal-hypridle.service >/dev/null || return 1
            supervised=true
        fi
    fi
    # Only wait for processes we actually stopped. Other displays may stay up.
    while read -r pid; do
        [[ $pid =~ ^[1-9][0-9]*$ ]] || continue
        idle_in_session "$pid" 2>/dev/null || continue
        kill -TERM "$pid" 2>/dev/null || continue
        for _ in {1..20}; do
            idle_in_session "$pid" 2>/dev/null || break
            sleep 0.05
        done
    done < <(pgrep -u "$UID" -x hypridle 2>/dev/null)
    if $supervised; then
        systemctl --user start minimal-hypridle.service
        return
    fi
    setsid hypridle >/dev/null 2>&1 &
}

require_uint() {
    if [[ ! "$2" =~ ^[0-9]+$ ]]; then
        echo "idlectl: invalid $1 '$2'" >&2
        exit 1
    fi
}

# Keep Awake disables every listener. Counting the blocks is the only state
# that survives a shell restart: the managed marker alone cannot tell an
# inhibited policy from a normal one.
listener_count() {
    [[ -f $CONFIG ]] || { echo 0; return; }
    grep -cE '^[[:space:]]*listener[[:space:]]*\{' "$CONFIG" 2>/dev/null || true
}

# Tag only the expected idle brightness value. The shell consumes the tag
# once, so ordinary brightness-key changes continue to show their OSD.
idle_mark() {
    local action=$1 target=$2 dir tmp
    [[ -n ${XDG_RUNTIME_DIR:-} && $target =~ ^[0-9]+$ ]] || return 0
    dir="$XDG_RUNTIME_DIR/minimal"
    (umask 077; mkdir -p -- "$dir") || return 0
    tmp=$(umask 077; mktemp "$dir/.idle-brightness.XXXXXXXX") || return 0
    if printf '%s %s %s\n' "$action" "$(date +%s)" "$target" > "$tmp"; then
        mv -f -- "$tmp" "$dir/idle-brightness" || rm -f -- "$tmp"
    else
        rm -f -- "$tmp"
    fi
}

idle_dim() {
    local percent=$1 info old='' dir tmp
    require_uint percent "$percent"
    percent=$((10#$percent))
    (( percent >= 5 && percent <= 90 )) || { echo "idlectl: invalid dim percentage" >&2; return 1; }
    [[ -z ${XDG_RUNTIME_DIR:-} ]] || rm -f -- "$XDG_RUNTIME_DIR/minimal/idle-brightness-before"
    info=$(brightnessctl --machine-readable info 2>/dev/null) || info=''
    old=$(printf '%s\n' "$info" | cut -d, -f4 | tr -d '%')
    if [[ -n ${XDG_RUNTIME_DIR:-} && $old =~ ^[0-9]+$ ]] && (( 10#$old <= 100 )); then
        dir="$XDG_RUNTIME_DIR/minimal"
        if (umask 077; mkdir -p -- "$dir") && tmp=$(umask 077; mktemp "$dir/.idle-before.XXXXXXXX"); then
            if printf '%s\n' "$((10#$old))" > "$tmp"; then
                mv -f -- "$tmp" "$dir/idle-brightness-before" || rm -f -- "$tmp"
            else
                rm -f -- "$tmp"
            fi
        fi
    fi
    idle_mark dim "$percent"
    if ! brightnessctl -s set "$percent%"; then
        [[ -z ${XDG_RUNTIME_DIR:-} ]] || rm -f -- "$XDG_RUNTIME_DIR/minimal/idle-brightness" "$XDG_RUNTIME_DIR/minimal/idle-brightness-before"
        return 1
    fi
}

idle_restore() {
    local old=''
    if [[ -n ${XDG_RUNTIME_DIR:-} && -f $XDG_RUNTIME_DIR/minimal/idle-brightness-before ]]; then
        IFS= read -r old < "$XDG_RUNTIME_DIR/minimal/idle-brightness-before" || true
        [[ $old =~ ^[0-9]+$ ]] && (( 10#$old <= 100 )) && idle_mark restore "$((10#$old))"
        rm -f -- "$XDG_RUNTIME_DIR/minimal/idle-brightness-before"
    fi
    if ! brightnessctl -r; then
        [[ -z ${XDG_RUNTIME_DIR:-} ]] || rm -f -- "$XDG_RUNTIME_DIR/minimal/idle-brightness"
        return 1
    fi
}

# Rewrite only the exact adjacent dim/restore pair emitted by older Minimal
# versions. Other lines and personal policies, including symlinks, are left alone.
migrate_idle_dim() {
    local before tmp helper
    [[ -f $CONFIG && ! -L $CONFIG ]] && grep -qF "$MARKER" "$CONFIG" || return 0
    # Avoid rewriting a file at all unless the original generated pair exists.
    if ! awk '
        previous ~ /^  on-timeout = brightnessctl -s set [0-9]+%$/ && $0 == "  on-resume = brightnessctl -r" { found = 1 }
        { previous = $0 }
        END { exit !found }
    ' "$CONFIG"; then return 0; fi
    before=$(mktemp "${CONFIG}.original.XXXXXXXX") || return 1
    tmp=$(mktemp "${CONFIG}.migrate.XXXXXXXX") || { rm -f -- "$before"; return 1; }
    if ! cp -p -- "$CONFIG" "$before" || ! cp -p -- "$CONFIG" "$tmp"; then
        rm -f -- "$before" "$tmp"; return 1
    fi
    printf -v helper '%q' "$CONFIG_HOME/minimal/scripts/idlectl.sh"
    export MINIMAL_IDLE_HELPER="$helper"
    if ! awk '
        /^  on-timeout = brightnessctl -s set [0-9]+%$/ {
            original = $0
            if (getline nextline > 0) {
                if (nextline == "  on-resume = brightnessctl -r") {
                    percent = original; sub(/^.* set /, "", percent); sub(/%$/, "", percent)
                    print "  on-timeout = " ENVIRON["MINIMAL_IDLE_HELPER"] " dim " percent
                    print "  on-resume = " ENVIRON["MINIMAL_IDLE_HELPER"] " restore"
                } else { print original; print nextline }
            } else print original
            next
        }
        { print }
    ' "$before" > "$tmp"; then
        rm -f -- "$before" "$tmp"; return 1
    fi
    if [[ -L $CONFIG ]] || ! cmp -s -- "$CONFIG" "$before"; then
        rm -f -- "$before" "$tmp"
        echo "idlectl: configuration changed during migration; left untouched" >&2
        return 1
    fi
    rm -f -- "$before"
    if cmp -s -- "$CONFIG" "$tmp"; then
        rm -f -- "$tmp"
    else
        mv -f -- "$tmp" "$CONFIG"
        restart_idle
    fi
}

# Add explicit lock-notify sleep inhibition only to recognizable Minimal idle
# configs with the original lock/sleep commands and no explicit user setting.
# Preserve all other lines, symlinks, permissions and concurrent modifications.
migrate_idle_sleep() {
    local before tmp
    [[ -f $CONFIG && ! -L $CONFIG ]] || return 0
    if ! grep -qF "$MARKER" "$CONFIG" &&
       ! grep -qF 'MINIMAL — Hypridle Config' "$CONFIG" &&
       ! grep -qFx '# Minimal idle defaults — manual control restored.' "$CONFIG"; then
        return 0
    fi
    before=$(mktemp "${CONFIG}.original.XXXXXXXX") || return 1
    tmp=$(mktemp "${CONFIG}.migrate.XXXXXXXX") || { rm -f -- "$before"; return 1; }
    if ! cp -p -- "$CONFIG" "$before" || ! cp -p -- "$CONFIG" "$tmp"; then
        rm -f -- "$before" "$tmp"; return 1
    fi
    export MINIMAL_IDLE_LOCK_CONFIG="$CONFIG_HOME/minimal/scripts/lock.sh"
    export MINIMAL_IDLE_LOCK_DEFAULT="$HOME/.config/minimal/scripts/lock.sh"
    printf -v MINIMAL_IDLE_LOCK_QUOTED '%q' "$MINIMAL_IDLE_LOCK_CONFIG"
    export MINIMAL_IDLE_LOCK_QUOTED
    if ! awk '
        {
            lines[NR] = $0
            if ($0 ~ /^[[:space:]]*inhibit_sleep[[:space:]]*=/) explicit = 1
            if ($0 ~ /^[[:space:]]*source[[:space:]]*=/) sourced = 1
            if ($0 ~ /^[[:space:]]*general[[:space:]]*\{[[:space:]]*$/) { general++; in_general = 1; next }
            if (in_general && $0 ~ /^[[:space:]]*\}/) { in_general = 0; next }
            if (!in_general) next
            if ($0 ~ /^[[:space:]]*lock_cmd[[:space:]]*=/) {
                lock_count++
                value = $0; sub(/^[[:space:]]*lock_cmd[[:space:]]*=[[:space:]]*/, "", value)
                if (value == ENVIRON["MINIMAL_IDLE_LOCK_CONFIG"] || value == ENVIRON["MINIMAL_IDLE_LOCK_QUOTED"] || value == ENVIRON["MINIMAL_IDLE_LOCK_DEFAULT"] || value == "$HOME/.config/minimal/scripts/lock.sh") lock_ok = 1
            }
            if ($0 ~ /^[[:space:]]*before_sleep_cmd[[:space:]]*=/) {
                sleep_count++
                if ($0 ~ /^[[:space:]]*before_sleep_cmd[[:space:]]*=[[:space:]]*(loginctl lock-session|[^[:space:]]*\/minimal\/scripts\/awayctl\.sh before-sleep)[[:space:]]*$/) sleep_line = NR
            }
        }
        END {
            change = !explicit && !sourced && general == 1 && lock_count == 1 && lock_ok && sleep_count == 1 && sleep_line
            for (i = 1; i <= NR; i++) {
                if (change && i == sleep_line) print "  inhibit_sleep = 3"
                print lines[i]
            }
        }
    ' "$before" > "$tmp"; then
        rm -f -- "$before" "$tmp"; return 1
    fi
    if [[ -L $CONFIG ]] || ! cmp -s -- "$CONFIG" "$before"; then
        rm -f -- "$before" "$tmp"
        echo "idlectl: configuration changed during migration; left untouched" >&2
        return 1
    fi
    rm -f -- "$before"
    if cmp -s -- "$CONFIG" "$tmp"; then
        rm -f -- "$tmp"
    else
        mv -f -- "$tmp" "$CONFIG"
        restart_idle
    fi
}

write_config() {
    local dim="$1" lock="$2" display="$3" suspend="$4" hibernate="$5" percent="$6" helper locker away
    local dpms_on="hyprctl dispatch 'hl.dsp.dpms({ action = \"on\" })'"
    local dpms_off="hyprctl dispatch 'hl.dsp.dpms({ action = \"off\" })'"
    printf -v helper '%q' "$CONFIG_HOME/minimal/scripts/idlectl.sh"
    printf -v locker '%q' "$CONFIG_HOME/minimal/scripts/lock.sh"
    printf -v away '%q' "$CONFIG_HOME/minimal/scripts/awayctl.sh"
    mkdir -p "$(dirname "$CONFIG")"
    {
        printf '%s\n' "$MARKER"
        printf '%s\n' "# Generated by Minimal — change values in Settings > Idle."
        printf '%s\n\n' "general {"
        # Go through lock.sh so the SDDM status snapshot is refreshed too.
        printf '  lock_cmd = %s\n' "$locker"
        # Auto detection does not recognize Minimal's Hyprlock wrapper.
        printf '  inhibit_sleep = 3\n'
        # Pause media and save a recording even when already locked, then lock.
        printf '  before_sleep_cmd = %s before-sleep\n' "$away"
        printf '  after_sleep_cmd = %s\n' "$dpms_on"
        printf '%s\n\n' "}"
        if (( dim > 0 )); then
            printf 'listener {\n  timeout = %s\n  on-timeout = %s dim %s\n  on-resume = %s restore\n}\n\n' "$dim" "$helper" "$percent" "$helper"
        fi
        if (( lock > 0 )); then
            # An idle lock leaves music playing (Super+L, the lid and sleep pause it).
            printf 'listener {\n  timeout = %s\n  on-timeout = %s idle-lock\n}\n\n' "$lock" "$away"
        fi
        if (( display > 0 )); then
            printf 'listener {\n  timeout = %s\n  on-timeout = %s\n  on-resume = %s\n}\n\n' "$display" "$dpms_off" "$dpms_on"
        fi
        if (( suspend > 0 )); then
            # Sleep waits for music left playing behind the lock to stop.
            printf 'listener {\n  timeout = %s\n  on-timeout = %s sleep-when-quiet suspend\n  on-resume = %s cancel-sleep\n}\n\n' "$suspend" "$away" "$away"
        fi
        if (( hibernate > 0 )); then
            printf 'listener {\n  timeout = %s\n  on-timeout = %s sleep-when-quiet hibernate\n  on-resume = %s cancel-sleep\n}\n' "$hibernate" "$away" "$away"
        fi
    } > "$CONFIG"
}

case "$cmd" in
    dim)
        idle_dim "${2:-}"
        ;;

    restore)
        idle_restore
        ;;

    migrate)
        migrate_idle_dim
        migrate_idle_sleep
        if [[ -f $CONFIG ]] && grep -qF "$MARKER" "$CONFIG"; then
            echo "MANAGED=true"
            if [[ $(listener_count) -eq 0 ]]; then
                echo "INHIBITED=true"
            else
                echo "INHIBITED=false"
            fi
        else
            echo "MANAGED=false"
            echo "INHIBITED=false"
        fi
        ;;

    status)
        if [[ -f "$CONFIG" ]] && grep -qF "$MARKER" "$CONFIG"; then
            echo "MANAGED=true"
            if [[ $(listener_count) -eq 0 ]]; then
                echo "INHIBITED=true"
            else
                echo "INHIBITED=false"
            fi
        else
            echo "MANAGED=false"
            echo "INHIBITED=false"
        fi
        ;;

    apply)
        dim="${2:-0}"; lock="${3:-0}"; display="${4:-0}"
        suspend="${5:-0}"; hibernate="${6:-0}"; percent="${7:-30}"
        require_uint dim "$dim"; require_uint lock "$lock"; require_uint display "$display"
        require_uint suspend "$suspend"; require_uint hibernate "$hibernate"
        require_uint percent "$percent"
        if (( percent < 5 || percent > 90 )); then percent=30; fi
        write_config "$dim" "$lock" "$display" "$suspend" "$hibernate" "$percent"
        echo "MANAGED=true"
        restart_idle
        ;;

    inhibit)
        # Keep Awake: every listener disabled. hypridle keeps running (lock_cmd
        # stays wired for loginctl lock-session) but nothing fires on timeout.
        write_config 0 0 0 0 0 0
        echo "INHIBITED=true"
        restart_idle
        ;;

    resume)
        # Back to the policy currently configured in Minimal settings.
        dim="${2:-0}"; lock="${3:-0}"; display="${4:-0}"
        suspend="${5:-0}"; hibernate="${6:-0}"; percent="${7:-30}"
        require_uint dim "$dim"; require_uint lock "$lock"; require_uint display "$display"
        require_uint suspend "$suspend"; require_uint hibernate "$hibernate"
        require_uint percent "$percent"
        if (( percent < 5 || percent > 90 )); then percent=30; fi
        write_config "$dim" "$lock" "$display" "$suspend" "$hibernate" "$percent"
        echo "INHIBITED=false"
        restart_idle
        ;;

    remove)
        if [[ -f "$CONFIG" ]] && grep -qF "$MARKER" "$CONFIG"; then
            cat > "$CONFIG" <<DEFAULT
# Minimal idle defaults — manual control restored.
general {
  lock_cmd = $HOME/.config/minimal/scripts/lock.sh
  inhibit_sleep = 3
  before_sleep_cmd = $HOME/.config/minimal/scripts/awayctl.sh before-sleep
  after_sleep_cmd = hyprctl dispatch 'hl.dsp.dpms({ action = "on" })'
}

listener {
  timeout = 300
  on-timeout = $HOME/.config/minimal/scripts/awayctl.sh idle-lock
}

listener {
  timeout = 330
  on-timeout = hyprctl dispatch 'hl.dsp.dpms({ action = "off" })'
  on-resume   = hyprctl dispatch 'hl.dsp.dpms({ action = "on" })'
}

listener {
  timeout = 1800
  on-timeout = $HOME/.config/minimal/scripts/awayctl.sh sleep-when-quiet suspend
  on-resume = $HOME/.config/minimal/scripts/awayctl.sh cancel-sleep
}
DEFAULT
        fi
        echo "MANAGED=false"
        restart_idle
        ;;

    *)
        echo "Usage: idlectl.sh {status|apply|remove}" >&2
        exit 1
        ;;
esac