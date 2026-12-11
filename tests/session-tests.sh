#!/usr/bin/env bash
# Session helpers as systemd user services (scripts/session-services.sh) and
# minimal-doctor (scripts/doctor.sh), against a fake systemctl and fake
# helpers: no user manager or desktop needed.
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# A copy of the scripts with its own build/ folder, so the helpers it finds
# are the fakes below.
mkdir -p "$tmp/root/scripts" "$tmp/root/build" "$tmp/bin" "$tmp/units" "$tmp/home"
cp "$ROOT/scripts/session-services.sh" "$ROOT/scripts/doctor.sh" "$ROOT/scripts/self-check.sh" "$tmp/root/scripts/"
script=$tmp/root/scripts/session-services.sh
log=$tmp/calls.log
export MINIMAL_SYSTEMD_USER_DIR=$tmp/units HOME=$tmp/home PATH="$tmp/bin:$PATH"
unset XDG_CONFIG_HOME

# systemctl: logs every call; the manager state and unit states come from files.
cat > "$tmp/bin/systemctl" <<MOCK
#!/usr/bin/env bash
printf 'systemctl %s\n' "\$*" >> "$log"
case "\$*" in
    "--user is-system-running") cat "$tmp/manager" 2>/dev/null || echo offline
        [[ \$(cat "$tmp/manager" 2>/dev/null) == running ]] ;;
    "--user is-active "*) unit=\${!#}; state=\$(sed -n "s/^\$unit=//p" "$tmp/states" 2>/dev/null)
        echo "\${state:-inactive}"; [[ \${state:-inactive} == active ]] ;;
    *) exit 0 ;;
esac
MOCK
for tool in pkill setsid dbus-update-activation-environment; do
    printf '#!/bin/sh\nprintf "%s %%s\\n" "$*" >> "%s"\n' "$tool" "$log" > "$tmp/bin/$tool"
done
chmod +x "$tmp/bin/"*

section "units"
out=$(bash "$script" install)
[[ $out == UNITS=written ]] || fail "first install: $out"
for unit in minimal-session.target minimal-polkit.service minimal-usbd.service \
        minimal-clipboard-text.service minimal-clipboard-image.service; do
    [[ -f $tmp/units/$unit ]] || fail "$unit was not written"
done
grep -qx 'Wants=minimal-polkit.service minimal-usbd.service minimal-clipboard-text.service minimal-clipboard-image.service' \
    "$tmp/units/minimal-session.target" || fail "the target must want every helper"
for unit in polkit usbd clipboard-text clipboard-image; do
    file=$tmp/units/minimal-$unit.service
    grep -qx 'Restart=on-failure' "$file" && grep -qx 'PartOf=minimal-session.target' "$file" \
        && grep -qx 'StartLimitBurst=5' "$file" || fail "minimal-$unit.service: restart rules"
    grep -qF "ExecStart=/usr/bin/env bash \"$tmp/root/scripts/session-services.sh\" run-" "$file" \
        || fail "minimal-$unit.service must run this checkout's script: $(grep ExecStart "$file")"
done
grep -qx 'Slice=session.slice' "$tmp/units/minimal-polkit.service" || fail "polkit runs in session.slice"
grep -qx 'Slice=background.slice' "$tmp/units/minimal-clipboard-text.service" || fail "clipboard runs in background.slice"
grep -q 'daemon-reload' "$log" || fail "new units need a daemon-reload"
: > "$log"
[[ $(bash "$script" install) == UNITS=current ]] || fail "a second install must change nothing"
grep -q 'daemon-reload' "$log" && fail "unchanged units must not reload the manager"
if command -v systemd-analyze >/dev/null 2>&1; then
    # Only the unit syntax: the ExecStart paths exist in this test tree.
    if ! verify=$(systemd-analyze --user verify "$tmp/units/minimal-polkit.service" 2>&1 \
            | grep -v -e 'Failed to' -e 'session.slice' -e 'background.slice' -e 'minimal-session.target'); then :; fi
    [[ -z $verify ]] || fail "systemd-analyze: $verify"
fi

section "start with a user manager"
echo running > "$tmp/manager"; : > "$log"
out=$(WAYLAND_DISPLAY=wayland-1 XDG_SESSION_ID=3 HYPRLAND_INSTANCE_SIGNATURE=abc bash "$script" start)
[[ $out == STARTED=systemd ]] || fail "start: $out"
grep -q 'systemctl --user import-environment .*WAYLAND_DISPLAY.*XDG_SESSION_ID.*HYPRLAND_INSTANCE_SIGNATURE' "$log" \
    || fail "the session environment must reach the user manager: $(cat "$log")"
