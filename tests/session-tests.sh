#!/usr/bin/env bash
# Session helpers as systemd user services (scripts/session-services.sh),
# minimal-doctor (scripts/doctor.sh) and undoing an update
# (scripts/rollback.sh, with shell-run.sh doing it by itself), against a fake
# systemctl, fake helpers, a fake shell and a throwaway git repository: no
# user manager, desktop or network needed.
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# A copy of the scripts with its own build/ folder, so the helpers it finds
# are the fakes below.
mkdir -p "$tmp/root/scripts" "$tmp/root/build" "$tmp/bin" "$tmp/units" "$tmp/home"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/session-services.sh" "$ROOT/scripts/doctor.sh" "$ROOT/scripts/self-check.sh" "$ROOT/scripts/rollback.sh" "$tmp/root/scripts/"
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
# Never post test cards into the live session's notification center.
printf '#!/bin/sh\necho "notify $*" >> "%s"\n' "$log" > "$tmp/bin/notify-send"
chmod +x "$tmp/bin/"*

section "units"
out=$(bash "$script" install)
[[ $out == UNITS=written ]] || fail "first install: $out"
for unit in minimal-session.target minimal-polkit.service minimal-usbd.service \
        minimal-clipboard-text.service minimal-clipboard-image.service minimal-hypridle.service; do
    [[ -f $tmp/units/$unit ]] || fail "$unit was not written"
done
grep -qx 'Wants=minimal-polkit.service minimal-usbd.service minimal-clipboard-text.service minimal-clipboard-image.service minimal-hypridle.service' \
    "$tmp/units/minimal-session.target" || fail "the target must want every helper"
for unit in polkit usbd clipboard-text clipboard-image hypridle; do
    file=$tmp/units/minimal-$unit.service
    restart=on-failure
    [[ $unit != hypridle ]] || restart=always
    grep -qx "Restart=$restart" "$file" && grep -qx 'PartOf=minimal-session.target' "$file" \
        && grep -qx 'StartLimitBurst=5' "$file" || fail "minimal-$unit.service: restart rules"
    grep -qF "ExecStart=/usr/bin/env bash \"$tmp/root/scripts/session-services.sh\" run-" "$file" \
        || fail "minimal-$unit.service must run this checkout's script: $(grep ExecStart "$file")"
done
grep -qx 'Conflicts=hypridle.service' "$tmp/units/minimal-hypridle.service" \
    && grep -qx 'After=minimal-session.target hypridle.service' "$tmp/units/minimal-hypridle.service" \
    || fail "the Minimal idle unit must not race the vendor hypridle unit"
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
for arg in run-polkit run-usbd run-hypridle 'run-clipboard text' 'run-clipboard image'; do
    grep -q "^setsid -f .*session-services.sh $arg\$" "$log" || fail "direct start: $arg ($(cat "$log"))"
done

section "status"
echo running > "$tmp/manager"
printf '%s\n' minimal-polkit.service=active minimal-usbd.service=active \
    minimal-clipboard-text.service=active minimal-clipboard-image.service=active \
    minimal-hypridle.service=active > "$tmp/states"
[[ $(bash "$script" status) == "OK "* ]] || fail "all running: $(bash "$script" status)"
sed -i 's/^minimal-usbd.service=active/minimal-usbd.service=failed/' "$tmp/states"
[[ $(bash "$script" status) == "FAIL "*minimal-usbd* ]] || fail "a helper that gave up: $(bash "$script" status)"
rm -f "$tmp/units/minimal-session.target"
[[ $(bash "$script" status) == "NOTE "*minimal-update* ]] || fail "no units yet: $(bash "$script" status)"

section "what the units run"
printf '#!/bin/sh\necho "$*"\n' > "$tmp/root/build/minimal-native"
printf '#!/bin/sh\necho "wl-paste $*"\n' > "$tmp/bin/wl-paste"
printf '#!/bin/sh\necho hypridle\n' > "$tmp/bin/hypridle"
printf '#!/bin/sh\n' > "$tmp/bin/cliphist"
chmod +x "$tmp/root/build/"* "$tmp/bin/wl-paste" "$tmp/bin/hypridle" "$tmp/bin/cliphist"
: > "$log"
[[ $(bash "$script" run-polkit) == "polkit" ]] || fail "run-polkit must exec the agent"
grep -qF "pkill -x hyprpolkitagent|polkit-kde-auth|polkit-gnome-au|lxpolkit|mate-polkit" "$log" \
    || fail "other polkit agents are stopped first: $(cat "$log")"
