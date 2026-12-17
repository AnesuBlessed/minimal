#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/state/minimal"
cat > "$tmp/bin/fastfetch" <<'MOCK'
#!/usr/bin/env bash
if [[ $* == *'/fastfetch/terminal-size.jsonc'* ]]; then
    size_json='[{"type":"TerminalSize","result":{"columns":100,"rows":50,"width":800,"height":700}}]'
    printf '%s\n' "${TERM_SIZE_JSON:-$size_json}"
    exit 0
fi
[[ $* == *'--format json'* && $* == *'/fastfetch/data.jsonc'* ]] || exit 2
[[ $1 == --config && -f $2 ]] || exit 2
disk_bytes=${DISK_BYTES:-'{"used":'"${DISK_USED:-96}"',"total":100}'}
# Live-mode tests count calls so every refresh reports a later uptime.
uptime=7200000
if [[ -n ${LIVE_COUNTER:-} ]]; then
    calls=$(( $(cat "$LIVE_COUNTER" 2>/dev/null || echo 0) + 1 ))
    printf '%s\n' "$calls" > "$LIVE_COUNTER"
    uptime=$((7200000 + calls * 60000))
fi
cat <<JSON
[{"type":"OS","result":{"prettyName":"Arch Linux"}},
 {"type":"Kernel","result":{"name":"Linux","release":"6.test"}},
 {"type":"Uptime","result":{"uptime":${uptime}}},
 {"type":"Packages","result":{"all":123}},
 {"type":"WM","result":{"prettyName":"Hyprland"}},
 {"type":"Shell","result":{"prettyName":"bash"}},
 {"type":"Terminal","result":{"prettyName":"${TERM_NAME:-foot}"}},
 {"type":"Display","result":[{"output":{"width":1920,"height":1080}}]},
 {"type":"CPU","result":{"cpu":"Example CPU"}},
 {"type":"GPU","result":[{"name":"Example GPU"}]},
 {"type":"Memory","result":{"used":${MEM_USED:-35},"total":100}},
 {"type":"Disk","result":[{"bytes":${disk_bytes}}]}]
