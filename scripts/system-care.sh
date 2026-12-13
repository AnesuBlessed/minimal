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
#   keyring gnome-keyring + libsecret expose the Secret Service to apps.
#           SDDM's PAM file unlocks it with the login password; self-check
#           verifies the D-Bus service is running or can start on demand.
#   portals xdg-desktop-portal plus the Hyprland and GTK backends provide
#           file dialogs, screen capture and other desktop integration. They
#           are D-Bus activated on demand; self-check verifies packages and
#           that the portal service is running or activatable.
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
            && have oomctl && grep -q 'Path:' < <(oomctl 2>/dev/null); then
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

# D-Bus services can be either active now or registered for activation when
# the first client asks. Return 0=active, 1=activatable, 2=unavailable,
# 3=busctl missing. The caller checks for a user session bus first.
session_bus_name_state() {
    local name=$1 activatable
    have busctl || return 3
    busctl --user status "$name" >/dev/null 2>&1 && return 0
    activatable=$(busctl --user --activatable list 2>/dev/null) || return 2
    if awk -v wanted="$name" '$1 == wanted { found = 1 } END { exit !found }' <<< "$activatable"; then
        return 1
    fi
    return 2
}

keyring_process_running() {
    have pgrep || return 1
    if pgrep -x gnome-keyring-d >/dev/null 2>&1 \
            || pgrep -x gnome-keyring-daemon >/dev/null 2>&1; then
        return 0
    fi
    return 1
}

check_secret_collection() {
    local reply collection lock_state
    reply=$(busctl --user call org.freedesktop.secrets /org/freedesktop/secrets \
        org.freedesktop.Secret.Service ReadAlias s default 2>/dev/null) || {
        echo "NOTE could not inspect the default keyring collection"
        return
    }
    [[ $reply == o\ * ]] || {
        echo "NOTE Secret Service did not return a default collection path"
        return
    }
    collection=${reply#o }
    collection=${collection#\"}; collection=${collection%\"}
    if [[ $collection == / ]]; then
        echo "NOTE no default keyring collection exists yet; its unlock state will be checked after an app saves a secret"
        return
    fi
    if [[ $collection != /* ]]; then
        echo "NOTE Secret Service returned an invalid default collection path"
        return
    fi
    lock_state=$(busctl --user get-property org.freedesktop.secrets "$collection" \
        org.freedesktop.Secret.Collection Locked 2>/dev/null) || {
        echo "NOTE could not read the default keyring lock state"
        return
    }
    case $lock_state in
        "b false") echo "OK the default keyring collection is unlocked" ;;
        "b true") echo "FAIL the default keyring collection is locked; apps may not read or save tokens (log out and back in after fixing PAM unlock)" ;;
        *) echo "NOTE Secret Service returned an unknown default collection lock state" ;;
    esac
}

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
    local state=0
    if ! have gnome-keyring-daemon; then
        echo "FAIL no keyring: apps cannot keep their logins (run minimal-update)"
        return
    fi
    if ! have secret-tool; then
        echo "FAIL libsecret client is missing: Electron apps may not reach the keyring (run minimal-update)"
    else
        echo "OK gnome-keyring and libsecret client are installed"
    fi
    if [[ -f $SDDM_PAM ]]; then
        if ! { pam_has auth && pam_has session; }; then
            echo "FAIL the login does not unlock the keyring: apps may ask for its password (run minimal-update)"
        fi
    else
        echo "NOTE $SDDM_PAM is missing; automatic keyring unlock is not verified (configure your display manager's PAM stack)"
    fi

    if ! have busctl; then
        if keyring_process_running; then
            echo "NOTE gnome-keyring is running, but busctl is unavailable to verify Secret Service"
        else
            echo "NOTE Secret Service status cannot be checked (busctl unavailable)"
        fi
        return
    fi
    if ! busctl --user list >/dev/null 2>&1; then
        echo "NOTE no user session D-Bus; Secret Service status cannot be checked"
        return
    fi
    session_bus_name_state org.freedesktop.secrets || state=$?
    case $state in
        0)
            echo "OK Secret Service is running on the user session bus"
            check_secret_collection
            ;;
        1) echo "NOTE Secret Service is D-Bus-activatable and will start when an app requests it" ;;
        2)
            if keyring_process_running; then
                echo "FAIL gnome-keyring is running but org.freedesktop.secrets is unavailable on D-Bus"
            else
                echo "FAIL Secret Service is neither running nor D-Bus-activatable (run minimal-update or log in again)"
            fi
            ;;
        *) echo "NOTE Secret Service D-Bus status could not be checked" ;;
    esac
}

check_portals() {
    local package state=0
    local -a missing=()
    if have pacman; then
        for package in xdg-desktop-portal xdg-desktop-portal-hyprland xdg-desktop-portal-gtk; do
            pacman -Qq "$package" >/dev/null 2>&1 || missing+=("$package")
        done
        if (( ${#missing[@]} )); then
            echo "FAIL desktop portal packages missing: ${missing[*]} (run minimal-update)"
        else
            echo "OK XDG Desktop Portal and Hyprland/GTK backends are installed"
        fi
    else
        echo "NOTE pacman unavailable; desktop portal packages not checked"
    fi

    if ! have busctl; then
        echo "NOTE busctl unavailable; portal session service not checked"
        return
    fi
    if ! busctl --user list >/dev/null 2>&1; then
        echo "NOTE no user session D-Bus; portal runtime not checked"
        return
    fi
    session_bus_name_state org.freedesktop.portal.Desktop || state=$?
    case $state in
        0) echo "OK XDG Desktop Portal is running on the user session bus" ;;
        1) echo "OK XDG Desktop Portal is registered for D-Bus activation (normal while idle)" ;;
        2) echo "FAIL XDG Desktop Portal has no running or activatable session-bus service (log in again or run minimal-update)" ;;
        *) echo "NOTE XDG Desktop Portal D-Bus status could not be checked" ;;
    esac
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
        check_portals
        ;;
    *)
        echo "usage: system-care.sh apply|check" >&2
        exit 2
        ;;
esac
