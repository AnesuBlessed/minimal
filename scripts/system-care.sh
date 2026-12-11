#!/usr/bin/env bash

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
# =============================================================================
#  MINIMAL — everyday system care
# =============================================================================
# Things nobody notices until the day they fail:
#   cache   pacman's package cache is trimmed every week (paccache.timer).
#           Without it every update leaves the old packages behind and a
#           small disk fills up until an update fails half way.
#   disk    how much room is left on / (the shell warns when it runs low).
#   clock   network time sync is on: a drifted clock breaks HTTPS, updates
#           and certificates.
#   memory  a low-memory guard (earlyoom) closes the biggest browser tab
#           before the whole desktop freezes, unless systemd-oomd or nohang
#           already guards memory.
#   keyring gnome-keyring keeps app logins (VSCodium, Electron apps, Wi-Fi
#           secrets). SDDM's PAM file must unlock it with the login password;
#           Arch's sddm package does, other builds may not, so the lines are
#           added when they are missing (otherwise every app asks for a
#           keyring password after each boot).
#
#   system-care.sh apply   set up whatever is missing (asks for sudo)
#   system-care.sh check   one line per item: OK|FAIL|NOTE <text>
set -uo pipefail

EARLYOOM_DROPIN=${MINIMAL_EARLYOOM_DROPIN:-/etc/systemd/system/earlyoom.service.d/minimal.conf}
SDDM_PAM=${MINIMAL_SDDM_PAM:-/etc/pam.d/sddm}


# Bytes free on / and the warning threshold: 10% of the disk, but at least
# 2 GiB and never more than 10 GiB (a big disk does not warn at 50 GiB free).
# The shell's AlertService uses the same rule.
disk_state() {
    local line avail size gib=1073741824 threshold
    line=$(df -B1 --output=avail,size / 2>/dev/null | tail -n 1) || return 1
    read -r avail size <<< "$line"
    [[ $avail =~ ^[0-9]+$ && $size =~ ^[0-9]+$ && $size -gt 0 ]] || return 1
    threshold=$(( size / 10 ))
    (( threshold < 2 * gib )) && threshold=$(( 2 * gib ))
    (( threshold > 10 * gib )) && threshold=$(( 10 * gib ))
    printf '%s %s %s\n' "$avail" "$size" "$threshold"
}

gib() { awk -v b="$1" 'BEGIN { printf (b >= 10737418240 ? "%.0f" : "%.1f"), b / 1073741824 }'; }

# A memory guard that will actually act: earlyoom or nohang running, or
# systemd-oomd watching at least one cgroup (an unconfigured oomd does
# nothing on Arch, which ships no ManagedOOM defaults).
memory_guard() {
    local unit
    for unit in earlyoom nohang-desktop nohang; do
        if systemctl is-active --quiet "$unit.service" 2>/dev/null; then
            printf '%s\n' "$unit"
            return 0
        fi
    done
    if systemctl is-active --quiet systemd-oomd.service 2>/dev/null \
            && have oomctl && oomctl 2>/dev/null | grep -q 'Path:'; then
        printf 'systemd-oomd\n'
        return 0
    fi
    return 1
}

other_time_daemon() {
    local unit
    for unit in chronyd ntpd openntpd; do
        if systemctl is-enabled --quiet "$unit.service" 2>/dev/null; then
            printf '%s\n' "$unit"
            return 0
        fi
    done
    return 1
}

apply_cache() {
    if ! systemctl cat paccache.timer >/dev/null 2>&1; then
        echo "NOTE paccache.timer missing (install pacman-contrib); the package cache is not trimmed"
        return 0
    fi
    if systemctl is-enabled --quiet paccache.timer 2>/dev/null \
            || sudo systemctl enable --now paccache.timer >/dev/null 2>&1; then
        echo "OK package cache trimmed weekly"
    else
        echo "NOTE could not enable paccache.timer"
    fi
}

apply_clock() {
    have timedatectl || { echo "NOTE timedatectl unavailable; clock sync left alone"; return 0; }
    local daemon
    if [[ $(timedatectl show -p NTP --value 2>/dev/null) == yes ]]; then
        echo "OK network time sync on"
    elif daemon=$(other_time_daemon); then
        echo "OK $daemon keeps the clock"
    elif [[ $(timedatectl show -p CanNTP --value 2>/dev/null) != no ]] \
            && sudo timedatectl set-ntp true >/dev/null 2>&1; then
        echo "OK network time sync turned on"
    else
        echo "NOTE could not turn on network time sync"
    fi
}

# earlyoom acts only when both RAM and swap (zram) are nearly gone. It then
# prefers Firefox/Chromium content processes and editors, and never picks
# the compositor, the shell, the lock screen or the sound server.
apply_memory() {
    local guard tmp
    if guard=$(memory_guard) && [[ $guard != earlyoom ]]; then
        echo "OK $guard guards memory"
        return 0
    fi
    if ! have earlyoom; then
        echo "NOTE earlyoom is not installed; no low-memory guard"
        return 0
    fi
    tmp=$(mktemp) || return 0
    cat > "$tmp" <<'UNIT'
# Written by Minimal (scripts/system-care.sh). Delete it to use the defaults.
[Service]
ExecStart=
ExecStart=/usr/bin/earlyoom -r 3600 --prefer '^(Web Content|Isolated Web Co|WebExtensions|chromium|chrome|codium|code|electron)$' --avoid '^(Hyprland|quickshell|hyprlock|sddm|Xwayland|pipewire|pipewire-pulse|wireplumber|systemd|systemd-logind|dbus-daemon|dbus-broker|minimal-native)$'
UNIT
    if ! sudo cmp -s "$tmp" "$EARLYOOM_DROPIN" 2>/dev/null; then
        sudo install -D -m 0644 "$tmp" "$EARLYOOM_DROPIN" >/dev/null 2>&1 \
            && sudo systemctl daemon-reload >/dev/null 2>&1
        sudo systemctl try-restart earlyoom.service >/dev/null 2>&1 || true
    fi
    rm -f -- "$tmp"
    if sudo systemctl enable --now earlyoom.service >/dev/null 2>&1; then
        echo "OK earlyoom guards memory"
    else
        echo "NOTE could not enable earlyoom"
    fi
}

