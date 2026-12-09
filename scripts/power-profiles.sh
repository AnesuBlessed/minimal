#!/usr/bin/env bash
# Power modes (Power saver / Balanced / Performance) come from a system
# service on org.freedesktop.UPower.PowerProfiles: power-profiles-daemon, or
# tuned-ppd on systems that use tuned (CachyOS, Fedora). Quickshell cannot
# tell "no service" from "Balanced", so the shell asks this script instead.
#
#   power-profiles.sh status   key=value lines, read by PowerProfileService
#                              and self-check:
#       service=yes|no|unknown  a profile service answers (unknown: no busctl)
#       backend=<name>          power-profiles-daemon, tuned-ppd, ... or none
#       profiles=<list>         offered profiles, comma separated
#       driver=<list>           what the service drives (ppd: CPU / platform)
#       cpufreq=<driver>        the kernel's CPU frequency driver
#       reason=<text>           why Performance is not offered (else empty)
#   power-profiles.sh enable   start the installed service now and at boot
#                              (installer; uses sudo)
set -uo pipefail

NAME=org.freedesktop.UPower.PowerProfiles
OBJECT=/org/freedesktop/UPower/PowerProfiles
SYSFS=${MINIMAL_SYSFS:-/sys}

installed() { pacman -Q -- "$1" >/dev/null 2>&1; }
unit_state() { systemctl is-enabled "$1" 2>/dev/null || true; }

# The profile list as JSON, starting the service through D-Bus activation
# when it is installed but idle. Empty when nothing answers.
profiles_json() {
    busctl --system --json=short get-property "$NAME" "$OBJECT" "$NAME" Profiles 2>/dev/null
}

backend_name() {
    local comm
    comm=$(busctl --system status "$NAME" 2>/dev/null | sed -n 's/^Comm=//p' | head -n1)
    case $comm in
        power-profiles*) printf 'power-profiles-daemon\n' ;;
        tuned*) printf 'tuned-ppd\n' ;;
        tlp*) printf 'tlp\n' ;;
        '') printf 'unknown\n' ;;
        *) printf '%s\n' "$comm" ;;
    esac
}

# Why no service answers, with the one command that fixes it.
missing_reason() {
    if installed tuned-ppd; then
        printf 'tuned-ppd is installed but not running. Run: sudo systemctl enable --now tuned tuned-ppd\n'
    elif installed power-profiles-daemon; then
        if [[ $(unit_state power-profiles-daemon.service) == masked ]]; then
            if [[ $(unit_state tlp.service) == enabled ]]; then
                printf 'TLP manages power on this system and masks power-profiles-daemon.\n'
            else
                printf 'power-profiles-daemon is masked. Run: sudo systemctl unmask power-profiles-daemon && sudo systemctl enable --now power-profiles-daemon\n'
            fi
        else
            printf 'power-profiles-daemon is not running. Run: sudo systemctl enable --now power-profiles-daemon\n'
        fi
    else
        printf 'No power mode service is installed. Run minimal-update to install one.\n'
    fi
}

status() {
    local cpufreq json backend profiles drivers reason=""
    cpufreq=$(cat "$SYSFS/devices/system/cpu/cpu0/cpufreq/scaling_driver" 2>/dev/null || true)
    if ! command -v busctl >/dev/null 2>&1; then
        printf 'service=unknown\nbackend=unknown\nprofiles=\ndriver=\ncpufreq=%s\nreason=\n' "$cpufreq"
        return 0
    fi
    json=$(profiles_json)
    if [[ -z $json ]] || ! command -v jq >/dev/null 2>&1; then
        [[ -n $json ]] && reason='jq is missing, so the power modes cannot be read.' || reason=$(missing_reason)
        printf 'service=%s\nbackend=none\nprofiles=\ndriver=\ncpufreq=%s\nreason=%s\n' \
            "$([[ -n $json ]] && echo yes || echo no)" "$cpufreq" "$reason"
        return 0
    fi
    backend=$(backend_name)
    profiles=$(jq -r '[.data[] | .Profile.data // empty] | join(",")' <<< "$json" 2>/dev/null)
    # ppd names its drivers per profile (CpuDriver / PlatformDriver, or the
    # older Driver); tuned-ppd reports "tuned".
    drivers=$(jq -r '[.data[] | (.CpuDriver.data, .PlatformDriver.data, .Driver.data) // empty]
        | unique | map(select(. != "" and . != "multiple")) | join(",")' <<< "$json" 2>/dev/null)
    if [[ ,$profiles, != *,performance,* ]]; then
        if [[ $backend == power-profiles-daemon && ( -z $drivers || $drivers == placeholder ) ]]; then
            reason="power-profiles-daemon found no CPU or firmware control for a performance mode on this machine${cpufreq:+ (CPU driver: $cpufreq)}. Run minimal-update to switch to tuned, which has one."
        else
            reason="${backend/unknown/The power mode service} offers no performance mode here."
        fi
    fi
    printf 'service=yes\nbackend=%s\nprofiles=%s\ndriver=%s\ncpufreq=%s\nreason=%s\n' \
        "$backend" "$profiles" "$drivers" "$cpufreq" "$reason"
}

# Start whichever profile service is installed. tuned-ppd provides (and
# conflicts with) power-profiles-daemon, so exactly one of them is present.
enable() {
    local -a units
    if installed tuned-ppd; then
        units=(tuned.service tuned-ppd.service)
        # A power-profiles-daemon that was just replaced keeps running (and
        # holding the bus name) until it is stopped; its unit file may be
        # gone already, so errors here are expected.
        if systemctl is-active --quiet power-profiles-daemon.service 2>/dev/null \
                || [[ $(unit_state power-profiles-daemon.service) == enabled ]]; then
            sudo systemctl disable --now power-profiles-daemon.service >/dev/null 2>&1 \
                || sudo systemctl stop power-profiles-daemon.service >/dev/null 2>&1 || true
        fi
    elif installed power-profiles-daemon; then
        units=(power-profiles-daemon.service)
        if [[ $(unit_state power-profiles-daemon.service) == masked ]]; then
            if [[ $(unit_state tlp.service) == enabled ]]; then
                printf 'TLP manages power on this system; leaving power-profiles-daemon masked (power modes stay off).\n' >&2
                return 1
            fi
            sudo systemctl unmask power-profiles-daemon.service || return 1
        fi
    else
        printf 'no power mode service is installed\n' >&2
        return 1
    fi
    sudo systemctl enable --now "${units[@]}" || return 1
    # Wait briefly for the service to answer on the bus.
    local i
    for ((i = 0; i < 20; i++)); do
        [[ -n $(profiles_json) ]] && return 0
        sleep 0.25
    done
    printf '%s started but does not answer yet\n' "${units[-1]}" >&2
    return 1
}

case ${1:-status} in
    status) status ;;
    enable) enable ;;
    *) printf 'usage: %s [status|enable]\n' "${0##*/}" >&2; exit 2 ;;
esac
