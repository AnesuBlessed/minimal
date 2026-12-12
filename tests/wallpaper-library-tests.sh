#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
source "$root/tests/lib.sh"
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT

# Mock minimal-native implementing `wallpaper library`: same logic as
# native/src/wallpaper.rs::library(), in shell so the test runs without a
# Rust toolchain.
mock_native="$tmp/minimal-native"
cat > "$mock_native" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ $1 == wallpaper && $2 == library ]] || { echo "usage: minimal-native wallpaper library" >&2; exit 2; }
[[ ${HOME:-} == /* ]] || { echo 'HOME must be an absolute path.' >&2; exit 1; }
dir=$HOME/Pictures/Wallpapers
if ! mkdir -p -- "$dir"; then
    echo "Wallpaper library: could not create $dir" >&2
    exit 1
fi
root=${MINIMAL_ROOT:-$(cd -- "$(dirname -- "$0")/../.." && pwd -P)}
marker=${XDG_STATE_HOME:-$HOME/.local/state}/minimal/wallpapers-seeded
if [[ ! -e $marker ]]; then
    copy_tree() {
        local from=$1 to=$2 child
        if [[ -d $from ]]; then
            mkdir -p -- "$to" || return 1
            for child in "$from"/*; do
                [[ -e $child ]] || continue
                copy_tree "$child" "$to/$(basename -- "$child")" || return 1
            done
        elif [[ ! -e $to ]]; then
            cp -n -- "$from" "$to" || return 1
        fi
    }
    for source in "$root/wallpapers" "${XDG_DATA_HOME:-$HOME/.local/share}/minimal/wallpapers"; do
        [[ -d $source ]] || continue
        for entry in "$source"/*; do
            [[ -e $entry ]] || continue
            copy_tree "$entry" "$dir/$(basename -- "$entry")" || {
                echo "Wallpaper library: could not copy $entry" >&2; exit 1; }
        done
    done
    mkdir -p -- "$(dirname -- "$marker")"
    : > "$marker"
fi
MOCK
chmod +x "$mock_native"

section 'create and reuse a personal library'
env -u XDG_STATE_HOME -u XDG_DATA_HOME HOME="$tmp/home" MINIMAL_ROOT="$tmp/norepo" "$mock_native" wallpaper library
[[ -d $tmp/home/Pictures/Wallpapers ]] || fail 'wallpaper folder was not created'
printf 'keep me\n' > "$tmp/home/Pictures/Wallpapers/photo.png"
env -u XDG_STATE_HOME -u XDG_DATA_HOME HOME="$tmp/home" MINIMAL_ROOT="$tmp/norepo" "$mock_native" wallpaper library
grep -qx 'keep me' "$tmp/home/Pictures/Wallpapers/photo.png"

section 'preserve user-managed Pictures symlinks'
mkdir -p "$tmp/link-home" "$tmp/custom-pictures"
ln -s "$tmp/custom-pictures" "$tmp/link-home/Pictures"
env -u XDG_STATE_HOME -u XDG_DATA_HOME HOME="$tmp/link-home" MINIMAL_ROOT="$tmp/norepo" "$mock_native" wallpaper library
[[ -L $tmp/link-home/Pictures && -d $tmp/custom-pictures/Wallpapers ]]

section 'existing incompatible paths fail without replacement'
mkdir -p "$tmp/file-home/Pictures"
printf 'not a directory\n' > "$tmp/file-home/Pictures/Wallpapers"
HOME="$tmp/file-home" "$mock_native" wallpaper library > "$tmp/out" 2> "$tmp/err" && fail 'file conflict was accepted'
grep -qx 'not a directory' "$tmp/file-home/Pictures/Wallpapers"
grep -q 'could not create' "$tmp/err"
HOME=relative "$mock_native" wallpaper library > "$tmp/out" 2> "$tmp/err" && fail 'relative HOME was accepted'

section 'bundled wallpapers are copied into the folder once'
mkdir -p "$tmp/repo/wallpapers/Set" "$tmp/seed-home/Pictures/Wallpapers/Set"
printf 'bundled\n' > "$tmp/repo/wallpapers/Set/a.png"
printf 'bundled b\n' > "$tmp/repo/wallpapers/Set/b.png"
printf 'mine\n' > "$tmp/seed-home/Pictures/Wallpapers/Set/b.png"
seed() { env -u XDG_STATE_HOME -u XDG_DATA_HOME HOME="$tmp/seed-home" MINIMAL_ROOT="$tmp/repo" "$mock_native" wallpaper library; }
mkdir -p "$tmp/seed-home/.local/share/minimal/wallpapers"
printf 'old\n' > "$tmp/seed-home/.local/share/minimal/wallpapers/legacy.jpg"
seed
grep -qx 'old' "$tmp/seed-home/Pictures/Wallpapers/legacy.jpg" || fail "Minimal's old wallpaper folder was not carried over"
grep -qx 'bundled' "$tmp/seed-home/Pictures/Wallpapers/Set/a.png" || fail 'bundled wallpaper not copied into ~/Pictures/Wallpapers'
grep -qx 'mine' "$tmp/seed-home/Pictures/Wallpapers/Set/b.png" || fail 'an existing wallpaper was replaced'
[[ -e $tmp/seed-home/.local/state/minimal/wallpapers-seeded ]] || fail 'seeding marker missing'
# A bundled wallpaper the user deletes stays deleted.
rm -f "$tmp/seed-home/Pictures/Wallpapers/Set/a.png"
seed
[[ ! -e $tmp/seed-home/Pictures/Wallpapers/Set/a.png ]] || fail 'a deleted bundled wallpaper came back'

# The pickers look in ~/Pictures/Wallpapers only.
grep -qF 'vec![home().join("Pictures/Wallpapers")]' "$root/native/src/wallpaper.rs" \
    || fail 'wallpaper roots must be ~/Pictures/Wallpapers only'
grep -qF 'readonly property var directories: ["Pictures/Wallpapers"]' "$root/core/Config.qml" \
    || fail 'Config wallpaper directories must be ~/Pictures/Wallpapers only'

# The shell calls the native subcommand, not the deleted script.
grep -qF '"wallpaper", "library"' "$root/shell.qml" \
    || fail 'shell must call minimal-native wallpaper library'
# config::state() already includes "minimal"; do not append the component a
# second time or users receive a nested state/minimal/minimal marker.
grep -qF 'state().join("wallpapers-seeded")' "$root/native/src/wallpaper.rs" \
    || fail 'wallpaper seed marker must use the Minimal state directory once'
if grep -qF 'state().join("minimal/wallpapers-seeded")' "$root/native/src/wallpaper.rs"; then
    fail 'wallpaper seed marker must not duplicate the Minimal component'
fi

printf 'Wallpaper library tests passed.\n'
