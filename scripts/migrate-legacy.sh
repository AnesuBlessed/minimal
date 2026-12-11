#!/usr/bin/env bash
# One-time move from the project's old name (Zenith) to Minimal.
#
# install.sh runs this after taking its backup and before deploying, so an
# existing install keeps its settings, wallpapers, display layouts, palette,
# lock-screen cache, login video folder and backups. It only touches paths
# the old installer created; anything else is left alone. Running it again
# is harmless: once the old paths are gone there is nothing left to do.
#
# Per-user paths only. The system copies (/var/lib, the SDDM theme and its
# sddm.conf.d entry) need administrator rights and are moved by install.sh.
set -euo pipefail

ROOT_DIR="${MINIMAL_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
OLD=zenith OLD_TITLE=Zenith OLD_UPPER=ZENITH

note() { printf 'migrate: %s\n' "$*"; }

# Where the checkout was at the last install. minimal-update moves a checkout
# named after the old project (~/zenith) to ~/minimal before this runs.
prev_root=""
for file in "$CONFIG_HOME/minimal/root" "$CONFIG_HOME/$OLD/root"; do
    if [[ -z $prev_root && -f $file && ! -L $file ]]; then
        prev_root=$(head -n1 -- "$file")
    fi
done
[[ $prev_root == /?* && $prev_root != "$ROOT_DIR" ]] || prev_root=""

# Directories as old:new pairs. Their contents move as they are.
pairs=(
    "$CONFIG_HOME/$OLD:$CONFIG_HOME/minimal"
    "$STATE_HOME/$OLD:$STATE_HOME/minimal"
    "$STATE_HOME/$OLD-backups:$STATE_HOME/minimal-backups"
    "$CACHE_HOME/$OLD:$CACHE_HOME/minimal"
    "$DATA_HOME/$OLD:$DATA_HOME/minimal"
    "$DATA_HOME/fonts/$OLD:$DATA_HOME/fonts/minimal"
    "$HOME/Videos/$OLD_TITLE Login:$HOME/Videos/Minimal Login"
)

