#!/usr/bin/env bash
# Power modes and battery history helpers against mock busctl, pacman and
# systemctl: scripts/power-profiles.sh (status / enable) and
# scripts/battery-history.sh. Nothing on the machine is queried or changed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
command -v jq >/dev/null 2>&1 || fail "jq is required"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/sys/devices/system/cpu/cpu0/cpufreq" "$tmp/upower"
printf 'intel_pstate\n' > "$tmp/sys/devices/system/cpu/cpu0/cpufreq/scaling_driver"

# MOCK_PROFILES: JSON busctl prints for the Profiles property (empty: no
# service). MOCK_COMM: the owning process. MOCK_INSTALLED: package names.
# MOCK_UNITS: "unit=state" pairs for systemctl is-enabled. MOCK_LOG: calls.
cat > "$tmp/bin/busctl" <<'MOCK'
#!/usr/bin/env bash
echo "busctl $*" >> "$MOCK_LOG"
case "$*" in
  *get-property*Profiles*)
    [[ -n ${MOCK_PROFILES:-} && ! -e ${MOCK_DOWN:-/nonexistent} ]] || exit 1
    printf '%s\n' "$MOCK_PROFILES" ;;
  *status*) [[ -n ${MOCK_COMM:-} ]] && printf 'PID=42\nComm=%s\n' "$MOCK_COMM" ;;
  *EnumerateDevices*)
    echo '{"type":"ao","data":[["/org/freedesktop/UPower/devices/line_power_AC","/org/freedesktop/UPower/devices/battery_BAT1"]]}' ;;
  *battery_BAT1*GetHistory*)
    [[ -n ${MOCK_HISTORY:-} ]] || exit 1
    printf '%s\n' "$MOCK_HISTORY" ;;
  *) exit 1 ;;
esac
MOCK
cat > "$tmp/bin/pacman" <<'MOCK'
#!/usr/bin/env bash
[[ $1 == -Q ]] || exit 2
[[ " ${MOCK_INSTALLED:-} " == *" ${*: -1} "* ]]
MOCK
cat > "$tmp/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
echo "systemctl $*" >> "$MOCK_LOG"
if [[ $1 == is-active ]]; then
  [[ " ${MOCK_ACTIVE:-} " == *" ${!#} "* ]]; exit
fi
if [[ $1 == is-enabled ]]; then
  for pair in ${MOCK_UNITS:-}; do
    [[ ${pair%%=*} == "$2" ]] && { echo "${pair#*=}"; exit 0; }
  done
  echo disabled; exit 1
fi
[[ $1 == enable && -n ${MOCK_DOWN:-} ]] && rm -f "$MOCK_DOWN"
exit 0
MOCK
printf '#!/usr/bin/env bash\n"$@"\n' > "$tmp/bin/sudo"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" MINIMAL_SYSFS="$tmp/sys" MOCK_LOG="$tmp/log"
status() { bash "$ROOT/scripts/power-profiles.sh" status; }
field() { sed -n "s/^$1=//p" <<< "$2"; }
profile() { # name, cpu driver
    printf '{"Profile":{"type":"s","data":"%s"},"CpuDriver":{"type":"s","data":"%s"},"PlatformDriver":{"type":"s","data":"placeholder"}}' "$1" "$2"
}

section "power mode status"
three="{\"type\":\"aa{sv}\",\"data\":[$(profile power-saver intel_pstate),$(profile balanced intel_pstate),$(profile performance intel_pstate)]}"
out=$(MOCK_PROFILES=$three MOCK_COMM=power-profiles- status)
[[ $(field service "$out") == yes && $(field backend "$out") == power-profiles-daemon ]] || fail "ppd not recognised: $out"
[[ $(field profiles "$out") == power-saver,balanced,performance ]] || fail "profiles: $out"
[[ $(field driver "$out") == intel_pstate,placeholder && -z $(field reason "$out") ]] || fail "driver/reason: $out"
# ppd without any CPU or firmware control: no Performance, and says why.
two="{\"type\":\"aa{sv}\",\"data\":[$(profile power-saver placeholder),$(profile balanced placeholder)]}"
out=$(MOCK_PROFILES=$two MOCK_COMM=power-profiles- status)
[[ $(field profiles "$out") == power-saver,balanced ]] || fail "two profiles: $out"
[[ $(field reason "$out") == *"no CPU or firmware control"*"intel_pstate"*"minimal-update"* ]] || fail "placeholder reason: $out"
# tuned-ppd reports its own driver and offers all three.
out=$(MOCK_PROFILES='{"type":"aa{sv}","data":[{"Profile":{"type":"s","data":"performance"},"Driver":{"type":"s","data":"tuned"}}]}' \
    MOCK_COMM=tuned-ppd status)
