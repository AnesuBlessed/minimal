#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
source "$root/tests/lib.sh"
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
script="$root/scripts/wallpaper-library.sh"
mkdir -p "$tmp/home"
section 'create and reuse a personal library'
env -u XDG_STATE_HOME -u XDG_DATA_HOME HOME="$tmp/home" MINIMAL_ROOT="$tmp/norepo" bash "$script"
[[ -d $tmp/home/Pictures/Wallpapers ]] || fail 'wallpaper folder was not created'
printf 'keep me\n' > "$tmp/home/Pictures/Wallpapers/photo.png"
env -u XDG_STATE_HOME -u XDG_DATA_HOME HOME="$tmp/home" MINIMAL_ROOT="$tmp/norepo" bash "$script"
grep -qx 'keep me' "$tmp/home/Pictures/Wallpapers/photo.png"
section 'preserve user-managed Pictures symlinks'
mkdir -p "$tmp/link-home" "$tmp/custom-pictures"
ln -s "$tmp/custom-pictures" "$tmp/link-home/Pictures"
env -u XDG_STATE_HOME -u XDG_DATA_HOME HOME="$tmp/link-home" MINIMAL_ROOT="$tmp/norepo" bash "$script"
[[ -L $tmp/link-home/Pictures && -d $tmp/custom-pictures/Wallpapers ]]
section 'existing incompatible paths fail without replacement'
mkdir -p "$tmp/file-home/Pictures"
printf 'not a directory\n' > "$tmp/file-home/Pictures/Wallpapers"
HOME="$tmp/file-home" bash "$script" > "$tmp/out" 2> "$tmp/err" && fail 'file conflict was accepted'
grep -qx 'not a directory' "$tmp/file-home/Pictures/Wallpapers"
grep -q 'could not create' "$tmp/err"
HOME=relative bash "$script" > "$tmp/out" 2> "$tmp/err" && fail 'relative HOME was accepted'
section 'bundled wallpapers are copied into the folder once'
mkdir -p "$tmp/repo/wallpapers/Set" "$tmp/seed-home/Pictures/Wallpapers/Set"
printf 'bundled\n' > "$tmp/repo/wallpapers/Set/a.png"
printf 'bundled b\n' > "$tmp/repo/wallpapers/Set/b.png"
printf 'mine\n' > "$tmp/seed-home/Pictures/Wallpapers/Set/b.png"
seed() { env -u XDG_STATE_HOME -u XDG_DATA_HOME HOME="$tmp/seed-home" MINIMAL_ROOT="$tmp/repo" bash "$script"; }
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
printf 'Wallpaper library tests passed.\n'
