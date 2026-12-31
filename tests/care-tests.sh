#!/usr/bin/env bash
# Everyday care against mock systemctl, timedatectl, df, sudo, notify-send,
# xdg-open and quickshell: the package cache, clock and memory guard are set
# up only where missing, default apps never replace a user's choice, the
# shell comes back after a crash but not after a deliberate stop, and the
# "Open" notification opens only when its button is pressed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/config" "$tmp/data/applications" "$tmp/state" "$tmp/run/hypr/sig"
# The host's tools, but never gnome-keyring: the first checks run on a machine
# where it is missing, even if the developer has it installed.
mkdir -p "$tmp/hostbin"
for dir in /usr/bin /bin; do
    for tool in "$dir"/*; do
        name=${tool##*/}
        [[ $name == gnome-keyring-* ]] && continue
        [[ -e $tmp/hostbin/$name || -L $tmp/hostbin/$name ]] || ln -s "$tool" "$tmp/hostbin/$name"
    done
done
export MOCK_LOG=$tmp/log MOCK_DIR=$tmp HOME=$tmp/home XDG_CONFIG_HOME=$tmp/config \
    XDG_DATA_HOME=$tmp/none XDG_DATA_DIRS=$tmp/data XDG_STATE_HOME=$tmp/state \
    XDG_RUNTIME_DIR=$tmp/run PATH="$tmp/bin:$tmp/hostbin" \
    MINIMAL_EARLYOOM_DROPIN=$tmp/earlyoom.d/minimal.conf MINIMAL_SDDM_PAM=$tmp/sddm.pam
: > "$MOCK_LOG"
# Never post test cards into the live session's notification center.
cat > "$tmp/bin/notify-send" <<'MOCK'
#!/usr/bin/env bash
printf 'notify-send %s\n' "$*" >> "${MOCK_LOG:-/dev/null}"
MOCK
chmod +x "$tmp/bin/notify-send"

# --- system-care.sh ---------------------------------------------------------------
section "system care: sets up only what is missing"
# Unit states live in files: $tmp/enabled and $tmp/active list unit names.
cat > "$tmp/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
echo "systemctl $*" >> "$MOCK_LOG"
args=("$@"); last=${args[-1]}
case $1 in
    cat) [[ -f $MOCK_DIR/has-$2 ]] ;;
    is-enabled) grep -qx -- "$last" "$MOCK_DIR/enabled" 2>/dev/null ;;
    is-active) grep -qx -- "$last" "$MOCK_DIR/active" 2>/dev/null ;;
    enable) echo "$last" >> "$MOCK_DIR/enabled"; echo "$last" >> "$MOCK_DIR/active" ;;
    *) exit 0 ;;
esac
MOCK
cat > "$tmp/bin/pacman" <<'MOCK'
#!/usr/bin/env bash
[[ $1 == -Qq && $# == 2 ]] || exit 2
[[ -f "$MOCK_DIR/package-$2" ]]
MOCK
cat > "$tmp/bin/busctl" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
    '--user list') exit 0 ;;
    *'ReadAlias s default'*)
        if [[ -f "$MOCK_DIR/default-collection" ]]; then
            echo 'o /org/freedesktop/secrets/collection/login'
        else
            echo 'o /'
        fi
        ;;
    *'org.freedesktop.Secret.Collection Locked'*)
        [[ -f "$MOCK_DIR/default-collection-locked" ]] && echo 'b true' || echo 'b false'
        ;;
    '--user status org.freedesktop.secrets') [[ -f "$MOCK_DIR/secrets-running" ]] ;;
    '--user status org.freedesktop.portal.Desktop') [[ -f "$MOCK_DIR/portal-running" ]] ;;
    '--user --activatable list')
        [[ -f "$MOCK_DIR/secrets-activatable" ]] && echo 'org.freedesktop.secrets  - - - - - -'
        [[ -f "$MOCK_DIR/portal-activatable" ]] && echo 'org.freedesktop.portal.Desktop  - - - - - -'
        exit 0
        ;;
    *) exit 2 ;;
esac
MOCK
cat > "$tmp/bin/sudo" <<'MOCK'
#!/usr/bin/env bash
echo "sudo $*" >> "$MOCK_LOG"
exec "$@"
MOCK
cat > "$tmp/bin/timedatectl" <<'MOCK'
#!/usr/bin/env bash
echo "timedatectl $*" >> "$MOCK_LOG"
case "$*" in
    "show -p NTP --value") cat "$MOCK_DIR/ntp" ;;
    "show -p NTPSynchronized --value") cat "$MOCK_DIR/synced" ;;
    "show -p CanNTP --value") echo yes ;;
    "set-ntp true") echo yes > "$MOCK_DIR/ntp" ;;
