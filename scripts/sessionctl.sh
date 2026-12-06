#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Session Control Helper
# =============================================================================
#  Protocol (consumed by services/SessionService.qml):
#    probe   -> LOCK/LOGOUT/SUSPEND/HIBERNATE/REBOOT/SHUTDOWN=ready|missing
#    lock | logout | suspend | hibernate | reboot | shutdown
# =============================================================================
set -euo pipefail

cmd="${1:-}"
have() { command -v "$1" >/dev/null 2>&1; }

# logind returns yes, no, challenge or na; challenge means the action can
# succeed after interactive authorization, so it should remain available.
can_sleep() {
    local reply
    have busctl || return 1
    reply=$(busctl --system call org.freedesktop.login1 /org/freedesktop/login1 \
        org.freedesktop.login1.Manager "$1" 2>/dev/null) || return 1
    [[ "$reply" == 's "yes"' || "$reply" == 's "challenge"' ]]
}

play_sound() {
    local helper="${MINIMAL_ROOT:-$HOME/.config/minimal}/scripts/power-sound.sh"
    if [[ -x "$helper" ]]; then "$helper" "$1" >/dev/null 2>&1 || true; fi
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
        if ! hyprctl dispatch 'hl.dsp.exit()' >/dev/null 2>&1; then
            hyprctl dispatch exit
        fi
        ;;

    suspend)
        play_sound disconnected
        systemctl suspend
        ;;

    hibernate)
        play_sound disconnected
        systemctl hibernate
        ;;

    reboot)
        play_sound disconnected
        systemctl reboot
        ;;

    shutdown)
        play_sound disconnected
        systemctl poweroff
        ;;

    *)
        echo "Usage: sessionctl.sh {probe|lock|logout|suspend|hibernate|reboot|shutdown}" >&2
        exit 1
        ;;
esac
