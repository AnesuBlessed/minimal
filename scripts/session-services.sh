#!/usr/bin/env bash

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
# =============================================================================
#  MINIMAL — session helpers as systemd user services
# =============================================================================
# The helpers that must always be there while you are logged in run as
# systemd user services, so a crash is restarted within seconds (not at the
# next login) and their messages land in the journal:
#
#   minimal-polkit.service           password prompts (minimal-native polkit)
#   minimal-usbd.service             USB drives mount on plug-in (minimal-native usbd)
#   minimal-clipboard-text.service   clipboard history: text
#   minimal-clipboard-image.service  clipboard history: images
#   minimal-hypridle.service          idle lock, DPMS and suspend policy
#
# They are grouped under minimal-session.target. Hyprland's autostart runs
# `start`, which hands the session's environment (Wayland display, session
# id, ...) to the user manager and restarts the target, so a new login always
# gets fresh helpers that talk to the new session. Logging out stops it.
# Without a systemd user manager the helpers are started directly instead,
# as before.
#
#   session-services.sh install   write the units (installer; idempotent)
#   session-services.sh start     autostart: bring the helpers up for this login
#   session-services.sh stop      logout: stop them (units and direct helpers),
#                                 and unmask hyprpolkitagent.service again
#   session-services.sh stop-direct  stop only helpers started without systemd
#   session-services.sh status    OK|FAIL|NOTE lines (self-check, minimal-doctor)
#   session-services.sh run-polkit | run-usbd | run-hypridle
#   session-services.sh run-clipboard text|image
#                                 what each unit runs: the native helper, or
#                                 its fallback when the build is missing
set -uo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
UNIT_DIR=${MINIMAL_SYSTEMD_USER_DIR:-$(config_home)/systemd/user}
SERVICES=(minimal-polkit minimal-usbd minimal-clipboard-text minimal-clipboard-image minimal-hypridle)
# What the helpers need from the session. systemd's own user environment
# already has the session bus and the runtime directory.
SESSION_VARS=(WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE XDG_SESSION_ID
    XDG_SESSION_DESKTOP HYPRLAND_INSTANCE_SIGNATURE PATH LANG LANGUAGE LC_MESSAGES)


# systemd quotes: a path with spaces works as one argument.
unit_quote() { printf '"%s"' "${1//\"/\\\"}"; }

write_unit() { # name, content
    local file=$UNIT_DIR/$1 tmp
    if [[ -f $file ]] && [[ $(cat -- "$file") == "$2" ]]; then
        return 1
    fi
    tmp=$(mktemp "$file.XXXXXX") || return 2
    printf '%s\n' "$2" > "$tmp" && mv -f -- "$tmp" "$file"
}

service_unit() { # description, run argument(s), slice, syslog id, restart policy, conflict
    local restart=${5:-on-failure} conflict=${6:-} conflict_line=""
    local after=minimal-session.target
    if [[ -n $conflict ]]; then
        # Order after the conflicting unit's stop job so its processes cannot
        # overlap this supervised instance during login.
        conflict_line="Conflicts=$conflict"
        after+=" $conflict"
    fi
    cat <<UNIT
# Written by Minimal (scripts/session-services.sh install). Edits are replaced.
[Unit]
Description=Minimal: $1
Documentation=file://$ROOT/scripts/session-services.sh
PartOf=minimal-session.target
After=$after
# Five failed starts within two minutes: stop trying (a broken build must
# not loop forever); the next login or minimal-update tries again.
StartLimitIntervalSec=120
StartLimitBurst=5
$conflict_line

[Service]
Type=simple
ExecStart=/usr/bin/env bash $(unit_quote "$ROOT/scripts/session-services.sh") $2
Restart=$restart
RestartSec=2
Slice=$3
SyslogIdentifier=${4:-minimal}
UNIT
}

