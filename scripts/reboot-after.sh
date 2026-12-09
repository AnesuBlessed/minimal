#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — reboot after an install or update (always)
# =============================================================================
#   reboot-after.sh install|update
#
# Every successful install and every update ends with a reboot, so the
# machine always comes up on exactly what was installed: new packages, the
# kernel and drivers of a system upgrade, services, the keybinds, autostart
# and the shell itself. There is no opt-out; Ctrl+C does not stop the
# countdown. A failed install or update does not reboot: its error stays on
# the screen to be read.
#
# MINIMAL_NO_REBOOT=1 exists only for the automated tests and CI, which run
# the scripts against mocks and must never take a machine down.
# =============================================================================
set -uo pipefail

what=${1:-install}
delay=${MINIMAL_REBOOT_DELAY:-10}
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

# Ctrl+C cannot cancel it: rebooting after every install and update is the rule.
trap '' INT QUIT TSTP
printf '\n\033[1m  Rebooting %s in %s seconds.\033[0m\n' "$reason" "$delay"
printf '  Save anything open in other windows now.\n'
for ((left = delay; left > 0; left--)); do
    printf '\r  Rebooting in %2d s ' "$left"
    sleep 1
done
printf '\r  Rebooting now...      \n'

# The active local session may reboot without a password (logind policy);
# otherwise sudo, whose ticket is usually still fresh from the install.
if systemctl reboot --no-block 2>/dev/null || sudo -n systemctl reboot --no-block 2>/dev/null \
        || sudo systemctl reboot --no-block; then
    exit 0
fi
printf 'Could not reboot automatically; run: sudo systemctl reboot\n' >&2
exit 1
