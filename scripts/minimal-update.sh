#!/usr/bin/env bash
# minimal-update — bring Minimal up to date in one step.
#
#   minimal-update                fetch main and redeploy with install.sh
#   minimal-update --reboot       reboot after success (with a cancelable countdown)
#   minimal-update --no-reboot    never prompt or reboot after success
#   minimal-update --yes          skip install.sh's confirmation prompt
#   minimal-update --plain        plain installer log instead of the full-screen view
#   minimal-update --full         also upgrade the whole system (pacman -Syu)
#   minimal-update --reboot-delay N
#                                 seconds before the update reboot countdown
#                                 (default 10; also --reboot-delay=N)
#   minimal-update --replace-display-manager
#                                 replace another display manager with SDDM
#   minimal-update --rollback     go back to the version before the last update
#   minimal-update --force        install the newest version even when it is
#                                 the one you went back from
#   minimal-update --help         show these options
#
# Each update records the version it replaces (scripts/rollback.sh). If the
# new shell will not start after the reboot, shell-run.sh goes back to it by
# itself; a version you went back from is skipped until main has a newer one.
#
# By default the system upgrade is skipped when every package Minimal needs
# is already installed (install.sh --skip-upgrade), so an update takes
# seconds; a missing package still gets the full upgrade, since Arch does
# not support partial upgrades. Upgrade the system yourself with
# `sudo pacman -Syu`, or pass --full. The other install.sh options above are
# passed through; anything else is rejected before git, the checkout or the
# system is touched. Local edits
# are set aside with `git stash` (listed by `git stash list`), never lost; the
# wallpaper picker's settings are kept when the update leaves that file
# alone. install.sh backs up configuration before it changes anything.
#
# A checkout still in a folder named after the project's old name (~/zenith)
# moves to ~/minimal only after update preflight/fetch (or rollback) succeeds;
# install.sh then repoints everything at it. A failed install restores the path
# unless deployment already recorded the new root.
set -euo pipefail