# minimal-polkit.service owns this session's authentication agent. Hyprland's
# agent is D-Bus activated through hyprpolkitagent.service and segfaults when a
# second agent is refused, filling the journal with cores. Mask the unit so
# activation fails quietly; the native agent keeps running.
mask_conflicting_polkit() {
    have systemctl || return 0
    systemctl --user stop hyprpolkitagent.service >/dev/null 2>&1 || true
    systemctl --user mask hyprpolkitagent.service >/dev/null 2>&1 || true
}

# Undo mask_conflicting_polkit(). Only the explicit `stop` path calls this:
# stopping Minimal's helpers by hand should not leave the vendor unit
# masked forever, or a later non-Minimal session (or manual start) finds
# hyprpolkitagent refuses to run with no obvious cause. Unmasking does not
# start the unit, and the next Minimal login masks it again in `start`.
unmask_conflicting_polkit() {
    have systemctl || return 0
    systemctl --user unmask hyprpolkitagent.service >/dev/null 2>&1 || true
}

install_units() {
    local changed=0 result
    mkdir -p -- "$UNIT_DIR" || { echo "FAIL cannot create $UNIT_DIR" >&2; return 1; }
    write_unit minimal-session.target "# Written by Minimal (scripts/session-services.sh install). Edits are replaced.
[Unit]
Description=Minimal session helpers
Documentation=file://$ROOT/scripts/session-services.sh
Wants=${SERVICES[*]/%/.service}"
    result=$?; (( result == 0 )) && changed=1; (( result == 2 )) && return 1
    write_unit minimal-polkit.service "$(service_unit "password prompts (polkit agent)" run-polkit session.slice minimal-polkit)"
    result=$?; (( result == 0 )) && changed=1; (( result == 2 )) && return 1
    write_unit minimal-usbd.service "$(service_unit "USB drives (mount on plug-in)" run-usbd session.slice minimal-usbd)"
    result=$?; (( result == 0 )) && changed=1; (( result == 2 )) && return 1
    write_unit minimal-clipboard-text.service "$(service_unit "clipboard history (text)" "run-clipboard text" background.slice minimal-clipboard)"
    result=$?; (( result == 0 )) && changed=1; (( result == 2 )) && return 1
    write_unit minimal-clipboard-image.service "$(service_unit "clipboard history (images)" "run-clipboard image" background.slice minimal-clipboard)"
    result=$?; (( result == 0 )) && changed=1; (( result == 2 )) && return 1
    write_unit minimal-hypridle.service "$(service_unit "idle lock, DPMS and suspend policy" run-hypridle session.slice minimal-hypridle always hypridle.service)"
    result=$?; (( result == 0 )) && changed=1; (( result == 2 )) && return 1
    mask_conflicting_polkit
    if have systemctl; then
        (( changed )) && systemctl --user daemon-reload >/dev/null 2>&1 || true
    fi
    echo "UNITS=$( ((changed)) && echo written || echo current)"
}

# A user manager is there (degraded or still starting counts; "offline" or
# no bus does not).
user_manager() {
    have systemctl || return 1
    case $(systemctl --user is-system-running 2>/dev/null) in
        running|degraded|starting|initializing) return 0 ;;
    esac
    return 1
}

# Where direct-mode helpers record their pid. Same rule as lock.sh: the user's
# runtime dir when it is usable, otherwise the user cache (never world-writable
# /tmp). Prints the directory.
direct_dir() {
    if [[ -n ${XDG_RUNTIME_DIR:-} && -d $XDG_RUNTIME_DIR && ! -L $XDG_RUNTIME_DIR ]]; then
        printf '%s/minimal' "$XDG_RUNTIME_DIR"
    else
        printf '%s/minimal' "${XDG_CACHE_HOME:-$HOME/.cache}"
    fi
}