grep -q 'stop hyprpolkitagent.service' "$log" || fail "hyprpolkitagent's unit is stopped"
[[ $(bash "$script" run-usbd) == "usbd --file-manager thunar" ]] || fail "run-usbd"
[[ $(bash "$script" run-hypridle) == "hypridle" ]] || fail "run-hypridle must exec the idle manager"
[[ $(bash "$script" run-clipboard text) == "wl-paste --type text --watch cliphist store" ]] || fail "clipboard text"
[[ $(bash "$script" run-clipboard image) == "wl-paste --type image --watch cliphist store" ]] || fail "clipboard image"
rm "$tmp/root/build/minimal-native"
status=0; err=$(bash "$script" run-polkit 2>&1) || status=$?
# No fallback agent exists in the test environment (unless the host has one).
if [[ ! -x /usr/lib/hyprpolkitagent/hyprpolkitagent && ! -x /usr/lib/polkit-kde-authentication-agent-1 ]]; then
    (( status == 1 )) && [[ $err == *"minimal-native is missing"*"no polkit agent"* ]] \
        || fail "a missing agent must fail loudly (status $status): $err"
fi

section "stop"
echo running > "$tmp/manager"; : > "$log"
bash "$script" stop
grep -q 'stop minimal-session.target' "$log" || fail "stop must stop the session target: $(cat "$log")"
# Minimal masked the vendor agent at install/start; an explicit stop must
# undo that, or hyprpolkitagent stays masked for other sessions forever.
grep -q 'unmask hyprpolkitagent.service' "$log" || fail "stop must unmask hyprpolkitagent.service: $(cat "$log")"

section "doctor"
printf '#!/bin/sh\necho "self-check args $*"\n' > "$tmp/root/scripts/self-check.sh"
printf '#!/bin/sh\necho "quickshell 0.3.2"\n' > "$tmp/bin/quickshell"
chmod +x "$tmp/bin/quickshell"
report=$(bash "$tmp/root/scripts/doctor.sh" --stdout 2>&1) || fail "doctor --stdout failed"
[[ $report == *"self-check args --passive"* ]] || fail "doctor must not perform captures"
for heading in Versions Self-check "Session helpers" "Shell errors" "Shell restarts"; do
    [[ $report == *"===== $heading"* ]] || fail "doctor report lacks $heading"
done
[[ $report != *"$tmp/home"* ]] || fail "the report must shorten home paths"
(cd "$tmp/home" && bash "$tmp/root/scripts/doctor.sh" >/dev/null) || fail "doctor (file)"
ls "$tmp/home"/minimal-report-*.txt >/dev/null 2>&1 || fail "doctor must write its report to ~"

section "rollback: record, status, undo"
repo=$tmp/repo
mkdir -p "$repo/scripts" "$repo/build" "$repo/picker"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/rollback.sh" "$ROOT/scripts/shell-run.sh" "$repo/scripts/"
export XDG_STATE_HOME=$tmp/state
rb() { bash "$repo/scripts/rollback.sh" "$@"; }
(
    cd "$repo"
    git init -q -b main . && git config user.email t@t && git config user.name t
    printf 'build/\n' > .gitignore
    echo '{"layout":"a"}' > picker/config.json
    echo 1 > version && git add -A && git commit -qm A
    echo 2 > version && git commit -qam B
)
A=$(git -C "$repo" rev-parse HEAD~1) B=$(git -C "$repo" rev-parse HEAD)
echo A-bin > "$repo/build/minimal-native"
[[ $(rb status) == NONE ]] || fail "nothing recorded yet"
rb pending && fail "nothing recorded: no pending update"
[[ $(rb record "$A") == "RECORDED ${A:0:7} "* ]] || fail "record"
echo B-bin > "$repo/build/minimal-native"   # install.sh rebuilt it
rb pending || fail "a recorded update is pending until confirmed"
[[ $(rb status) == "AVAILABLE back to ${A:0:7} "* ]] || fail "status: $(rb status)"
status=0; rb record nosuchcommit 2>/dev/null || status=$?
(( status == 1 )) || fail "an unknown commit must not be recorded"
rb pending || fail "a failed record must keep the earlier one"
rb confirm
rb pending && fail "a confirmed update is not pending"
[[ $(rb status) == AVAILABLE* ]] || fail "a confirmed update can still be rolled back by hand"
echo local > "$repo/version"                # a local edit
echo '{"number_of_pictures":3}' > "$repo/picker/config.json"
out=$(rb shell) || fail "rollback: $out"
[[ $out == *"local changes set aside"* && $out == *"ROLLED_BACK on main from ${B:0:7} to ${A:0:7}"* ]] || fail "rollback output: $out"
[[ $(git -C "$repo" rev-parse HEAD) == "$A" && $(cat "$repo/version") == 1 ]] || fail "the checkout must be back at A"
[[ $(cat "$repo/build/minimal-native") == A-bin ]] || fail "the binaries must be back"
[[ -x $repo/build/minimal-native ]] || fail "restored binaries stay executable"
grep -q "minimal rollback" < <(git -C "$repo" stash list) || fail "local edits must be stashed, not lost"
[[ $(cat "$repo/picker/config.json") == '{"number_of_pictures":3}' ]] || fail "the picker settings survive"
[[ $(rb held) == "$B" ]] || fail "the version left must be held"
[[ $(rb status) == NONE ]] || fail "one step back only"
status=0; rb shell >/dev/null 2>&1 || status=$?
(( status == 1 )) || fail "a second rollback has nothing to go back to"
rb release; [[ -z $(rb held) ]] || fail "release forgets the held version"

