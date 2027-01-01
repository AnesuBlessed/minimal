#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Session Control Helper
# =============================================================================
#  Protocol (consumed by services/SessionService.qml):
#    probe   -> LOCK/LOGOUT/SUSPEND/HIBERNATE/REBOOT/SHUTDOWN=ready|missing
#    lock | logout | suspend | hibernate | reboot | shutdown
# =============================================================================
set -euo pipefail

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"

cmd="${1:-}"

# logind returns yes, no, challenge or na; challenge means the action can
# succeed after interactive authorization, so it should remain available.
can_sleep() {
    local reply
    have busctl || return 1
    reply=$(busctl --system call org.freedesktop.login1 /org/freedesktop/login1 \
        org.freedesktop.login1.Manager "$1" 2>/dev/null) || return 1
    [[ "$reply" == 's "yes"' || "$reply" == 's "challenge"' ]]
}

# awww-daemon panics (BrokenPipe, then abort() and a core dump) when Hyprland
# closes the Wayland socket under it. On SIGTERM it exits cleanly and removes
# its own socket, so stop it before the session ends. hypridle aborts the
# same way (core dumps right after awww's at logout), so it is stopped with
# it; a new login starts both again. The marker tells the
# shell's wallpaper watcher (native/src/daemon_watch.rs) that this Hyprland
# instance is ending, so it does not start the daemon again; a new login has a
# new instance signature and ignores a leftover marker.
stop_wallpaper_daemon() {
    local uid i
    uid=$(id -u)
    if [[ -n "${XDG_RUNTIME_DIR:-}" && -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        printf '%s\n' "$HYPRLAND_INSTANCE_SIGNATURE" \
            > "$XDG_RUNTIME_DIR/minimal-session-ending" 2>/dev/null || true
    fi
    # The session helpers (systemd user services) end with the session too.
    # Minimal masks hyprpolkitagent.service while it owns the agent (see
    # session-services.sh); undo that here too, since this logout path stops
    # the target directly and never reaches session-services.sh stop. The
    # mask symlink would otherwise outlive the session and break password
    # prompts in the next, non-Minimal login.
    if have systemctl; then
        systemctl --user stop minimal-session.target >/dev/null 2>&1 || true
        systemctl --user unmask hyprpolkitagent.service >/dev/null 2>&1 || true
    fi
    # Helpers started without systemd (no user manager, or units never
    # installed) are not in the target; they wrote pid files and are stopped
    # by session-services.sh's direct sweep. Silent and bounded.
    local services
    services="$(dirname -- "$0")/session-services.sh"
    if [[ -f $services ]]; then
        bash "$services" stop-direct >/dev/null 2>&1 || true
    fi
    have pkill || return 0
    pkill -TERM -u "$uid" -x 'awww-daemon|swww-daemon|hypridle' >/dev/null 2>&1 || return 0
    for ((i = 0; i < 20; i++)); do
        pgrep -u "$uid" -x 'awww-daemon|swww-daemon|hypridle' >/dev/null 2>&1 || return 0
        sleep 0.05
    done
}

case "$cmd" in
    probe)
        if have hyprlock || have loginctl; then echo "LOCK=ready"; else echo "LOCK=missing"; fi
        if have hyprctl; then echo "LOGOUT=ready"; else echo "LOGOUT=missing"; fi
        if have systemctl && can_sleep CanSuspend; then echo "SUSPEND=ready"; else echo "SUSPEND=missing"; fi
        if have systemctl && can_sleep CanHibernate; then echo "HIBERNATE=ready"; else echo "HIBERNATE=missing"; fi
        if have systemctl; then echo "REBOOT=ready"; echo "SHUTDOWN=ready"; else echo "REBOOT=missing"; echo "SHUTDOWN=missing"; fi
        ;;

    lock)
        lock_helper="${MINIMAL_ROOT:-$HOME/.config/minimal}/scripts/lock.sh"
        if have hyprlock && [[ -x "$lock_helper" ]]; then exec "$lock_helper"; fi
        if have hyprlock; then exec hyprlock; fi
        if have loginctl; then exec loginctl lock-session; fi
        echo "sessionctl: no screen locker available" >&2
        exit 1
        ;;

    logout)
        # Hyprland 0.57+ replaced the legacy dispatcher names with Lua
        # dispatchers; older releases still accept the plain name. Try the
        # current form first, then fall back so one helper works on both.
        stop_wallpaper_daemon
        if ! hyprctl dispatch 'hl.dsp.exit()' >/dev/null 2>&1; then
            hyprctl dispatch exit
        fi
        ;;

    suspend)
        systemctl suspend
        ;;

    hibernate)
        systemctl hibernate
        ;;

    reboot)
        stop_wallpaper_daemon
        systemctl reboot
        ;;

    shutdown)
        stop_wallpaper_daemon
        systemctl poweroff
        ;;

    *)
        echo "Usage: sessionctl.sh {probe|lock|logout|suspend|hibernate|reboot|shutdown}" >&2
        exit 1
        ;;
esac
