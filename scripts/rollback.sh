#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — undo the last update
# =============================================================================
# minimal-update records the version it replaces (the commit, plus a copy of
# the native binaries in build/) before it changes anything. That one step
# back can then be taken without a network, a compiler or a password:
#
#   rollback.sh record <commit>   minimal-update, after checking out the new
#                                 version and before rebuilding: remember
#                                 <commit> and the current build/ as "the
#                                 version before"; the
#                                 update counts as unconfirmed until the new
#                                 shell has run for a minute
#   rollback.sh confirm           shell-run.sh: the new shell runs; keep the
#                                 record (for --rollback) but stop treating
#                                 the update as suspect
#   rollback.sh pending           exit 0 when the running checkout is an
#                                 unconfirmed update (shell-run.sh rolls it
#                                 back by itself if the shell will not start)
#   rollback.sh status            AVAILABLE <what> | NONE (safe mode, doctor)
#   rollback.sh shell             go back: the checkout to the recorded commit
#                                 and the binaries to the recorded copies.
#                                 Local edits are stashed, never lost. The
#                                 version gone back from is "held": the next
#                                 minimal-update skips it until main moves on
#   rollback.sh held              print the held commit, if any
#   rollback.sh release           forget the held commit
#
# The configs install.sh deployed (Hyprland, SDDM, ...) stay as they are;
# `minimal-update --rollback` runs this and then install.sh to redeploy
# them for the older version too.
set -uo pipefail

ROOT=$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/.." && pwd -P)
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/minimal/rollback
BINARIES=(minimal-ctl minimal-notifyctl minimal-native minimal-usbd minimal-polkit)
PICKER=picker/config.json

fail() { printf 'rollback: %s\n' "$*" >&2; exit 1; }
git_() { git -C "$ROOT" "$@"; }

record() {
    local commit=${1:-}
    [[ -n $commit ]] || fail "usage: rollback.sh record <commit>"
    commit=$(git_ rev-parse --verify -q "$commit^{commit}") || fail "unknown commit: $1"
    local tmp
    mkdir -p -- "${STATE%/*}" || fail "cannot create ${STATE%/*}"
    tmp=$(mktemp -d "${STATE%/*}/rollback.XXXXXX") || fail "cannot write ${STATE%/*}"
    mkdir -p "$tmp/build"
    local name
    for name in "${BINARIES[@]}"; do
        [[ -f $ROOT/build/$name && ! -L $ROOT/build/$name ]] && cp -p -- "$ROOT/build/$name" "$tmp/build/$name"
    done
    printf '%s\n' "$commit" > "$tmp/previous-commit"
    printf '%s\n' "$(git_ log -1 --format='%h %cs' "$commit")" > "$tmp/previous-label"
    # Called once the new version is checked out: that is the one to confirm.
    git_ rev-parse HEAD > "$tmp/new-commit"
    : > "$tmp/pending"
    # The held commit survives a new record: it is about what main offers.
    [[ -f $STATE/held ]] && cp -p -- "$STATE/held" "$tmp/held"
    rm -rf -- "$STATE.old"
    if [[ -d $STATE ]]; then mv -- "$STATE" "$STATE.old"; fi
    mv -- "$tmp" "$STATE" || fail "cannot write $STATE"
    rm -rf -- "$STATE.old"
    echo "RECORDED $(cat "$STATE/previous-label")"
}

previous() {
    [[ -f $STATE/previous-commit ]] || return 1
    local commit
    commit=$(head -n 1 -- "$STATE/previous-commit")
    git_ cat-file -e "$commit^{commit}" 2>/dev/null || return 1
    [[ $commit != "$(git_ rev-parse HEAD 2>/dev/null)" ]] || return 1
    printf '%s\n' "$commit"
}

pending() {
    [[ -f $STATE/pending ]] && previous >/dev/null || return 1
    # Only the update that was recorded counts, not a later manual checkout.
    if [[ -f $STATE/new-commit ]]; then
        [[ $(head -n 1 -- "$STATE/new-commit") == "$(git_ rev-parse HEAD 2>/dev/null)" ]] || return 1
    fi
    return 0
}

status() {
    if previous >/dev/null; then
        echo "AVAILABLE back to $(cat "$STATE/previous-label" 2>/dev/null || previous | cut -c1-7)"
    else
        echo "NONE"
    fi
}

go_back() {
    local target current branch picker_copy="" name stage
    target=$(previous) || fail "there is no earlier version recorded (minimal-update records one)."
    current=$(git_ rev-parse HEAD) || fail "not a git checkout: $ROOT"
    branch=$(git_ symbolic-ref --quiet --short HEAD) || fail "the checkout is not on a branch."
    if [[ -f $ROOT/$PICKER && ! -L $ROOT/$PICKER ]]; then
        picker_copy=$(mktemp) && cp -- "$ROOT/$PICKER" "$picker_copy"
    fi
    if [[ -n $(git_ -c core.fileMode=false status --porcelain -- . ":(exclude)$PICKER") ]]; then
        git_ -c core.fileMode=false stash push -q -u -m "minimal rollback $(date +%F-%H%M) from ${current:0:7}" \
            -- . ":(exclude)$PICKER" || fail "could not set local changes aside; nothing was changed."
        echo "NOTE local changes set aside: git stash list"
    fi
    git_ reset -q --hard "$target" || fail "could not check out ${target:0:7}."
    if [[ -n $picker_copy ]]; then
        git_ diff --quiet "$target" "$current" -- "$PICKER" 2>/dev/null && cp -- "$picker_copy" "$ROOT/$PICKER"
        rm -f -- "$picker_copy"
    fi
    mkdir -p -- "$ROOT/build"
    for name in "${BINARIES[@]}"; do
        [[ -f $STATE/build/$name ]] || continue
        stage=$(mktemp "$ROOT/build/.$name.XXXXXX") || continue
        cp -p -- "$STATE/build/$name" "$stage" && chmod 755 "$stage" && mv -f -- "$stage" "$ROOT/build/$name"
    done
    printf '%s\n' "$current" > "$STATE/held"
    # This version is now the current one; there is no step further back.
    rm -f -- "$STATE/pending" "$STATE/previous-commit" "$STATE/new-commit"
    rm -rf -- "$STATE/build"
    echo "ROLLED_BACK on $branch from ${current:0:7} to $(git_ log -1 --format='%h %cs' HEAD)"
}

case ${1:-} in
    record) shift; record "$@" ;;
    confirm) rm -f -- "$STATE/pending" ;;
    pending) pending ;;
    status) status ;;
    shell) go_back ;;
    held) [[ -f $STATE/held ]] && head -n 1 -- "$STATE/held" ;;
    release) rm -f -- "$STATE/held" ;;
    *) sed -n '5,30p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
