#!/usr/bin/env bash

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
# =============================================================================
#  MINIMAL — battery charge limit (through TLP)
# =============================================================================
# Keeping a laptop battery below 100% while it sits on the charger is the one
# thing that slows its wear the most. The charging itself is run by the
# laptop's firmware; Linux can only hand it a stop (and on some machines a
# start) threshold, through a vendor driver. TLP knows those drivers and
# their quirks (ThinkPad, ASUS, Dell, Huawei, Lenovo IdeaPad conservation
# mode, LG, MSI, Samsung, Sony, System76, Toshiba, Tuxedo, Framework/
# Chromebook, Apple Silicon), keeps the setting across boots and restores it
# after suspend. The installer installs TLP with tlp-pd, which also serves
# the power modes (Power saver / Balanced / Performance) to the shell.
#
#   battery-care.sh status       key=value lines (BatteryCareService, self-check):
#       tool=tlp|none            TLP is installed
#       helper=yes|no            the privileged helper is installed
#       plugin=<name>            TLP's battery plugin for this laptop
#       supported=yes|no|unknown the firmware takes a charge limit
#       kind=percent|switch|none percent: a stop level; switch: a vendor
#                                mode with a fixed level (IdeaPad
#                                conservation mode, Samsung life extender)
#       options=<list>           what can be chosen: off and levels (percent)
#                                or off,on (switch)
#       fixed=<n>                the fixed level of a switch, when known
#       limit=off|on|<n>         the configured limit
#       reason=<text>            why there is no limit to choose, or what
#                                stops it working
#   battery-care.sh set <off|on|N> change the limit (asks polkit; no password
#                                in the active session)
#   battery-care.sh fullcharge   charge to 100% once (until unplugged or the
#                                next boot), for a long day away from power
#   battery-care.sh probe        ask TLP which plugin drives this battery
#   battery-care.sh install      installer: the root helper, its polkit rule,
#                                TLP's CPU settings for the power modes and a
#                                probe (uses sudo)
#
# The shell runs this file from the repository. Changing the limit needs root,
# so `set` hands over to a root-owned copy of this file in /usr/local/libexec
# (installed by `install`; pkexec runs only that path), which accepts nothing
# but the values listed in `options`.
set -uo pipefail

# pkexec gives root a clean environment; never take paths from the caller.
if [[ -n ${PKEXEC_UID:-} ]]; then
    unset MINIMAL_SYSFS MINIMAL_TLP_DIR MINIMAL_TLP_CONF MINIMAL_BATTERY_CACHE \
        MINIMAL_BATTERY_HELPER MINIMAL_POLKIT_DIR MINIMAL_BATTERY_FAKE_ROOT
fi
SYSFS=${MINIMAL_SYSFS:-/sys}
TLP_DIR=${MINIMAL_TLP_DIR:-/etc/tlp.d}
TLP_CONF=${MINIMAL_TLP_CONF:-/etc/tlp.conf}
DROPIN=$TLP_DIR/60-minimal-battery.conf
CPU_DROPIN=$TLP_DIR/50-minimal-cpu.conf
CACHE=${MINIMAL_BATTERY_CACHE:-/var/lib/minimal/battery-care}
HELPER=${MINIMAL_BATTERY_HELPER:-/usr/local/libexec/minimal-battery-care}
POLKIT_DIR=${MINIMAL_POLKIT_DIR:-/usr/share/polkit-1/actions}
ACTION=io.github.anesublessed.minimal.battery-care
POLICY=$POLKIT_DIR/$ACTION.policy
SELF=$(readlink -f -- "${BASH_SOURCE[0]}")

is_root() { [[ $EUID -eq 0 || ${MINIMAL_BATTERY_FAKE_ROOT:-} == 1 ]]; }
die() { printf '%s\n' "$*" >&2; exit 1; }

