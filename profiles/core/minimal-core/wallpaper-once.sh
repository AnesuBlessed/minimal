#!/usr/bin/env bash
# Minimal core — put one wallpaper up at login and leave it there.
#
# Wayland has no compositor-side wallpaper API: some client must stay
# alive holding the surface. This profile chooses swaybg for that one job
# (single-purpose, no IPC daemon, no watcher) instead of a wallpaper
# service. If swaybg is already running this exits immediately, so a
# Hyprland config reload never stacks a second copy.
#
# The image is the first picture under the wallpaper dir (sorted by path,
# max depth 2). Override the directory with MINIMAL_CORE_WALLPAPER_DIR.
set -uo pipefail

have() { command -v "$1" >/dev/null 2>&1; }
have swaybg || exit 0

if have pgrep && pgrep -x swaybg >/dev/null 2>&1; then
    exit 0
fi

dir=${MINIMAL_CORE_WALLPAPER_DIR:-$HOME/Pictures/Wallpapers}
image=""
while IFS= read -r candidate; do
    image=$candidate
    break
done < <(find "$dir" -maxdepth 2 -type f \( \
    -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \
\) 2>/dev/null | sort)
[[ -n $image ]] || exit 0

exec swaybg -i "$image" -m fill