[[ $(field backend "$out") == tuned-ppd && $(field driver "$out") == tuned && -z $(field reason "$out") ]] \
    || fail "tuned-ppd: $out"
# No service: Quickshell would still say "Balanced"; the reason names the fix.
out=$(MOCK_PROFILES='' status)
[[ $(field service "$out") == no && $(field reason "$out") == *"minimal-update"* ]] || fail "nothing installed: $out"
out=$(MOCK_PROFILES='' MOCK_INSTALLED=tuned-ppd status)
[[ $(field reason "$out") == *"enable --now tuned tuned-ppd"* ]] || fail "tuned-ppd idle: $out"
out=$(MOCK_PROFILES='' MOCK_INSTALLED=power-profiles-daemon MOCK_UNITS='power-profiles-daemon.service=masked' status)
[[ $(field reason "$out") == *"unmask"* ]] || fail "masked ppd: $out"
out=$(MOCK_PROFILES='' MOCK_INSTALLED=power-profiles-daemon \
    MOCK_UNITS='power-profiles-daemon.service=masked tlp.service=enabled' status)
[[ $(field reason "$out") == *"TLP"* ]] || fail "TLP: $out"

section "enable the installed service"
: > "$tmp/log"
touch "$tmp/down"
MOCK_PROFILES=$three MOCK_DOWN="$tmp/down" MOCK_INSTALLED=tuned-ppd \
    bash "$ROOT/scripts/power-profiles.sh" enable || fail "tuned-ppd enable failed"
grep -qx 'systemctl enable --now tuned.service tuned-ppd.service' "$tmp/log" || fail "tuned + tuned-ppd not enabled: $(cat "$tmp/log")"
if grep -q 'disable.*power-profiles\|stop power-profiles' "$tmp/log"; then fail "touched a ppd that is not running"; fi
# Just replaced: the old daemon still runs and holds the bus name; stop it
# before tuned-ppd starts.
: > "$tmp/log"
MOCK_PROFILES=$three MOCK_INSTALLED=tuned-ppd MOCK_ACTIVE=power-profiles-daemon.service \
    bash "$ROOT/scripts/power-profiles.sh" enable || fail "switch to tuned-ppd failed"
[[ $(grep -n 'disable --now power-profiles-daemon.service' "$tmp/log" | cut -d: -f1) -lt \
   $(grep -n 'enable --now tuned.service' "$tmp/log" | cut -d: -f1) ]] \
    || fail "the replaced ppd must stop before tuned-ppd starts: $(cat "$tmp/log")"
: > "$tmp/log"
MOCK_PROFILES=$three MOCK_INSTALLED=power-profiles-daemon MOCK_UNITS='power-profiles-daemon.service=masked' \
    bash "$ROOT/scripts/power-profiles.sh" enable || fail "ppd enable failed"
grep -qx 'systemctl unmask power-profiles-daemon.service' "$tmp/log" || fail "masked ppd not unmasked"
grep -qx 'systemctl enable --now power-profiles-daemon.service' "$tmp/log" || fail "ppd not enabled"
: > "$tmp/log"
if MOCK_PROFILES=$three MOCK_INSTALLED=power-profiles-daemon \
    MOCK_UNITS='power-profiles-daemon.service=masked tlp.service=enabled' \
    bash "$ROOT/scripts/power-profiles.sh" enable 2>/dev/null; then
    fail "must not fight TLP"
