#!/bin/sh
# lock-avatar.sh — apply the optional avatar override before locking.
#
# `~/.config/minimal/avatar.png` wins over the wallpaper centre crop. Native's
# wallpaper transaction honours it too; this keeps the cache correct when the
# user drops in a new avatar without changing wallpaper.

SRC="${XDG_CONFIG_HOME:-$HOME/.config}/minimal/avatar.png"
[ -f "$SRC" ] || exit 0
command -v magick >/dev/null 2>&1 || exit 0

DST="${XDG_CACHE_HOME:-$HOME/.cache}/minimal/avatar.png"
mkdir -p "$(dirname "$DST")" 2>/dev/null || exit 0
TMP=$(mktemp "${DST}.tmp.XXXXXX") || exit 0
magick "$SRC" -auto-orient -resize 256x256^ -gravity center -extent 256x256 \
    "png:$TMP" 2>/dev/null || {
    rm -f "$TMP" 2>/dev/null || true
    exit 0
}
mv -f "$TMP" "$DST" || {
    rm -f "$TMP" 2>/dev/null || true
    exit 0
}

# The SDDM greeter cannot read $HOME; /var/lib/minimal is user-writable on a
# normal Minimal install, so mirror the override there when possible.
SHARED="${MINIMAL_SHARED_DIR:-/var/lib/minimal}/avatar.png"
SHARED_DIR=$(dirname "$SHARED")
if [ -d "$SHARED_DIR" ] && [ -w "$SHARED_DIR" ]; then
    SHARED_TMP=$(mktemp "${SHARED}.tmp.XXXXXX") || exit 0
    if cp "$DST" "$SHARED_TMP" 2>/dev/null && chmod a+r "$SHARED_TMP" 2>/dev/null; then
        mv -f "$SHARED_TMP" "$SHARED" 2>/dev/null || rm -f "$SHARED_TMP"
    else
        rm -f "$SHARED_TMP" 2>/dev/null || true
    fi
fi
exit 0