# Batteries the firmware charges (BAT0, BAT1, CMB0, macsmc-battery, ...), not
# mice and headsets, which report scope=Device.
batteries() {
    local dir
    for dir in "$SYSFS"/class/power_supply/*; do
        [[ $(cat "$dir/type" 2>/dev/null) == Battery ]] || continue
        [[ $(cat "$dir/present" 2>/dev/null || echo 1) == 1 ]] || continue
        [[ $(cat "$dir/scope" 2>/dev/null) != Device ]] || continue
        printf '%s\n' "${dir##*/}"
    done
}

cache_field() { sed -n "s/^$1=//p" "$CACHE" 2>/dev/null | head -n 1; }

# Tuxedo laptops list the levels their firmware accepts.
tuxedo_list() { # start|end, fallback
    local bat values
    bat=$(batteries | head -n 1)
    values=$(cat "$SYSFS/class/power_supply/$bat/charge_control_${1}_available_thresholds" 2>/dev/null)
    printf '%s\n' "${values:-$2}"
}

# What a TLP plugin offers: "<kind> <comma list> <start rule> <fixed level>".
# Start rules: gap = start charging again 5 points below the stop level (the
# firmware has a real start threshold); zero = a dummy 0 (the firmware has
# none, or derives it); list = the highest level the firmware lists below
# the stop level. Ranges follow TLP's own checks for each plugin; a percent
# kind always offers 100 (off) and the levels the hardware accepts among
# 90, 80, 60 (ASUS firmware often ignores anything but 40/60/80).
plugin_profile() {
    local values level list=""
    case $1 in
        thinkpad|thinkpad-legacy|huawei|cros-ec|system76|dell|wilco-ec)
            echo "percent off,90,80,60 gap -" ;;
        msi) echo "percent off,90,80,60 zero -" ;;
        asus) echo "percent off,80,60 zero -" ;;
        lg|toshiba|macbook) echo "percent off,80 zero -" ;;
        sony) echo "percent off,80,50 zero -" ;;
        tuxedo)
            values=" $(tuxedo_list end '60 70 80 90 100') "
            for level in 90 80 70 60; do
                [[ $values == *" $level "* ]] && list+=",$level"
            done
            echo "percent off$list list -" ;;
        lenovo|lenovo-legacy) echo "switch off,on zero -" ;;
        samsung) echo "switch off,on zero 80" ;;
        *) echo "none - - -" ;;
    esac
}

start_for() { # rule, stop level
    local level best=0
    case $1 in
        gap) echo $(( $2 - 5 )) ;;
        list)
            for level in $(tuxedo_list start '40 50 60 70 80 95'); do
                [[ $level =~ ^[0-9]+$ ]] && (( level < $2 && level > best )) && best=$level
            done
            echo "$best" ;;
        *) echo 0 ;;
    esac
}

# The configured limit from Minimal's TLP drop-in.
configured_limit() { # kind
    local stop
    stop=$(sed -n 's/^STOP_CHARGE_THRESH_BAT0=\([0-9]*\).*/\1/p' "$DROPIN" 2>/dev/null | tail -n 1)
    if [[ $1 == switch ]]; then
        [[ $stop == 1 ]] && echo on || echo off
    elif [[ -n $stop && $stop != 100 && $stop != 0 ]]; then
        echo "$stop"
    else
        echo off
    fi
}

tlp_conf_overrides() {
    grep -Eq '^[[:space:]]*(START|STOP)_CHARGE_THRESH_' "$TLP_CONF" 2>/dev/null
}

