#!/usr/bin/env bash
# Minimal dark application preference: dark GTK/Qt, the Minimal GTK theme
# (Adwaita-dark plus a translucent Thunar) and the launcher's icon theme.
# Does not edit existing GTK/Qt config files.
# 'disable' restores GSettings only if they still contain Minimal's values.
# 'icons' only rebuilds the generated wallpaper-tinted icon theme and
# refreshes its link (used by export-theme.sh after a palette change, and
# standalone to refresh icons without a full update); no settings change.
set -u
umask 077
command=${1:-apply}
[[ $# -le 1 && $command =~ ^(apply|enable|disable|status|icons)$ ]] || { echo 'Usage: app-theme.sh [apply|enable|disable|status|icons]' >&2; exit 2; }
config=${XDG_CONFIG_HOME:-${HOME:?}/.config}
state=${XDG_STATE_HOME:-$HOME/.local/state}
data=${XDG_DATA_HOME:-$HOME/.local/share}
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# Icons for Thunar and other GTK apps: Minimal's own Lucide line set
# (the line icons Thunar is themed with; it inherits the themes
# below for everything it does not draw), else the launcher's
# Tela-circle when it is fully installed (an optional AUR package),
# else Papirus-Dark from the official repositories. Each theme is
# checked by real folder and file icons, not just its index.theme, so
# a broken install never leaves placeholder boxes.
icon_themes=(minimal-lucide Tela-circle-dracula Papirus-Dark)
declare -A icon_probes=(
    [minimal-lucide]="scalable/places/folder.svg scalable/mimetypes/text-x-generic.svg"
    [Tela-circle-dracula]="scalable/places/folder.svg scalable/mimetypes/text-x-generic.svg"
    [Papirus-Dark]="48x48/places/folder.svg 48x48/mimetypes/text-x-generic.svg"
)
icon_dirs=${MINIMAL_ICON_DIRS:-$data/icons:$HOME/.icons:/usr/share/icons}
[[ $config == /* && $state == /* && $data == /* ]] || { echo 'app-theme: XDG paths must be absolute' >&2; exit 1; }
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
[[ ( $command == apply || $command == icons ) && -e $dir/disabled ]] && exit 0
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
    local key=$1 saved=$dir/$1.before old current expected ours=0
    shift
    [[ -f $saved && ! -L $saved && -O $saved ]] || return 0
    current=$(gsettings get "$schema" "$key" 2>/dev/null) || return 1
    # Any value Minimal has ever set counts as ours (older releases used
    # Adwaita-dark for gtk-theme).
    for expected in "$@"; do
        [[ $current == "'$expected'" || $current == "\"$expected\"" ]] && ours=1
    done
    if ((ours)); then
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
# ~/.local/share/themes/Minimal is a link to the checkout, so updates restyle
# Thunar without reinstalling. A real folder of that name is the user's own.
theme_link() {
    local themes=$data/themes link=$data/themes/Minimal
    [[ -f $root/gtk/Minimal/gtk-3.0/gtk.css ]] || return 1
    if [[ -L $link ]]; then
        [[ $(readlink -- "$link") == */gtk/Minimal ]] || return 1
    elif [[ -e $link ]]; then
        return 1
    fi
    [[ ! -L $data && ! -L $themes ]] || return 1
    mkdir -p -- "$themes" && ln -sfn -- "$root/gtk/Minimal" "$link"
}
restore_theme_link() {
    local link=$data/themes/Minimal
    [[ -L $link && $(readlink -- "$link") == */gtk/Minimal ]] && rm -f -- "$link"
    return 0
}
# Same live-link treatment for the shipped Lucide icon theme, so updates
# restyle Thunar without reinstalling. A real folder of that name is the
# user's own and the fallback themes below take over.
#
# The link normally points at a generated copy tinted from the wallpaper
# palette (palette.json, the same file the shell colours itself from):
# neutral onSurface lines for places/devices/actions/apps/emblems, the
# primary accent for file-type icons, and a small uniform pad added to
# the viewBox so every glyph scales evenly instead of filling its cell
# edge to edge. The copy is rebuilt only when the colours or the shipped
# icons change; without a palette (or jq) Minimal's defaults are used, so
# icons never fall back to near-black strokes on the dark theme.
live_icon_dir=$dir/icon-theme/minimal-lucide
valid_hex() {
    case $1 in
        \#??????) case ${1#\#} in *[!0-9a-fA-F]*) return 1 ;; *) return 0 ;; esac ;;
        *) return 1 ;;
    esac
}
build_live_icon_theme() {
    local src=$root/gtk/icons/minimal-lucide palette=$state/minimal/palette.json
    local accent='#a5d8c8' ink='#e9e7e2' group primary surface_text fingerprint stamp tmp
    [[ -f $src/index.theme ]] || return 1
    if command -v jq >/dev/null 2>&1 && [[ -f $palette && ! -L $palette ]]; then
        group=$(jq -r '(.mode // "dark") as $m | if $m == "light" then "light" else "dark" end' "$palette" 2>/dev/null)
        primary=$(jq -r --arg g "${group:-dark}" '.[$g].primary // empty' "$palette" 2>/dev/null)
        surface_text=$(jq -r --arg g "${group:-dark}" '.[$g].onSurface // empty' "$palette" 2>/dev/null)
        valid_hex "$primary" && accent=$primary
        valid_hex "$surface_text" && ink=$surface_text
    fi
    fingerprint=$(cd -- "$src" && find -L scalable -type f -print0 | sort -z \
        | xargs -0 -r stat -c '%n %s %Y' 2>/dev/null | sha256sum 2>/dev/null | cut -d' ' -f1)
    stamp="$accent $ink ${fingerprint:-none}"
    [[ ! -L $dir/icon-theme && ! -L $live_icon_dir ]] || return 1
    if [[ -f $live_icon_dir/index.theme && -f $dir/icon-theme/stamp ]] \
        && printf '%s\n' "$stamp" | cmp -s - "$dir/icon-theme/stamp"; then
        return 0
    fi
    tmp=$(mktemp -d "$dir/icon-theme.XXXXXXXX") || return 1
    # -RL: uppercase -R is the portable recursive flag (shellcheck SC2336);
    # -L dereferences the scalable/ symlinks so real SVGs land in the copy.
    cp -RL -- "$src/scalable" "$src/index.theme" "$tmp/" 2>/dev/null || { rm -rf -- "$tmp"; return 1; }
    find "$tmp/scalable" -name '*.svg' -type f -exec sed -i \
        -e 's/viewBox="0 0 24 24"/viewBox="-2 -2 28 28"/' \
        -e "s/stroke=\"currentColor\"/stroke=\"$ink\"/g" \
        -e "s/stroke=\"#e9e7e2\"/stroke=\"$ink\"/g" {} +
    find "$tmp/scalable/mimetypes" -name '*.svg' -type f -exec sed -i \
        -e "s/stroke=\"currentColor\"/stroke=\"$accent\"/g" \
        -e "s/stroke=\"#e9e7e2\"/stroke=\"$accent\"/g" \
        -e "s/stroke=\"$ink\"/stroke=\"$accent\"/g" {} +
    command -v gtk-update-icon-cache >/dev/null 2>&1 \
        && gtk-update-icon-cache -q -f "$tmp" >/dev/null 2>&1
    mkdir -p -- "$dir/icon-theme" || { rm -rf -- "$tmp"; return 1; }
    rm -rf -- "$live_icon_dir.old"
    if [[ -e $live_icon_dir ]] && ! mv -- "$live_icon_dir" "$live_icon_dir.old"; then
        rm -rf -- "$tmp"; return 1
    fi
    if mv -- "$tmp" "$live_icon_dir"; then
        rm -rf -- "$live_icon_dir.old"
        printf '%s\n' "$stamp" > "$dir/icon-theme/stamp" || return 1
    else
        [[ ! -d $live_icon_dir.old ]] || mv -- "$live_icon_dir.old" "$live_icon_dir"
        rm -rf -- "$tmp"; return 1
    fi
}
icon_link() {
    local icons=$data/icons link=$data/icons/minimal-lucide target=$root/gtk/icons/minimal-lucide
    [[ -f $live_icon_dir/index.theme ]] && target=$live_icon_dir
    [[ -f $target/index.theme ]] || return 1
    if [[ -L $link ]]; then
        [[ $(readlink -- "$link") == "$live_icon_dir" || $(readlink -- "$link") == */gtk/icons/minimal-lucide ]] || return 1
    elif [[ -e $link ]]; then
        return 1
    fi
    [[ ! -L $data && ! -L $icons ]] || return 1
    mkdir -p -- "$icons" && ln -sfn -- "$target" "$link"
}
restore_icon_link() {
    local link=$data/icons/minimal-lucide target
    [[ -L $link ]] || return 0
    target=$(readlink -- "$link")
    [[ $target == "$live_icon_dir" || $target == */gtk/icons/minimal-lucide ]] && rm -f -- "$link"
    return 0
}
# Print the first icon theme whose probe icons all resolve (-e follows the
# symlinks both themes use); nonzero when none is usable.
usable_icon_theme() {
    local theme base probe complete
    local -a bases probes
    IFS=: read -r -a bases <<< "$icon_dirs"
    for theme in "${icon_themes[@]}"; do
        read -r -a probes <<< "${icon_probes[$theme]}"
        for base in "${bases[@]}"; do
            [[ -n $base && -f $base/$theme/index.theme ]] || continue
            complete=1
            for probe in "${probes[@]}"; do
                [[ -e $base/$theme/$probe ]] || { complete=0; break; }
            done
            ((complete)) && { printf '%s\n' "$theme"; return 0; }
        done
    done
    return 1
}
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
if [[ $command == icons ]]; then
    build_live_icon_theme || true
    icon_link || true
    exit 0
