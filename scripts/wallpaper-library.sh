#!/usr/bin/env bash
# The wallpaper folder: ~/Pictures/Wallpapers is the only place the pickers
# look (native wallpaper::roots). Shared by the installer and the shell.
#
# Creates the folder and, once, copies Minimal's bundled wallpapers into it so
# a fresh install has something to pick, together with anything in Minimal's
# old private folder (~/.local/share/minimal/wallpapers), which the pickers no
# longer read. Existing files are never replaced, and a marker records the
# copy, so a wallpaper the user deletes afterwards stays deleted.
set -euo pipefail
[[ -n ${HOME:-} && $HOME == /* ]] || { printf 'Wallpaper library: HOME must be an absolute path.\n' >&2; exit 1; }
dir=$HOME/Pictures/Wallpapers
if ! mkdir -p -- "$dir"; then
    printf 'Wallpaper library: could not create %s\n' "$dir" >&2
    exit 1
fi

root=${MINIMAL_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)}
marker=${XDG_STATE_HOME:-$HOME/.local/state}/minimal/wallpapers-seeded
if [[ ! -e $marker ]]; then
    for source in "$root/wallpapers" "${XDG_DATA_HOME:-$HOME/.local/share}/minimal/wallpapers"; do
        [[ -d $source ]] || continue
        for entry in "$source"/*; do
            [[ -e $entry ]] || continue
            cp -Rn -- "$entry" "$dir/" \
                || { printf 'Wallpaper library: could not copy %s\n' "$entry" >&2; exit 1; }
        done
    done
    mkdir -p -- "$(dirname -- "$marker")"
    : > "$marker"
fi