# pam_gnome_keyring in SDDM's PAM stack: `auth` receives the login password,
# `session ... auto_start` starts the daemon and unlocks the login keyring.
# The leading `-` makes PAM skip the line quietly if the module is missing.
pam_has() { grep -Eq "^[[:space:]]*-?$1[[:space:]].*pam_gnome_keyring\.so" "$SDDM_PAM" 2>/dev/null; }

apply_keyring() {
    local tmp
    if ! have gnome-keyring-daemon; then
        echo "NOTE gnome-keyring is not installed; apps cannot keep their logins"
        return 0
    fi
    if [[ ! -f $SDDM_PAM ]]; then
        echo "NOTE $SDDM_PAM is missing; the keyring is not unlocked at login"
        return 0
    fi
    if pam_has auth && pam_has session; then
        echo "OK the login password unlocks the keyring"
        return 0
    fi
    tmp=$(mktemp) || return 0
    cat -- "$SDDM_PAM" > "$tmp"
    printf '\n# Added by Minimal (scripts/system-care.sh): unlock gnome-keyring at login.\n' >> "$tmp"
    pam_has auth || printf -- '-auth       optional    pam_gnome_keyring.so\n' >> "$tmp"
    pam_has session || printf -- '-session    optional    pam_gnome_keyring.so auto_start\n' >> "$tmp"
    if sudo install -m 0644 "$tmp" "$SDDM_PAM" >/dev/null 2>&1; then
        echo "OK the login password now unlocks the keyring"
    else
        echo "NOTE could not add the keyring to $SDDM_PAM; apps may ask for a keyring password"
    fi
    rm -f -- "$tmp"
}

check_cache() {
    if ! systemctl cat paccache.timer >/dev/null 2>&1; then
        echo "FAIL the package cache is never cleaned: pacman-contrib is missing (run minimal-update)"
    elif systemctl is-enabled --quiet paccache.timer 2>/dev/null; then
        echo "OK old packages are cleaned from the cache every week"
    else
        echo "FAIL the package cache is never cleaned: paccache.timer is off (run minimal-update)"
    fi
}

check_disk() {
    local avail size threshold state
    state=$(disk_state) || { echo "NOTE could not read free disk space"; return 0; }
    read -r avail size threshold <<< "$state"
    if (( avail < threshold )); then
        echo "FAIL only $(gib "$avail") GiB free on / of $(gib "$size") GiB: updates fail when it fills up"
    else
        echo "OK $(gib "$avail") GiB free on / of $(gib "$size") GiB"
    fi
}

check_clock() {
    have timedatectl || { echo "NOTE timedatectl unavailable: clock sync not checked"; return 0; }
    local daemon
    if [[ $(timedatectl show -p NTPSynchronized --value 2>/dev/null) == yes ]]; then
        echo "OK the clock is synced over the network"
    elif [[ $(timedatectl show -p NTP --value 2>/dev/null) == yes ]]; then
        echo "NOTE network time sync is on but not synced yet (offline?)"
    elif daemon=$(other_time_daemon); then
        echo "OK $daemon keeps the clock"
    else
        echo "FAIL network time sync is off: a drifting clock breaks HTTPS (run minimal-update)"
    fi
}

check_memory() {
    local guard
    if guard=$(memory_guard); then
        echo "OK low-memory guard: $guard"
    else
        echo "FAIL no low-memory guard: a full memory freezes the desktop (run minimal-update)"
    fi
}

check_keyring() {
    if ! have gnome-keyring-daemon; then
        echo "FAIL no keyring: apps cannot keep their logins (run minimal-update)"
    elif [[ -f $SDDM_PAM ]] && ! { pam_has auth && pam_has session; }; then
        echo "FAIL the login does not unlock the keyring: apps ask for its password (run minimal-update)"
    elif pgrep -x gnome-keyring-d >/dev/null 2>&1 || pgrep -x gnome-keyring-daemon >/dev/null 2>&1; then
        echo "OK the keyring keeps app logins"
    else
        echo "NOTE the keyring starts with the next login"
    fi
}

case "${1:-}" in
    apply)
        apply_cache
        apply_clock
        apply_memory
        apply_keyring
        ;;
    check)
        if have systemctl; then
            check_cache
        else
            echo "NOTE systemctl unavailable: cache cleaning not checked"
        fi
        check_disk
        check_clock
        if have systemctl; then
            check_memory
        else
            echo "NOTE systemctl unavailable: memory guard not checked"
        fi
        check_keyring
        ;;
    *)
        echo "usage: system-care.sh apply|check" >&2
        exit 2
        ;;
esac
