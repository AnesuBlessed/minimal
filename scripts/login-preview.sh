#!/usr/bin/env bash
# minimal-login-preview — show the installed SDDM login screen in a window for
# a short while, without logging out. Nothing it shows can log in or power
# off: SDDM's test mode has no daemon behind it.
#
# Usage: minimal-login-preview [seconds]     (default 60)
set -euo pipefail

if [[ ${1:-} == -h || ${1:-} == --help ]]; then
    echo "Usage: minimal-login-preview [seconds]   (1 or more; default 60)"
    exit 0
fi
seconds=${1:-60}
# timeout(1) treats 0 as "no limit", so require at least one second.
if [[ ! $seconds =~ ^[0-9]+$ ]] || (( 10#$seconds < 1 )); then
    echo "Usage: minimal-login-preview [seconds]   (1 or more; default 60)" >&2
    exit 2
fi
seconds=$((10#$seconds))

# Overridable so the tests can run the real script against a stand-in theme
# without an installed SDDM (the installed desktop keeps the default).
theme=${MINIMAL_SDDM_THEME:-/usr/share/sddm/themes/minimal}
greeter=$(command -v sddm-greeter-qt6 || command -v sddm-greeter || true)
if [[ -z $greeter ]]; then
    echo "minimal-login-preview: sddm-greeter is not installed" >&2
    exit 1
fi
if [[ ! -f $theme/components/Minimal.qml ]]; then
    echo "minimal-login-preview: the installed login screen is out of date; run ./install.sh" >&2
    exit 1
fi

log=$(mktemp "${TMPDIR:-/tmp}/minimal-login-preview.XXXXXX")
trap 'rm -f -- "$log"' EXIT
printf 'Showing the login screen for %ss (close it with your close-window key).\n' "$seconds"
status=0
QML2_IMPORT_PATH=$theme/components/ \
QML_XHR_ALLOW_FILE_READ=1 \
QT_IM_MODULE=qtvirtualkeyboard \
    timeout -k 5 "$seconds" "$greeter" --test-mode --theme "$theme" >"$log" 2>&1 || status=$?
# 124: the time ran out. 0 or a terminating signal: the window was closed.
case $status in
    0|124|130|143) exit 0 ;;
esac
echo "minimal-login-preview: the greeter stopped with status $status. Its last messages:" >&2
tail -n 15 -- "$log" >&2
exit 1
