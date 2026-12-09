#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — default applications
# =============================================================================
# Gives pictures, videos, archives and folders an app to open with, so the
# "Open" button on a screenshot or recording notification, and a double
# click in Thunar, always do something. Only file types with no default in
# ~/.config/mimeapps.list are filled in: a choice you made is never changed.
#
# It also tells VSCodium to keep logins in the keyring: under Hyprland,
# Electron does not recognise the desktop and would otherwise fall back to
# weakly protected storage.
#
#   default-apps.sh apply   fill in the missing defaults
#   default-apps.sh check   OK|FAIL|NOTE lines, like system-care.sh
set -uo pipefail

config_home=${XDG_CONFIG_HOME:-$HOME/.config}
mimeapps=$config_home/mimeapps.list

IMAGE_TYPES="image/png image/jpeg image/gif image/webp image/bmp image/tiff image/svg+xml image/avif image/heic image/x-icon"
VIDEO_TYPES="video/mp4 video/webm video/x-matroska video/quicktime video/x-msvideo video/mpeg video/ogg"
ARCHIVE_TYPES="application/zip application/x-7z-compressed application/x-tar application/x-compressed-tar application/x-xz-compressed-tar application/x-bzip2-compressed-tar application/zstd application/x-zstd-compressed-tar application/gzip application/vnd.rar application/x-rar"
FOLDER_TYPES="inode/directory"

# Prints the first installed desktop file of the candidates.
installed_app() {
    local app dir dirs
    dirs="${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
    for app in "$@"; do
        local IFS=:
        for dir in $dirs; do
            if [[ -f $dir/applications/$app ]]; then
                printf '%s\n' "$app"
                return 0
            fi
        done
    done
    return 1
}

# The user's own default for a type, from [Default Applications].
current_default() {
    [[ -f $mimeapps ]] || return 1
    awk -v type="$1" '
        /^\[/ { section = $0; next }
        section == "[Default Applications]" {
            split($0, kv, "=")
            if (kv[1] == type && length(kv[2]) > 0) { found = 1; exit }
        }
        END { exit found ? 0 : 1 }
    ' "$mimeapps"
}

# Adds type=app lines to [Default Applications] (creating the file or the
# section when needed), through a temporary file renamed into place.
add_defaults() {
    local app=$1 type lines="" tmp
    shift
    for type in "$@"; do
        current_default "$type" || lines+="$type=$app;"$'\n'
    done
    [[ -n $lines ]] || return 0
    mkdir -p -- "$config_home" || return 1
    tmp=$(mktemp "$mimeapps.XXXXXXXX") || return 1
    if [[ -f $mimeapps ]] && grep -q '^\[Default Applications\]' "$mimeapps"; then
        MINIMAL_ADD=$lines awk '
            { print }
            $0 == "[Default Applications]" && !done { printf "%s", ENVIRON["MINIMAL_ADD"]; done = 1 }
        ' "$mimeapps" > "$tmp"
    else
        { [[ -f $mimeapps ]] && cat -- "$mimeapps" && echo; printf '[Default Applications]\n%s' "$lines"; } > "$tmp"
    fi
    mv -f -- "$tmp" "$mimeapps"
}

# shellcheck disable=SC2086  # the type lists are deliberately word-split
apply_mime() {
    local app
    if app=$(installed_app org.xfce.ristretto.desktop org.gnome.Loupe.desktop imv.desktop); then
        add_defaults "$app" $IMAGE_TYPES
    fi
    if app=$(installed_app mpv.desktop io.github.celluloid_player.Celluloid.desktop vlc.desktop); then
        add_defaults "$app" $VIDEO_TYPES
    fi
    if app=$(installed_app xarchiver.desktop org.gnome.FileRoller.desktop); then
        add_defaults "$app" $ARCHIVE_TYPES
    fi
    if app=$(installed_app thunar.desktop org.gnome.Nautilus.desktop); then
        add_defaults "$app" $FOLDER_TYPES
    fi
}

# VSCodium reads ~/.vscode-oss/argv.json (JSON with comments). A missing
# file is created; an existing one gets the key inserted after its opening
# brace, unless it already names a password store.
apply_vscodium() {
    local argv=$HOME/.vscode-oss/argv.json tmp
    command -v codium >/dev/null 2>&1 || return 0
    command -v gnome-keyring-daemon >/dev/null 2>&1 || return 0
    if [[ ! -f $argv ]]; then
        mkdir -p -- "${argv%/*}" || return 0
        printf '{\n\t"password-store": "gnome-libsecret"\n}\n' > "$argv"
        return 0
    fi
    grep -q '"password-store"' "$argv" && return 0
    # Only a file with at least one key can take a trailing comma safely.
    grep -q '^[[:space:]]*"[^"]*"[[:space:]]*:' "$argv" || return 0
    tmp=$(mktemp "$argv.XXXXXXXX") || return 0
    awk '
        !done && /\{/ { sub(/\{/, "{\n\t\"password-store\": \"gnome-libsecret\","); done = 1 }
        { print }
    ' "$argv" > "$tmp" && mv -f -- "$tmp" "$argv"
}

check_type() {
    local label=$1 type=$2 app
    if current_default "$type"; then
        echo "OK $label open with $(awk -v type="$type" -F= '$1 == type { sub(/;.*/, "", $2); print $2; exit }' "$mimeapps")"
    elif app=$(command -v xdg-mime >/dev/null 2>&1 && xdg-mime query default "$type" 2>/dev/null) && [[ -n $app ]]; then
        echo "OK $label open with $app"
    else
        echo "FAIL $label have no app to open them (run minimal-update)"
    fi
}

case "${1:-}" in
    apply)
        apply_mime
        apply_vscodium
        ;;
    check)
        if command -v xdg-open >/dev/null 2>&1; then
            echo "OK xdg-open is installed"
        else
            echo "FAIL xdg-open is missing: Open buttons do nothing (run minimal-update)"
        fi
        check_type "pictures" image/png
        check_type "videos" video/mp4
        check_type "zip files" application/zip
        check_type "folders" inode/directory
        ;;
    *)
        echo "usage: default-apps.sh apply|check" >&2
        exit 2
        ;;
esac