esac
MOCK
cat > "$tmp/bin/df" <<'MOCK'
#!/bin/sh
echo '     Avail      1B-blocks'
cat "$MOCK_DIR/df"
MOCK
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/earlyoom"
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/pgrep"
chmod +x "$tmp/bin/"*
: > "$tmp/has-paccache.timer"
echo no > "$tmp/ntp"; echo no > "$tmp/synced"
: > "$tmp/enabled"; : > "$tmp/active"
# 32 GB eMMC with 2.5 GiB left: below its 3.2 GiB threshold.
echo '2684354560 34359738368' > "$tmp/df"

out=$(bash "$ROOT/scripts/system-care.sh" check)
[[ $out == *'FAIL the package cache is never cleaned: paccache.timer is off'* ]] || fail "cache off: $out"
[[ $out == *'FAIL only 2.5 GiB free on / of 32 GiB'* ]] || fail "low disk: $out"
[[ $out == *'FAIL network time sync is off'* ]] || fail "clock off: $out"
[[ $out == *'FAIL no low-memory guard'* ]] || fail "no guard: $out"
[[ $out == *'FAIL no keyring'* ]] || fail "no keyring: $out"
[[ $out == *'FAIL desktop portal packages missing:'* ]] || fail "missing portals: $out"

out=$(bash "$ROOT/scripts/system-care.sh" apply)
[[ $out == *'OK package cache trimmed weekly'* && $out == *'OK network time sync turned on'* \
    && $out == *'OK earlyoom guards memory'* ]] || fail "apply: $out"
grep -qx 'paccache.timer' "$tmp/enabled" || fail "paccache.timer must be enabled"
grep -q 'sudo timedatectl set-ntp true' "$MOCK_LOG" || fail "time sync must be turned on"
grep -q -- "--avoid '^(Hyprland|quickshell|hyprlock" "$MINIMAL_EARLYOOM_DROPIN" \
    || fail "earlyoom must never pick the desktop itself"
grep -q -- "--prefer '^(Web Content|Isolated Web Co" "$MINIMAL_EARLYOOM_DROPIN" \
    || fail "earlyoom must prefer browser tabs"
grep -q '^ExecStart=$' "$MINIMAL_EARLYOOM_DROPIN" || fail "the drop-in must reset ExecStart"
grep -qx 'earlyoom.service' "$tmp/enabled" || fail "earlyoom must be enabled"

# Second run: nothing is rewritten or re-enabled.
: > "$MOCK_LOG"
bash "$ROOT/scripts/system-care.sh" apply >/dev/null
grep -q 'install -D' "$MOCK_LOG" && fail "an unchanged drop-in must not be rewritten"
grep -q 'enable --now paccache.timer' "$MOCK_LOG" && fail "an enabled timer must be left alone"
grep -q 'set-ntp' "$MOCK_LOG" && fail "time sync already on must be left alone"

echo yes > "$tmp/synced"
echo '64424509440 128849018880' > "$tmp/df"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/gnome-keyring-daemon"; chmod +x "$tmp/bin/gnome-keyring-daemon"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/secret-tool"; chmod +x "$tmp/bin/secret-tool"
for package in xdg-desktop-portal xdg-desktop-portal-hyprland xdg-desktop-portal-gtk; do
    : > "$tmp/package-$package"
