#!/usr/bin/env bash
# zenith-login-preview — show the installed SDDM login screen in a window for
# a short while, without logging out. Nothing it shows can log in or power
# off: SDDM's test mode has no daemon behind it.
#
# Usage: zenith-login-preview [seconds]     (default 60)
set -euo pipefail

seconds=${1:-60}
case $seconds in
    ''|*[!0-9]*) echo "Usage: zenith-login-preview [seconds]" >&2; exit 2 ;;
esac

theme=/usr/share/sddm/themes/zenith
greeter=$(command -v sddm-greeter-qt6 || command -v sddm-greeter || true)
if [[ -z $greeter ]]; then
    echo "zenith-login-preview: sddm-greeter is not installed" >&2
    exit 1
fi
if [[ ! -f $theme/components/Zenith.qml ]]; then
    echo "zenith-login-preview: the installed login screen is out of date; run ./install.sh" >&2
    exit 1
fi

printf 'Showing the login screen for %ss (close it with your close-window key).\n' "$seconds"
QML2_IMPORT_PATH=$theme/components/ \
QML_XHR_ALLOW_FILE_READ=1 \
QT_IM_MODULE=qtvirtualkeyboard \
    timeout -k 5 "$seconds" "$greeter" --test-mode --theme "$theme" >/dev/null 2>&1 || true