status() {
    local tool=none helper=no plugin features supported=unknown kind=none options="" fixed=""
    local limit=off reason="" start=""
    have tlp && tool=tlp
    [[ -x $HELPER && -f $POLICY ]] && helper=yes
    plugin=$(cache_field plugin)
    features=$(cache_field features)
    if [[ -z $(batteries) ]]; then
        supported=no
        reason="No laptop battery here."
    elif [[ $tool == none ]]; then
        reason="TLP is not installed; run minimal-update to install it."
    elif [[ -z $plugin ]]; then
        reason="The charge limit has not been checked on this laptop yet."
    else
        read -r kind options start fixed <<< "$(plugin_profile "$plugin")"
        [[ $options == - ]] && options=""
        [[ $fixed == - ]] && fixed=""
        if [[ $kind == none || -z $features || $features == *none* ]]; then
            kind=none options="" fixed="" supported=no
            reason="This laptop's firmware offers Linux no charge limit (TLP plugin: $plugin)."
        else
            supported=yes
            limit=$(configured_limit "$kind")
            if [[ $helper == no ]]; then
                reason="The charge limit helper is missing; run minimal-update."
            elif [[ $limit != off ]] && [[ $(systemctl is-enabled tlp.service 2>/dev/null) != enabled ]]; then
                reason="TLP is not enabled, so the limit is lost at the next boot; run minimal-update."
            fi
        fi
    fi
    printf 'tool=%s\nhelper=%s\nplugin=%s\nsupported=%s\nkind=%s\noptions=%s\nfixed=%s\nlimit=%s\nreason=%s\n' \
        "$tool" "$helper" "$plugin" "$supported" "$kind" "$options" "$fixed" "$limit" "$reason"
}

# --- root side -----------------------------------------------------------------