done
: > "$tmp/secrets-activatable"; : > "$tmp/portal-activatable"
out=$(bash "$ROOT/scripts/system-care.sh" check)
[[ $out == *'OK old packages are cleaned'* ]] || fail "healthy cache check: $out"
[[ $out == *'OK 60 GiB free on / of 120 GiB'* ]] || fail "healthy disk check: $out"
[[ $out == *'OK the clock is synced'* && $out == *'OK low-memory guard: earlyoom'* ]] || fail "healthy services: $out"
[[ $out == *'NOTE Secret Service is D-Bus-activatable'* ]] || fail "keyring activation check: $out"
[[ $out == *'OK XDG Desktop Portal and Hyprland/GTK backends are installed'* ]] || fail "portal packages: $out"
[[ $out == *'OK XDG Desktop Portal is registered for D-Bus activation'* ]] || fail "portal activation: $out"
[[ $out != *FAIL* ]] || fail "a healthy system must not fail: $out"
: > "$tmp/secrets-running"; : > "$tmp/portal-running"
out=$(bash "$ROOT/scripts/system-care.sh" check)
[[ $out == *'NOTE no default keyring collection exists yet'* ]] || fail "fresh keyring without saved secrets: $out"
: > "$tmp/default-collection"
out=$(bash "$ROOT/scripts/system-care.sh" check)
[[ $out == *'OK Secret Service is running on the user session bus'* ]] || fail "active Secret Service: $out"
[[ $out == *'OK the default keyring collection is unlocked'* ]] || fail "unlocked keyring: $out"
[[ $out == *'OK XDG Desktop Portal is running on the user session bus'* ]] || fail "active portal: $out"
: > "$tmp/default-collection-locked"
out=$(bash "$ROOT/scripts/system-care.sh" check)
[[ $out == *'FAIL the default keyring collection is locked'* ]] || fail "locked keyring diagnostic: $out"
rm -f "$tmp/default-collection" "$tmp/default-collection-locked" "$tmp/secrets-running" "$tmp/portal-running"
rm -f "$tmp/secrets-activatable"
out=$(bash "$ROOT/scripts/system-care.sh" check)
[[ $out == *'FAIL Secret Service is neither running nor D-Bus-activatable'* ]] || fail "missing Secret Service activation: $out"
: > "$tmp/secrets-activatable"
rm -f "$tmp/portal-activatable"
out=$(bash "$ROOT/scripts/system-care.sh" check)
[[ $out == *'FAIL XDG Desktop Portal has no running or activatable session-bus service'* ]] || fail "missing portal activation: $out"
: > "$tmp/portal-activatable"
# SDDM's PAM file unlocks the keyring: missing lines are added once, and an
# Arch file that already has them is left byte for byte alone.
printf '#%%PAM-1.0\nauth include system-login\nsession include system-login\n' > "$tmp/sddm.pam"
[[ $(bash "$ROOT/scripts/system-care.sh" check) == *'FAIL the login does not unlock the keyring'* ]] \
    || fail "a PAM file without the keyring must fail the check"
: > "$MOCK_LOG"
grep -q 'OK the login password now unlocks the keyring' \
    < <(bash "$ROOT/scripts/system-care.sh" apply) || fail "keyring PAM not added"
grep -q "sudo install -m 0644 .* $tmp/sddm.pam" "$MOCK_LOG" || fail "the PAM file must be written with sudo"
grep -qx -- '-auth       optional    pam_gnome_keyring.so' "$tmp/sddm.pam" \
    && grep -qx -- '-session    optional    pam_gnome_keyring.so auto_start' "$tmp/sddm.pam" \
    && grep -qx 'auth include system-login' "$tmp/sddm.pam" || fail "PAM lines: $(cat "$tmp/sddm.pam")"
cp "$tmp/sddm.pam" "$tmp/sddm.before"
grep -q 'OK the login password unlocks the keyring' \
    < <(bash "$ROOT/scripts/system-care.sh" apply) || fail "second apply"
cmp -s "$tmp/sddm.pam" "$tmp/sddm.before" || fail "a second apply must not add the lines again"
[[ $(bash "$ROOT/scripts/system-care.sh" check) == *'NOTE Secret Service is D-Bus-activatable'* ]] || fail "keyring check after apply"
# A big disk warns at 10 GiB, not at 10%.
echo '21474836480 1000204886016' > "$tmp/df"
[[ $(bash "$ROOT/scripts/system-care.sh" check) == *'OK 20 GiB free on /'* ]] || fail "big disk threshold"

section "system care: an existing setup is respected"
: > "$MOCK_LOG"; rm -f "$MINIMAL_EARLYOOM_DROPIN"
echo no > "$tmp/ntp"; echo chronyd.service > "$tmp/enabled"; echo nohang-desktop.service > "$tmp/active"
out=$(bash "$ROOT/scripts/system-care.sh" apply)
[[ $out == *'OK chronyd keeps the clock'* && $out == *'OK nohang-desktop guards memory'* ]] || fail "respect: $out"
grep -q 'set-ntp' "$MOCK_LOG" && fail "chronyd must be left in charge of the clock"
[[ -e $MINIMAL_EARLYOOM_DROPIN ]] && fail "earlyoom must not be added next to nohang"
true

# --- default-apps.sh --------------------------------------------------------------
section "default apps: fill gaps, keep choices"
for app in org.xfce.ristretto.desktop mpv.desktop xarchiver.desktop thunar.desktop; do
    : > "$tmp/data/applications/$app"
done
printf '[Added Associations]\nimage/png=gimp.desktop;\n\n[Default Applications]\nimage/png=gimp.desktop;\ntext/plain=codium.desktop;\n' \
    > "$XDG_CONFIG_HOME/mimeapps.list"