grep -q 'dbus-update-activation-environment --systemd .*WAYLAND_DISPLAY' "$log" || fail "D-Bus activation environment"
grep -q 'systemctl --user reset-failed minimal-polkit.service' "$log" || fail "helpers that gave up start afresh"
grep -q 'systemctl --user restart minimal-session.target' "$log" || fail "the target restarts at login"
grep -q '^setsid' "$log" && fail "with a user manager nothing starts directly"

section "start without a user manager"
echo offline > "$tmp/manager"; : > "$log"
[[ $(bash "$script" start) == STARTED=direct ]] || fail "fallback start"
for arg in run-polkit run-usbd 'run-clipboard text' 'run-clipboard image'; do
    grep -q "^setsid -f .*session-services.sh $arg\$" "$log" || fail "direct start: $arg ($(cat "$log"))"
done

section "status"
echo running > "$tmp/manager"
printf '%s\n' minimal-polkit.service=active minimal-usbd.service=active \
    minimal-clipboard-text.service=active minimal-clipboard-image.service=active > "$tmp/states"
[[ $(bash "$script" status) == "OK "* ]] || fail "all running: $(bash "$script" status)"
sed -i 's/^minimal-usbd.service=active/minimal-usbd.service=failed/' "$tmp/states"
[[ $(bash "$script" status) == "FAIL "*minimal-usbd* ]] || fail "a helper that gave up: $(bash "$script" status)"
rm -f "$tmp/units/minimal-session.target"
[[ $(bash "$script" status) == "NOTE "*minimal-update* ]] || fail "no units yet: $(bash "$script" status)"

section "what the units run"
printf '#!/bin/sh\necho "agent $*"\n' > "$tmp/root/build/minimal-polkit"
printf '#!/bin/sh\necho "usbd $*"\n' > "$tmp/root/build/minimal-usbd"
printf '#!/bin/sh\necho "wl-paste $*"\n' > "$tmp/bin/wl-paste"
printf '#!/bin/sh\n' > "$tmp/bin/cliphist"
chmod +x "$tmp/root/build/"* "$tmp/bin/wl-paste" "$tmp/bin/cliphist"
: > "$log"
[[ $(bash "$script" run-polkit) == "agent " ]] || fail "run-polkit must exec the agent"
grep -qF "pkill -x hyprpolkitagent|polkit-kde-auth|polkit-gnome-au|lxpolkit|mate-polkit" "$log" \
    || fail "other polkit agents are stopped first: $(cat "$log")"
grep -q 'stop hyprpolkitagent.service' "$log" || fail "hyprpolkitagent's unit is stopped"
[[ $(bash "$script" run-usbd) == "usbd --file-manager thunar" ]] || fail "run-usbd"
[[ $(bash "$script" run-clipboard text) == "wl-paste --type text --watch cliphist store" ]] || fail "clipboard text"
[[ $(bash "$script" run-clipboard image) == "wl-paste --type image --watch cliphist store" ]] || fail "clipboard image"
rm "$tmp/root/build/minimal-polkit"
status=0; err=$(bash "$script" run-polkit 2>&1) || status=$?
# No fallback agent exists in the test environment (unless the host has one).
if [[ ! -x /usr/lib/hyprpolkitagent/hyprpolkitagent && ! -x /usr/lib/polkit-kde-authentication-agent-1 ]]; then
    (( status == 1 )) && [[ $err == *"minimal-polkit is missing"*"no polkit agent"* ]] \
        || fail "a missing agent must fail loudly (status $status): $err"
fi

section "doctor"
printf '#!/bin/sh\necho "quickshell 0.3.2"\n' > "$tmp/bin/quickshell"
chmod +x "$tmp/bin/quickshell"
report=$(bash "$tmp/root/scripts/doctor.sh" --stdout 2>&1) || fail "doctor --stdout failed"
for heading in Versions Self-check "Session helpers" "Shell errors" "Shell restarts"; do
    [[ $report == *"===== $heading"* ]] || fail "doctor report lacks $heading"
done
[[ $report != *"$tmp/home"* ]] || fail "the report must shorten home paths"
(cd "$tmp/home" && bash "$tmp/root/scripts/doctor.sh" >/dev/null) || fail "doctor (file)"
ls "$tmp/home"/minimal-report-*.txt >/dev/null 2>&1 || fail "doctor must write its report to ~"

echo "Session helper and doctor tests passed"
