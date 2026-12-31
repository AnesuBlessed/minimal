#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/settings" "$tmp/share/qt5ct/colors" "$tmp/share/qt6ct/colors" "$tmp/home"
touch "$tmp/share/qt5ct/colors/darker.conf" "$tmp/share/qt6ct/colors/darker.conf"
cat > "$tmp/bin/gsettings" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ $2 == org.gnome.desktop.interface ]]
key=$3
case "$1" in
    get) cat "$FAKE_SETTINGS/$key" ;;
    set) value=$4; value=${value#\'}; value=${value%\'}; printf "'%s'\n" "$value" > "$FAKE_SETTINGS/$key" ;;
    *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/bin/gsettings"
printf "'default'\n" > "$tmp/settings/color-scheme"
printf "'User-theme'\n" > "$tmp/settings/gtk-theme"
printf "'User-icons'\n" > "$tmp/settings/icon-theme"
# Fake icon themes: Tela complete via symlinks, as the real package ships it.
tela="$tmp/icons/Tela-circle-dracula"
mkdir -p "$tela/scalable/places" "$tela/scalable/mimetypes"
touch "$tela/index.theme" "$tela/scalable/places/default-folder.svg" "$tela/scalable/mimetypes/text-x-generic.svg"
ln -s default-folder.svg "$tela/scalable/places/folder.svg"
papirus="$tmp/papirus"
mkdir -p "$papirus/Papirus/48x48/places" "$papirus/Papirus/48x48/mimetypes" "$papirus/Papirus-Dark"
touch "$papirus/Papirus-Dark/index.theme" "$papirus/Papirus/48x48/places/folder.svg" \
    "$papirus/Papirus/48x48/mimetypes/text-x-generic.svg"
ln -s ../Papirus/48x48 "$papirus/Papirus-Dark/48x48"
export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/config" XDG_STATE_HOME="$tmp/home/state"
export XDG_DATA_HOME="$tmp/home/data" MINIMAL_ICON_DIRS="$tmp/none:$tmp/icons"
export MINIMAL_QT_SHARE_DIR="$tmp/share" FAKE_SETTINGS="$tmp/settings" PATH="$tmp/bin:$PATH"
bash "$root/scripts/app-theme.sh" apply >/dev/null
grep -qx "'prefer-dark'" "$FAKE_SETTINGS/color-scheme"
grep -qx "'Minimal'" "$FAKE_SETTINGS/gtk-theme"
grep -qx "'Tela-circle-dracula'" "$FAKE_SETTINGS/icon-theme"
[[ $(readlink "$XDG_DATA_HOME/themes/Minimal") == "$root/gtk/Minimal" ]]
[[ $(readlink "$XDG_DATA_HOME/icons/minimal-lucide") == "$XDG_STATE_HOME/minimal/app-theme/icon-theme/minimal-lucide" ]]
[[ -f $XDG_DATA_HOME/themes/Minimal/gtk-3.0/gtk.css ]]
grep -q 'window.thunar.background' "$root/gtk/Minimal/gtk-3.0/gtk.css"
grep -q 'custom_palette=true' "$XDG_CONFIG_HOME/qt5ct/qt5ct.conf"
grep -q 'custom_palette=true' "$XDG_CONFIG_HOME/qt6ct/qt6ct.conf"
# Generated icons: palette defaults tint files with the accent, places stay
# neutral, and a uniform pad is added to the viewBox for even scaling.
live="$XDG_STATE_HOME/minimal/app-theme/icon-theme/minimal-lucide"
grep -q 'stroke="#a5d8c8"' "$live/scalable/mimetypes/text-x-generic.svg"
grep -q 'stroke="#e9e7e2"' "$live/scalable/places/folder.svg"
grep -q 'viewBox="-2 -2 28 28"' "$live/scalable/places/folder.svg"
[[ -f "$live/scalable/devices/drive-removable-media-usb.svg" ]]
[[ -f "$live/scalable/mimetypes/application-x-tar.svg" ]]
[[ -f "$live/scalable/mimetypes/text-x-diff.svg" ]]
[[ -f "$live/scalable/mimetypes/application-x-cd-image.svg" ]]
[[ -f "$live/scalable/mimetypes/text-x-python.svg" ]]
grep -q 'stroke="#a5d8c8"' "$live/scalable/mimetypes/text-x-diff.svg"
# Repeated startup preserves the original settings and existing custom Qt files.
printf 'user modified\n' > "$XDG_CONFIG_HOME/qt6ct/qt6ct.conf"
bash "$root/scripts/app-theme.sh" apply >/dev/null
grep -qx 'user modified' "$XDG_CONFIG_HOME/qt6ct/qt6ct.conf"
grep -qx "'default'" "$XDG_STATE_HOME/minimal/app-theme/color-scheme.before"
bash "$root/scripts/app-theme.sh" disable >/dev/null
grep -qx "'default'" "$FAKE_SETTINGS/color-scheme"
grep -qx "'User-theme'" "$FAKE_SETTINGS/gtk-theme"
grep -qx "'User-icons'" "$FAKE_SETTINGS/icon-theme"
[[ ! -e $XDG_DATA_HOME/themes/Minimal && ! -L $XDG_DATA_HOME/themes/Minimal ]]
[[ ! -e $XDG_DATA_HOME/icons/minimal-lucide && ! -L $XDG_DATA_HOME/icons/minimal-lucide ]]
grep -qx 'user modified' "$XDG_CONFIG_HOME/qt6ct/qt6ct.conf"
[[ ! -e "$XDG_CONFIG_HOME/qt5ct/qt5ct.conf" ]]
bash "$root/scripts/app-theme.sh" apply >/dev/null
grep -qx "'default'" "$FAKE_SETTINGS/color-scheme"
bash "$root/scripts/app-theme.sh" enable >/dev/null
# External changes made after enable must not be overwritten on disable.
printf "'Other-theme'\n" > "$FAKE_SETTINGS/gtk-theme"
bash "$root/scripts/app-theme.sh" disable >/dev/null 2>"$tmp/notice"
grep -qx "'Other-theme'" "$FAKE_SETTINGS/gtk-theme"
grep -q 'changed externally' "$tmp/notice"
# A later enable/disable cycle must use the newly chosen value, not a stale backup.
bash "$root/scripts/app-theme.sh" enable >/dev/null
bash "$root/scripts/app-theme.sh" disable >/dev/null 2>/dev/null
grep -qx "'Other-theme'" "$FAKE_SETTINGS/gtk-theme"
# Upgrading from Adwaita-dark keeps the pre-Minimal backup and still restores it.
up="$tmp/upgrade"; mkdir -p "$up/state/minimal/app-theme" "$up/settings"
cp "$tmp/settings/color-scheme" "$up/settings/"
printf "'Adwaita-dark'\n" > "$up/settings/gtk-theme"
printf "'Original'\n" > "$up/state/minimal/app-theme/gtk-theme.before"
printf "'Adwaita'\n" > "$up/settings/icon-theme"
up_env=(XDG_STATE_HOME="$up/state" XDG_DATA_HOME="$up/data" FAKE_SETTINGS="$up/settings")
env "${up_env[@]}" bash "$root/scripts/app-theme.sh" apply >/dev/null
grep -qx "'Minimal'" "$up/settings/gtk-theme"
env "${up_env[@]}" bash "$root/scripts/app-theme.sh" disable >/dev/null
grep -qx "'Original'" "$up/settings/gtk-theme"
grep -qx "'Adwaita'" "$up/settings/icon-theme"
# A user's own themes/Minimal folder wins: fall back to Adwaita-dark. Without
# the icon theme installed, icons stay untouched.
own="$tmp/own"; mkdir -p "$own/data/themes/Minimal" "$own/settings"
cp "$tmp/settings/color-scheme" "$own/settings/"
printf "'User-theme'\n" > "$own/settings/gtk-theme"
printf "'User-icons'\n" > "$own/settings/icon-theme"
env XDG_STATE_HOME="$own/state" XDG_DATA_HOME="$own/data" FAKE_SETTINGS="$own/settings" \
    MINIMAL_ICON_DIRS="$tmp/none" bash "$root/scripts/app-theme.sh" apply >/dev/null
grep -qx "'Adwaita-dark'" "$own/settings/gtk-theme"
grep -qx "'User-icons'" "$own/settings/icon-theme"
[[ -d $own/data/themes/Minimal && ! -L $own/data/themes/Minimal ]]
# A Tela install with only index.theme (or a broken link) is not used:
# Papirus-Dark takes over, and with neither, Minimal's old choice is undone.
ico="$tmp/ico"; mkdir -p "$ico/settings" "$ico/icons/Tela-circle-dracula/scalable/places"
cp "$tmp/settings/color-scheme" "$tmp/settings/gtk-theme" "$ico/settings/"
printf "'User-icons'\n" > "$ico/settings/icon-theme"
touch "$ico/icons/Tela-circle-dracula/index.theme"
ln -s missing.svg "$ico/icons/Tela-circle-dracula/scalable/places/folder.svg"
ico_env=(XDG_STATE_HOME="$ico/state" XDG_DATA_HOME="$ico/data" FAKE_SETTINGS="$ico/settings")
env "${ico_env[@]}" MINIMAL_ICON_DIRS="$ico/icons:$papirus" bash "$root/scripts/app-theme.sh" apply >/dev/null
grep -qx "'Papirus-Dark'" "$ico/settings/icon-theme"
printf "'Tela-circle-dracula'\n" > "$ico/settings/icon-theme"
env "${ico_env[@]}" MINIMAL_ICON_DIRS="$ico/icons" bash "$root/scripts/app-theme.sh" apply >/dev/null
grep -qx "'User-icons'" "$ico/settings/icon-theme"
# A wallpaper palette re-tints the generated icons; the icons subcommand
# (the export-theme path) rebuilds without touching any settings.
pal="$tmp/palette"; mkdir -p "$pal/settings" "$pal/state/minimal"
cp "$tmp/settings/color-scheme" "$tmp/settings/gtk-theme" "$pal/settings/"
printf "'User-icons'\n" > "$pal/settings/icon-theme"
printf '%s\n' '{"mode":"dark","dark":{"primary":"#ff9ecb","onSurface":"#f2eef2"},"light":{"primary":"#b0005e","onSurface":"#201a20"}}' \
    > "$pal/state/minimal/palette.json"
env XDG_STATE_HOME="$pal/state" XDG_DATA_HOME="$pal/data" FAKE_SETTINGS="$pal/settings" \
    bash "$root/scripts/app-theme.sh" apply >/dev/null
pal_live="$pal/state/minimal/app-theme/icon-theme/minimal-lucide"
grep -q 'stroke="#ff9ecb"' "$pal_live/scalable/mimetypes/text-x-generic.svg"
grep -q 'stroke="#f2eef2"' "$pal_live/scalable/places/folder.svg"
printf '%s\n' '{"mode":"dark","dark":{"primary":"#7bd3ff","onSurface":"#f2eef2"},"light":{"primary":"#b0005e","onSurface":"#201a20"}}' \
    > "$pal/state/minimal/palette.json"
env XDG_STATE_HOME="$pal/state" XDG_DATA_HOME="$pal/data" FAKE_SETTINGS="$pal/settings" \
    bash "$root/scripts/app-theme.sh" icons >/dev/null
grep -q 'stroke="#7bd3ff"' "$pal_live/scalable/mimetypes/text-x-generic.svg"
grep -qx "'Tela-circle-dracula'" "$pal/settings/icon-theme"
# The icons subcommand also refreshes the live link on its own, so a pull
# plus 'icons' updates Thunar's icons without a full apply/update cycle.
rm -f -- "$pal/data/icons/minimal-lucide"
env XDG_STATE_HOME="$pal/state" XDG_DATA_HOME="$pal/data" FAKE_SETTINGS="$pal/settings" \
    bash "$root/scripts/app-theme.sh" icons >/dev/null
[[ $(readlink "$pal/data/icons/minimal-lucide") == "$pal_live" ]]
# Refuse symlinked state and leave its target untouched.
mkdir -p "$tmp/unsafe/minimal" "$tmp/target"
ln -s "$tmp/target" "$tmp/unsafe/minimal/app-theme"
if XDG_STATE_HOME="$tmp/unsafe" bash "$root/scripts/app-theme.sh" apply >/dev/null 2>&1; then
    echo 'unsafe app-theme symlink accepted' >&2; exit 1
fi
[[ -z $(ls -A "$tmp/target") ]]
echo 'Application dark preference tests passed.'