bash "$ROOT/scripts/default-apps.sh" apply
list=$XDG_CONFIG_HOME/mimeapps.list
grep -qx 'image/png=gimp.desktop;' "$list" || fail "a user's picture viewer must be kept"
grep -q '^image/png=org.xfce' "$list" && fail "image/png must not get a second default"
grep -qx 'image/jpeg=org.xfce.ristretto.desktop;' "$list" || fail "jpeg default missing"
grep -qx 'video/mp4=mpv.desktop;' "$list" || fail "video default missing"
grep -qx 'application/zip=xarchiver.desktop;' "$list" || fail "zip default missing"
grep -qx 'inode/directory=thunar.desktop;' "$list" || fail "folder default missing"
grep -qx 'text/plain=codium.desktop;' "$list" || fail "unrelated defaults must stay"
[[ $(grep -c '^\[Default Applications\]' "$list") == 1 ]] || fail "one Default Applications section"
# The new lines land inside [Default Applications], not [Added Associations].
awk '/^\[Added Associations\]/{a=1;next} /^\[/{a=0} a && /ristretto/{exit 1}' "$list" \
    || fail "defaults written into the wrong section"
before=$(cat "$list")
bash "$ROOT/scripts/default-apps.sh" apply
[[ $(cat "$list") == "$before" ]] || fail "default-apps must be idempotent"
# A fresh account without the file.
rm -f "$list"
bash "$ROOT/scripts/default-apps.sh" apply
[[ $(head -n 1 "$list") == '[Default Applications]' ]] || fail "new mimeapps.list needs the section"
grep -qx 'image/png=org.xfce.ristretto.desktop;' "$list" || fail "fresh picture default"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/xdg-open"; chmod +x "$tmp/bin/xdg-open"
out=$(bash "$ROOT/scripts/default-apps.sh" check)
[[ $out == *'OK xdg-open is installed'* && $out == *'OK pictures open with org.xfce.ristretto.desktop'* \
    && $out == *'OK zip files open with xarchiver.desktop'* ]] || fail "default apps check: $out"

section "default apps: every everyday type, and scripts run"
rm -f "$list"
for app in org.xfce.mousepad.desktop brave-browser.desktop; do
    : > "$tmp/data/applications/$app"
done
mkdir -p "$XDG_CONFIG_HOME/minimal/scripts"
ln -sf "$ROOT/scripts/run-file.sh" "$XDG_CONFIG_HOME/minimal/scripts/run-file.sh"
printf '[Default Applications]\napplication/x-shellscript=org.xfce.mousepad.desktop;\n' > "$list"
# As on an account from before scripts ran: nothing taken over yet.
rm -f "$XDG_STATE_HOME/minimal/default-apps-claimed"
bash "$ROOT/scripts/default-apps.sh" apply
for want in audio/flac=mpv.desktop application/pdf=brave-browser.desktop \
        text/plain=org.xfce.mousepad.desktop x-scheme-handler/https=brave-browser.desktop \
        application/x-shellscript=minimal-run.desktop application/vnd.appimage=minimal-run.desktop; do
    grep -qx "$want;" "$list" || fail "missing default $want"
done
[[ $(grep -c '^application/x-shellscript=' "$list") == 1 ]] || fail "scripts must have one default"
runner=${XDG_DATA_HOME:-$HOME/.local/share}/applications/minimal-run.desktop
grep -qx "Exec=bash \"$XDG_CONFIG_HOME/minimal/scripts/run-file.sh\" %f" "$runner" \
    || fail "the Run entry must call run-file.sh: $(cat "$runner" 2>/dev/null)"
grep -qx 'NoDisplay=true' "$runner" || fail "the Run entry must stay out of the launcher"
# Taken over once: an editor chosen afterwards stays the default.
sed -i 's|^application/x-shellscript=.*|application/x-shellscript=org.xfce.mousepad.desktop;|' "$list"
bash "$ROOT/scripts/default-apps.sh" apply
grep -qx 'application/x-shellscript=org.xfce.mousepad.desktop;' "$list" \
    || fail "a script default chosen after the takeover must be kept"
before=$(cat "$list")
bash "$ROOT/scripts/default-apps.sh" apply
[[ $(cat "$list") == "$before" ]] || fail "default-apps must stay idempotent"

