#!/usr/bin/env bash
# Update a Minimal checkout without running the installer or replacing user config.
set -euo pipefail
umask 077
fail() { printf 'Update: %s\n' "$*" >&2; exit 1; }
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
cd "$ROOT"
mode=${1:---check}
case "$mode" in --check|--apply|--rebuild) ;; *) fail 'Usage: scripts/update.sh [--check | --apply | --rebuild] [--yes]' ;; esac
[[ $# -le 2 && ( $# -lt 2 || ( $mode != --check && $2 == --yes ) ) ]] || fail 'Usage: scripts/update.sh [--check | --apply | --rebuild] [--yes]'
for command in git flock; do command -v "$command" >/dev/null || fail "Missing required command: $command"; done
[[ $(git rev-parse --show-toplevel) == "$ROOT" ]] || fail 'Run from a Minimal Git checkout.'
branch=$(git symbolic-ref --quiet --short HEAD) || fail 'Detached HEAD; select a branch before updating.'
gitdir=$(git rev-parse --absolute-git-dir)
exec 9>"$gitdir/minimal-update.lock"
flock -n 9 || fail 'Another Minimal update is already running.'
old=$(git rev-parse HEAD)
if [[ $mode == --rebuild ]]; then
    target=$old
    printf 'Rebuilding current commit: %s\n' "$old"
else
    remote=$(git config --get "branch.$branch.remote") || fail 'This branch has no configured upstream remote.'
    [[ $remote != . && $remote != -* && -n $remote ]] || fail 'A network or local remote upstream is required.'
    git rev-parse --symbolic-full-name '@{upstream}' >/dev/null 2>&1 || fail 'This branch has no configured upstream.'
    printf 'Fetching %s for branch %s...\n' "$remote" "$branch"
    git fetch --no-tags "$remote" 9>&- || fail 'Fetch failed; nothing was updated.'
    target=$(git rev-parse '@{upstream}^{commit}') || fail 'Upstream commit is unavailable.'
    printf 'Current: %s\nUpstream: %s\n' "$old" "$target"
    if [[ $old == "$target" ]]; then printf 'Already up to date. Use --rebuild to rebuild native components.\n'; exit 0; fi
    git merge-base --is-ancestor "$old" "$target" || fail 'Branch has diverged or is ahead; resolve it manually. Nothing was updated.'
fi
printf '\nChanges:\n'
git --no-pager log --oneline --no-decorate "$old..$target"
git --no-pager diff --stat "$old" "$target"
if [[ $mode == --check ]]; then
    printf '\nPreview only. Run scripts/update.sh --apply to build and fast-forward.\n'
    exit 0
fi
for command in tar gcc cargo; do command -v "$command" >/dev/null || fail "Missing required command: $command"; done
# Minimal's picker currently stores its layout in this tracked file. Permit
# precisely that unstaged regular-file edit only if the update does not touch
# it; Git can fast-forward while leaving it in place. Everything else remains
# a hard stop, including staged edits, symlinks and incoming config changes.
worktree_state() {
    local status hash
    status=$(git status --porcelain --untracked-files=all) || return 1
    if [[ -z $status ]]; then printf 'clean\n'; return 0; fi
    if [[ $status == ' M picker/config.json' && -f picker/config.json && ! -L picker/config.json ]] &&
       git diff --quiet "$old" "$target" -- picker/config.json; then
        hash=$(git hash-object -- picker/config.json) || return 1
        printf 'picker:%s\n' "$hash"
        return 0
    fi
    return 1
}
initial_worktree=$(worktree_state) || fail 'Working tree has local or untracked changes; commit, move, or back them up before updating.'
[[ $initial_worktree != picker:* ]] || printf 'Preserving your wallpaper picker configuration.\n'
if [[ ${2:-} != --yes ]]; then
    [[ -t 0 ]] || fail 'Confirmation required; run interactively or pass --yes.'
    printf '\nBuild and apply this fast-forward update? [y/N] '
    read -r answer
    [[ $answer == [yY] || $answer == [yY][eE][sS] ]] || fail 'Cancelled; nothing was updated.'
fi
# Build from the exact fetched commit in isolation before changing the live tree.
tmp=$(mktemp -d "${TMPDIR:-/tmp}/minimal-update.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/source" "$tmp/output"
git archive "$target" 9>&- | tar -xf - -C "$tmp/source" 9>&- || fail 'Could not stage update sources.'
[[ -f $tmp/source/native/Cargo.lock ]] || fail 'Update is missing its native build files.'
printf 'Building update before applying it...\n'
gcc -O3 -Wall -Wextra "$tmp/source/native/minimal-ctl.c" -o "$tmp/output/minimal-ctl" 9>&-
gcc -O3 -Wall -Wextra "$tmp/source/native/minimal-notifyctl.c" -o "$tmp/output/minimal-notifyctl" 9>&-
# Session agents (USB drives, polkit) speak D-Bus through libsystemd.
read -r -a sdbus <<< "$(pkg-config --cflags --libs libsystemd 2>/dev/null || echo -lsystemd)"
for agent in minimal-usbd minimal-polkit; do
    gcc -O2 -Wall -Wextra "$tmp/source/native/$agent.c" -o "$tmp/output/$agent" "${sdbus[@]}" 9>&-
done
cargo build --release --locked --manifest-path "$tmp/source/native/Cargo.toml" --target-dir "$tmp/cargo-target" 9>&-
cp -- "$tmp/cargo-target/release/minimal-native" "$tmp/output/minimal-native"
chmod 755 "$tmp/output/"*
# Check again after a potentially long build; do not overwrite a changed tree.
[[ $(git symbolic-ref --quiet --short HEAD) == "$branch" && $(git rev-parse HEAD) == "$old" && \
   ( $mode == --rebuild || $(git rev-parse '@{upstream}^{commit}') == "$target" ) ]] \
   || fail 'Checkout or upstream changed while building; nothing was updated.'
current_worktree=$(worktree_state) || fail 'Checkout changed while building; nothing was updated.'
[[ $current_worktree == "$initial_worktree" ]] || fail 'Checkout changed while building; nothing was updated.'
[[ ! -L build && ( ! -e build || -d build ) ]] || fail 'Unsafe build directory; nothing was updated.'
for name in minimal-ctl minimal-notifyctl minimal-native minimal-usbd minimal-polkit; do
    [[ ! -L build/$name && ( ! -e build/$name || -f build/$name ) ]] || fail "Unsafe build/$name; nothing was updated."
done
state=${XDG_STATE_HOME:-$HOME/.local/state}
[[ $state == /* ]] || fail 'XDG_STATE_HOME must be absolute.'
[[ ! -L $state/minimal-backups ]] || fail 'Unsafe backup directory.'
mkdir -p "$state/minimal-backups"
[[ -d $state/minimal-backups && -O $state/minimal-backups && ! -L $state/minimal-backups ]] || fail 'Unsafe backup directory.'
backup=$(mktemp -d "$state/minimal-backups/update-$(date +%Y%m%d-%H%M%S)-XXXXXXXX")
mkdir -p "$backup/build"
printf '%s\n' "$old" > "$backup/previous-commit"
printf '%s\n' "$target" > "$backup/new-commit"
for name in minimal-ctl minimal-notifyctl minimal-native minimal-usbd minimal-polkit; do
    if [[ -e build/$name ]]; then cp -p -- "build/$name" "$backup/build/$name"; fi
done
printf 'Previous binaries and commit recorded in %s\n' "$backup"
# --ff-only never resets or overwrites local commits. Git itself refuses
# untracked-file collisions. A failure after this point requires manual review.
if [[ $old != "$target" ]]; then
    git merge --ff-only "$target" 9>&- || fail "Fast-forward failed; see $backup."
fi
trap 'rc=$?; rm -rf -- "$tmp"; if (( rc != 0 )); then printf "Update stopped during publication; see %s and run --rebuild after review.\n" "$backup" >&2; fi' EXIT
mkdir -p build
for name in minimal-ctl minimal-notifyctl minimal-native minimal-usbd minimal-polkit; do
    [[ ! -L build/$name && ( ! -e build/$name || -f build/$name ) ]] || fail "Unsafe build/$name after checkout update; review $backup."
    stage=$(mktemp "build/.${name}.XXXXXXXX")
    cp -- "$tmp/output/$name" "$stage"
    chmod 755 "$stage"
    mv -f -- "$stage" "build/$name" || fail "Binary install failed after checkout update; review $backup."
done
printf '\nUpdate complete. Restart Minimal/Quickshell to load shell changes.\n'
printf 'Personal configs, system services and SDDM were not changed; review release notes for manual deployment.\n'
# The project was renamed from Zenith; moving an install's folders needs the
# installer, which also redeploys the configs that point at them.
if [[ -d ${XDG_CONFIG_HOME:-$HOME/.config}/zenith && ! -L ${XDG_CONFIG_HOME:-$HOME/.config}/zenith ]]; then
    printf '\nZenith is now Minimal. Run scripts/minimal-update.sh once to move your\n'
    printf 'settings, wallpapers and this checkout to the new names (it backs up first).\n'
fi
