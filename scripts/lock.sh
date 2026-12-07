#!/bin/sh
# lock.sh — Safe Minimal lock screen launcher

# Atomic single-instance guard. The old pgrep check was racy: two SUPER+L
# presses in the same instant both passed it before either hyprlock existed,
# stacking whole lock surfaces on top of each other (duplicate weather,
# doubled/ghosted icons). flock serialises launches; it is released by the
# kernel if this script dies, so it can never go stale.
if command -v flock >/dev/null 2>&1; then
    LOCKFILE="${XDG_RUNTIME_DIR:-/tmp}/minimal-lock-$(id -u).lock"
    exec 9>"$LOCKFILE" || exit 0
    flock -n 9 || exit 0
fi

SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)
# These best-effort updates can involve image conversion, network and D-Bus.
# Never make the actual screen lock wait for them: logind's sleep inhibitor
# has a time limit. Close the guard fd so a slow helper cannot keep it held
# after the locker exits. The avatar cache is published atomically. They run
# at low priority: on a 2-core laptop they otherwise compete with hyprlock's
# own start-up, which is what the user is waiting for.
LOW=
command -v nice >/dev/null 2>&1 && LOW="nice -n 15"
$LOW "$SCRIPT_DIR/lock-avatar.sh" 9>&- >/dev/null 2>&1 &
$LOW "$SCRIPT_DIR/lock-day.sh" 9>&- >/dev/null 2>&1 &
$LOW "$SCRIPT_DIR/lock-status.sh" snapshot 9>&- >/dev/null 2>&1 &

# On smaller logical screens, render a private temporary copy of Minimal's
# recognized layout. If detection or rendering fails, use Hyprlock's normal
# configured file rather than risking a broken authentication screen.
LOCK_CONFIG=
LOCK_TEMP=
LOCK_UPGRADE=
LOCK_SCALE=1
reduced=false
# Settings and palette are read once here (one jq pass each) and exported to
# the label commands: hyprlock runs those one after another before its first
# frame, and every jq start costs tens of milliseconds on a slow CPU.
MINIMAL_LOCK_CLOCK=24
settings="${XDG_CONFIG_HOME:-$HOME/.config}/minimal/settings.json"
if command -v jq >/dev/null 2>&1 && [ -f "$settings" ]; then
    case $(jq -r '"\(.appearance.reducedMotion == true) \(
        if .appearance.use24HourClock == false then 12 else 24 end)"' "$settings" 2>/dev/null) in
        "true 12") reduced=true MINIMAL_LOCK_CLOCK=12 ;;
        "true 24") reduced=true ;;
        "false 12") MINIMAL_LOCK_CLOCK=12 ;;
    esac
fi
MINIMAL_LOCK_ACCENT=
palette="${XDG_STATE_HOME:-$HOME/.local/state}/minimal/palette.json"
if command -v jq >/dev/null 2>&1 && [ -r "$palette" ]; then
    MINIMAL_LOCK_ACCENT=$(jq -r '(if .mode == "light" then "light" else "dark" end) as $g
        | .[$g].primary // empty' "$palette" 2>/dev/null)
    case $MINIMAL_LOCK_ACCENT in
        \#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
        *) MINIMAL_LOCK_ACCENT= ;;
    esac
fi
export MINIMAL_LOCK_CLOCK MINIMAL_LOCK_ACCENT
if [ -x "$SCRIPT_DIR/lock-layout.sh" ] && [ -n "${XDG_RUNTIME_DIR:-}" ] \
        && [ -d "$XDG_RUNTIME_DIR" ] && [ ! -L "$XDG_RUNTIME_DIR" ] \
        && [ "$(stat -c %u "$XDG_RUNTIME_DIR" 2>/dev/null)" = "$(id -u)" ]; then
    source_config="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprlock.conf"
    # Existing unmodified V1 installs use the new bundled design without
    # overwriting the user's config or losing its current wallpaper palette.
    # V1 shipped before the project was renamed, so its marker keeps the old
    # name (as does hypr/legacy/hyprlock-v1.conf, the reference copy).
    if [ -f "$source_config" ] && [ ! -L "$source_config" ] &&
            grep -Fxq '# ZENITH-RESPONSIVE-LAYOUT-V1' "$source_config"; then
        LOCK_UPGRADE=$(umask 077; mktemp "$XDG_RUNTIME_DIR/minimal-lock-upgrade.XXXXXXXX.conf") || LOCK_UPGRADE=
        if [ -n "$LOCK_UPGRADE" ] && "$SCRIPT_DIR/lock-layout.sh" upgrade "$source_config" \
                "$SCRIPT_DIR/../hypr/legacy/hyprlock-v1.conf" \
                "$SCRIPT_DIR/../hypr/hyprlock.conf" > "$LOCK_UPGRADE" 2>/dev/null; then
            source_config=$LOCK_UPGRADE
            LOCK_CONFIG=$LOCK_UPGRADE
        else
            [ -z "$LOCK_UPGRADE" ] || rm -f -- "$LOCK_UPGRADE"
            LOCK_UPGRADE=
        fi
    fi
    scale=$("$SCRIPT_DIR/lock-layout.sh" scale 2>/dev/null) || scale=1
    case "$scale:$reduced" in
        0.*:*|1:true)
            LOCK_TEMP=$(umask 077; mktemp "$XDG_RUNTIME_DIR/minimal-lock-layout.XXXXXXXX.conf") || LOCK_TEMP=
            if [ -n "$LOCK_TEMP" ] && "$SCRIPT_DIR/lock-layout.sh" render "$scale" "$source_config" "$reduced" > "$LOCK_TEMP" 2>/dev/null; then
                LOCK_CONFIG=$LOCK_TEMP
                LOCK_SCALE=$scale
            else
                [ -z "$LOCK_TEMP" ] || rm -f -- "$LOCK_TEMP"
                LOCK_TEMP=
            fi ;;
    esac
