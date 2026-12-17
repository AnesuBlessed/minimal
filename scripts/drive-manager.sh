#!/usr/bin/env bash
# Thunar passes the selected folder. Let Disks handle device selection,
# authorization, unmounting and confirmation. Never request a format here.
set -uo pipefail

if ! command -v gnome-disks >/dev/null 2>&1; then
    notify-send -a Minimal -i drive-harddisk 'Disks is missing' \
        'Install gnome-disk-utility to manage drives in Thunar.' || true
    exit 1
fi

# Only preselect a mounted volume under a removable-media directory.
# For home, root, network shares or an unmounted USB drive, open the chooser.
if [[ -d ${1:-} ]]; then
    read -r mount source < <(findmnt -rn -o TARGET,SOURCE --target "$1" 2>/dev/null) || :
    case ${mount:-} in
        /run/media/*/*|/media/*)
            if [[ $source == /dev/* && -b $source ]]; then
                exec gnome-disks --block-device="$source"
            fi
            ;;
    esac
fi
exec gnome-disks