section "default apps: Thunar opens a terminal here with foot"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/thunar"; chmod +x "$tmp/bin/thunar"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/foot"; chmod +x "$tmp/bin/foot"
uca=$XDG_CONFIG_HOME/Thunar/uca.xml
bash "$ROOT/scripts/default-apps.sh" apply
grep -q '<command>foot --working-directory=%f</command>' "$uca" || fail "a missing uca.xml needs the terminal action"
printf '<actions>\n<action>\n\t<name>Mine</name>\n\t<command>gimp %%f</command>\n</action>\n<action>\n\t<command>exo-open --working-directory %%f --launch TerminalEmulator</command>\n</action>\n</actions>\n' > "$uca"
bash "$ROOT/scripts/default-apps.sh" apply
grep -q '<command>foot --working-directory=%f</command>' "$uca" || fail "the stock terminal action must open foot"
grep -q '<command>gimp %f</command>' "$uca" || fail "the user's own actions must stay"
grep -q TerminalEmulator "$uca" && fail "the broken exo-open action must be gone"
true

section "Thunar custom actions are safe to reapply"
printf '\n[Added Associations]\ntext/x-shellscript=foot.desktop;\n' >> "$list"
before=$(cat "$uca")
bash "$ROOT/scripts/default-apps.sh" thunar
grep -qxF 'text/x-shellscript=minimal-run.desktop;foot.desktop;' "$list" || fail "bare foot listed before Run"
[[ $(cat "$uca") == "$before" ]] || fail "duplicate Thunar actions"
grep -Fq '/run-file.sh" %f</command>' "$uca" || fail "missing script action"
grep -Fq '/drive-manager.sh" %f</command>' "$uca" || fail "missing drive action"
grep -qx 'application/x-shellscript=org.xfce.mousepad.desktop;' "$list" || fail "lost custom opener"
python3 - "$uca" <<'PYXML'
import sys
import xml.etree.ElementTree as ET

actions = {a.findtext('name'): a for a in ET.parse(sys.argv[1]).getroot()}
run = actions['Run in Terminal']
assert run.findtext('range') == '1' and '*.sh' in run.findtext('patterns').split(';')
assert run.find('directories') is None
assert actions['Manage & Format Drives…'].find('directories') is not None
PYXML

section "drive manager only opens the chooser on ordinary folders"
printf '#!/bin/sh\nprintf "%%s\\n" "$#" "$@" > "$MOCK_DIR/disks"\n' > "$tmp/bin/gnome-disks"
printf '#!/bin/sh\necho "/ /dev/sda2"\n' > "$tmp/bin/findmnt"
chmod +x "$tmp/bin/gnome-disks" "$tmp/bin/findmnt"
bash "$ROOT/scripts/drive-manager.sh" "$HOME"
[[ $(cat "$tmp/disks") == 0 ]] || fail "must never preselect a system disk"
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/findmnt"
bash "$ROOT/scripts/drive-manager.sh" "$HOME"
[[ $(cat "$tmp/disks") == 0 ]] || fail "findmnt failure must open the chooser"
rm "$tmp/bin/gnome-disks" "$tmp/bin/findmnt"

section "run-file: scripts run in a terminal that stays open, AppImages start"
script_dir="$tmp/run dir"
mkdir -p "$script_dir"
printf 'echo "ran in $(pwd)"\nexit 4\n' > "$script_dir/no exec.sh"
status=0
out=$(printf '\n' | bash "$ROOT/scripts/run-file.sh" --inside "$script_dir/no exec.sh" 2>&1) || status=$?
[[ $status == 4 && $out == *"ran in $script_dir"* && $out == *'Exited with status 4'* ]] \
    || fail "run-file --inside: status $status, $out"
win_script="$script_dir/Windows & spaces.sh"
printf '\357\273\277#!/usr/bin/env bash\r\nread -r name\r\necho "hello $name from $0"\r\nexit 7\r\n' > "$win_script"
chmod +x "$win_script"
cp "$win_script" "$tmp/original-script"
status=0
out=$(printf 'test\n\n' | bash "$ROOT/scripts/run-file.sh" --inside "$win_script" 2>&1) || status=$?
[[ $status == 7 && $out == *"hello test from $win_script"* ]] || fail "Windows script failed: $out"
cmp "$win_script" "$tmp/original-script" || fail "launcher changed the script"
printf '#!/bin/sh\necho "$@" > "%s/foot-args"\n' "$tmp" > "$tmp/bin/foot"
chmod +x "$tmp/bin/foot"
bash "$ROOT/scripts/run-file.sh" "file://${script_dir// /%20}/no%20exec.sh" \
    || fail "run-file must hand a script to the terminal"
