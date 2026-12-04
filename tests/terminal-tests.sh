#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/state/zenith"
cat > "$tmp/bin/fastfetch" <<'MOCK'
#!/usr/bin/env bash
[[ $* == *'--format json'* && $* == *'/fastfetch/data.jsonc'* ]] || exit 2
[[ $1 == --config && -f $2 ]] || exit 2
disk_bytes=${DISK_BYTES:-'{"used":'"${DISK_USED:-96}"',"total":100}'}
cat <<JSON
[{"type":"OS","result":{"prettyName":"Arch Linux"}},
 {"type":"Kernel","result":{"name":"Linux","release":"6.test"}},
 {"type":"Uptime","result":{"uptime":7200000}},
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
cat > "$tmp/state/zenith/palette.json" <<'JSON'
{"mode":"dark","dark":{"primary":"#123456","outline":"#345678","warning":"#abcdef","error":"#ff1122"}}
JSON
export PATH="$tmp/bin:$PATH" XDG_STATE_HOME="$tmp/state" TERM=xterm-256color LC_ALL=C.UTF-8
COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/output"
grep -q 'Arch Linux' "$tmp/output"
grep -q '1920 x 1080' "$tmp/output"
NO_COLOR=1 COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/plain"
# The supplied sword artwork is rendered as terminal cells, not an image.
grep -Fq '⢠⣾⣾⡇' "$tmp/plain"
grep -Fq '⣀⣤⣾⣿⣿⣿⣿⣤⡀' "$tmp/plain"
grep -Fq '⢠⣿⣿⣿⠿⠛⣻⣟⠙⠛' "$tmp/plain"
grep -q '███████░░░░░░░░░░░░░  35%' "$tmp/plain"
grep -q '███████████████████░  96%' "$tmp/plain"
# Newer Fastfetch reports total and free but omits bytes.used.
DISK_BYTES='{"total":100,"free":4}' NO_COLOR=1 COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/free-disk"
grep -q '███████████████████░  96%' "$tmp/free-disk"
DISK_BYTES='{"total":100,"free":120}' NO_COLOR=1 COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/bad-disk"
grep -q 'Disk /  Unavailable' "$tmp/bad-disk"
# Exercise the path used by Fastfetch after installation, with only config.jsonc
# in the managed configuration directory and the scripts directory symlinked.
mkdir -p "$tmp/installed/zenith/fastfetch"
ln -s "$root/scripts" "$tmp/installed/zenith/scripts"
NO_COLOR=1 COLUMNS=100 bash "$tmp/installed/zenith/scripts/zenith-fastfetch.sh" > "$tmp/installed-output"
grep -q 'Arch Linux' "$tmp/installed-output"
grep -q '███████████████████░  96%' "$tmp/installed-output"
! grep -q '⠗ ⠊ ⠎ ⠑' "$tmp/output" || fail 'RISE label should not appear above the logo'
grep -Fq $'\033[38;2;18;52;86m' "$tmp/output"
grep -Fq $'\033[38;2;255;17;34m'"███████████████████" "$tmp/output"
MEM_USED=85 DISK_USED=50 COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/warning"
grep -Fq $'\033[38;2;171;205;239m'"█████████████████" "$tmp/warning"
NO_COLOR=1 COLUMNS=45 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/narrow"
! grep -Fq $'\033' "$tmp/narrow"
# Compact art must remain within the terminal in stacked and side-by-side mode.
for width in 30 45 76 100; do
    NO_COLOR=1 COLUMNS=$width bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/width-$width"
    while IFS= read -r row; do (( ${#row} <= width )) || fail "terminal output overflows width $width"; done < "$tmp/width-$width"
done
# The artwork should occupy much of the details block, with normal character
# cells, while the side-by-side layout stays aligned at its minimum width.
art_rows=$(sed -n '/^logo=(/,/^)/p' "$root/scripts/zenith-fastfetch.sh" | grep -c "^'")
(( art_rows >= 27 && art_rows <= 31 )) || fail 'artwork should remain proportional to the details'
# The upper hilt should be to the right of the lower blade in the left column.
hilt=$(grep -F '⢠⣾⣾⡇' "$tmp/plain" | head -1)
blade=$(grep -F '⢸⣿⣡⣾⠟⠁' "$tmp/plain" | head -1)
hilt_indent=${hilt%%[^ ]*}; blade_indent=${blade%%[^ ]*}
(( ${#hilt_indent} > ${#blade_indent} + 5 )) || fail 'sword should lean to the right'
logo_start=$(grep -nF '⢠⣾⣾⡇' "$tmp/plain" | head -1 | cut -d: -f1)
info_start=$(grep -n 'System' "$tmp/plain" | head -1 | cut -d: -f1)
(( logo_start >= info_start - 2 && logo_start <= info_start + 2 )) || fail 'logo and information should start near each other'
# A light Zenith palette still yields a dark application accent unless disabled.
cat > "$tmp/state/zenith/palette.json" <<'JSON'
{"mode":"light","dark":{"primary":"#123456"},"light":{"primary":"#abcdef"}}
JSON
COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/light-shell"
grep -Fq $'\033[38;2;18;52;86m' "$tmp/light-shell"
mkdir -p "$tmp/state/zenith/app-theme"; : > "$tmp/state/zenith/app-theme/disabled"
COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/follow-shell"
grep -Fq $'\033[38;2;171;205;239m' "$tmp/follow-shell"
rm -f "$tmp/state/zenith/app-theme/disabled"
# The first detail row is after the logo when the terminal is narrow.
[[ $(grep -n 'Z E N I T H' "$tmp/narrow" | cut -d: -f1) -lt $(grep -n 'System' "$tmp/narrow" | cut -d: -f1) ]]
MEM_USED=0 DISK_USED=0 NO_COLOR=1 COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/zero"
grep -q '0%' "$tmp/zero"
MEM_USED=null DISK_USED=null NO_COLOR=1 COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/missing"
grep -q 'Memory  Unavailable' "$tmp/missing"
grep -q 'Disk /  Unavailable' "$tmp/missing"
NO_COLOR=1 COLUMNS=12 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/tiny"
while IFS= read -r row; do (( ${#row} <= 12 )) || exit 1; done < "$tmp/tiny"
TERM_NAME=fastfetch TERM_PROGRAM=$'evil\033[31m' NO_COLOR=1 COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" > "$tmp/untrusted"
! grep -Fq $'\033' "$tmp/untrusted"
MEM_USED=35 DISK_USED=96 COLUMNS=100 bash "$root/scripts/zenith-fastfetch.sh" >/dev/null
# Exercise the actual installer block without installing anything system-wide.
sed -n '/^# BEGIN FASTFETCH DEPLOYMENT$/,/^# END FASTFETCH DEPLOYMENT$/p' "$root/install.sh" > "$tmp/install-fastfetch.sh"
[[ -s $tmp/install-fastfetch.sh ]]
mkdir -p "$tmp/config/zenith/fastfetch" "$tmp/custom-fastfetch"
printf 'user config\n' > "$tmp/config/zenith/fastfetch/config.jsonc"
ln -s "$tmp/custom-fastfetch" "$tmp/config/fastfetch"
CONFIG_HOME="$tmp/config" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { :; }; source "$1"' _ "$tmp/install-fastfetch.sh"
grep -qx 'user config' "$tmp/config/zenith/fastfetch/config.jsonc"
[[ $(readlink "$tmp/config/fastfetch") == "$tmp/custom-fastfetch" ]]
mkdir -p "$tmp/new-config/zenith"
CONFIG_HOME="$tmp/new-config" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { :; }; source "$1"' _ "$tmp/install-fastfetch.sh"
cmp "$root/fastfetch/config.jsonc" "$tmp/new-config/zenith/fastfetch/config.jsonc"
[[ -L $tmp/new-config/fastfetch ]]
mkdir -p "$tmp/link-config/zenith"
ln -s "$tmp/custom-fastfetch" "$tmp/link-config/zenith/fastfetch"
CONFIG_HOME="$tmp/link-config" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { :; }; source "$1"' _ "$tmp/install-fastfetch.sh"
[[ $(readlink "$tmp/link-config/zenith/fastfetch") == "$tmp/custom-fastfetch" && ! -e $tmp/link-config/fastfetch ]]

# Every shipped historical config can be migrated, in either location.
for legacy in "$root"/fastfetch/legacy/*.jsonc; do
    name=${legacy##*/}
    cfg="$tmp/migration-$name"
    mkdir -p "$cfg/zenith/fastfetch" "$cfg/fastfetch"
    cp "$legacy" "$cfg/zenith/fastfetch/config.jsonc"
    cp "$legacy" "$cfg/fastfetch/config.jsonc"
    CONFIG_HOME="$cfg" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { :; }; source "$1"; [[ $FASTFETCH_NOTICE == 0 ]]' _ "$tmp/install-fastfetch.sh"
    cmp "$root/fastfetch/config.jsonc" "$cfg/zenith/fastfetch/config.jsonc"
    cmp "$root/fastfetch/config.jsonc" "$cfg/fastfetch/config.jsonc"
done
# Typical older install: the standard directory is a managed symlink.
mkdir -p "$tmp/managed-link/zenith/fastfetch"
cp "$root/fastfetch/legacy/3a1fca9.jsonc" "$tmp/managed-link/zenith/fastfetch/config.jsonc"
ln -s "$tmp/managed-link/zenith/fastfetch" "$tmp/managed-link/fastfetch"
CONFIG_HOME="$tmp/managed-link" ROOT_DIR="$root" bash -c 'log_warn() { :; }; log_info() { :; }; source "$1"; [[ $FASTFETCH_NOTICE == 0 ]]' _ "$tmp/install-fastfetch.sh"
[[ -L $tmp/managed-link/fastfetch ]]
cmp "$root/fastfetch/config.jsonc" "$tmp/managed-link/fastfetch/config.jsonc"
# Existing backup is made before the deployment block and copies both paths.
grep -q 'cp -a -- "$CONFIG_HOME/$name" "$backup/config/$name"' "$root/install.sh"
[[ $(grep -n '^# BEGIN FASTFETCH DEPLOYMENT$' "$root/install.sh" | cut -d: -f1) -gt $(grep -n 'cp -a -- "$CONFIG_HOME/$name" "$backup/config/$name"' "$root/install.sh" | cut -d: -f1) ]]
# A changed byte, config.json, or file symlink means user-owned; never follow.
mkdir -p "$tmp/owned/zenith/fastfetch" "$tmp/owned/fastfetch"
cp "$root/fastfetch/legacy/3a1fca9.jsonc" "$tmp/owned/zenith/fastfetch/config.jsonc"
printf 'customization\n' >> "$tmp/owned/zenith/fastfetch/config.jsonc"
printf 'alternate config\n' > "$tmp/owned/fastfetch/config.json"
cp "$tmp/owned/zenith/fastfetch/config.jsonc" "$tmp/before"
CONFIG_HOME="$tmp/owned" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { :; }; source "$1"; [[ $FASTFETCH_NOTICE == 1 ]]' _ "$tmp/install-fastfetch.sh"
cmp "$tmp/before" "$tmp/owned/zenith/fastfetch/config.jsonc"
[[ ! -e $tmp/owned/fastfetch/config.jsonc ]]
mkdir -p "$tmp/file-link/zenith/fastfetch"
cp "$root/fastfetch/legacy/3a1fca9.jsonc" "$tmp/target"
ln -s "$tmp/target" "$tmp/file-link/zenith/fastfetch/config.jsonc"
CONFIG_HOME="$tmp/file-link" ROOT_DIR="$root" bash -c 'log_warn() { :; }; log_info() { :; }; source "$1"; [[ $FASTFETCH_NOTICE == 1 ]]' _ "$tmp/install-fastfetch.sh"
[[ -L $tmp/file-link/zenith/fastfetch/config.jsonc ]]
cmp "$root/fastfetch/legacy/3a1fca9.jsonc" "$tmp/target"
# An arbitrary file at the Fastfetch path must not be removed either.
mkdir -p "$tmp/path-file/zenith"; printf 'mine\n' > "$tmp/path-file/fastfetch"
CONFIG_HOME="$tmp/path-file" ROOT_DIR="$root" bash -c 'log_warn() { :; }; log_info() { :; }; source "$1"; [[ $FASTFETCH_NOTICE == 1 ]]' _ "$tmp/install-fastfetch.sh"
grep -qx mine "$tmp/path-file/fastfetch"

# The prompt must preserve user hooks, return failure status and not execute a
# directory name containing command substitutions when Bash expands the prompt.
mkdir -p "$tmp/home/\$(touch injected)"
export TEST_ROOT="$root" TEST_HOME="$tmp/home"
HOME="$tmp/home" bash --noprofile --norc -ic '
    PROMPT_COMMAND="true"
    source "$TEST_ROOT/scripts/prompt.sh"
    source "$TEST_ROOT/scripts/prompt.sh"
    [[ $PROMPT_COMMAND == "_zenith_prompt; true" ]] || exit 1
    cd -- "$TEST_HOME/\$(touch injected)" || exit 1
    false
    _zenith_prompt; status=$?
    [[ $status == 1 && $PS1 == *"╰─➜"* && $_ZENITH_PROMPT_PATH == *touch* ]] || exit 1
    [[ ! -e injected ]] || exit 1
' 2>/dev/null
HOME="$tmp/home" bash --noprofile --norc -ic '
    PROMPT_COMMAND=("true" "printf existing >/dev/null")
    source "$TEST_ROOT/scripts/prompt.sh"
    [[ ${#PROMPT_COMMAND[@]} == 3 && ${PROMPT_COMMAND[0]} == _zenith_prompt && ${PROMPT_COMMAND[1]} == true ]] || exit 1
    cd -- "$HOME" || exit 1
    _zenith_prompt
    [[ $_ZENITH_PROMPT_PATH == "~" ]] || exit 1
' 2>/dev/null
# Installer Fish prompt deployment: clean setup, idempotence and user ownership.
sed -n '/^# BEGIN FISH PROMPT DEPLOYMENT$/,/^# END FISH PROMPT DEPLOYMENT$/p' "$root/install.sh" > "$tmp/install-fish.sh"
run_fish_deploy() {
    CONFIG_HOME="$1" ROOT_DIR="$root" bash -c 'log_warn() { echo "WARN: $*"; }; log_info() { :; }; source "$1"' _ "$tmp/install-fish.sh"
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
