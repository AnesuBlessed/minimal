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