[[ $(cat "$tmp/foot-args") == "--app-id=minimal-run --title=no exec.sh -- bash "*"/run-file.sh --inside $script_dir/no exec.sh" ]] \
    || fail "run-file terminal arguments: $(cat "$tmp/foot-args")"
printf '#!/bin/sh\ntouch "%s/appimage-ran"\n' "$tmp" > "$script_dir/Tool.AppImage"
bash "$ROOT/scripts/run-file.sh" "$script_dir/Tool.AppImage" || fail "run-file must start an AppImage"
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -e $tmp/appimage-ran ]] && break; sleep 0.1; done
[[ -e $tmp/appimage-ran && -x $script_dir/Tool.AppImage ]] || fail "the AppImage did not start"
bash "$ROOT/scripts/run-file.sh" "$tmp/missing.sh" >/dev/null 2>&1 && fail "a missing file must fail"
true

section "default apps: VSCodium keeps logins in the keyring"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/codium"; chmod +x "$tmp/bin/codium"
argv=$HOME/.vscode-oss/argv.json
bash "$ROOT/scripts/default-apps.sh" apply
grep -q '"password-store": "gnome-libsecret"' "$argv" || fail "argv.json must be created"
printf '// comment\n{\n\t// "disable-hardware-acceleration": true,\n\t"enable-crash-reporter": false\n}\n' > "$argv"
bash "$ROOT/scripts/default-apps.sh" apply
grep -q '"password-store": "gnome-libsecret",' "$argv" || fail "password-store must be inserted"
grep -q '"enable-crash-reporter": false' "$argv" || fail "existing keys must stay"
printf '{\n\t"password-store": "basic"\n}\n' > "$argv"
bash "$ROOT/scripts/default-apps.sh" apply
grep -q '"basic"' "$argv" && ! grep -q gnome-libsecret "$argv" || fail "a chosen store must be kept"

# --- shell-run.sh -----------------------------------------------------------------
section "shell supervisor: restarts after a crash, not after a stop"
# The fake shell exits with the next code from $tmp/codes and records its args.
cat > "$tmp/bin/fakeshell" <<'MOCK'
#!/usr/bin/env bash
echo "start $*" >> "$MOCK_LOG"
echo "${HYPRLAND_INSTANCE_SIGNATURE:-}" >> "$MOCK_DIR/signatures"
printf '%s\n' "${MALLOC_CONF-unset}" > "$MOCK_DIR/allocator"
[[ -n ${MINIMAL_SAFE_REASON:-} ]] && echo "reason $MINIMAL_SAFE_REASON (root $MINIMAL_SAFE_ROOT)" >> "$MOCK_LOG"
code=$(head -n 1 "$MOCK_DIR/codes"); sed -i 1d "$MOCK_DIR/codes"
exit "${code:-0}"
MOCK
printf '#!/usr/bin/env bash\necho "notify $*" >> "$MOCK_LOG"\n' > "$tmp/bin/notify-send"
chmod +x "$tmp/bin/fakeshell" "$tmp/bin/notify-send"
python3 -c "import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])" "$tmp/run/hypr/sig/.socket.sock"
export MINIMAL_QUICKSHELL=$tmp/bin/fakeshell MINIMAL_SHELL_RESTART_DELAY=0 HYPRLAND_INSTANCE_SIGNATURE=sig
unset WAYLAND_DISPLAY
run_shell() { timeout 20 bash "$ROOT/scripts/shell-run.sh"; }

: > "$MOCK_LOG"; printf '1\n134\n0\n' > "$tmp/codes"
run_shell || fail "a shell that ends cleanly must end the supervisor cleanly"
[[ $(grep -c '^start' "$MOCK_LOG") == 3 ]] || fail "two failures must restart twice: $(cat "$MOCK_LOG")"
grep -q -- "^start -n -p $ROOT\$" "$MOCK_LOG" || fail "the shell must start with -n -p <checkout>"
[[ $(grep -c 'restarted after exit' "$XDG_STATE_HOME/minimal/shell-restarts.log") == 2 ]] \
    || fail "restarts must be logged"

(
    unset MALLOC_CONF
    run_shell
    grep -q 'max_background_threads:1' "$MOCK_DIR/allocator" || fail "missing shell allocation policy"
    grep -q 'tcache_max:4096' "$MOCK_DIR/allocator" || fail "missing thread cache bound"
    [[ ! -v MALLOC_CONF ]] || fail "allocator policy escaped the shell"
    MALLOC_CONF=narenas:4 run_shell
    [[ $(cat "$MOCK_DIR/allocator") == narenas:4 ]] || fail "custom allocator settings lost"
    MALLOC_CONF='' run_shell
    [[ $(cat "$MOCK_DIR/allocator") == "" ]] || fail "explicit opt-out lost"
)

