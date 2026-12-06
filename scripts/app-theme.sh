#!/usr/bin/env bash
# Minimal dark application preference. Does not edit existing GTK/Qt config files.
# 'disable' restores GSettings only if they still contain Minimal's values.
set -u
umask 077
command=${1:-apply}
[[ $# -le 1 && $command =~ ^(apply|enable|disable|status)$ ]] || { echo 'Usage: app-theme.sh [apply|enable|disable|status]' >&2; exit 2; }
config=${XDG_CONFIG_HOME:-${HOME:?}/.config}
state=${XDG_STATE_HOME:-$HOME/.local/state}
[[ $config == /* && $state == /* ]] || { echo 'app-theme: XDG paths must be absolute' >&2; exit 1; }
dir=$state/minimal/app-theme
if [[ $command == status ]]; then
    [[ -e $dir/disabled ]] && echo 'APP_DARK=disabled' || echo 'APP_DARK=enabled'
    exit 0
fi
# Avoid writing through user-controlled symlinks and save prior state privately.
for d in "$state" "$state/minimal" "$dir"; do
    [[ ! -L $d ]] || { echo "app-theme: unsafe symlink: $d" >&2; exit 1; }
    mkdir -p -- "$d" || exit 1
    [[ -d $d && -O $d ]] || { echo "app-theme: unsafe directory: $d" >&2; exit 1; }
done
chmod 700 "$dir" || exit 1
[[ ! -L $dir/lock && ! -L $dir/disabled ]] || { echo 'app-theme: unsafe state file' >&2; exit 1; }
exec 9>>"$dir/lock"
flock -w 5 9 || { echo 'app-theme: another operation is running' >&2; exit 1; }
[[ $command == apply && -e $dir/disabled ]] && exit 0
schema=org.gnome.desktop.interface
set_key() {
    local key=$1 value=$2 old
    local saved=$dir/$key.before
    [[ ! -L $saved && ( ! -e $saved || ( -f $saved && -O $saved ) ) ]] || return 1
    if [[ ! -f $saved ]]; then
        old=$(gsettings get "$schema" "$key" 2>/dev/null) || return 1
        # Record the pre-Minimal effective value before changing it. These keys
        # are GVariant strings, never executed as shell code.
        [[ $old != *$'\n'* && ${#old} -lt 4096 ]] || return 1
        printf '%s\n' "$old" > "$saved" || return 1
    fi
    gsettings set "$schema" "$key" "$value" >/dev/null 2>&1
}
restore_key() {
    local key=$1 expected=$2 saved=$dir/$1.before old current
    [[ -f $saved && ! -L $saved && -O $saved ]] || return 0
    current=$(gsettings get "$schema" "$key" 2>/dev/null) || return 1
    if [[ $current == "'$expected'" || $current == "\"$expected\"" ]]; then
        IFS= read -r old < "$saved" || return 1
        gsettings set "$schema" "$key" "$old" >/dev/null 2>&1 || return 1
        rm -f -- "$saved"
    else
        local preserved
        preserved=$(mktemp "$dir/$key.before.preserved-XXXXXXXX") || return 1
        mv -f -- "$saved" "$preserved" || return 1
        printf 'app-theme: %s was changed externally; leaving it untouched (previous value saved in %s)\n' "$key" "$preserved" >&2
    fi
}
# Configure Qt only when no user config exists. Qt 5/6 both use QT_QPA_PLATFORMTHEME=qt5ct;
# qt6ct explicitly advertises that alias. Existing configs remain user-owned.
qt_config() {
    local version=$1 path="$config/qt${1}ct" file="$config/qt${1}ct/qt${1}ct.conf"
    local scheme="${MINIMAL_QT_SHARE_DIR:-/usr/share}/qt${1}ct/colors/darker.conf"
    if [[ ! -r $scheme ]]; then
        echo "app-theme: Qt${version} dark scheme unavailable; install qt${version}ct" >&2
        return 0
    fi
    [[ ! -L $config && ! -L $path && ! -L $file ]] || { echo "app-theme: preserving Qt${version} symlink" >&2; return 0; }
    mkdir -p -- "$path" || return 1
    [[ -d $path && -O $path ]] || return 1
    if [[ ! -e $file ]]; then
        local template
        template=$(mktemp "$dir/qt${version}.XXXXXXXX") || return 1
        printf '[Appearance]\nstyle=Fusion\ncustom_palette=true\ncolor_scheme_path=%s\n' "$scheme" > "$template" || { rm -f -- "$template"; return 1; }
        # noclobber ensures an app/user creating its own config wins the race.
        if ( set -o noclobber; cat "$template" > "$file" ) 2>/dev/null; then
            mv -f -- "$template" "$dir/qt${version}.generated" || return 1
        else
            rm -f -- "$template"; return 1
        fi
    fi
}
restore_qt() {
    local version=$1 file="$config/qt${1}ct/qt${1}ct.conf" template="$dir/qt${1}.generated"
    [[ -f $template && ! -L $template && -O $template ]] || return 0
    if [[ -f $file && ! -L $file && ! -L $config/qt${version}ct ]] && cmp -s -- "$template" "$file"; then
        rm -f -- "$file" "$template"
    else
        echo "app-theme: Qt${version} config was changed externally; leaving it untouched" >&2
    fi
}
if [[ $command == disable ]]; then
    : > "$dir/disabled" || exit 1
    failure=0
    if command -v gsettings >/dev/null 2>&1; then
        restore_key color-scheme prefer-dark || { echo 'app-theme: could not restore color-scheme' >&2; failure=1; }
        restore_key gtk-theme Adwaita-dark || { echo 'app-theme: could not restore gtk-theme' >&2; failure=1; }
    else
        echo 'app-theme: gsettings unavailable; previous settings were not restored' >&2; failure=1
    fi
    restore_qt 5
    restore_qt 6
    printf '%s\n' 'APP_DARK=disabled (Qt environment changes require a new session)'
    exit "$failure"
fi
if [[ $command == enable ]]; then rm -f -- "$dir/disabled"; fi
failure=0
qt_config 5 || failure=1
qt_config 6 || failure=1
if command -v gsettings >/dev/null 2>&1; then
    set_key color-scheme prefer-dark || { echo 'app-theme: could not set color-scheme' >&2; failure=1; }
    set_key gtk-theme Adwaita-dark || { echo 'app-theme: could not set gtk-theme' >&2; failure=1; }
else
    echo 'app-theme: gsettings unavailable' >&2; failure=1
fi
((failure == 0)) && echo 'APP_DARK=enabled'
exit "$failure"
