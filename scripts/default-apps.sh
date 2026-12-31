#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — default applications
# =============================================================================
# Gives every everyday file type an app to open with, so the "Open" button
# on a screenshot or recording notification, and a double click in Thunar,
# always do the right thing:
#
#   pictures → Ristretto      videos, music → mpv      PDFs → a PDF viewer
#   text and code → Mousepad  web pages, links → Brave
#   archives → Xarchiver      folders → Thunar
#   shell scripts, AppImages → run (scripts/run-file.sh: scripts in a
#                              terminal that stays open, AppImages directly)
#
# Only file types with no default in ~/.config/mimeapps.list are filled in:
# a choice you made is never changed. Running scripts is the one exception:
# it replaces an older default (usually an editor) once, the first time, and
# a choice made after that is kept too.
#
# It also points Thunar's "Open Terminal Here" at foot, and tells VSCodium to keep logins in the keyring: under Hyprland,
# Electron does not recognise the desktop and would otherwise fall back to
# weakly protected storage.
#
#   default-apps.sh apply   fill in the missing defaults
#   default-apps.sh thunar  configure only file actions and the script launcher
#   default-apps.sh check   OK|FAIL|NOTE lines, like system-care.sh
set -uo pipefail

config_home=${XDG_CONFIG_HOME:-$HOME/.config}
mimeapps=$config_home/mimeapps.list

state_home=${XDG_STATE_HOME:-$HOME/.local/state}
claimed_list=$state_home/minimal/default-apps-claimed
apps_dir=${XDG_DATA_HOME:-$HOME/.local/share}/applications
RUN_APP=minimal-run.desktop

IMAGE_TYPES="image/png image/jpeg image/gif image/webp image/bmp image/tiff image/svg+xml image/avif image/heic image/jxl image/x-icon"
VIDEO_TYPES="video/mp4 video/webm video/x-matroska video/quicktime video/x-msvideo video/mpeg video/ogg video/x-flv video/3gpp video/x-ms-wmv video/mp2t"
AUDIO_TYPES="audio/mpeg audio/mp4 audio/x-m4a audio/flac audio/x-flac audio/ogg audio/x-vorbis+ogg audio/opus audio/x-opus+ogg audio/wav audio/x-wav audio/aac audio/webm audio/x-matroska audio/x-mpegurl audio/x-scpls"
PDF_TYPES="application/pdf"
TEXT_TYPES="text/plain text/markdown text/x-log text/csv application/json application/xml application/x-yaml application/toml text/x-python text/x-python3 text/x-csrc text/x-chdr text/x-c++src text/x-rust text/x-lua text/css text/javascript application/javascript"
WEB_TYPES="text/html application/xhtml+xml x-scheme-handler/http x-scheme-handler/https"
ARCHIVE_TYPES="application/zip application/x-7z-compressed application/x-tar application/x-compressed-tar application/x-xz-compressed-tar application/x-bzip2-compressed-tar application/zstd application/x-zstd-compressed-tar application/gzip application/vnd.rar application/x-rar application/x-xz application/x-bzip2 application/x-lz4"
FOLDER_TYPES="inode/directory"
RUN_TYPES="application/x-shellscript text/x-shellscript application/x-sh application/vnd.appimage application/x-iso9660-appimage"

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
    write_defaults "$lines" ""
}

# Makes app the default for the types even when another app is, once per
# type: the types are remembered, and later runs only fill gaps, so a
# default chosen afterwards (Open With → "Use as default") is kept.
claim_defaults() {
    local app=$1 type lines="" replace=""
    shift
    for type in "$@"; do
        if [[ -f $claimed_list ]] && grep -qxF -- "$type" "$claimed_list"; then
            current_default "$type" || lines+="$type=$app;"$'\n'
        else
            lines+="$type=$app;"$'\n'
            replace+="$type"$'\n'
        fi
    done
    write_defaults "$lines" "$replace" || return 1
    [[ -n $replace ]] || return 0
    mkdir -p -- "${claimed_list%/*}" && printf '%s' "$replace" >> "$claimed_list"
}

