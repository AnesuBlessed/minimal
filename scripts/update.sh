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
# Minimal's picker stores user settings in this tracked file. Permit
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
# The new version's own recipe (scripts/build-native.sh) builds it.
[[ -f $tmp/source/scripts/build-native.sh ]] || fail 'Update is missing its native build script.'
# Test hook: MOCK_FAIL_BUILD=1 makes the build fail without a real toolchain.
[[ ${MOCK_FAIL_BUILD:-} != 1 ]] || fail 'Building the update failed (MOCK_FAIL_BUILD); nothing was updated.'
bash "$tmp/source/scripts/build-native.sh" "$tmp/source" "$tmp/output" "$tmp/cargo-target" 9>&- \
    || fail 'Building the update failed; nothing was updated.'
# Check again after a potentially long build; do not overwrite a changed tree.
[[ $(git symbolic-ref --quiet --short HEAD) == "$branch" && $(git rev-parse HEAD) == "$old" && \
   ( $mode == --rebuild || $(git rev-parse '@{upstream}^{commit}') == "$target" ) ]] \
   || fail 'Checkout or upstream changed while building; nothing was updated.'
current_worktree=$(worktree_state) || fail 'Checkout changed while building; nothing was updated.'
[[ $current_worktree == "$initial_worktree" ]] || fail 'Checkout changed while building; nothing was updated.'
artifacts=(minimal-native)
[[ ! -f $tmp/source/native/managed-images.cpp ]] || artifacts+=(libminimalimages.so)
for artifact in "${artifacts[@]}"; do
    [[ -f $tmp/output/$artifact && -s $tmp/output/$artifact && ! -L $tmp/output/$artifact ]] \
        || fail "Missing or unsafe output $artifact; nothing was updated."
done
check_build_paths() {
    local artifact
    [[ ! -L build && ( ! -e build || -d build ) ]] || fail "Unsafe build directory; $1."
    for artifact in "${artifacts[@]}"; do
        [[ ! -L build/$artifact && ( ! -e build/$artifact || -f build/$artifact ) ]] \
            || fail "Unsafe build/$artifact; $1."
    done
}
check_build_paths 'nothing was updated'
state=${XDG_STATE_HOME:-$HOME/.local/state}
[[ $state == /* ]] || fail 'XDG_STATE_HOME must be absolute.'
[[ ! -L $state/minimal-backups ]] || fail 'Unsafe backup directory.'
mkdir -p "$state/minimal-backups"
[[ -d $state/minimal-backups && -O $state/minimal-backups && ! -L $state/minimal-backups ]] || fail 'Unsafe backup directory.'
backup=$(mktemp -d "$state/minimal-backups/update-$(date +%Y%m%d-%H%M%S)-XXXXXXXX")
mkdir -p "$backup/build"
printf '%s\n' "$old" > "$backup/previous-commit"
printf '%s\n' "$target" > "$backup/new-commit"
for artifact in "${artifacts[@]}"; do
    if [[ -e build/$artifact ]]; then
        cp -p -- "build/$artifact" "$backup/build/$artifact"
    fi
done
printf 'Previous binaries and commit recorded in %s\n' "$backup"
# --ff-only never resets or overwrites local commits. Git itself refuses
# untracked-file collisions. A failure after this point requires manual review.
if [[ $old != "$target" ]]; then
    git merge --ff-only "$target" 9>&- || fail "Fast-forward failed; see $backup."
fi
stage=
cleanup_publication() {
    local rc=$?
    rm -rf -- "$tmp"
    if [[ -n $stage ]]; then rm -rf -- "$stage"; fi
    if (( rc != 0 )); then
        printf 'Update stopped during publication; see %s and run --rebuild after review.\n' "$backup" >&2
    fi
}
trap cleanup_publication EXIT
check_build_paths "review $backup"
mkdir -p build
# Prepare all files on the destination filesystem before replacing either.
# A running shell can keep using its existing image plugin mapping.
stage=$(mktemp -d 'build/.native.XXXXXXXX')
for artifact in "${artifacts[@]}"; do
    install -m 755 -- "$tmp/output/$artifact" "$stage/$artifact"
done
for artifact in "${artifacts[@]}"; do
    mv -fT -- "$stage/$artifact" "build/$artifact" || fail "Could not install $artifact; review $backup."
done
printf '\nUpdate complete. Restart Minimal/Quickshell to load shell changes.\n'
printf 'Personal configs, system services and SDDM were not changed; review release notes for manual deployment.\n'
# The project was renamed from Zenith; moving an install's folders needs the
# installer, which also redeploys the configs that point at them.
if [[ -d ${XDG_CONFIG_HOME:-$HOME/.config}/zenith && ! -L ${XDG_CONFIG_HOME:-$HOME/.config}/zenith ]]; then
    printf '\nZenith is now Minimal. Run scripts/minimal-update.sh once to move your\n'
    printf 'settings, wallpapers and this checkout to the new names (it backs up first).\n'
fi
