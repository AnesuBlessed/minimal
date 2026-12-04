#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
source "$root/tests/lib.sh"
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
script="$root/scripts/wallpaper-library.sh"
mkdir -p "$tmp/home"
section 'create and reuse a personal library'
HOME="$tmp/home" bash "$script"
[[ -d $tmp/home/Pictures/Wallpapers ]] || fail 'wallpaper folder was not created'
printf 'keep me\n' > "$tmp/home/Pictures/Wallpapers/photo.png"
HOME="$tmp/home" bash "$script"
grep -qx 'keep me' "$tmp/home/Pictures/Wallpapers/photo.png"
section 'preserve user-managed Pictures symlinks'
mkdir -p "$tmp/link-home" "$tmp/custom-pictures"
ln -s "$tmp/custom-pictures" "$tmp/link-home/Pictures"
HOME="$tmp/link-home" bash "$script"
[[ -L $tmp/link-home/Pictures && -d $tmp/custom-pictures/Wallpapers ]]
section 'existing incompatible paths fail without replacement'
mkdir -p "$tmp/file-home/Pictures"
printf 'not a directory\n' > "$tmp/file-home/Pictures/Wallpapers"
HOME="$tmp/file-home" bash "$script" > "$tmp/out" 2> "$tmp/err" && fail 'file conflict was accepted'
grep -qx 'not a directory' "$tmp/file-home/Pictures/Wallpapers"
grep -q 'could not create' "$tmp/err"
HOME=relative bash "$script" > "$tmp/out" 2> "$tmp/err" && fail 'relative HOME was accepted'
printf 'Wallpaper library tests passed.\n'
