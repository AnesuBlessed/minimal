#!/bin/sh
# lock.sh — Safe Zenith lock screen launcher

# Atomic single-instance guard. The old pgrep check was racy: two SUPER+L
# presses in the same instant both passed it before either hyprlock existed,
# stacking whole lock surfaces on top of each other (duplicate weather,
# doubled/ghosted icons). flock serialises launches; it is released by the
# kernel if this script dies, so it can never go stale.
if command -v flock >/dev/null 2>&1; then
    LOCKFILE="${XDG_RUNTIME_DIR:-/tmp}/zenith-lock-$(id -u).lock"
    exec 9>"$LOCKFILE" || exit 0
    flock -n 9 || exit 0
fi

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# Apply a user avatar override, then refresh the status snapshot the SDDM
# greeter also reads, so both screens show the same weather/network/battery/
# media state.
"$SCRIPT_DIR/lock-avatar.sh" >/dev/null 2>&1 || true
"$SCRIPT_DIR/lock-status.sh" snapshot >/dev/null 2>&1 || true

# Drip behaviour: freeze the notification stack while the screen is locked
# (timers stop, nothing expires) and replay whatever is queued on unlock.
NOTIFYCTL="$SCRIPT_DIR/../build/zenith-notifyctl"
if [ -x "$NOTIFYCTL" ]; then
    "$NOTIFYCTL" hold '{"source":"lock"}' >/dev/null 2>&1 || true
    # Always release this hold when the wrapper exits, including errors.
    release_notifications() {
        "$NOTIFYCTL" release '{"source":"lock"}' >/dev/null 2>&1 || true
    }
    trap release_notifications 0
fi

# Publish the power-tab hover index; hyprlock has no onhover colour, so the
# labels poll this file. The watcher exits by itself when hyprlock goes away.
"$SCRIPT_DIR/lock-hover.sh" watch >/dev/null 2>&1 &
HOVER_PID=$!

# Not exec: the shell must survive so it can release the stack on unlock.
# 9>&- keeps the flock out of hyprlock, so a killed lock.sh can never leave
# the guard held by a surviving locker.
hyprlock 9>&-
LOCK_STATUS=$?

kill "$HOVER_PID" 2>/dev/null || true
wait "$HOVER_PID" 2>/dev/null || true

# The exit trap releases only the lock hold; a hovered card stays held.
# Report a locker launch failure rather than returning the watcher's status.
exit "$LOCK_STATUS"
