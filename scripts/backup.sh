#!/usr/bin/env bash
# Private, selective, user-owned configuration snapshots. No sudo or archives.
set -euo pipefail
umask 077
fail() { printf 'Backup: %s\n' "$*" >&2; exit 1; }
usage() { printf '%s\n' 'Usage: backup.sh create | list | prune [--keep N | N] | preview SNAPSHOT | restore SNAPSHOT ITEM [--replace] [--yes]' 'Items: config/hypr config/foot config/minimal config/fastfetch state/monitors.lua state/display-profiles.json state/display-auto.json state/palette.json state/notifications.json'; }
config=${XDG_CONFIG_HOME:-${HOME:?HOME is required}/.config}
state=${XDG_STATE_HOME:-$HOME/.local/state}
[[ $config == /* && $state == /* ]] || fail 'XDG config and state directories must be absolute.'
store="$state/minimal-backups"
items=(config/hypr config/foot config/minimal config/fastfetch state/monitors.lua state/display-profiles.json state/display-auto.json state/palette.json state/notifications.json)
source_path() {
    case "$1" in
        config/hypr|config/foot|config/minimal|config/fastfetch) printf '%s/%s\n' "$config" "${1#config/}" ;;
        state/monitors.lua|state/display-profiles.json|state/display-auto.json|state/palette.json|state/notifications.json) printf '%s/minimal/%s\n' "$state" "${1#state/}" ;;
        *) return 1 ;;
    esac
}
check_parent() {
    local dir=$1
    [[ -d $dir && ! -L $dir && -O $dir ]] || fail "Unsafe or missing directory: $dir"
}
open_store() {
    [[ ! -L $state && ! -L $store ]] || fail 'Backup directory is a symlink.'
    mkdir -p -- "$state"
    check_parent "$state"
    mkdir -p -- "$store"
    check_parent "$store"
    chmod 700 -- "$store" || fail 'Could not make the backup directory private.'
    [[ $(stat -c %a "$store") == 700 ]] || fail 'Backup directory is not private.'
    [[ ! -L $store/.backup.lock ]] || fail 'Unsafe backup lock.'
    if [[ -e $store/.backup.lock ]]; then
        [[ -f $store/.backup.lock && -O $store/.backup.lock ]] || fail 'Unsafe backup lock.'
    fi
    exec 9>>"$store/.backup.lock"
    flock -n 9 || fail 'Another backup or restore is running.'
}
check_snapshot() {
    local id=$1
    [[ $id =~ ^snapshot-[0-9]{8}-[0-9]{6}-[A-Za-z0-9]{8}$ || $id =~ ^install-[0-9]{8}-[0-9]{6}-[A-Za-z0-9]{6}$ ]] || fail 'Invalid snapshot name.'
    snap="$store/$id"
    check_parent "$snap"
    check_parent "$snap/config"
    if [[ $id == snapshot-* ]]; then
        [[ -f $snap/format && ! -L $snap/format && $(cat "$snap/format") == @(minimal|zenith)-config-snapshot-v1 ]] \
            || fail 'Unrecognized snapshot.'  # zenith-: taken before the rename
        check_parent "$snap/state"
    else
        # Installer backups have no marker; require their characteristic layout.
        check_parent "$snap/home"
        check_parent "$snap/system"
        [[ ! -e $snap/state && ! -L $snap/state ]] || fail 'Unrecognized installer backup.'
    fi
}
case "${1:-}" in
    -h|--help|help) usage; exit 0 ;;
    create)
        [[ $# == 1 ]] || { usage >&2; exit 1; }
        open_store
        if [[ -e $config || -L $config ]]; then check_parent "$config"; fi
        if [[ -e $state/minimal || -L $state/minimal ]]; then check_parent "$state/minimal"; fi
        snap=$(mktemp -d "$store/snapshot-$(date +%Y%m%d-%H%M%S)-XXXXXXXX")
        # A partial snapshot is not advertised as valid.
        trap 'rm -rf -- "$snap"' EXIT
        mkdir "$snap/config" "$snap/state"
        for item in "${items[@]}"; do
            src=$(source_path "$item")
            if [[ -e $src || -L $src ]]; then
                cp -a -- "$src" "$snap/$item"
                printf 'Saved %s\n' "$item"
            fi
        done
        printf 'minimal-config-snapshot-v1\n' > "$snap/format"
        trap - EXIT
        printf 'Snapshot: %s\n' "${snap##*/}"
        printf 'Private data may be included. Keep this backup secure.\n'
        ;;
    list)
        [[ $# == 1 ]] || { usage >&2; exit 1; }
        open_store
        shopt -s nullglob
        for candidate in "$store"/snapshot-* "$store"/install-*; do
            id=${candidate##*/}
            # Validate in a subshell: malformed backup entries are skipped.
            if ( check_snapshot "$id" ) 2>/dev/null; then printf '%s\n' "$id"; fi
        done
        ;;
    prune)
        # Every install.sh run and `backup.sh create` adds a snapshot and
        # nothing ever removed one, so the store grew without limit. Keep the
        # newest --keep entries (default 5) and delete only names that list and
        # restore already accept: a file the user put here is never touched.
        keep=5
        case $# in
            1) ;;
            2) keep=$2 ;;
            3) [[ $2 == --keep ]] || { usage >&2; exit 1; }; keep=$3 ;;
            *) usage >&2; exit 1 ;;
        esac
        [[ $keep =~ ^[1-9][0-9]*$ ]] || fail 'Keep at least one snapshot: --keep N (N >= 1).'
        open_store
        shopt -s nullglob
        entries=()
        for candidate in "$store"/snapshot-* "$store"/install-*; do
            id=${candidate##*/}
            if ( check_snapshot "$id" ) 2>/dev/null; then entries+=("$id"); fi
        done
        total=${#entries[@]}
        if (( total <= keep )); then
            printf 'Nothing to prune: %d snapshot(s), keeping %d.\n' "$total" "$keep"
            exit 0
        fi
        # Snapshot names carry a timestamp (snapshot-YYYYMMDD-HHMMSS-XXXX,
        # install-YYYYMMDD-HHMMSS-XXXXXX), so sort by that timestamp, not by
        # the whole name: lexical order puts every install-* entry before every
        # snapshot-* one, whichever is newer.
        mapfile -t sorted < <(printf '%s\n' "${entries[@]}" | sort -t- -k2,3)
        for (( index = 0; index < total - keep; index++ )); do
            id=${sorted[index]}
            check_snapshot "$id" || fail "Refusing to remove unvalidated entry: $id"
            target="$store/$id"
            [[ $target == "$snap" ]] || fail "Refusing to remove an unexpected path: $id"
            rm -rf -- "$target" || fail "Could not remove $id."
            printf 'Removed %s\n' "$id"
        done
        printf 'Kept the newest %d snapshot(s).\n' "$keep"
        ;;
    preview|restore)
        action=$1; [[ $# -ge 2 ]] || { usage >&2; exit 1; }
        open_store; check_snapshot "$2"
        if [[ $action == preview ]]; then
            [[ $# == 2 ]] || { usage >&2; exit 1; }
            printf 'Snapshot %s (symlinks are restored as links, not followed):\n' "$2"
            for item in "${items[@]}"; do
                [[ -e $snap/$item || -L $snap/$item ]] || continue
                dest=$(source_path "$item")
                if [[ -e $dest || -L $dest ]]; then status='exists — requires --replace'; else status='absent'; fi
                printf '  %-28s -> %s (%s)\n' "$item" "$dest" "$status"
            done
            printf 'Packages, checkout, system services, SDDM and files absent from the snapshot are not restored.\n'
            exit 0
        fi
        [[ $# -ge 3 && $# -le 5 ]] || { usage >&2; exit 1; }
        item=$3; dest=$(source_path "$item") || fail 'Unknown item.'
        shift 3; replace=false; yes=false
        while (($#)); do
            case "$1" in --replace) [[ $replace == false ]] || fail 'Duplicate option.'; replace=true ;;
                --yes) [[ $yes == false ]] || fail 'Duplicate option.'; yes=true ;;
                *) fail 'Unknown option.' ;; esac
            shift
        done
        [[ -e $snap/$item || -L $snap/$item ]] || fail 'Item is not in this snapshot; nothing was changed.'
        parent=${dest%/*}
        # Refuse symlinked parent directories; no restore may escape into them.
        if [[ $item == config/* ]]; then
            [[ ! -L $config ]] || fail 'Config directory is a symlink.'
            mkdir -p -- "$config"; check_parent "$config"
        else
            [[ ! -L $state && ! -L $state/minimal ]] || fail 'State directory is a symlink.'
            mkdir -p -- "$state/minimal"; check_parent "$state"; check_parent "$state/minimal"
        fi
        existing=false
        if [[ -e $dest || -L $dest ]]; then
            existing=true
            [[ $replace == true ]] || fail 'Destination exists; inspect it and use --replace to preserve it beside the restored item.'
        fi
        if [[ $existing == true ]]; then fingerprint=$(stat -c '%d:%i:%s:%y:%z' -- "$dest"); fi
        printf 'Restore %s to %s\n' "$item" "$dest"
        [[ $existing == false ]] || printf 'Existing item will be moved to a uniquely named sibling recovery directory.\n'
        printf 'Close programs that write this item before restoring; they may overwrite restored data.\n'
        if [[ $yes == false ]]; then
            [[ -t 0 ]] || fail 'Confirmation required; run interactively or pass --yes.'
            read -r -p 'Continue? [y/N] ' answer
            [[ $answer == [yY] || $answer == [yY][eE][sS] ]] || fail 'Cancelled.'
        fi
        # Stage on the destination filesystem, then rename. Never follow links.
        stage=$(mktemp -d "$parent/.minimal-restore-stage-XXXXXXXX")
        trap 'rc=$?; rm -rf -- "$stage"; if (( rc != 0 )) && [[ -n ${recovery:-} && ( -e $recovery/original || -L $recovery/original ) ]]; then printf "Backup: Previous item remains at %s/original\n" "$recovery" >&2; fi' EXIT
        cp -a -- "$snap/$item" "$stage/restored"
        if [[ $existing == true ]]; then
            [[ -e $dest || -L $dest ]] || fail 'Destination changed; retry after checking it.'
            [[ $(stat -c '%d:%i:%s:%y:%z' -- "$dest") == "$fingerprint" ]] || fail 'Destination changed; retry after checking it.'
            recovery=$(mktemp -d "$parent/.minimal-before-restore-XXXXXXXX")
            mv -T -n -- "$dest" "$recovery/original"
            [[ -e $recovery/original || -L $recovery/original ]] || fail "Could not move original; inspect $recovery."
            printf 'Previous item preserved at %s/original\n' "$recovery"
        fi
        mv -T -n -- "$stage/restored" "$dest"
        [[ ! -e $stage/restored && ! -L $stage/restored ]] || fail "Destination changed; restored copy not installed. ${recovery:+Previous item: $recovery/original}"
        printf 'Restored %s. Restart affected applications before checking it.\n' "$item"
        ;;
    *) usage >&2; exit 1 ;;
esac