# Everything runs from main(), which bash reads completely before it starts:
# the update rewrites this very file, so nothing may be read from it later.
main() {
    note() { printf 'minimal-update: %s\n' "$*"; }
    fail() { printf 'minimal-update: %s\n' "$*" >&2; exit 1; }
    usage() {
        cat <<'USAGE'
Usage: minimal-update [--yes] [--plain] [--full] [--reboot | --no-reboot]
                      [--reboot-delay N] [--replace-display-manager]
                      [--rollback] [--force] [--help]
  --yes             skip install.sh's confirmation prompt
  --plain           plain installer log instead of the full-screen view
  --full            upgrade the whole system (pacman -Syu) too
  --reboot          reboot after success (cancelable countdown)
  --no-reboot       never prompt or reboot after success
  --reboot-delay N  seconds before the update reboot countdown (default 10)
  --replace-display-manager  replace another display manager with SDDM
  --rollback        go back to the version before the last update
  --force           install the newest version even after --rollback
USAGE
    }
    finish_update() {
        case $reboot_mode in
            now)
                exec bash "$root/scripts/reboot-after.sh" update "${MINIMAL_REBOOT_DELAY:-10}"
                ;;
            ask)
                if [[ -t 0 && -t 1 ]]; then
                    local answer=""
                    printf '\nReboot now to load the update? [y/N] '
                    IFS= read -r answer || answer=""
                    case $answer in
                        y|Y|yes|YES|Yes)
                            exec bash "$root/scripts/reboot-after.sh" update "${MINIMAL_REBOOT_DELAY:-10}"
                            ;;
                    esac
                fi
                ;;
        esac
        printf '\nThe update is installed. The current session is unchanged; some changes take effect after a reboot.\n'
        printf 'Reboot when ready with: systemctl reboot\n'
    }
    # Leave a what's-new notice for the shell to show once after the reboot:
    # the commits between the old and new version, newest first.
    write_whats_new() { # old_commit
        local old="$1" state_dir changes body title
        state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/minimal"
        if [[ -z $old || $old == "$(git rev-parse HEAD)" ]]; then
            return
        fi
        mkdir -p -- "$state_dir"
        changes=$(git log --pretty='%s' "$old"..HEAD 2>/dev/null | head -20)
        if [[ -z $changes ]]; then
            return
        fi
        # JSON-encode the lines (quotes, backslashes and control chars).
        body=$(printf '%s' "$changes" \
            | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/  /g' \
            | sed -e ':a' -e 'N' -e '$!ba' -e 's/\n/\\n/g')
        title="Minimal updated to $(git log --oneline -1 | cut -d' ' -f1)"
        printf '{"title":%s,"body":%s,"urgent":false}\n' \
            "\"$title\"" "\"$body\"" > "$state_dir/whats-new.json" 2>/dev/null \
            || note "could not write the what's-new notice; the shell will not show it."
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

    # Do not move a legacy checkout until all non-destructive preflight has
    # succeeded. In particular, a failed fetch must leave ~/zenith untouched.
    local moved_from="" legacy_target=""
    if [[ ${root##*/} == zenith ]]; then
        legacy_target="${root%/*}/minimal"
        if [[ -e $legacy_target || -L $legacy_target ]]; then
            note "keeping the checkout in $root: $legacy_target already exists."
            legacy_target=""
        fi
    fi
    restore_legacy_checkout() {
        local rc=$?
        if (( rc != 0 )) && [[ -n $moved_from && -d $root \
                && ! -e $moved_from && ! -L $moved_from \
                && $(head -n1 -- "$config/minimal/root" 2>/dev/null) != "$root" ]]; then
            cd /
            if mv -- "$root" "$moved_from"; then
                note "moved the checkout back to $moved_from"
            else
                note "could not move the checkout back to $moved_from"
            fi
        fi
        return "$rc"
    }
    trap restore_legacy_checkout EXIT
    move_legacy_checkout() {
        [[ -n $legacy_target ]] || return 0
        if [[ -e $legacy_target || -L $legacy_target ]]; then
            note "keeping the checkout in $root: $legacy_target already exists."
            legacy_target=""
            return 0
        fi
        local old_root="$root"
        cd /
        mv -- "$old_root" "$legacy_target" || fail "could not move the checkout to $legacy_target."
        moved_from=$old_root
        root=$legacy_target
        cd "$root"
        note "moved the checkout to $root"
    }
    cd "$root"

    # Every option is checked here, before any git command, stash or move, so
    # a typo fails while nothing has changed yet. Only the install.sh options
    # below are passed on; an unknown option is an error, not a surprise for
    # install.sh to reject after the checkout was reset.
    local rollback=false force=false full=false reboot_mode=ask
    local -a passthrough=()
    while (($#)); do
        case $1 in
            -h|--help) usage; exit 0 ;;
            --rollback) rollback=true ;;
            --force) force=true ;;
            --full) full=true ;;
            --reboot) reboot_mode=now ;;
            --no-reboot) reboot_mode=never ;;
            --yes|--plain|--skip-upgrade|--replace-display-manager) passthrough+=("$1") ;;
            --reboot-delay)
                (($# >= 2)) || fail '--reboot-delay needs a number of seconds; see minimal-update --help.'
                [[ $2 =~ ^[0-9]{1,4}$ ]] && (( 10#$2 <= 3600 )) \
                    || fail "--reboot-delay takes a whole number of seconds, 0 to 3600; nothing was changed."
                passthrough+=("$1" "$2")
                shift ;;
            --reboot-delay=*)
                [[ ${1#--reboot-delay=} =~ ^[0-9]{1,4}$ ]] && (( 10#${1#--reboot-delay=} <= 3600 )) \
                    || fail "--reboot-delay takes a whole number of seconds, 0 to 3600; nothing was changed."
                passthrough+=("$1") ;;
            *) fail "unknown option '$1'. Run 'minimal-update --help' for the options; nothing was changed." ;;
        esac
        shift
    done
    set -- "${passthrough[@]}"
    # The arguments install.sh receives: --skip-upgrade unless --full asked for
    # the whole system upgrade, then the passed-through options in order.
    local -a install_args=()
    $full || install_args+=(--skip-upgrade)
    install_args+=("$@")

    if $rollback; then
        [[ -f scripts/rollback.sh ]] || fail "this version cannot roll back yet; update once first."
        bash scripts/rollback.sh shell || fail "nothing was changed."
        move_legacy_checkout
        note "redeploying the earlier version with install.sh..."
        MINIMAL_REBOOT_BY_CALLER=1 ./install.sh "${install_args[@]}" \
            || fail "install.sh stopped (see above); the earlier version is checked out. Run ./install.sh from the checkout to finish; the machine was not rebooted."
        printf '\nMinimal went back to %s. minimal-update skips the version you left until a newer one is out.\n' \
            "$(git log --oneline -1)"
        finish_update
    fi

    local before before_full
    before=$(git rev-parse --short HEAD 2>/dev/null || printf 'unknown')
    before_full=$(git rev-parse HEAD 2>/dev/null || true)

    # The picker stores user settings in a tracked file; keep them unless
    # the update changes that file itself.
    local picker="picker/config.json" picker_copy="" stashed=false
    if [[ -f $picker && ! -L $picker ]] && ! git diff --quiet HEAD -- "$picker" 2>/dev/null; then
        picker_copy=$(mktemp)
        cp -- "$picker" "$picker_copy"
    fi
    # Mode-only differences (install.sh marks scripts executable) are not
    # local changes; stashing them would strip the executable bit again.
    if [[ -n $(git -c core.fileMode=false status --porcelain -- . ":(exclude)$picker") ]]; then
        git -c core.fileMode=false stash push -q -u -m "minimal-update $(date +%F-%H%M) from $before" -- . ":(exclude)$picker"
        stashed=true
        note "set your local changes aside: git stash list (newest first)"
    fi

    note "fetching the latest version..."
    git fetch -q origin || fail "could not reach origin; check the network and try again."
    # A version you rolled back from is not installed again by itself.
    local held=""
    [[ -f scripts/rollback.sh ]] && held=$(bash scripts/rollback.sh held 2>/dev/null || true)
    if [[ -n $held ]]; then
        if [[ $(git rev-parse origin/main) == "$held" ]] && ! $force; then
            note "the newest version (${held:0:7}) is the one you went back from; nothing newer yet."
            note "minimal-update --force installs it anyway."
            if $stashed; then git stash pop -q && note "your local changes are back in place."; fi
            [[ -n $picker_copy ]] && rm -f -- "$picker_copy"
            exit 0
        fi
        bash scripts/rollback.sh release
    fi
    git checkout -q main 2>/dev/null || git checkout -q -B main origin/main
    # `git stash` only protects the worktree. A local commit on main is not
    # stashed, and reset --hard would delete it without a trace. Refuse to
    # update in that case; the user can rebase or make a backup branch.
    if ! git merge-base --is-ancestor HEAD origin/main 2>/dev/null; then
        fail "main has local commits that origin/main does not contain; they would be lost. " \
             "Back them up (git branch backup/\$(date +%F)) or rebase before updating."
    fi
    git reset -q --hard origin/main
    # Remember the version just replaced (commit and binaries, before
    # install.sh rebuilds them) for --rollback and the automatic undo.
    if [[ -n $before_full && $before_full != "$(git rev-parse HEAD)" && -f scripts/rollback.sh ]]; then
        bash scripts/rollback.sh record "$before_full" >/dev/null \
            || note "could not record the previous version; --rollback will not be available."
    fi
    if [[ -n $picker_copy ]]; then
        if git diff --quiet "$before" HEAD -- "$picker" 2>/dev/null; then
            cp -- "$picker_copy" "$picker"
        else
            note "the wallpaper picker's settings changed upstream; review them again."
        fi
        rm -f -- "$picker_copy"
    fi

    # The installer must not reboot halfway through deployment. Once the
    # summary is printed, finish_update asks first unless --reboot was given.
    move_legacy_checkout
    note "redeploying with install.sh (it backs up first)..."
    if ! MINIMAL_REBOOT_BY_CALLER=1 ./install.sh "${install_args[@]}"; then
        # install.sh backs up and deploys before it verifies, so most of the
        # work may already be done. The EXIT trap restores the legacy folder
        # when deployment has not yet recorded the new root.
        fail "install.sh stopped before the update finished (see the lines above); the machine was not rebooted. Run minimal-update again once the cause is fixed."
    fi

    printf '\nMinimal is up to date: %s (was %s)\n' "$(git log --oneline -1)" "$before"
    if [[ -n $moved_from ]]; then
        printf 'The checkout now lives in %s.\n' "$root"
    fi
    # A system upgrade can replace Qt under quickshell. Do not leave a shell
    # that quickshell itself says may crash; rebuild it now and keep the
    # update usable even when the rebuild cannot run.
    if [[ $(./scripts/quickshellctl.sh status 2>/dev/null \
            | sed -n 's/^STATE=//p') == mismatch ]]; then
        note "quickshell needs a rebuild for the installed Qt; rebuilding..."
        if ! ./scripts/quickshellctl.sh rebuild --yes; then
            note "quickshell rebuild failed; run scripts/quickshellctl.sh rebuild when ready."
        fi
    fi
    write_whats_new "$before_full"
    # No surprise reboot: the user chooses now, later, or --reboot up front.
    finish_update
}

main "$@"
exit