fi
if grep -q 'unmask\|enable --now' "$tmp/log"; then fail "touched units while TLP owns power"; fi
if MOCK_INSTALLED='' bash "$ROOT/scripts/power-profiles.sh" enable 2>/dev/null; then
    fail "enable without a service must fail"
fi

section "power modes from tlp-pd"
out=$(MOCK_PROFILES=$three MOCK_COMM=tlp-pd status)
[[ $(field backend "$out") == tlp-pd && -z $(field reason "$out") ]] || fail "tlp-pd not recognised: $out"
out=$(MOCK_PROFILES='' MOCK_INSTALLED='tlp tlp-pd' status)
[[ $(field reason "$out") == *"enable --now tlp tlp-pd"* ]] || fail "tlp-pd idle: $out"
out=$(MOCK_PROFILES='' MOCK_INSTALLED=power-profiles-daemon \
    MOCK_UNITS='power-profiles-daemon.service=masked tlp.service=enabled' status)
[[ $(field reason "$out") == *"tlp-pd"*"minimal-update"* ]] || fail "TLP without tlp-pd: $out"
# Switching to TLP: whatever served the modes before stops first, then TLP
# and tlp-pd start.
: > "$tmp/log"
MOCK_PROFILES=$three MOCK_INSTALLED='tlp tlp-pd' MOCK_UNITS='cpupower.service=enabled' \
    MOCK_ACTIVE='tuned.service power-profiles-daemon.service' \
    bash "$ROOT/scripts/power-profiles.sh" enable || fail "tlp-pd enable failed"
grep -qx 'systemctl enable --now tlp.service tlp-pd.service' "$tmp/log" || fail "tlp + tlp-pd not enabled: $(cat "$tmp/log")"
for unit in power-profiles-daemon tuned cpupower; do
    [[ $(grep -n "disable --now $unit.service" "$tmp/log" | cut -d: -f1) -lt \
       $(grep -n 'enable --now tlp.service' "$tmp/log" | cut -d: -f1) ]] \
        || fail "$unit must stop before TLP starts: $(cat "$tmp/log")"
done
if grep -q 'disable.*tuned-ppd' "$tmp/log"; then fail "touched a tuned-ppd that is not running"; fi

section "battery charge limit"
care="$tmp/care"
mkdir -p "$care/sys/class/power_supply/BAT0" "$care/sys/class/power_supply/hidpp_battery_0" \
    "$care/sys/class/power_supply/AC" "$care/tlp.d" "$care/polkit" "$care/sys/devices/system/cpu/cpu0/cpufreq"