section "shell-run: an update whose shell will not start is undone"
# The service tests only log detached starts. The supervisor must execute
# the fake shell in a real process group and observe its exit status.
rm -- "$tmp/bin/setsid"
git -C "$repo" stash drop -q
git -C "$repo" reset -q --hard "$B"
echo A-bin > "$repo/build/minimal-native"
rb record "$A" >/dev/null
echo B-bin > "$repo/build/minimal-native"
# Use a private display and compositor inventory even inside a live login.
export WAYLAND_DISPLAY=wayland-test
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/bin/sh
[ "$*" = "-j instances" ] || exit 1
echo '[{"instance":"sig","wl_socket":"wayland-test"}]'
MOCK
chmod +x "$tmp/bin/hyprctl"
mkdir -p "$tmp/run/hypr/sig"
python3 -c "import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])" "$tmp/run/hypr/sig/.socket.sock"
cat > "$tmp/bin/fakeshell" <<MOCK
#!/usr/bin/env bash
echo "start \$* \$(git -C "$repo" rev-parse --short HEAD)" >> "$log"
code=\$(head -n 1 "$tmp/codes"); sed -i 1d "$tmp/codes"
[[ \${code:-0} == slow ]] && { sleep 2; code=0; }
exit "\${code:-0}"
MOCK
printf '#!/bin/sh\necho "notify $*" >> "%s"\n' "$log" > "$tmp/bin/notify-send"
chmod +x "$tmp/bin/fakeshell" "$tmp/bin/notify-send"
: > "$log"; printf '1\n1\n1\n1\n0\n' > "$tmp/codes"
XDG_RUNTIME_DIR=$tmp/run HYPRLAND_INSTANCE_SIGNATURE=sig MINIMAL_QUICKSHELL=$tmp/bin/fakeshell \
    MINIMAL_SHELL_RESTART_DELAY=0 timeout 30 bash "$repo/scripts/shell-run.sh" || fail "supervisor: $(cat "$log")"
[[ $(git -C "$repo" rev-parse HEAD) == "$A" ]] || fail "the update must be undone: $(cat "$log")"
grep -q -- "-p $repo ${A:0:7}\$" \
    < <(grep '^start' "$log" | tail -n 1) || fail "the shell restarts on the old version: $(cat "$log")"
grep -q '/safe' "$log" && fail "an undone update needs no safe mode"
grep -q 'notify .*Update undone' "$log" || fail "the undo must be announced"
grep -q 'ROLLED_BACK' "$XDG_STATE_HOME/minimal/shell-restarts.log" || fail "the undo must be logged"

section "shell-run: a new version that keeps running is confirmed"
git -C "$repo" reset -q --hard "$B"
rb record "$A" >/dev/null
: > "$log"; printf 'slow\n' > "$tmp/codes"
XDG_RUNTIME_DIR=$tmp/run HYPRLAND_INSTANCE_SIGNATURE=sig MINIMAL_QUICKSHELL=$tmp/bin/fakeshell \
    MINIMAL_SHELL_RESTART_DELAY=0 MINIMAL_SHELL_CONFIRM_AFTER=0.5 timeout 30 bash "$repo/scripts/shell-run.sh"
rb pending && fail "a shell that ran past the wait confirms the update"
[[ $(git -C "$repo" rev-parse HEAD) == "$B" ]] || fail "a confirmed update stays"

echo "Session helper, doctor and rollback tests passed"
