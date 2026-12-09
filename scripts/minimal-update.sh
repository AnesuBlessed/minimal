#!/usr/bin/env bash
# minimal-update — bring Minimal up to date in one step.
#
#   minimal-update           fetch main, redeploy with install.sh, restart the shell
#   minimal-update --yes     the same without install.sh's confirmation prompt
#   minimal-update --full    also upgrade the whole system (pacman -Syu)
#
# By default the system upgrade is skipped when every package Minimal needs
# is already installed (install.sh --skip-upgrade), so an update takes
# seconds; a missing package still gets the full upgrade, since Arch does
# not support partial upgrades. Upgrade the system yourself with
# `sudo pacman -Syu`, or pass --full. Other install.sh options (such as
# --plain) are passed through. Local edits
# are set aside with `git stash` (listed by `git stash list`), never lost; the
# wallpaper picker's layout choice is kept when the update leaves that file
# alone. install.sh backs up configuration before it changes anything.
#
# A checkout still in a folder named after the project's old name (~/zenith)
# moves to ~/minimal first; install.sh then repoints everything at it. If the
# install stops before it deploys, the checkout moves back.
set -euo pipefail

# Everything runs from main(), which bash reads completely before it starts:
# the update rewrites this very file, so nothing may be read from it later.
main() {
    note() { printf 'minimal-update: %s\n' "$*"; }
    fail() { printf 'minimal-update: %s\n' "$*" >&2; exit 1; }
    # The shell owns the desktop notification service, so it is gone while
    # the shell restarts. Wait quietly (up to 15 s) until the new shell owns
    # it again: anything that notifies the moment this command ends (fish's
    # `done` plugin on CachyOS, for one) otherwise fails with "The name is
    # not activatable".
    wait_for_notifications() {
        command -v busctl >/dev/null 2>&1 || return 0
        local i owner
        for ((i = 0; i < 75; i++)); do
            owner=$(busctl --user call org.freedesktop.DBus /org/freedesktop/DBus \
                org.freedesktop.DBus NameHasOwner s org.freedesktop.Notifications 2>/dev/null) || owner=
            [[ $owner == *true* ]] && return 0
            sleep 0.2
        done
        note "the shell is still starting; notifications are back in a moment"
    }
    # The old shell keeps the notification service until its process is gone,
    # and on a slow CPU that takes longer than any fixed pause. Starting the
    # new shell earlier lets wait_for_notifications see the *old* owner and
    # return at once; the old shell then exits and the name is briefly free,
    # which is exactly when fish's `done` notification arrives. So wait for
    # the old process to end (5 s at most, then force it) before starting.
    stop_old_shell() {
        pkill -x quickshell >/dev/null 2>&1 || return 0
        local i
        for ((i = 0; i < 50; i++)); do
            pgrep -x quickshell >/dev/null 2>&1 || return 0
            sleep 0.1
        done
        pkill -KILL -x quickshell >/dev/null 2>&1 || true
        sleep 0.2
    }

    local config="${XDG_CONFIG_HOME:-$HOME/.config}"
    local root="" file self candidate
    for file in "$config/minimal/root" "$config/zenith/root"; do
        [[ -z $root && -f $file ]] && root=$(head -n1 -- "$file")
    done
    if [[ -z $root || ! -d $root/.git ]]; then
        root=""
        self=$(readlink -f -- "${BASH_SOURCE[0]}" 2>/dev/null || true)
        candidate=${self%/scripts/*}
        if [[ -n $self && $candidate != "$self" && -f $candidate/install.sh && -d $candidate/.git ]]; then
            root=$candidate
        else
            for candidate in "$HOME/minimal" "$HOME/zenith"; do
                [[ -z $root && -f $candidate/install.sh && -d $candidate/.git ]] && root=$candidate
            done
        fi
    fi
    [[ -n $root ]] || fail "could not find the Minimal checkout (expected ~/minimal)."
    command -v git >/dev/null 2>&1 || fail "git is required."

    # The checkout's folder follows the rename too.
    local moved_from=""
    if [[ ${root##*/} == zenith ]]; then
        local target="${root%/*}/minimal"
        if [[ -e $target || -L $target ]]; then
            note "keeping the checkout in $root: $target already exists."
        else
            cd /
            mv -- "$root" "$target"
            moved_from=$root
            root=$target
            note "moved the checkout to $root"
        fi
    fi
    cd "$root"

    local before
    before=$(git rev-parse --short HEAD 2>/dev/null || printf 'unknown')

    # The picker writes its layout choice into a tracked file; keep it unless
    # the update changes that file itself.
    local picker="picker/config.json" picker_copy=""
    if [[ -f $picker && ! -L $picker ]] && ! git diff --quiet HEAD -- "$picker" 2>/dev/null; then
        picker_copy=$(mktemp)
        cp -- "$picker" "$picker_copy"
    fi
    # Mode-only differences (install.sh marks scripts executable) are not
    # local changes; stashing them would strip the executable bit again.
    if [[ -n $(git -c core.fileMode=false status --porcelain -- . ":(exclude)$picker") ]]; then
        git -c core.fileMode=false stash push -q -u -m "minimal-update $(date +%F-%H%M) from $before" -- . ":(exclude)$picker"
        note "set your local changes aside: git stash list (newest first)"
    fi

    note "fetching the latest version..."
    git fetch -q origin || fail "could not reach origin; check the network and try again."
    git checkout -q main 2>/dev/null || git checkout -q -B main origin/main
    # `git stash` only protects the worktree. A local commit on main is not
    # stashed, and reset --hard would delete it without a trace. Refuse to
    # update in that case; the user can rebase or make a backup branch.
    if ! git merge-base --is-ancestor HEAD origin/main 2>/dev/null; then
        fail "main has local commits that origin/main does not contain; they would be lost. " \
             "Back them up (git branch backup/\$(date +%F)) or rebase before updating."
    fi
    git reset -q --hard origin/main
    if [[ -n $picker_copy ]]; then
        if git diff --quiet "$before" HEAD -- "$picker" 2>/dev/null; then
            cp -- "$picker_copy" "$picker"
        else
            note "the wallpaper picker's settings changed upstream; choose your layout again."
        fi
        rm -f -- "$picker_copy"
    fi

    # The updater restarts the shell in place; rebooting here would take the
    # machine down in the middle of a desktop update.
    local -a install_args=(--skip-upgrade --no-reboot)
    local arg
    for arg in "$@"; do
        if [[ $arg == --full ]]; then
            install_args=(--no-reboot)
        fi
    done
    for arg in "$@"; do
        [[ $arg == --full ]] || install_args+=("$arg")
    done

    note "redeploying with install.sh (it backs up first)..."
    if ! ./install.sh "${install_args[@]}"; then
        # Undo the folder move unless install.sh already pointed the desktop
        # at the new location.
        if [[ -n $moved_from && $(head -n1 -- "$config/minimal/root" 2>/dev/null) != "$root" \
                && ! -e $moved_from ]]; then
            cd /
            mv -- "$root" "$moved_from" && note "moved the checkout back to $moved_from"
        fi
        # install.sh backups and deploys before it verifies, so most of the
        # work is usually already done at this point; say so instead of
        # claiming nothing changed.
        fail "install.sh stopped before the update finished (see the lines above); the shell was not restarted. Run minimal-update again once the cause is fixed."
    fi

    # Load the new shell. Only inside a running Hyprland session.
    if [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && command -v quickshell >/dev/null 2>&1; then
        stop_old_shell
        # shell-run.sh restarts the shell should it ever stop on its own.
        if setsid -f bash "$root/scripts/shell-run.sh" >/dev/null 2>&1; then
            wait_for_notifications
        else
            note "start the shell with: setsid -f bash $root/scripts/shell-run.sh"
        fi
    else
        note "log in to Hyprland to load the new shell."
    fi
    printf '\nMinimal is up to date: %s (was %s)\n' "$(git log --oneline -1)" "$before"
    if [[ -n $moved_from ]]; then
        printf 'The checkout now lives in %s. Log out and back in once so every\n' "$root"
        printf 'startup program uses the new folder.\n'
    fi
}

main "$@"
exit