printf 'Battery\n' > "$care/sys/class/power_supply/BAT0/type"
printf '1\n' > "$care/sys/class/power_supply/BAT0/present"
printf 'Battery\n' > "$care/sys/class/power_supply/hidpp_battery_0/type"
printf 'Device\n' > "$care/sys/class/power_supply/hidpp_battery_0/scope"
printf 'Mains\n' > "$care/sys/class/power_supply/AC/type"
cat > "$tmp/bin/tlp" <<'MOCK'
#!/usr/bin/env bash
echo "tlp $*" >> "$MOCK_LOG"
exit "${MOCK_TLP_RC:-0}"
MOCK
cat > "$tmp/bin/tlp-stat" <<'MOCK'
#!/usr/bin/env bash
printf '%b\n' "$MOCK_TLP_STAT"
MOCK
cat > "$tmp/bin/pkexec" <<'MOCK'
#!/usr/bin/env bash
echo "pkexec $*" >> "$MOCK_LOG"
MINIMAL_BATTERY_FAKE_ROOT=1 "$@"
MOCK
chmod +x "$tmp/bin/tlp" "$tmp/bin/tlp-stat" "$tmp/bin/pkexec"
# Only the mocks' own directory: no tlp on PATH unless the mock is there.
mkdir -p "$tmp/notlp"
for tool in "$tmp/bin/"*; do
    [[ ${tool##*/} == tlp* ]] || ln -s "$tool" "$tmp/notlp/"
done
# The rest of the host's tools, still without a tlp: the check below must say
# "not installed" even on a developer machine that has TLP installed.
mkdir -p "$tmp/hostbin"
for dir in /usr/bin /bin; do
    for tool in "$dir"/*; do
        name=${tool##*/}
        [[ $name == tlp || $name == tlp-* ]] && continue
        [[ -e $tmp/hostbin/$name || -L $tmp/hostbin/$name ]] || ln -s "$tool" "$tmp/hostbin/$name"
    done
done
export MINIMAL_SYSFS="$care/sys" MINIMAL_TLP_DIR="$care/tlp.d" MINIMAL_TLP_CONF="$care/tlp.conf" \
    MINIMAL_BATTERY_CACHE="$care/state/battery-care" MINIMAL_BATTERY_HELPER="$care/libexec/minimal-battery-care" \
    MINIMAL_POLKIT_DIR="$care/polkit"
care_sh() { bash "$ROOT/scripts/battery-care.sh" "$@"; }
as_root() { MINIMAL_BATTERY_FAKE_ROOT=1 bash "$ROOT/scripts/battery-care.sh" "$@"; }
thinkpad='\e[1mPlugin: thinkpad\e[0m\n\e[32mSupported features: charge thresholds, recalibration\e[0m'

out=$(PATH="$tmp/notlp:$tmp/hostbin" care_sh status)
[[ $(field tool "$out") == none && $(field reason "$out") == *"minimal-update"* ]] || fail "no TLP: $out"
out=$(care_sh status)
[[ $(field supported "$out") == unknown && $(field helper "$out") == no ]] || fail "not probed yet: $out"

# The installer: helper, polkit rule (no password in the active session,
# only for the helper's path), CPU settings for intel_cpufreq and a probe.
printf 'intel_cpufreq\n' > "$care/sys/devices/system/cpu/cpu0/cpufreq/scaling_driver"
printf 'conservative ondemand userspace powersave performance schedutil\n' \
    > "$care/sys/devices/system/cpu/cpu0/cpufreq/scaling_available_governors"
MOCK_TLP_STAT=$thinkpad as_root install >/dev/null || fail "install failed"
[[ -x $MINIMAL_BATTERY_HELPER ]] && cmp -s "$MINIMAL_BATTERY_HELPER" "$ROOT/scripts/battery-care.sh" \
    || fail "helper not installed"
policy="$care/polkit/io.github.anesublessed.minimal.battery-care.policy"
grep -q "<allow_active>yes</allow_active>" "$policy" && grep -q "exec.path\">$MINIMAL_BATTERY_HELPER<" "$policy" \
    && grep -q '<allow_any>auth_admin</allow_any>' "$policy" || fail "polkit rule: $(cat "$policy")"
grep -qx 'CPU_SCALING_GOVERNOR_ON_PRF=performance' "$care/tlp.d/50-minimal-cpu.conf" \
    && grep -qx 'CPU_SCALING_GOVERNOR_ON_BAL=schedutil' "$care/tlp.d/50-minimal-cpu.conf" \
    || fail "CPU settings for intel_cpufreq: $(cat "$care/tlp.d/50-minimal-cpu.conf")"
grep -qx 'plugin=thinkpad' "$MINIMAL_BATTERY_CACHE" && grep -qx 'features=charge thresholds, recalibration' "$MINIMAL_BATTERY_CACHE" \
    || fail "probe cache (colour codes must go): $(cat "$MINIMAL_BATTERY_CACHE")"
# CPUs with an energy setting keep TLP's defaults; a stale file goes.
printf 'intel_pstate\n' > "$care/sys/devices/system/cpu/cpu0/cpufreq/scaling_driver"
MOCK_TLP_STAT=$thinkpad as_root install >/dev/null || fail "second install failed"
[[ ! -e $care/tlp.d/50-minimal-cpu.conf ]] || fail "intel_pstate must keep TLP's CPU defaults"
[[ -z $(care_sh cpu-conf acpi-cpufreq 'powersave userspace') ]] || fail "no performance governor: no CPU settings"
[[ $(care_sh cpu-conf acpi-cpufreq 'ondemand performance') == *'ON_SAV=ondemand'* ]] || fail "ondemand fallback"

out=$(care_sh status)
[[ $(field supported "$out") == yes && $(field kind "$out") == percent && $(field options "$out") == off,90,80,60 \
    && $(field limit "$out") == off && $(field helper "$out") == yes ]] || fail "ThinkPad status: $out"
# A limit from the shell goes through pkexec and the installed helper.
: > "$tmp/log"
MOCK_TLP_STAT=$thinkpad care_sh set 80 >/dev/null || fail "set 80 failed"
grep -qx "pkexec $MINIMAL_BATTERY_HELPER apply 80" "$tmp/log" || fail "not through pkexec: $(cat "$tmp/log")"
grep -qx 'START_CHARGE_THRESH_BAT0=75' "$care/tlp.d/60-minimal-battery.conf" \
    && grep -qx 'STOP_CHARGE_THRESH_BAT0=80' "$care/tlp.d/60-minimal-battery.conf" \
    || fail "ThinkPad thresholds: $(cat "$care/tlp.d/60-minimal-battery.conf")"
grep -qx 'tlp setcharge BAT0' "$tmp/log" || fail "thresholds not applied: $(cat "$tmp/log")"
if grep -q hidpp "$tmp/log"; then fail "a mouse battery is not the laptop's"; fi
[[ $(field limit "$(care_sh status)") == 80 ]] || fail "limit not read back"
# Only listed values, nothing else reaches TLP.
for bad in 85 on '80; rm -rf /' '' 1000; do
    if MOCK_TLP_STAT=$thinkpad as_root apply "$bad" 2>/dev/null; then fail "accepted limit '$bad'"; fi
done
# /etc/tlp.conf is read last; its own thresholds become comments.
printf 'TLP_ENABLE=1\nSTOP_CHARGE_THRESH_BAT0=95\n' > "$care/tlp.conf"
MOCK_TLP_STAT=$thinkpad as_root apply 60 >/dev/null || fail "apply 60 failed"
grep -q '^# Set in Minimal.*STOP_CHARGE_THRESH_BAT0=95' "$care/tlp.conf" && grep -qx 'TLP_ENABLE=1' "$care/tlp.conf" \
    || fail "tlp.conf override: $(cat "$care/tlp.conf")"
grep -qx 'START_CHARGE_THRESH_BAT0=55' "$care/tlp.d/60-minimal-battery.conf" || fail "60% start threshold"
# Off: Minimal's file goes and the firmware defaults return (no charger needed).
: > "$tmp/log"
MOCK_TLP_STAT=$thinkpad as_root apply off >/dev/null || fail "off failed"
[[ ! -e $care/tlp.d/60-minimal-battery.conf ]] || fail "drop-in left behind"
grep -qx 'tlp setcharge DEF DEF BAT0' "$tmp/log" || fail "defaults not restored: $(cat "$tmp/log")"
if MOCK_TLP_STAT=$thinkpad MOCK_TLP_RC=1 as_root apply 80 2>/dev/null; then fail "a TLP failure must fail"; fi
# Charge to 100% once.
: > "$tmp/log"
MOCK_TLP_STAT=$thinkpad care_sh fullcharge >/dev/null || fail "fullcharge failed"
grep -qx 'tlp fullcharge BAT0' "$tmp/log" || fail "fullcharge: $(cat "$tmp/log")"
# Through pkexec only the root actions run.
if PKEXEC_UID=1000 MINIMAL_BATTERY_FAKE_ROOT=1 care_sh install 2>/dev/null; then fail "install through pkexec"; fi

# IdeaPad conservation mode: a switch.
rm -f "$care/tlp.d/60-minimal-battery.conf"
lenovo='Plugin: lenovo\nSupported features: charge type'
MOCK_TLP_STAT=$lenovo as_root probe >/dev/null
out=$(care_sh status)
[[ $(field kind "$out") == switch && $(field options "$out") == off,on && -z $(field fixed "$out") ]] || fail "IdeaPad: $out"
MOCK_TLP_STAT=$lenovo as_root apply on >/dev/null || fail "conservation on failed"
grep -qx 'STOP_CHARGE_THRESH_BAT0=1' "$care/tlp.d/60-minimal-battery.conf" \
    && grep -qx 'START_CHARGE_THRESH_BAT0=0' "$care/tlp.d/60-minimal-battery.conf" || fail "conservation mode values"
[[ $(field limit "$(care_sh status)") == on ]] || fail "conservation not read back"
if MOCK_TLP_STAT=$lenovo as_root apply 80 2>/dev/null; then fail "IdeaPad takes no level"; fi
# Samsung: a switch with a known level; LG: 80 or nothing.
MOCK_TLP_STAT='Plugin: samsung\nSupported features: charge threshold' as_root probe >/dev/null
[[ $(field fixed "$(care_sh status)") == 80 ]] || fail "Samsung level"
MOCK_TLP_STAT='Plugin: lg\nSupported features: charge threshold' as_root probe >/dev/null
[[ $(field options "$(care_sh status)") == off,80 ]] || fail "LG levels"
MOCK_TLP_STAT='Plugin: asus\nSupported features: charge threshold' as_root probe >/dev/null
[[ $(field options "$(care_sh status)") == off,80,60 ]] || fail "ASUS levels"
# Unsupported firmware says so, and nothing is written.
rm -f "$care/tlp.d/60-minimal-battery.conf"
generic='Plugin: generic\nSupported features: none available'
MOCK_TLP_STAT=$generic as_root probe >/dev/null
out=$(care_sh status)
[[ $(field supported "$out") == no && $(field reason "$out") == *"no charge limit"* ]] || fail "unsupported: $out"
if MOCK_TLP_STAT=$generic as_root apply 80 2>/dev/null; then fail "unsupported firmware accepted a limit"; fi
[[ ! -e $care/tlp.d/60-minimal-battery.conf ]] || fail "wrote a limit for unsupported firmware"
# Desktops: no battery, nothing to choose.
mv "$care/sys/class/power_supply/BAT0" "$care/BAT0.away"
[[ $(field supported "$(care_sh status)") == no ]] || fail "desktop must be unsupported"
mv "$care/BAT0.away" "$care/sys/class/power_supply/BAT0"
unset MINIMAL_TLP_DIR MINIMAL_TLP_CONF MINIMAL_BATTERY_CACHE MINIMAL_BATTERY_HELPER MINIMAL_POLKIT_DIR
export MINIMAL_SYSFS="$tmp/sys"

section "battery history"
export MINIMAL_UPOWER_HISTORY_DIR="$tmp/upower"
printf '1000\t95.0000\tdischarging\n2000\t90.0000\tfully-charged\n' > "$tmp/upower/history-charge-A.dat"
printf '10\t50.0000\tcharging\n' > "$tmp/upower/history-charge-OLD.dat"
touch -d '2 days ago' "$tmp/upower/history-charge-OLD.dat"
# The daemon's unsaved readings (newest first, numeric states) are merged
# with the saved log, sorted, one line per time; markers stay "unknown".
history='{"type":"a(udu)","data":[[[4000,81.5,2],[3000,0,0],[2000,90,4]]]}'
out=$(MOCK_HISTORY=$history bash "$ROOT/scripts/battery-history.sh" BAT1)
expected=$'1000\t95.0000\tdischarging\n2000\t90\tfully-charged\n3000\t0\tunknown\n4000\t81.5\tdischarging'
[[ $out == "$expected" ]] || fail "merged history: $(printf '%q' "$out")"
# An unknown native path falls back to the enumerated battery.
[[ $(MOCK_HISTORY=$history bash "$ROOT/scripts/battery-history.sh" BAT9 | wc -l) -eq 4 ]] || fail "no enumerated fallback"
# Without the daemon, the newest saved log alone.
out=$(MOCK_HISTORY='' bash "$ROOT/scripts/battery-history.sh" BAT1)
[[ $out == $'1000\t95.0000\tdischarging\n2000\t90.0000\tfully-charged' ]] || fail "file fallback: $(printf '%q' "$out")"
grep -q 'GetHistory suu charge [0-9]* 100000' "$tmp/log" || fail "GetHistory must ask for every reading"

echo 'Power mode and battery history tests passed.'