# Writes the lines into [Default Applications], first dropping the
# section's existing lines for the types in $2 (newline separated).
write_defaults() {
    local lines=$1 replace=$2 tmp
    [[ -n $lines ]] || return 0
    mkdir -p -- "$config_home" || return 1
    tmp=$(mktemp "$mimeapps.XXXXXXXX") || return 1
    if [[ -f $mimeapps ]] && grep -q '^\[Default Applications\]' "$mimeapps"; then
        MINIMAL_ADD=$lines MINIMAL_REPLACE=$replace awk '
            BEGIN { n = split(ENVIRON["MINIMAL_REPLACE"], list, "\n"); for (i = 1; i <= n; i++) if (list[i] != "") drop[list[i]] = 1 }
            /^\[/ { section = $0 }
            section == "[Default Applications]" && index($0, "=") > 0 {
                type = substr($0, 1, index($0, "=") - 1)
                if (type in drop) next
            }
            { print }
            $0 == "[Default Applications]" && !done { printf "%s", ENVIRON["MINIMAL_ADD"]; done = 1 }
        ' "$mimeapps" > "$tmp"
    else
        { [[ -f $mimeapps ]] && cat -- "$mimeapps" && echo; printf '[Default Applications]\n%s' "$lines"; } > "$tmp"
    fi
    mv -f -- "$tmp" "$mimeapps"
}

# The "Run" app for scripts and AppImages: a hidden desktop entry (it shows
# under Open With, not in the launcher) calling scripts/run-file.sh through
# the ~/.config/minimal/scripts link, so it follows the checkout.
script_dir() {
    if [[ -f $config_home/minimal/scripts/run-file.sh ]]; then
        printf '%s\n' "$config_home/minimal/scripts"
    else
        (CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
    fi
}

write_run_app() {
    local runner entry tmp mimes
    runner=$(script_dir)/run-file.sh
    # Quoted for the Exec key (spaces are fine); the few characters that
    # would need escaping inside the quotes are not worth it.
    case "$runner" in *[\"\`\$\\]*) return 1 ;; esac
    runner=${runner//%/%%}
    # shellcheck disable=SC2086  # the type list is deliberately word-split
    mimes=$(printf '%s;' $RUN_TYPES)
    entry=$apps_dir/$RUN_APP
    mkdir -p -- "$apps_dir" || return 1
    tmp=$(mktemp "$entry.XXXXXXXX") || return 1
    cat > "$tmp" <<ENTRY
[Desktop Entry]
Type=Application
Name=Run
GenericName=Run in a terminal
Comment=Runs scripts in a terminal window and starts AppImages (Minimal)
Icon=utilities-terminal
Exec=bash "$runner" %f
Terminal=false
NoDisplay=true
StartupNotify=false
MimeType=$mimes
ENTRY
    if [[ -f $entry ]] && cmp -s -- "$tmp" "$entry"; then
        rm -f -- "$tmp"
    else
        mv -f -- "$tmp" "$entry" || return 1
        if command -v update-desktop-database >/dev/null 2>&1; then
            update-desktop-database -q -- "$apps_dir" 2>/dev/null || true
        fi
    fi
}

# shellcheck disable=SC2086  # the type lists are deliberately word-split
apply_mime() {
    local app
    if app=$(installed_app org.xfce.ristretto.desktop org.gnome.Loupe.desktop imv.desktop); then
        add_defaults "$app" $IMAGE_TYPES
    fi
    if app=$(installed_app mpv.desktop io.github.celluloid_player.Celluloid.desktop vlc.desktop); then
        add_defaults "$app" $VIDEO_TYPES
        add_defaults "$app" $AUDIO_TYPES
    fi
    if app=$(installed_app org.pwmt.zathura-pdf-mupdf.desktop org.pwmt.zathura.desktop \
            org.gnome.Papers.desktop org.gnome.Evince.desktop okularApplication_pdf.desktop \
            brave-browser.desktop); then
        add_defaults "$app" $PDF_TYPES
    fi
    if app=$(installed_app org.xfce.mousepad.desktop codium.desktop code.desktop \
            org.gnome.TextEditor.desktop org.kde.kate.desktop); then
        add_defaults "$app" $TEXT_TYPES
    fi
    if app=$(installed_app brave-browser.desktop chromium.desktop); then
        add_defaults "$app" $WEB_TYPES
    fi
    if app=$(installed_app xarchiver.desktop org.gnome.FileRoller.desktop); then
        add_defaults "$app" $ARCHIVE_TYPES
    fi
    if app=$(installed_app thunar.desktop org.gnome.Nautilus.desktop); then
        add_defaults "$app" $FOLDER_TYPES
    fi
    apply_runner
}

apply_runner() {
    local tmp
    # shellcheck disable=SC2086
    write_run_app && claim_defaults "$RUN_APP" $RUN_TYPES || return 1
    # Foot's desktop entry has no file argument. If it is the only explicit
    # suggestion, put Run first, but only while Run is still the default.
    grep -qxF 'text/x-shellscript=foot.desktop;' "$mimeapps" || return 0
    awk '/^\[/ { section = $0 }
        section == "[Default Applications]" && /^text\/x-shellscript=minimal-run\.desktop;?$/ { found = 1 }
        END { exit !found }' "$mimeapps" || return 0
    tmp=$(mktemp "$mimeapps.XXXXXXXX") || return 1
    sed '/^\[Added Associations\]$/,/^\[/s|^text/x-shellscript=foot\.desktop;$|text/x-shellscript=minimal-run.desktop;foot.desktop;|' \
        "$mimeapps" > "$tmp" && mv -f -- "$tmp" "$mimeapps"
}

# Keep hand-written actions intact. Only repair the stock terminal command
# when its Xfce helper is missing. Thunar quotes %f as one argument.
apply_thunar_actions() {
    local uca=$config_home/Thunar/uca.xml tmp xml dir actions=""
    command -v thunar >/dev/null 2>&1 || return 0
    dir=$(script_dir) || return 1
    case "$dir" in *[\"\`\$\\]*) return 1 ;; esac
    dir=${dir//%/%%}
    dir=${dir//&/\&amp;}
    dir=${dir//</\&lt;}
    dir=${dir//>/\&gt;}
    if [[ -f $uca ]]; then
        xml=$(<"$uca")
        [[ $xml == *'</actions>'* ]] || return 1
        if command -v foot >/dev/null && ! command -v xfce4-mime-helper >/dev/null; then
            xml=$(sed -E 's#<command>(exo|xfce)-open --working-directory %f --launch TerminalEmulator</command>#<command>foot --working-directory=%f</command>#' <<< "$xml")
        fi
    else
        mkdir -p -- "${uca%/*}" || return 1
        xml='<?xml version="1.0" encoding="UTF-8"?>
<actions>
</actions>'
        if command -v foot >/dev/null; then
            actions='<action>
    <icon>utilities-terminal</icon>
    <name>Open Terminal Here</name>
    <unique-id>1733400000000000-1</unique-id>
    <command>foot --working-directory=%f</command>
    <description>Opens a terminal in this folder</description>
    <patterns>*</patterns>
    <directories/>
</action>
'
        fi
    fi
    if [[ $xml != *'<unique-id>1733400000000000-2</unique-id>'* ]]; then
        actions+='<action>
    <icon>utilities-terminal</icon>
    <name>Run in Terminal</name>
    <unique-id>1733400000000000-2</unique-id>
    <command>bash "'"$dir"'/run-file.sh" %f</command>
    <description>Run this trusted script and show the result</description>
    <range>1</range>
    <patterns>*.sh;*.SH;*.bash;*.zsh</patterns>
    <text-files/>
    <other-files/>
</action>
'
    fi
    if [[ $xml != *'<unique-id>1733400000000000-3</unique-id>'* ]]; then
        actions+='<action>
    <icon>drive-harddisk</icon>
    <name>Manage &amp; Format Drives…</name>
    <unique-id>1733400000000000-3</unique-id>
    <command>bash "'"$dir"'/drive-manager.sh" %f</command>
    <description>Open Disks to inspect a drive or format a volume</description>
    <range>1</range>
    <patterns>*</patterns>
    <directories/>
</action>
'
    fi
    tmp=$(mktemp "$uca.XXXXXXXX") || return 1
    if ! printf '%s%s</actions>%s\n' "${xml%</actions>*}" "$actions" "${xml##*</actions>}" > "$tmp" ||
       { command -v xmllint >/dev/null && ! xmllint --nonet --noout "$tmp"; }; then
        rm -f -- "$tmp"
        return 1
    fi
    if cmp -s -- "$tmp" "$uca"; then
        rm -f -- "$tmp"
    else
        mv -f -- "$tmp" "$uca"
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
        apply_thunar_actions
        apply_vscodium
        ;;
    thunar)
        apply_runner && apply_thunar_actions
        ;;
    check)
        if command -v xdg-open >/dev/null 2>&1; then
            echo "OK xdg-open is installed"
        else
            echo "FAIL xdg-open is missing: Open buttons do nothing (run minimal-update)"
        fi
        check_type "pictures" image/png
        check_type "videos" video/mp4
        check_type "music" audio/mpeg
        check_type "PDFs" application/pdf
        check_type "text files" text/plain
        check_type "zip files" application/zip
        check_type "folders" inode/directory
        check_type "shell scripts" application/x-shellscript
        ;;
    *)
        echo "usage: default-apps.sh apply|thunar|check" >&2
        exit 2
        ;;
esac
