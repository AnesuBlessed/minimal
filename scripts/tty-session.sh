#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — start Hyprland after a console login (safety net)
# =============================================================================
#   tty-session.sh check   exit 0 when this login should start Hyprland
#   tty-session.sh start   run Hyprland; log out when it ends normally
#
# The normal way in is the SDDM login screen, which the installer enables
# and reboots into. Should the login screen ever fail to come up (a broken
# greeter, a display-manager clash, a driver problem), logging in on the
# first console (tty1) starts Hyprland straight away, so nobody has to know
# about `start-hyprland`. The installer hooks `check`/`start` into the login
# shell (fish conf.d, ~/.bash_profile or ~/.zprofile).
#
# Never inside a graphical session, never when Hyprland already runs for
# this user, never twice in one login (MINIMAL_TTY_SESSION), and not at all
# while ~/.config/minimal/no-tty-autostart exists.
# =============================================================================
set -uo pipefail

config=${XDG_CONFIG_HOME:-$HOME/.config}

should_start() {
    [[ -z ${MINIMAL_TTY_SESSION:-} ]] || return 1
    [[ -z ${WAYLAND_DISPLAY:-} && -z ${DISPLAY:-} ]] || return 1
    [[ ! -e $config/minimal/no-tty-autostart ]] || return 1
    local tty=${MINIMAL_TTY:-$(tty 2>/dev/null || true)}
    [[ $tty == /dev/tty1 ]] || return 1
    ! pgrep -u "$(id -u)" -x Hyprland >/dev/null 2>&1
}

case ${1:-} in
    check)
        should_start
        ;;
    start)
        export MINIMAL_TTY_SESSION=1
        if command -v start-hyprland >/dev/null 2>&1; then
            start-hyprland
        else
            Hyprland
        fi
        rc=$?
        # A normal exit (Super+Escape -> Log out) ends the console login too.
        (( rc == 0 )) && exit 0
        printf '\nHyprland stopped unexpectedly (exit %s).\n' "$rc"
        printf 'Its log is in $XDG_RUNTIME_DIR/hypr/. Type start-hyprland to try again.\n\n'
        # Hand over a normal shell; MINIMAL_TTY_SESSION keeps it from looping.
        exec "${SHELL:-/bin/bash}" -l
        ;;
    *)
        echo "usage: tty-session.sh check|start" >&2
        exit 2
        ;;
esac