moved=()
for pair in "${pairs[@]}"; do
    old=${pair%%:*} new=${pair#*:}
    # A symlink or a non-directory was not made by the installer.
    [[ -d $old && ! -L $old ]] || continue
    if [[ ! -e $new && ! -L $new ]]; then
        mkdir -p -- "$(dirname -- "$new")"
        mv -- "$old" "$new"
        moved+=("$pair")
        note "moved $old -> $new"
        continue
    fi
    [[ -d $new && ! -L $new ]] || { note "kept $old: $new is not a folder"; continue; }
    # The new folder already exists (install.sh creates its backup folder
    # first): move over every entry whose name is free, never overwrite.
    clashes=0 merged=0
    while IFS= read -r -d '' entry; do
        name=${entry##*/}
        if [[ -e $new/$name || -L $new/$name ]]; then
            clashes=$((clashes + 1))
        else
            mv -- "$entry" "$new/$name"
            merged=$((merged + 1))
        fi
    done < <(find "$old" -mindepth 1 -maxdepth 1 -print0)
    if rmdir -- "$old" 2>/dev/null; then
        note "merged $old into $new"
    elif (( merged > 0 )); then
        note "merged $old into $new; $clashes item(s) that exist in both stay in $old"
    fi
    # Leftovers that clash were reported when they stayed behind; with nothing
    # moved this run there are no stored paths to rewrite either.
    if (( merged > 0 )); then moved+=("$pair"); fi
done

# Install logs are never rewritten: install.sh writes the current one while
# this runs, and `sed -i` replaces the file, so the installer would keep
# writing to a deleted copy and its progress view would stop updating.
find_text_files() {
    find "$1" -xdev -path "$STATE_HOME/minimal/install-logs" -prune \
        -o -type f -size -1024k -print0 2>/dev/null
}

# Settings and state files store absolute paths (the avatar, the current
# wallpaper, wallpaper library entries); symlinks such as the picker's
# wallpaper links point into the old folders too. Point them at the new ones.
escape() { printf '%s' "$1" | sed 's/[][\\/.*^$|&]/\\&/g'; }
rewrite_dirs=("$CONFIG_HOME/minimal" "$STATE_HOME/minimal" "$CACHE_HOME/minimal"
    "$DATA_HOME/minimal")
for pair in "${moved[@]}"; do
    old=${pair%%:*} new=${pair#*:}
    for dir in "${rewrite_dirs[@]}"; do
        [[ -d $dir && ! -L $dir ]] || continue
        # Text files under 1 MB; images, videos and fonts are never edited.
        while IFS= read -r -d '' file; do
            if grep -qIF -- "$old" "$file" 2>/dev/null; then
                sed -i "s/$(escape "$old")/$(escape "$new")/g" -- "$file"
            fi
        done < <(find_text_files "$dir")
        while IFS= read -r -d '' link; do
            target=$(readlink -- "$link")
            if [[ $target == "$old" || $target == "$old"/* ]]; then
                ln -sfn -- "$new${target#"$old"}" "$link"
            fi
        done < <(find "$dir" -xdev -type l -print0 2>/dev/null)
    done
done

# The checkout moved: stored paths and links into it follow. Paths are only
# rewritten with a trailing slash, so a sibling folder with a longer name
# that merely starts the same way is never touched.
if [[ -n $prev_root ]]; then
    for dir in "${rewrite_dirs[@]}"; do
        [[ -d $dir && ! -L $dir ]] || continue
        while IFS= read -r -d '' file; do
            if grep -qIF -- "$prev_root/" "$file" 2>/dev/null; then
                sed -i "s/$(escape "$prev_root/")/$(escape "$ROOT_DIR/")/g" -- "$file"
            fi
        done < <(find_text_files "$dir")
    done
    for dir in "${rewrite_dirs[@]}" "$HOME/.local/bin" "$CONFIG_HOME/fish/functions"; do
        [[ -d $dir && ! -L $dir ]] || continue
        while IFS= read -r -d '' link; do
            target=$(readlink -- "$link")
            if [[ $target == "$prev_root"/* ]]; then
                ln -sfn -- "$ROOT_DIR/${target#"$prev_root"/}" "$link"
            fi
        done < <(find "$dir" -xdev -type l -print0 2>/dev/null)
    done
    bashrc_prompt_line=("$HOME/.bashrc"
        "[ -f \"$prev_root/scripts/prompt.sh\" ] && source \"$prev_root/scripts/prompt.sh\""
        "[ -f \"$ROOT_DIR/scripts/prompt.sh\" ] && source \"$ROOT_DIR/scripts/prompt.sh\"")
    note "checkout moved: $prev_root -> $ROOT_DIR"
fi

# ~/.config/fastfetch was linked to the old config folder.
fastfetch_link="$CONFIG_HOME/fastfetch"
if [[ -L $fastfetch_link && $(readlink -- "$fastfetch_link") == "$CONFIG_HOME/$OLD/fastfetch" ]]; then
    ln -sfn -- "$CONFIG_HOME/minimal/fastfetch" "$fastfetch_link"
    note "relinked $fastfetch_link"
fi

# Managed markers the old scripts wrote into user files. Only the exact
# marker lines (and Kitty's managed include) change.
replace_line() {
    local file=$1 old_line=$2 new_line=$3
    [[ -f $file && ! -L $file ]] || return 0
    grep -qxF -- "$old_line" "$file" || return 0
    local tmp
    tmp=$(mktemp "$file.XXXXXX")
    awk -v old="$old_line" -v new="$new_line" '$0 == old { print new; next } { print }' \
        "$file" > "$tmp"
    cat -- "$tmp" > "$file"
    rm -f -- "$tmp"
    note "updated $(basename -- "$file")"
}
replace_line "$CONFIG_HOME/hypr/shortcuts.lua" \
    "-- $OLD_UPPER-MANAGED-SHORTCUTS" "-- MINIMAL-MANAGED-SHORTCUTS"
replace_line "$CONFIG_HOME/hypr/hypridle.conf" \
    "# $OLD_UPPER-MANAGED-IDLE" "# MINIMAL-MANAGED-IDLE"
kitty_dir="$CONFIG_HOME/kitty"
if [[ -f $kitty_dir/$OLD-theme.conf && ! -L $kitty_dir/$OLD-theme.conf ]]; then
    [[ -e $kitty_dir/minimal-theme.conf ]] || mv -- "$kitty_dir/$OLD-theme.conf" "$kitty_dir/minimal-theme.conf"
    rm -f -- "$kitty_dir/$OLD-theme.conf"
fi
replace_line "$kitty_dir/kitty.conf" \
    "# $OLD_UPPER-MANAGED-TERMINAL" "# MINIMAL-MANAGED-TERMINAL"
replace_line "$kitty_dir/kitty.conf" \
    "include $kitty_dir/$OLD-theme.conf" "include $kitty_dir/minimal-theme.conf"
replace_line "$HOME/.bashrc" "# Project $OLD_TITLE prompt" "# Project Minimal prompt"
if [[ -n $prev_root ]]; then
    replace_line "${bashrc_prompt_line[@]}"
fi

# Fish: the manual opt-in from INSTALL.md is a `source …/prompt.fish` line,
# often written with the old checkout (~/zenith/scripts) or config path. Point
# exactly that form at the stable ~/.config/minimal/scripts/prompt.fish, and
# a dangling fish_prompt link at the checkout. Nothing else in Fish changes.
fish_source='^([[:space:]]*source[[:space:]]+)(["'"'"']?)[^"'"'"'[:space:]]*/(zenith|\.config/zenith)/scripts/prompt\.fish\2([[:space:]]*)$'
for fish_file in "$CONFIG_HOME/fish/config.fish" "$CONFIG_HOME/fish/conf.d/"*.fish; do
    [[ -f $fish_file && -O $fish_file ]] || continue
    if grep -Eq -- "$fish_source" "$fish_file"; then
        sed -i --follow-symlinks -E "s#$fish_source#\1~/.config/minimal/scripts/prompt.fish\4#" -- "$fish_file"
        note "updated the prompt line in $(basename -- "$fish_file")"
    fi
done
fish_prompt_link="$CONFIG_HOME/fish/functions/fish_prompt.fish"
if [[ -L $fish_prompt_link && ! -e $fish_prompt_link \
        && $(readlink -- "$fish_prompt_link") == */zenith/scripts/prompt.fish ]]; then
    ln -sfn -- "$ROOT_DIR/scripts/prompt.fish" "$fish_prompt_link"
    note "relinked the Fish prompt"
fi

# Fastfetch logo files the old installer wrote next to its config.
for dir in "$CONFIG_HOME/minimal/fastfetch" "$CONFIG_HOME/fastfetch"; do
    logo="$dir/$OLD-logo.txt"
    [[ -f $logo && ! -L $logo ]] || continue
    if [[ -e $dir/minimal-logo.txt ]]; then rm -f -- "$logo"; else mv -- "$logo" "$dir/minimal-logo.txt"; fi
done

# Old commands, but only links that point into this checkout's scripts.
for cmd in "$OLD-fetch" "$OLD-login-preview" "$OLD-update"; do
    path="$HOME/.local/bin/$cmd"
    # (Links into a moved checkout were repointed above, so one check suffices.)
    if [[ -L $path && $(readlink -- "$path") == "$ROOT_DIR/scripts/"* ]]; then
        rm -f -- "$path"
        note "removed old command $cmd"
    fi
done

# Binaries built under the old names (build/ is not tracked).
for binary in "$ROOT_DIR/build/$OLD"-*; do
    [[ -f $binary && ! -L $binary ]] && rm -f -- "$binary"
done

# The GitHub repository was renamed too; GitHub redirects the old URL, but
# point the checkout at the new one so updates never depend on that.
if git -C "$ROOT_DIR" rev-parse --git-dir >/dev/null 2>&1; then
    url=$(git -C "$ROOT_DIR" remote get-url origin 2>/dev/null || true)
    case $url in
        *github.com[:/]AnesuBlessed/"$OLD"|*github.com[:/]AnesuBlessed/"$OLD".git)
            new_url=${url%.git}
            new_url="${new_url%"$OLD"}minimal.git"
            git -C "$ROOT_DIR" remote set-url origin "$new_url" && note "origin is now $new_url" ;;
    esac
fi
exit 0