for code in 143 130 129; do
    : > "$MOCK_LOG"; printf '%s\n1\n' "$code" > "$tmp/codes"
    run_shell || fail "exit $code is deliberate"
    [[ $(grep -c '^start' "$MOCK_LOG") == 1 ]] || fail "exit $code must not restart"
done

: > "$MOCK_LOG"; printf '1\n1\n1\n1\n1\n1\n' > "$tmp/codes"
# A crash loop (three restarts within two minutes) starts safe mode; its
# "Try again" (a clean exit) gives the real shell a fresh start.
: > "$MOCK_LOG"; printf '1\n1\n1\n1\n0\n0\n' > "$tmp/codes"
run_shell || fail "after Try again, a clean exit ends the supervisor cleanly"
grep -q -- "^start -n -p $ROOT/safe\$" \
    < <(grep '^start' "$MOCK_LOG" | sed -n 5p) \
    || fail "safe mode must start after the fourth failure: $(cat "$MOCK_LOG")"
grep -q "^reason It stopped 4 times within two minutes (last exit code 1). (root $ROOT)\$" "$MOCK_LOG" \
    || fail "safe mode needs the reason and the checkout: $(cat "$MOCK_LOG")"
grep -q -- "^start -n -p $ROOT\$" \
    < <(grep '^start' "$MOCK_LOG" | sed -n 6p) || fail "Try again restarts the real shell"
[[ $(grep -c '^start' "$MOCK_LOG") == 6 ]] || fail "safe mode flow: $(cat "$MOCK_LOG")"
grep -q 'notify' "$MOCK_LOG" && fail "safe mode is the message; no notification on top"
grep -q 'safe mode after 3 restarts' "$XDG_STATE_HOME/minimal/shell-restarts.log" || fail "safe mode must be logged"

# Safe mode stopping in the session's end (SIGTERM) is a quiet exit.
: > "$MOCK_LOG"; printf '1\n1\n1\n1\n143\n' > "$tmp/codes"
run_shell || fail "the session ending during safe mode is not an error"

# Safe mode that fails too gives up with a notification.
: > "$MOCK_LOG"; printf '1\n1\n1\n1\n1\n1\n1\n1\n' > "$tmp/codes"
if run_shell; then fail "a failing safe mode must give up with an error"; fi
[[ $(grep -c '^start' "$MOCK_LOG") == 7 ]] || fail "give up after three safe mode tries: $(cat "$MOCK_LOG")"
grep -q 'notify .*The shell keeps stopping' "$MOCK_LOG" || fail "giving up must notify"

# Hyprland gone (session ended): nothing to restart into.
: > "$MOCK_LOG"; printf '1\n1\n' > "$tmp/codes"
HYPRLAND_INSTANCE_SIGNATURE=gone run_shell || fail "no Hyprland means a quiet exit"
[[ $(grep -c '^start' "$MOCK_LOG") == 1 ]] || fail "no restart without Hyprland"

# A crash can leave the old socket on disk while start-hyprland replaces it.
(
    export WAYLAND_DISPLAY=wayland-1
    mkdir "$tmp/run/hypr/new"
    python3 -c "import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])" "$tmp/run/hypr/new/.socket.sock"
    cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
[[ $* == '-j instances' ]] || exit 1
echo '[{"instance":"sig","wl_socket":"wayland-2"},{"instance":"new","wl_socket":"wayland-1"}]'
MOCK
    chmod +x "$tmp/bin/hyprctl"
    : > "$tmp/signatures"; printf '255\n1\n1\n1\n0\n' > "$tmp/codes"
    : > "$MOCK_LOG"
    run_shell || fail "failed to recover after a compositor replacement"
    [[ $(cat "$tmp/signatures") == $'sig\nnew\nnew\nnew\nnew' ]] || fail "wrong compositor after restart"
    if grep -q "$ROOT/safe" "$MOCK_LOG"; then fail "compositor exit counted as shell failure"; fi
    rm "$tmp/bin/hyprctl"
)

# A crashing or stopped shell must not leave helpers behind in its process
# group: a lingering helper that ignores TERM is escalated to KILL.
cat > "$tmp/bin/spawnshell" <<'MOCK'
#!/usr/bin/env bash
bash -c 'trap "" TERM; sleep 60' &
echo $! > "$MOCK_DIR/descendant"
if [[ -n ${FAKE_SHELL_LONG:-} ]]; then
    echo $$ > "$MOCK_DIR/shellpid"
    sleep 60
