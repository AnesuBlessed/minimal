#!/usr/bin/env bash
# Create the existing user wallpaper discovery directory without changing any
# existing files, links or image collections. Shared by installer and shell.
set -euo pipefail
[[ -n ${HOME:-} && $HOME == /* ]] || { printf 'Wallpaper library: HOME must be an absolute path.\n' >&2; exit 1; }
dir=$HOME/Pictures/Wallpapers
if ! mkdir -p -- "$dir"; then
    printf 'Wallpaper library: could not create %s\n' "$dir" >&2
    exit 1
fi
