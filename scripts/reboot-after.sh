#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — reboot after an install or update (always)
# =============================================================================
#   reboot-after.sh install|update [delay-seconds]
#
# The delay defaults to $MINIMAL_REBOOT_DELAY or 10. Pass a second argument
# to override it (e.g. reboot-after.sh update 30 for a slower countdown).
#
# Every successful install and update ends with a reboot, so the machine
# comes up on exactly what was installed: new packages, the kernel and
# drivers of a system upgrade, services, the keybinds, autostart and the
# shell itself. A failed install or update does not reboot: its error stays
# on the screen to be read.
#
# After an update the countdown can be cancelled: press C (or Esc, or
# Ctrl+C) to stay in the session and reboot later; Enter reboots at once.
# After an install it cannot: the first boot into the login screen is what
# finishes the install.
#
# MINIMAL_NO_REBOOT=1 exists only for the automated tests and CI, which run
# the scripts against mocks and must never take a machine down.
# =============================================================================
set -uo pipefail

what=${1:-install}
delay=${2:-${MINIMAL_REBOOT_DELAY:-10}}
[[ $delay =~ ^[0-9]+$ ]] || delay=10

if [[ ${MINIMAL_NO_REBOOT:-0} == 1 ]]; then
    printf 'Reboot skipped (MINIMAL_NO_REBOOT is set by the automated tests).\n'
    exit 0
fi

# MINIMAL_TEST_SYSTEMD_DIR lets tests/update-tests.sh run the countdown
# against mock systemctl/sudo commands.
if [[ ! -d ${MINIMAL_TEST_SYSTEMD_DIR:-/run/systemd/system} ]]; then
    # A chroot (archinstall's custom commands) or a container: the reboot
    # into the new system happens when the live installer finishes.
    printf 'systemd is not running here (a chroot?); the %s is complete. Reboot when the live installer finishes.\n' "$what"
    exit 0
fi

case $what in
    update) reason="to load the update" ;;
    *) reason="into the SDDM login screen (Hyprland and your user are preselected)" ;;
esac

# The keyboard, when there is one (MINIMAL_REBOOT_TTY: tests feed keys).
key_source=${MINIMAL_REBOOT_TTY:-/dev/tty}
can_cancel=false
if [[ $what == update ]] && { exec 3<"$key_source"; } 2>/dev/null; then
    can_cancel=true
fi
cancelled=false
if $can_cancel; then
    trap 'cancelled=true' INT
    trap '' QUIT TSTP
else
    # After an install Ctrl+C cannot cancel it: the reboot finishes the install.
    trap '' INT QUIT TSTP
fi

printf '\n\033[1m  Rebooting %s in %s seconds.\033[0m\n' "$reason" "$delay"
if $can_cancel; then
    printf '  Press \033[1mC\033[0m to cancel and reboot later, \033[1mEnter\033[0m to reboot now.\n'
else
    printf '  Save anything open in other windows now.\n'
fi
for ((left = delay; left > 0; left--)); do
    printf '\r  Rebooting in %2d s ' "$left"
    if $can_cancel; then
        key=''
        if IFS= read -rsn1 -t 1 -u 3 key; then
            case $key in
                c|C|n|N|$'\e') cancelled=true ;;
                '') break ;;
            esac
        elif (( $? <= 128 )) && ! $cancelled; then
            # End of input (no keyboard after all): keep counting.
            sleep 1
        fi
        $cancelled && break
    else
        sleep 1
    fi
done
if $cancelled; then
    printf '\r  Reboot cancelled.        \n'
    printf '  The update is installed; some of it (services, keybinds, a new kernel)\n'
    printf '  only takes effect after a reboot. Reboot when you are ready:\n'
    printf '    systemctl reboot\n'
    exit 0
fi
printf '\r  Rebooting now...      \n'

# Flush filesystem writes so nothing is lost across the reboot.
sync 2>/dev/null || true

# The active local session may reboot without a password (logind policy);
# otherwise sudo, whose ticket is usually still fresh from the install.
if systemctl reboot --no-block 2>/dev/null || sudo -n systemctl reboot --no-block 2>/dev/null \
        || sudo systemctl reboot --no-block; then
    exit 0
fi
printf 'Could not reboot automatically; run: sudo systemctl reboot\n' >&2
exit 1