fi
if [[ $command == disable ]]; then
    : > "$dir/disabled" || exit 1
    failure=0
    if command -v gsettings >/dev/null 2>&1; then
        restore_key color-scheme prefer-dark || { echo 'app-theme: could not restore color-scheme' >&2; failure=1; }
        restore_key gtk-theme Minimal Adwaita-dark || { echo 'app-theme: could not restore gtk-theme' >&2; failure=1; }
        restore_key icon-theme "${icon_themes[@]}" || { echo 'app-theme: could not restore icon-theme' >&2; failure=1; }
    else
        echo 'app-theme: gsettings unavailable; previous settings were not restored' >&2; failure=1
    fi
    # Keep the theme folder while any GTK setting still names it.
    [[ $(gsettings get "$schema" gtk-theme 2>/dev/null) == "'Minimal'" ]] || restore_theme_link
    [[ $(gsettings get "$schema" icon-theme 2>/dev/null) == "'minimal-lucide'" ]] || restore_icon_link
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
    gtk_theme=Adwaita-dark
    theme_link && gtk_theme=Minimal
    build_live_icon_theme || true
    icon_link
    set_key gtk-theme "$gtk_theme" || { echo 'app-theme: could not set gtk-theme' >&2; failure=1; }
    if icon_theme=$(usable_icon_theme); then
        set_key icon-theme "$icon_theme" || { echo 'app-theme: could not set icon-theme' >&2; failure=1; }
    else
        # An earlier release may have chosen a theme that is now missing or
        # broken; hand the user's own choice back rather than show boxes.
        restore_key icon-theme "${icon_themes[@]}" || { echo 'app-theme: could not restore icon-theme' >&2; failure=1; }
    fi
else
    echo 'app-theme: gsettings unavailable' >&2; failure=1
fi
((failure == 0)) && echo 'APP_DARK=enabled'
exit "$failure"