else
    sleep 0.15
    exit 0
fi
MOCK
chmod +x "$tmp/bin/spawnshell"
wait_gone() {
    local pid=$1 i
    for ((i = 0; i < 60; i++)); do
        [[ -e /proc/$pid ]] || return 0
        sleep 0.05
    done
    return 1
}
: > "$tmp/descendant"
MINIMAL_QUICKSHELL=$tmp/bin/spawnshell run_shell || fail "descendant cleanup run"
desc=$(cat "$tmp/descendant")
wait_gone "$desc" || fail "a helper survived its shell exiting"

: > "$tmp/descendant"; : > "$tmp/shellpid"
FAKE_SHELL_LONG=1 MINIMAL_QUICKSHELL=$tmp/bin/spawnshell \
    bash "$ROOT/scripts/shell-run.sh" >/dev/null 2>&1 &
supervisor=$!
for _ in {1..100}; do
    [[ -s $tmp/shellpid && -s $tmp/descendant ]] && break
    sleep 0.05
done
shell_pid=$(cat "$tmp/shellpid"); desc=$(cat "$tmp/descendant")
kill -TERM "$supervisor"
wait "$supervisor" || fail "a supervisor stop must exit cleanly"
wait_gone "$shell_pid" || fail "the shell survived a supervisor stop"
wait_gone "$desc" || fail "a helper survived a supervisor stop"

# --- notify-open.sh ---------------------------------------------------------------
section "Open notification: opens only on the button"
printf '#!/usr/bin/env bash\necho "notify $*" >> "$MOCK_LOG"\ncat "$MOCK_DIR/answer"\n' > "$tmp/bin/notify-send"
printf '#!/usr/bin/env bash\necho "open $*" >> "$MOCK_LOG"\n' > "$tmp/bin/xdg-open"
chmod +x "$tmp/bin/notify-send" "$tmp/bin/xdg-open"
: > "$MOCK_LOG"; echo open > "$tmp/answer"
bash "$ROOT/scripts/notify-open.sh" http://neverssl.com Wi-Fi network-wireless "Wi-Fi needs sign-in" "Sign in" "Sign in"
grep -q '^open http://neverssl.com$' "$MOCK_LOG" || fail "the button must open the target"
grep -q -- '-A open=Sign in' "$MOCK_LOG" || fail "the button label must be passed"
: > "$MOCK_LOG"; : > "$tmp/answer"
bash "$ROOT/scripts/notify-open.sh" http://neverssl.com Wi-Fi network-wireless "Wi-Fi needs sign-in" "Sign in"
grep -q '^open' "$MOCK_LOG" && fail "an ignored card must open nothing"

# --- wiring -----------------------------------------------------------------------
section "wiring"
grep -q 'paths.script("shell-run.sh")' "$ROOT/hypr/autostart.lua" || fail "Hyprland must start the shell through shell-run.sh"
grep -q 'paths.script("session-services.sh") .. " start"' "$ROOT/hypr/autostart.lua" \
    || fail "Hyprland must start the session helpers (polkit, USB drives, clipboard) through session-services.sh"
grep -q 'cliphist store' "$ROOT/hypr/autostart.lua" && fail "clipboard watchers run as user services, not from autostart"
grep -q 'scripts/session-services.sh" install' "$ROOT/install.sh" || fail "install.sh must write the session helper units"
for package in xdg-utils ristretto mpv xarchiver unzip udisks2 gnome-keyring libsecret \
        xdg-desktop-portal xdg-desktop-portal-hyprland xdg-desktop-portal-gtk \
        pacman-contrib earlyoom hyprsunset; do
    grep -qE "^    (.* )?$package( |\$)" "$ROOT/scripts/installer-packages.sh" || fail "install.sh must install $package"
done
grep -qF "'7zip|p7zip'" "$ROOT/scripts/installer-packages.sh" || fail "install.sh must install 7zip"
grep -q 'scripts/system-care.sh" apply' "$ROOT/install.sh" || fail "install.sh must run system-care apply"
grep -q 'scripts/default-apps.sh" apply' "$ROOT/install.sh" || fail "install.sh must run default-apps apply"
grep -q 'AlertService.start()' "$ROOT/shell.qml" && grep -q 'NightLightService.start()' "$ROOT/shell.qml" \
    || fail "shell.qml must start the alert and night-light services"
grep -q 'readonly property bool captivePortal' "$ROOT/services/NetworkService.qml" || fail "captive portal state"

echo "Everyday care tests passed."