root_probe() {
    local out plugin features tmp
    have tlp-stat || die "TLP is not installed."
    out=$(tlp-stat -b 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g')
    plugin=$(sed -n 's/^Plugin: *//p' <<< "$out" | head -n 1)
    features=$(sed -n 's/^Supported features: *//p' <<< "$out" | head -n 1)
    [[ -n $plugin ]] || die "tlp-stat -b did not name a battery plugin."
    mkdir -p -- "$(dirname -- "$CACHE")" || die "Cannot create $(dirname -- "$CACHE")."
    tmp=$(mktemp "$CACHE.XXXXXX") || die "Cannot write $CACHE."
    printf 'plugin=%s\nfeatures=%s\nchecked=%s\n' "$plugin" "$features" "$(date +%s)" > "$tmp"
    chmod 0644 "$tmp"
    mv -f -- "$tmp" "$CACHE"
    printf 'plugin=%s\nfeatures=%s\n' "$plugin" "$features"
}

# Apply the configured thresholds (or, for off, the firmware's defaults) to
# every battery. TLP maps battery names to its BAT0/BAT1 settings itself.
tlp_setcharge() { # off|config
    local bat first=true rc=0
    while IFS= read -r bat; do
        if [[ $1 == off ]]; then
            tlp setcharge DEF DEF "$bat" >/dev/null 2>&1 || { $first && rc=1; }
        else
            tlp setcharge "$bat" >/dev/null 2>&1 || { $first && rc=1; }
        fi
        first=false
    done < <(batteries)
    return "$rc"
}

root_apply() {
    local value=${1:-} plugin features kind options start fixed stop start_value tmp
    [[ $value =~ ^(off|on|[0-9]{1,3})$ ]] || die "Unknown charge limit: $value"
    [[ $value == 100 ]] && value=off
    have tlp || die "TLP is not installed; run minimal-update."
    root_probe >/dev/null || exit 1
    plugin=$(cache_field plugin)
    features=$(cache_field features)
    read -r kind options start fixed <<< "$(plugin_profile "$plugin")"
    [[ $kind != none && -n $features && $features != *none* ]] \
        || die "This laptop's firmware offers Linux no charge limit (TLP plugin: $plugin)."
    [[ ,$options, == *",$value,"* ]] || die "This laptop does not take a charge limit of $value (it takes: $options)."
    # /etc/tlp.conf is read after the drop-ins and would override the choice
    # made here; keep its thresholds as comments.
    if tlp_conf_overrides; then
        cp -a -- "$TLP_CONF" "$TLP_CONF.minimal-backup" 2>/dev/null || true
        sed -i -E 's/^([[:space:]]*(START|STOP)_CHARGE_THRESH_)/# Set in Minimal (Settings, Power \& Idle, Charge limit): \1/' "$TLP_CONF"
    fi
    if [[ $value == off ]]; then
        rm -f -- "$DROPIN"
        tlp_setcharge off || die "TLP could not restore full charging (see: sudo tlp-stat -b)."
        printf 'Charge limit off: the battery charges to 100%%.\n'
        return 0
    fi
    if [[ $kind == switch ]]; then
        stop=1 start_value=0
    else
        stop=$value start_value=$(start_for "$start" "$value")
    fi
    mkdir -p -- "$TLP_DIR" || die "Cannot create $TLP_DIR."
    tmp=$(mktemp "$DROPIN.XXXXXX") || die "Cannot write $DROPIN."
    {
        printf '# Written by Minimal (Settings, Power & Idle, Charge limit). Change it there.\n'
        printf '# TLP restores it at boot and after suspend.\n'
        printf 'START_CHARGE_THRESH_BAT0=%s\nSTOP_CHARGE_THRESH_BAT0=%s\n' "$start_value" "$stop"
        printf 'START_CHARGE_THRESH_BAT1=%s\nSTOP_CHARGE_THRESH_BAT1=%s\n' "$start_value" "$stop"
    } > "$tmp"
    chmod 0644 "$tmp"
    mv -f -- "$tmp" "$DROPIN"
    tlp_setcharge config || die "TLP could not set the charge limit (see: sudo tlp-stat -b)."
    if [[ $kind == switch && $fixed == - ]]; then
        printf "Charge limit on: the battery stops at the firmware's level (usually 60 or 80%%).\n"
    elif [[ $kind == switch ]]; then
        printf 'Charge limit on: the battery stops at %s%%.\n' "$fixed"
    else
        printf 'Charge limit %s%%: charging stops there.\n' "$value"
    fi
}

root_fullcharge() {
    have tlp || die "TLP is not installed; run minimal-update."
    local bat first=true
    while IFS= read -r bat; do
        if ! tlp fullcharge "$bat" >/dev/null 2>&1; then
            $first && die "TLP could not lift the limit (is the charger connected?)."
        fi
        first=false
    done < <(batteries)
    printf 'Charging to 100%% once; the limit returns when you unplug or restart.\n'
}

# --- installer -------------------------------------------------------------------

# TLP settings for the power modes on CPUs without an energy-performance
# setting (Intel without HWP runs intel_cpufreq; acpi-cpufreq; AMD P-State in
# passive mode). There the modes would only differ in device power saving, so
# Performance raises the CPU governor and the others scale with load. CPUs
# with EPP/EPB (intel_pstate, amd-pstate-epp) keep TLP's defaults, which
# switch that setting per mode. $1: scaling driver, $2: available governors.
cpu_conf() {
    local driver=$1 governors=" $2 " calm=""
    case $driver in
        intel_pstate|amd-pstate-epp|'') return 0 ;;
    esac
    [[ $governors == *" performance "* ]] || return 0
    if [[ $governors == *" schedutil "* ]]; then calm=schedutil
    elif [[ $governors == *" ondemand "* ]]; then calm=ondemand
    else return 0
    fi
    printf '# Written by Minimal: power modes for the %s CPU driver, which has no\n' "$driver"
    printf '# energy setting of its own. Performance runs the CPU at full speed.\n'
    printf 'CPU_SCALING_GOVERNOR_ON_PRF=performance\nCPU_SCALING_GOVERNOR_ON_BAL=%s\nCPU_SCALING_GOVERNOR_ON_SAV=%s\n' "$calm" "$calm"
    printf 'CPU_BOOST_ON_PRF=1\nCPU_BOOST_ON_BAL=1\nCPU_BOOST_ON_SAV=0\n'
}