# Kernel start time of a pid (field 22 of /proc/<pid>/stat), so a recycled pid
# is never signalled. Empty when the process is gone.
proc_starttime() { # pid
    local line rest fields=()
    { IFS= read -r line < "/proc/$1/stat"; } 2>/dev/null || return 1
    rest=${line##*) }
    read -r -a fields <<< "$rest"
    printf '%s' "${fields[19]:-}"
}

# `run-*` invocations are the direct (no systemd) helpers. Record `pid start`
# before exec'ing the real program: exec keeps the pid, so stop_services can
# end exactly this instance later and never an unrelated process that reused
# the number.
record_direct_pid() { # name
    local dir file start
    # A unit (systemd) owns its process; no pid file is needed there.
    [[ -z ${INVOCATION_ID:-} ]] || return 0
    dir=$(direct_dir)
    start=$(proc_starttime "$$") || return 0
    [[ -n $start ]] || return 0
    { mkdir -p -- "$dir" && chmod 700 "$dir"; } 2>/dev/null || return 0
    file=$dir/session-helper-$1.pid
    # Private write + rename: a reader never sees half a line.
    if ! (umask 077; printf '%s %s\n' "$$" "$start" > "$file.tmp.$$" \
            && mv -f -- "$file.tmp.$$" "$file") 2>/dev/null; then
        rm -f -- "$file.tmp.$$" 2>/dev/null || true
    fi
    return 0
}

# Signal a recorded direct helper and its descendants. start_direct puts each
# helper in its own session (setsid), so the process group is signalled too
# when the pid really is that group's leader: a wrapper script that forked
# children (wl-paste --watch, for one) has them closed with it. The check
# keeps a recycled pid that is not a group leader from hitting its caller's
# group. $2 is the signal.
direct_signal() { # pid signal
    local line rest fields=()
    if { IFS= read -r line < "/proc/$1/stat"; } 2>/dev/null; then
        rest=${line##*) }
        read -r -a fields <<< "$rest"
        if [[ ${fields[2]:-} == "$1" ]]; then
            kill "-$2" -- "-$1" 2>/dev/null && return 0
        fi
    fi
    kill "-$2" "$1" 2>/dev/null || true
}

# Stop the helpers recorded by record_direct_pid. Shared with `stop`.
stop_direct() {
    local dir file pid start now_start i
    dir=$(direct_dir)
    for file in "$dir"/session-helper-*.pid; do
        [[ -f $file && ! -L $file ]] || continue
        read -r pid start 2>/dev/null < "$file" || pid=
        [[ $pid =~ ^[0-9]+$ ]] || { rm -f -- "$file"; continue; }
        now_start=$(proc_starttime "$pid") || now_start=''
        if [[ -n $start && $now_start == "$start" ]]; then
            direct_signal "$pid" TERM
            for ((i = 0; i < 20; i++)); do
                now_start=$(proc_starttime "$pid") || now_start=''
                [[ -n $now_start && $now_start == "$start" ]] || break
                sleep 0.05
            done
            if [[ -n ${now_start:-} && $now_start == "$start" ]]; then
                direct_signal "$pid" KILL
            fi
        fi
        rm -f -- "$file"
    done
    return 0
}

# The helpers started the old way: straight from this login.
start_direct() {
    setsid -f "$0" run-polkit >/dev/null 2>&1
    setsid -f "$0" run-usbd >/dev/null 2>&1
    setsid -f "$0" run-clipboard text >/dev/null 2>&1
    setsid -f "$0" run-clipboard image >/dev/null 2>&1
    setsid -f "$0" run-hypridle >/dev/null 2>&1
}

start_services() {
    local present=() name
    if user_manager && [[ -f $UNIT_DIR/minimal-session.target ]]; then
        mask_conflicting_polkit
        for name in "${SESSION_VARS[@]}"; do
            [[ -n ${!name:-} ]] && present+=("$name")
        done
        systemctl --user import-environment "${present[@]}" >/dev/null 2>&1
        have dbus-update-activation-environment \
            && dbus-update-activation-environment --systemd "${present[@]}" >/dev/null 2>&1
        # A leftover from the last login (or a helper that gave up) starts
        # afresh with this session's environment.
        systemctl --user reset-failed "${SERVICES[@]/%/.service}" >/dev/null 2>&1
        if systemctl --user restart minimal-session.target >/dev/null 2>&1; then
            echo "STARTED=systemd"
            return 0
        fi
    fi
    start_direct
    echo "STARTED=direct"
}

stop_services() {
    if user_manager; then
        systemctl --user stop minimal-session.target "${SERVICES[@]/%/.service}" >/dev/null 2>&1 || true
        unmask_conflicting_polkit
    fi
    # Directly started helpers (no user manager, or units never installed) are
    # not in any unit; they are stopped by the pid files they wrote at start.
    stop_direct
}

status() {
    local name state failed=() down=()
    if ! user_manager || [[ ! -f $UNIT_DIR/minimal-session.target ]]; then
        if [[ ! -f $UNIT_DIR/minimal-session.target ]]; then
            echo "NOTE session helpers run without systemd supervision (run minimal-update)"
        else
            echo "NOTE session helpers run without systemd supervision (no user manager)"
        fi
        return 0
    fi
    for name in "${SERVICES[@]}"; do
        state=$(systemctl --user is-active "$name.service" 2>/dev/null)
        case $state in
            active|activating|reloading) ;;
            failed) failed+=("$name") ;;
            *) down+=("$name") ;;
        esac
    done
    if (( ${#failed[@]} )); then
        echo "FAIL session helpers stopped after repeated crashes: ${failed[*]} (journalctl --user -u ${failed[0]})"
    elif (( ${#down[@]} )); then
        echo "NOTE session helpers not running: ${down[*]} (they start at the next login)"
    else
        echo "OK session helpers run under systemd and restart if they crash"
    fi
}

# --- what the units run ----------------------------------------------------------

run_polkit() {
    record_direct_pid polkit
    local agent=$ROOT/build/minimal-native
    if [[ -x $agent ]]; then
        # polkitd takes one agent per session and refuses the rest. Process
        # names (cut at 15 characters), never command lines.
        have systemctl && systemctl --user stop hyprpolkitagent.service plasma-polkit-agent.service \
            polkit-gnome-authentication-agent-1.service >/dev/null 2>&1
        have pkill && pkill -x 'hyprpolkitagent|polkit-kde-auth|polkit-gnome-au|lxpolkit|mate-polkit' 2>/dev/null
        exec "$agent" polkit
    fi
    echo "build/minimal-native is missing; using a fallback agent (run minimal-update)" >&2
    for agent in /usr/lib/hyprpolkitagent/hyprpolkitagent /usr/lib/hyprpolkitagent \
        /usr/libexec/hyprpolkitagent /usr/lib/polkit-kde-authentication-agent-1; do
        [[ -f $agent && -x $agent ]] && exec "$agent"
    done
    echo "no polkit agent available" >&2
    exit 1
}

run_usbd() {
    record_direct_pid usbd
    local usbd=$ROOT/build/minimal-native
    [[ -x $usbd ]] && exec "$usbd" usbd --file-manager thunar
    echo "build/minimal-native is missing; using udiskie (run minimal-update)" >&2
    have udiskie && exec udiskie --automount --notify --no-tray --file-manager thunar
    echo "no USB drive helper available" >&2
    exit 1
}

run_hypridle() {
    record_direct_pid hypridle
    have hypridle || { echo "hypridle is missing" >&2; exit 127; }
    exec hypridle
}

run_clipboard() {
    case ${1:-} in
        text|image) record_direct_pid "clipboard-$1" ;;
    esac
    if ! have wl-paste || ! have cliphist; then echo "wl-paste or cliphist is missing" >&2; exit 1; fi
    case ${1:-} in
        text) exec wl-paste --type text --watch cliphist store ;;
        image) exec wl-paste --type image --watch cliphist store ;;
    esac
    echo "usage: run-clipboard text|image" >&2
    exit 2
}

case ${1:-} in
    install) install_units ;;
    start) start_services ;;
    stop) stop_services ;;
    stop-direct) stop_direct ;;
    status) status ;;
    run-polkit) run_polkit ;;
    run-usbd) run_usbd ;;
    run-hypridle) run_hypridle ;;
    run-clipboard) run_clipboard "${2:-}" ;;
    *) echo "usage: ${0##*/} install|start|stop|stop-direct|status|run-polkit|run-usbd|run-hypridle|run-clipboard text|image" >&2; exit 2 ;;
esac