fi
export MINIMAL_LOCK_LAYOUT_SCALE="$LOCK_SCALE"
export MINIMAL_LOCK_REDUCED_MOTION="$reduced"

# Drip behaviour: freeze the notification stack while the screen is locked
# (timers stop, nothing expires) and replay whatever is queued on unlock.
NOTIFYCTL="$SCRIPT_DIR/../build/minimal-notifyctl"
if [ -x "$NOTIFYCTL" ]; then
    # A stalled notification daemon must not use the whole sleep-delay budget.
    if command -v timeout >/dev/null 2>&1; then
        timeout 1 "$NOTIFYCTL" hold '{"source":"lock"}' >/dev/null 2>&1 || true
    else
        "$NOTIFYCTL" hold '{"source":"lock"}' >/dev/null 2>&1 || true
    fi
fi
# Always release this hold and remove a temporary layout, including on errors.
# shellcheck disable=SC2329 # invoked by the EXIT trap below
release_lock_resources() {
    if [ -x "$NOTIFYCTL" ]; then
        "$NOTIFYCTL" release '{"source":"lock"}' >/dev/null 2>&1 || true
    fi
    [ -z "$LOCK_TEMP" ] || rm -f -- "$LOCK_TEMP"
    [ -z "$LOCK_UPGRADE" ] || rm -f -- "$LOCK_UPGRADE"
}
trap release_lock_resources 0

# A Restart/Shut down arm must never carry over between locks. Resolve its
# private path once for the polling labels and the click handlers.
MINIMAL_LOCK_ARM=$("$SCRIPT_DIR/lock-confirm.sh" path 2>/dev/null) || MINIMAL_LOCK_ARM=
export MINIMAL_LOCK_ARM
# Whether the Lucide icon font is available; the labels use this instead of
# asking fontconfig themselves. The installer's copy is a plain file test
# (fc-list took tens of milliseconds on a slow CPU, on every lock); only a
# font installed elsewhere costs a bounded fontconfig query.
MINIMAL_LOCK_LUCIDE=false
if [ -s "${XDG_DATA_HOME:-$HOME/.local/share}/fonts/minimal/lucide.ttf" ]; then
    MINIMAL_LOCK_LUCIDE=true
elif command -v fc-list >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1 \
        && timeout 1 fc-list lucide family 2>/dev/null | grep -q .; then
    MINIMAL_LOCK_LUCIDE=true
fi
export MINIMAL_LOCK_LUCIDE
"$SCRIPT_DIR/lock-confirm.sh" clear 9>&- >/dev/null 2>&1 || true

# Publish the power-tab hover index; hyprlock has no onhover colour, so the
# caption polls this file. The watcher exits by itself when hyprlock goes away.
"$SCRIPT_DIR/lock-hover.sh" watch >/dev/null 2>&1 &
HOVER_PID=$!

# Not exec: the shell must survive so it can release the stack on unlock.
# 9>&- keeps the flock out of hyprlock, so a killed lock.sh can never leave
# the guard held by a surviving locker.
if [ -n "$LOCK_CONFIG" ]; then
    hyprlock --config "$LOCK_CONFIG" 9>&-
else
    hyprlock 9>&-
fi
LOCK_STATUS=$?
"$SCRIPT_DIR/lock-confirm.sh" clear 9>&- >/dev/null 2>&1 || true

kill "$HOVER_PID" 2>/dev/null || true
wait "$HOVER_PID" 2>/dev/null || true

# The exit trap releases only the lock hold; a hovered card stays held.
# Report a locker launch failure rather than returning the watcher's status.
exit "$LOCK_STATUS"