JSON
MOCK
chmod +x "$tmp/bin/fastfetch"
cat > "$tmp/state/minimal/palette.json" <<'JSON'
{"mode":"dark","dark":{"primary":"#123456","outline":"#345678","warning":"#abcdef","error":"#ff1122"}}
JSON
# The first check needs color even when CI exports NO_COLOR.
unset NO_COLOR
export PATH="$tmp/bin:$PATH" XDG_STATE_HOME="$tmp/state" TERM=xterm-256color LC_ALL=C.UTF-8
COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/output"
grep -q 'Arch Linux' "$tmp/output"
grep -q '1920 x 1080' "$tmp/output"
NO_COLOR=1 COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/plain"
# HyDE's chosen asset is retained unchanged and rendered in terminal cells.
[[ $(sha256sum "$root/assets/hyde/ryuzaki.png" | cut -d' ' -f1) == 82cb285dc6b3f96f7d537bfa8c35740ba9138c4b8a1c4ab025dae0f8a0cbda25 ]]
[[ ! -e $root/assets/terminal-sword-reference.png ]]
first_art=$(grep -m1 '[^ ]' "$root/fastfetch/ryuzaki-mono.txt")
grep -Fq "$first_art" "$tmp/plain"
grep -Fq $'\033[38;2;' "$tmp/output"
grep -Fq '▀' "$tmp/output"
grep -q '▰▰▰▰▰▱▱▱▱▱▱▱▱▱   35%' "$tmp/plain"
grep -q '▰▰▰▰▰▰▰▰▰▰▰▰▰▱   96%' "$tmp/plain"
# Newer Fastfetch reports total and free but omits bytes.used.
DISK_BYTES='{"total":100,"free":4}' NO_COLOR=1 COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/free-disk"
grep -q '▰▰▰▰▰▰▰▰▰▰▰▰▰▱   96%' "$tmp/free-disk"
DISK_BYTES='{"total":100,"free":120}' NO_COLOR=1 COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/bad-disk"
grep -q 'Disk /    Unavailable' "$tmp/bad-disk"
# Exercise the path used by Fastfetch after installation, with only config.jsonc
# in the managed configuration directory and the scripts directory symlinked.
mkdir -p "$tmp/installed/minimal/fastfetch"
ln -s "$root/scripts" "$tmp/installed/minimal/scripts"
NO_COLOR=1 COLUMNS=100 bash "$tmp/installed/minimal/scripts/minimal-fastfetch.sh" > "$tmp/installed-output"
grep -q 'Arch Linux' "$tmp/installed-output"
grep -q '▰▰▰▰▰▰▰▰▰▰▰▰▰▱   96%' "$tmp/installed-output"
! grep -q '⠗ ⠊ ⠎ ⠑' "$tmp/output" || fail 'RISE label should not appear above the logo'
grep -Fq $'\033[38;2;18;52;86m' "$tmp/output"
grep -Fq $'\033[38;2;255;17;34m'"▰▰▰▰▰▰▰▰▰▰▰▰▰" "$tmp/output"
MEM_USED=85 DISK_USED=50 COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/warning"
grep -Fq $'\033[38;2;171;205;239m'"▰▰▰▰▰▰▰▰▰▰▰▰" "$tmp/warning"
NO_COLOR=1 COLUMNS=45 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/narrow"
if grep -Fq $'\033' "$tmp/narrow"; then fail 'narrow terminal output contains escape codes'; fi
# Compact art must remain within the terminal in stacked and side-by-side mode.
for width in 30 45 76 100; do
    NO_COLOR=1 COLUMNS=$width bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/width-$width"
    while IFS= read -r row; do (( ${#row} <= width )) || fail "terminal output overflows width $width"; done < "$tmp/width-$width"
done
# Source artwork has 23 rows of 30 cells; the details are centred beside it.
[[ $(wc -l < "$root/fastfetch/ryuzaki-ansi.txt") == 23 ]]
[[ $(wc -l < "$root/fastfetch/ryuzaki-mono.txt") == 23 ]]
while IFS= read -r encoded; do
    decoded=$(printf '%b' "$encoded" | sed -E $'s/\033\[[0-9;]*m//g')
    (( ${#decoded} == 30 )) || fail 'color artwork row must be exactly 30 cells'
done < "$root/fastfetch/ryuzaki-ansi.txt"
logo_start=$(grep -nF "$first_art" "$tmp/plain" | head -1 | cut -d: -f1)
info_start=$(grep -n 'SYSTEM' "$tmp/plain" | head -1 | cut -d: -f1)
(( logo_start <= 3 && info_start >= logo_start && info_start <= 6 )) || fail 'logo and information should start near each other'
# The details are compact: one column, no boxes, at most 18 rows.
(( $(grep -c '[│╭╰]' "$tmp/plain") == 0 )) || fail 'details must not be boxed'
# Color control sequences must not affect the layout or overflow either mode.
for width in 30 45 76 100; do
    COLUMNS=$width bash "$root/scripts/minimal-fastfetch.sh" | sed -E $'s/\033\[[0-9;]*m//g' > "$tmp/color-width-$width"
    while IFS= read -r row; do (( ${#row} <= width )) || fail "color output overflows width $width"; done < "$tmp/color-width-$width"
done
TERM=dumb COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/dumb"
if grep -Fq $'\033' "$tmp/dumb"; then fail 'dumb terminal output contains escape codes'; fi
grep -Fq "$first_art" "$tmp/dumb"
# A light Minimal palette still yields a dark application accent unless disabled.
cat > "$tmp/state/minimal/palette.json" <<'JSON'
{"mode":"light","dark":{"primary":"#123456"},"light":{"primary":"#abcdef"}}
JSON
COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/light-shell"
grep -Fq $'\033[38;2;18;52;86m' "$tmp/light-shell"
mkdir -p "$tmp/state/minimal/app-theme"; : > "$tmp/state/minimal/app-theme/disabled"
COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/follow-shell"
grep -Fq $'\033[38;2;171;205;239m' "$tmp/follow-shell"
rm -f "$tmp/state/minimal/app-theme/disabled"
# The first detail row is after the logo when the terminal is narrow.
[[ $(grep -nF "$first_art" "$tmp/narrow" | cut -d: -f1) -lt $(grep -n 'SYSTEM' "$tmp/narrow" | cut -d: -f1) ]]
MEM_USED=0 DISK_USED=0 NO_COLOR=1 COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/zero"
grep -q '0%' "$tmp/zero"
MEM_USED=null DISK_USED=null NO_COLOR=1 COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/missing"
grep -q 'Memory    Unavailable' "$tmp/missing"
grep -q 'Disk /    Unavailable' "$tmp/missing"
NO_COLOR=1 COLUMNS=12 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/tiny"
while IFS= read -r row; do (( ${#row} <= 12 )) || exit 1; done < "$tmp/tiny"
TERM_NAME=fastfetch TERM_PROGRAM=$'evil\033[31m' NO_COLOR=1 COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" > "$tmp/untrusted"
if grep -Fq $'\033' "$tmp/untrusted"; then fail 'untrusted terminal output contains escape codes'; fi
MEM_USED=35 DISK_USED=96 COLUMNS=100 bash "$root/scripts/minimal-fastfetch.sh" >/dev/null
# Mock encoders verify the image path, success/failure handling and TTY guards
# through a real pseudo-terminal. The ordinary mock data path stays unchanged.
cat > "$tmp/bin/magick" <<'MOCK'
#!/usr/bin/env bash
[[ $1 == */assets/hyde/ryuzaki.png ]] || exit 2
[[ ${FAIL_MAGICK:-0} != 1 ]] || exit 1
printf '%s\n' "$*" > "${MAGICK_LOG:-/dev/null}"
printf '\033P0;1;0q"1;1;16;16#0;2;100;100;100~\033\\'
MOCK
chmod +x "$tmp/bin/magick"
MAGICK_LOG="$tmp/magick-args" python3 "$root/tools/terminal-image-tests.py" "$root" "$tmp"
# Exercise the actual installer block without installing anything system-wide.
sed -n '/^# BEGIN FASTFETCH DEPLOYMENT$/,/^# END FASTFETCH DEPLOYMENT$/p' "$root/install.sh" > "$tmp/install-fastfetch.sh"
[[ -s $tmp/install-fastfetch.sh ]]
mkdir -p "$tmp/config/minimal/fastfetch" "$tmp/custom-fastfetch"
printf 'user config\n' > "$tmp/config/minimal/fastfetch/config.jsonc"
ln -s "$tmp/custom-fastfetch" "$tmp/config/fastfetch"
CONFIG_HOME="$tmp/config" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { echo "INFO: $*"; }; source "$1"' _ "$tmp/install-fastfetch.sh"
grep -qx 'user config' "$tmp/config/minimal/fastfetch/config.jsonc"
[[ $(readlink "$tmp/config/fastfetch") == "$tmp/custom-fastfetch" ]]
mkdir -p "$tmp/new-config/minimal"
CONFIG_HOME="$tmp/new-config" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { echo "INFO: $*"; }; source "$1"' _ "$tmp/install-fastfetch.sh"
cmp "$root/fastfetch/config.jsonc" "$tmp/new-config/minimal/fastfetch/config.jsonc"
[[ -L $tmp/new-config/fastfetch ]]
mkdir -p "$tmp/link-config/minimal"
ln -s "$tmp/custom-fastfetch" "$tmp/link-config/minimal/fastfetch"
CONFIG_HOME="$tmp/link-config" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { echo "INFO: $*"; }; source "$1"' _ "$tmp/install-fastfetch.sh"
[[ $(readlink "$tmp/link-config/minimal/fastfetch") == "$tmp/custom-fastfetch" && ! -e $tmp/link-config/fastfetch ]]

# Every shipped historical config can be migrated, in either location.
for legacy in "$root"/fastfetch/legacy/*.jsonc; do
    name=${legacy##*/}
    cfg="$tmp/migration-$name"
    mkdir -p "$cfg/minimal/fastfetch" "$cfg/fastfetch"
    cp "$legacy" "$cfg/minimal/fastfetch/config.jsonc"
    cp "$legacy" "$cfg/fastfetch/config.jsonc"
    CONFIG_HOME="$cfg" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { echo "INFO: $*"; }; source "$1"; [[ $FASTFETCH_NOTICE == 0 ]]' _ "$tmp/install-fastfetch.sh"
    cmp "$root/fastfetch/config.jsonc" "$cfg/minimal/fastfetch/config.jsonc"
    cmp "$root/fastfetch/config.jsonc" "$cfg/fastfetch/config.jsonc"
done
# Typical older install: the standard directory is a managed symlink.
mkdir -p "$tmp/managed-link/minimal/fastfetch"
cp "$root/fastfetch/legacy/3a1fca9.jsonc" "$tmp/managed-link/minimal/fastfetch/config.jsonc"
ln -s "$tmp/managed-link/minimal/fastfetch" "$tmp/managed-link/fastfetch"
CONFIG_HOME="$tmp/managed-link" ROOT_DIR="$root" bash -c 'log_warn() { :; }; log_info() { echo "INFO: $*"; }; source "$1"; [[ $FASTFETCH_NOTICE == 0 ]]' _ "$tmp/install-fastfetch.sh"
[[ -L $tmp/managed-link/fastfetch ]]
cmp "$root/fastfetch/config.jsonc" "$tmp/managed-link/fastfetch/config.jsonc"
# Existing backup is made before the deployment block and copies both paths.
grep -q 'cp -a -- "$CONFIG_HOME/$name" "$backup/config/$name"' "$root/install.sh"
[[ $(grep -n '^# BEGIN FASTFETCH DEPLOYMENT$' "$root/install.sh" | cut -d: -f1) -gt $(grep -n 'cp -a -- "$CONFIG_HOME/$name" "$backup/config/$name"' "$root/install.sh" | cut -d: -f1) ]]
# A changed byte, config.json, or file symlink means user-owned; never follow.
mkdir -p "$tmp/owned/minimal/fastfetch" "$tmp/owned/fastfetch"
cp "$root/fastfetch/legacy/3a1fca9.jsonc" "$tmp/owned/minimal/fastfetch/config.jsonc"
printf 'customization\n' >> "$tmp/owned/minimal/fastfetch/config.jsonc"
printf 'alternate config\n' > "$tmp/owned/fastfetch/config.json"
cp "$tmp/owned/minimal/fastfetch/config.jsonc" "$tmp/before"
CONFIG_HOME="$tmp/owned" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { echo "INFO: $*"; }; source "$1"; [[ $FASTFETCH_NOTICE == 1 ]]' _ "$tmp/install-fastfetch.sh"
cmp "$tmp/before" "$tmp/owned/minimal/fastfetch/config.jsonc"
[[ ! -e $tmp/owned/fastfetch/config.jsonc ]]
mkdir -p "$tmp/file-link/minimal/fastfetch"
cp "$root/fastfetch/legacy/3a1fca9.jsonc" "$tmp/target"
ln -s "$tmp/target" "$tmp/file-link/minimal/fastfetch/config.jsonc"
CONFIG_HOME="$tmp/file-link" ROOT_DIR="$root" bash -c 'log_warn() { :; }; log_info() { echo "INFO: $*"; }; source "$1"; [[ $FASTFETCH_NOTICE == 1 ]]' _ "$tmp/install-fastfetch.sh"
[[ -L $tmp/file-link/minimal/fastfetch/config.jsonc ]]
cmp "$root/fastfetch/legacy/3a1fca9.jsonc" "$tmp/target"
# An arbitrary file at the Fastfetch path must not be removed either.
mkdir -p "$tmp/path-file/minimal"; printf 'mine\n' > "$tmp/path-file/fastfetch"
CONFIG_HOME="$tmp/path-file" ROOT_DIR="$root" bash -c 'log_warn() { :; }; log_info() { echo "INFO: $*"; }; source "$1"; [[ $FASTFETCH_NOTICE == 1 ]]' _ "$tmp/install-fastfetch.sh"
grep -qx mine "$tmp/path-file/fastfetch"

# The prompt must preserve user hooks, return failure status and not execute a
# directory name containing command substitutions when Bash expands the prompt.
mkdir -p "$tmp/home/\$(touch injected)"
export TEST_ROOT="$root" TEST_HOME="$tmp/home"
HOME="$tmp/home" bash --noprofile --norc -ic '
    PROMPT_COMMAND="true"
    source "$TEST_ROOT/scripts/prompt.sh"
    source "$TEST_ROOT/scripts/prompt.sh"
    [[ $PROMPT_COMMAND == "_minimal_prompt; true" ]] || exit 1
    cd -- "$TEST_HOME/\$(touch injected)" || exit 1
    false
    _minimal_prompt; status=$?
    [[ $status == 1 && $PS1 == *"╰─➜"* && $_MINIMAL_PROMPT_PATH == *touch* ]] || exit 1
    [[ ! -e injected ]] || exit 1
' 2>/dev/null
HOME="$tmp/home" bash --noprofile --norc -ic '
    PROMPT_COMMAND=("true" "printf existing >/dev/null")
    source "$TEST_ROOT/scripts/prompt.sh"
    [[ ${#PROMPT_COMMAND[@]} == 3 && ${PROMPT_COMMAND[0]} == _minimal_prompt && ${PROMPT_COMMAND[1]} == true ]] || exit 1
    cd -- "$HOME" || exit 1
    _minimal_prompt
    [[ $_MINIMAL_PROMPT_PATH == "~" ]] || exit 1
' 2>/dev/null
# Installer Fish prompt deployment: clean setup, idempotence and user ownership.
sed -n '/^# BEGIN FISH PROMPT DEPLOYMENT$/,/^# END FISH PROMPT DEPLOYMENT$/p' "$root/install.sh" > "$tmp/install-fish.sh"
run_fish_deploy() {
    CONFIG_HOME="$1" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { echo "INFO: $*"; }; source "$1"' _ "$tmp/install-fish.sh"
}
mkdir -p "$tmp/fish-new"
run_fish_deploy "$tmp/fish-new"
[[ $(readlink "$tmp/fish-new/fish/functions/fish_prompt.fish") == "$root/scripts/prompt.fish" ]]
run_fish_deploy "$tmp/fish-new"
for existing in config.fish conf.d functions/fish_prompt.fish; do
    cfg="$tmp/fish-custom-${existing//\//-}"
    mkdir -p "$cfg/fish/$(dirname "$existing")"
    if [[ $existing == conf.d ]]; then mkdir -p "$cfg/fish/$existing"; else printf 'custom\n' > "$cfg/fish/$existing"; fi
    run_fish_deploy "$cfg" > "$tmp/fish-warning"
    grep -q 'Preserving existing Fish configuration' "$tmp/fish-warning"
    [[ ! -L "$cfg/fish/functions/fish_prompt.fish" ]]
    [[ $existing != functions/fish_prompt.fish ]] || grep -qx custom "$cfg/fish/$existing"
done
mkdir -p "$tmp/fish-symlink/fish/functions" "$tmp/fish-target"
ln -s "$tmp/fish-target" "$tmp/fish-symlink/fish/conf.d"
run_fish_deploy "$tmp/fish-symlink" > "$tmp/fish-warning"
[[ ! -e $tmp/fish-symlink/fish/functions/fish_prompt.fish ]]
grep -q 'Preserving existing Fish configuration' "$tmp/fish-warning"
mkdir -p "$tmp/fish-root-link" "$tmp/external-fish"
ln -s "$tmp/external-fish" "$tmp/fish-root-link/fish"
run_fish_deploy "$tmp/fish-root-link" > "$tmp/fish-warning"
[[ ! -e $tmp/external-fish/functions/fish_prompt.fish ]]
grep -q 'Preserving existing Fish configuration' "$tmp/fish-warning"
mkdir -p "$tmp/fish-prompt-link/fish/functions"
ln -s "$tmp/missing" "$tmp/fish-prompt-link/fish/functions/fish_prompt.fish"
run_fish_deploy "$tmp/fish-prompt-link" > "$tmp/fish-warning"
[[ $(readlink "$tmp/fish-prompt-link/fish/functions/fish_prompt.fish") == "$tmp/missing" ]]
grep -q 'Preserving existing Fish configuration' "$tmp/fish-warning"

printf 'Terminal design tests passed.\n'