policy_xml() {
    cat <<XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
<!-- Installed by Minimal: the battery charge limit in Settings. -->
<policyconfig>
  <vendor>Minimal</vendor>
  <action id="$ACTION">
    <description>Change the battery charge limit</description>
    <message>Authentication is required to change the battery charge limit</message>
    <defaults>
      <allow_any>auth_admin</allow_any>
      <allow_inactive>auth_admin</allow_inactive>
      <allow_active>yes</allow_active>
    </defaults>
    <annotate key="org.freedesktop.policykit.exec.path">$HELPER</annotate>
  </action>
</policyconfig>
XML
}

install_all() {
    local sudo=(sudo) conf driver governors tmp
    is_root && sudo=()
    have tlp || die "TLP is not installed."
    "${sudo[@]}" install -D -m 0755 -- "$SELF" "$HELPER" || die "Cannot install $HELPER."
    # The helper is a copy of this script; it needs the shared library too.
    "${sudo[@]}" install -D -m 0755 -- "${BASH_SOURCE[0]%/*}/lib-common.sh" \
        "${HELPER%/*}/lib-common.sh" || die "Cannot install lib-common.sh next to $HELPER."
    tmp=$(mktemp) || die "mktemp failed"
    policy_xml > "$tmp"
    "${sudo[@]}" install -D -m 0644 -- "$tmp" "$POLICY" || { rm -f "$tmp"; die "Cannot install $POLICY."; }
    driver=$(cat "$SYSFS/devices/system/cpu/cpu0/cpufreq/scaling_driver" 2>/dev/null)
    governors=$(cat "$SYSFS/devices/system/cpu/cpu0/cpufreq/scaling_available_governors" 2>/dev/null)
    conf=$(cpu_conf "$driver" "$governors")
    if [[ -n $conf ]]; then
        printf '%s\n' "$conf" > "$tmp"
        "${sudo[@]}" install -D -m 0644 -- "$tmp" "$CPU_DROPIN" || { rm -f "$tmp"; die "Cannot write $CPU_DROPIN."; }
        printf 'power modes: CPU governors per mode for %s\n' "$driver"
    elif [[ -e $CPU_DROPIN ]]; then
        "${sudo[@]}" rm -f -- "$CPU_DROPIN"
    fi
    rm -f "$tmp"
    if [[ -n $(batteries) ]]; then
        "${sudo[@]}" "$HELPER" probe >/dev/null 2>&1 || printf 'battery: TLP could not be asked about the charge limit yet\n'
    fi
    printf 'charge limit helper installed\n'
}

# --- user side ---------------------------------------------------------------------

# Run a root command: directly as root, otherwise through pkexec and the
# installed helper (polkit allows it without a password in the active
# session).
as_root() {
    if is_root; then
        case $1 in
            probe) root_probe ;;
            apply) root_apply "${2:-}" ;;
            fullcharge) root_fullcharge ;;
        esac
        return
    fi
    [[ -x $HELPER ]] || die "The charge limit helper is missing; run minimal-update."
    have pkexec || die "pkexec (polkit) is missing; run minimal-update."
    pkexec "$HELPER" "$@"
}

# Through pkexec only the three root actions run.
if [[ -n ${PKEXEC_UID:-} && ! ${1:-} =~ ^(probe|apply|fullcharge)$ ]]; then
    die "Not available through pkexec: ${1:-}"
fi

case ${1:-status} in
    status) status ;;
    set) as_root apply "${2:-}" ;;
    apply) is_root || die "apply runs as root; use: battery-care.sh set <limit>"; root_apply "${2:-}" ;;
    fullcharge) as_root fullcharge ;;
    probe) as_root probe ;;
    install) install_all ;;
    cpu-conf) cpu_conf "${2:-}" "${3:-}" ;;
    *) printf 'usage: %s [status|set <off|on|N>|fullcharge|probe|install]\n' "${0##*/}" >&2; exit 2 ;;
esac
