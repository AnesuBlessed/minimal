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
export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/config" XDG_STATE_HOME="$tmp/home/state"
export MINIMAL_QT_SHARE_DIR="$tmp/share" FAKE_SETTINGS="$tmp/settings" PATH="$tmp/bin:$PATH"
bash "$root/scripts/app-theme.sh" apply >/dev/null
grep -qx "'prefer-dark'" "$FAKE_SETTINGS/color-scheme"
grep -qx "'Adwaita-dark'" "$FAKE_SETTINGS/gtk-theme"
grep -q 'custom_palette=true' "$XDG_CONFIG_HOME/qt5ct/qt5ct.conf"
grep -q 'custom_palette=true' "$XDG_CONFIG_HOME/qt6ct/qt6ct.conf"
# Repeated startup preserves the original settings and existing custom Qt files.
printf 'user modified\n' > "$XDG_CONFIG_HOME/qt6ct/qt6ct.conf"
bash "$root/scripts/app-theme.sh" apply >/dev/null
grep -qx 'user modified' "$XDG_CONFIG_HOME/qt6ct/qt6ct.conf"
grep -qx "'default'" "$XDG_STATE_HOME/minimal/app-theme/color-scheme.before"
bash "$root/scripts/app-theme.sh" disable >/dev/null
grep -qx "'default'" "$FAKE_SETTINGS/color-scheme"
grep -qx "'User-theme'" "$FAKE_SETTINGS/gtk-theme"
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
# Refuse symlinked state and leave its target untouched.
mkdir -p "$tmp/unsafe/minimal" "$tmp/target"
ln -s "$tmp/target" "$tmp/unsafe/minimal/app-theme"
if XDG_STATE_HOME="$tmp/unsafe" bash "$root/scripts/app-theme.sh" apply >/dev/null 2>&1; then
    echo 'unsafe app-theme symlink accepted' >&2; exit 1
fi
[[ -z $(ls -A "$tmp/target") ]]
echo 'Application dark preference tests passed.'
