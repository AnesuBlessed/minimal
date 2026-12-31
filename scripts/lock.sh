#!/bin/sh
# lock.sh — Safe Minimal lock screen launcher

# Atomic single-instance guard. The old pgrep check was racy: two SUPER+L
# presses in the same instant both passed it before either hyprlock existed,
# stacking whole lock surfaces on top of each other (duplicate weather,
# doubled/ghosted icons). flock serialises launches; it is released by the
# kernel if this script dies, so it can never go stale.
# The guard lives in the user's own runtime directory. /tmp is world-writable:
# another user could pre-create the lock file (or point it at a symlink, which
# `exec 9>` would then truncate) and either block every lock or damage a file.
if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && [ ! -L "$XDG_RUNTIME_DIR" ]; then
    LOCK_DIR=$XDG_RUNTIME_DIR
else
    LOCK_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/minimal
    (umask 077; mkdir -p -- "$LOCK_DIR") 2>/dev/null || exit 0
fi
lock_uid=$(id -u) || lock_uid=
if command -v flock >/dev/null 2>&1; then
    LOCKFILE="$LOCK_DIR/minimal-lock-$lock_uid.lock"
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
# Stepping away: pause media players (a video kept playing behind the lock
# screen otherwise) and stop a screen recording so it is saved. awayctl.sh
# knows an idle lock, which leaves music playing. Started first and in the
# background: it never delays the lock screen.
if [ -x "$SCRIPT_DIR/awayctl.sh" ]; then
    "$SCRIPT_DIR/awayctl.sh" lock-prep 9>&- >/dev/null 2>&1 &
fi
$LOW "$SCRIPT_DIR/lock-avatar.sh" 9>&- >/dev/null 2>&1 &

# On smaller logical screens, render a private temporary copy of Minimal's
# recognized layout. If detection or rendering fails, use Hyprlock's normal
# configured file rather than risking a broken authentication screen.
LOCK_CONFIG=
LOCK_TEMP=
LOCK_UPGRADE=
LOCK_SCALE=1
# Settings, palette and monitor scale are exported to the label commands.
# One jq pass (lock-layout.sh env) costs tens of milliseconds on a Celeron and
# sits on the lock's critical path. Cache it in the runtime dir, keyed by the
# mtimes of its three inputs plus a stamp that hyprland.lua touches on
# monitor changes and config reload. One stat reads all four mtimes on a warm lock.
reduced=false
MINIMAL_LOCK_CLOCK=24
MINIMAL_LOCK_ACCENT=
scale=1
settings="${XDG_CONFIG_HOME:-$HOME/.config}/minimal/settings.json"
palette="${XDG_STATE_HOME:-$HOME/.local/state}/minimal/palette.json"
monitors_conf="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/monitors.lua"
# Same private directory as the launch guard above.
cache_dir=$LOCK_DIR
cache="$cache_dir/minimal-lock-env-cache"
stamp="$cache_dir/minimal-lock-env-stamp"
# Read through symlinks before computing the layout, so a concurrent edit
# invalidates the next lookup. %y keeps nanoseconds even on implementations
# that round %.9Y. Separate cache fields with | since %y includes spaces.
env_key=$(LC_ALL=C stat -L --printf='%y:' -- "$settings" "$palette" \
    "$monitors_conf" "$stamp" 2>/dev/null) || :
env_cache_ok=false
# The layout tests vary monitors through a mock without a compositor to touch
# the stamp, so never reuse a cached scale in that harness.
if [ -z "${MOCK_MONITORS:-}" ] && [ -r "$cache" ]; then
    IFS='|' read -r ck cr cc cs ca < "$cache" || true
    if [ -n "$env_key" ] && [ "$ck" = "$env_key" ]; then
        case $cr in true|false) reduced=$cr ;; esac
        case $cc in 12|24) MINIMAL_LOCK_CLOCK=$cc ;; esac
        case $cs in 1|0.[0-9]|0.[0-9][0-9]|0.[0-9][0-9][0-9]) scale=$cs ;; esac
        case $ca in
            \#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
                MINIMAL_LOCK_ACCENT=$ca ;;
        esac
        env_cache_ok=true
    fi
fi
if [ "$env_cache_ok" != true ]; then
    if [ -x "$SCRIPT_DIR/lock-layout.sh" ] \
            && lock_env=$("$SCRIPT_DIR/lock-layout.sh" env "$settings" "$palette" 2>/dev/null); then
        read -r env_reduced env_clock env_scale env_accent <<EOF
$lock_env
EOF
        case $env_reduced in true|false) reduced=$env_reduced ;; esac
        case $env_clock in 12|24) MINIMAL_LOCK_CLOCK=$env_clock ;; esac
        case $env_scale in 1|0.[0-9]|0.[0-9][0-9]|0.[0-9][0-9][0-9]) scale=$env_scale ;; esac
        case $env_accent in
            \#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
                MINIMAL_LOCK_ACCENT=$env_accent ;;
        esac
        # Only a successful pass is cached: fallback values from a failed one
        # (compositor busy, jq missing) must not stick until a file changes.
        # Atomic: a concurrent first lock must never read a half-written cache.
        env_tmp=
        [ -n "$env_key" ] && env_tmp=$(umask 077; mktemp "$cache.XXXXXX" 2>/dev/null)
        if [ -n "$env_tmp" ]; then
            if ! { printf '%s|%s|%s|%s|%s\n' "$env_key" "$reduced" "$MINIMAL_LOCK_CLOCK" \
                    "$scale" "$MINIMAL_LOCK_ACCENT" > "$env_tmp" \
                    && mv -f -- "$env_tmp" "$cache"; }; then
                rm -f -- "$env_tmp"
            fi
        fi
    fi
fi
export MINIMAL_LOCK_CLOCK MINIMAL_LOCK_ACCENT
# The date images: point Hyprlock's first paths at today's day number and
# weekday. minimal-native paints every day with the palette, so they are
# normally there and this is a read and two links. Only when the set has
# never been painted (the first lock after an update) is it painted here,
# before Hyprlock starts: painting it after would show the plain number
# first and swap in the faded one seconds later. The timeouts only guard
# the lock against a broken helper.
if command -v timeout >/dev/null 2>&1; then
    day_status=0
    timeout 0.5 "$SCRIPT_DIR/lock-day.sh" link-if-fresh 9>&- >/dev/null 2>&1 || day_status=$?
    # 1 is "not painted"; a helper that hangs (124) is not waited for again.
    if [ "$day_status" -eq 1 ]; then
        timeout 3 "$SCRIPT_DIR/lock-day.sh" 9>&- >/dev/null 2>&1 \
            || timeout 0.5 "$SCRIPT_DIR/lock-day.sh" link 9>&- >/dev/null 2>&1
    elif [ "$day_status" -ne 0 ]; then
        timeout 0.5 "$SCRIPT_DIR/lock-day.sh" link 9>&- >/dev/null 2>&1
    fi
else
    "$SCRIPT_DIR/lock-day.sh" 9>&- >/dev/null 2>&1
fi
runtime_ok=false
if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && [ ! -L "$XDG_RUNTIME_DIR" ] \
        && [ -n "$lock_uid" ] && [ "$(stat -c %u "$XDG_RUNTIME_DIR" 2>/dev/null)" = "$lock_uid" ]; then
    runtime_ok=true
fi
# On smaller logical screens, render a private temporary copy of Minimal's
# recognized layout. If detection or rendering fails, use Hyprlock's normal
# configured file rather than risking a broken authentication screen.
if [ -x "$SCRIPT_DIR/lock-layout.sh" ] && [ "$runtime_ok" = true ]; then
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
# The hold is sent in the background so it overlaps hyprlock's start-up;
# the release waits for it, so a hold can never land after its release.
NOTIFYCTL="$SCRIPT_DIR/../build/minimal-native"
HOLD_PID=
if [ -x "$NOTIFYCTL" ]; then
    # A stalled notification daemon must not use the whole sleep-delay budget.
    if command -v timeout >/dev/null 2>&1; then
        timeout 1 "$NOTIFYCTL" notifyctl hold '{"source":"lock"}' 9>&- >/dev/null 2>&1 &
    else
        "$NOTIFYCTL" notifyctl hold '{"source":"lock"}' 9>&- >/dev/null 2>&1 &
    fi
    HOLD_PID=$!
fi
# Always release this hold and remove a temporary layout, including on errors.
# shellcheck disable=SC2329 # invoked by the EXIT trap below
release_lock_resources() {
    if [ -x "$NOTIFYCTL" ]; then
        [ -z "$HOLD_PID" ] || wait "$HOLD_PID" 2>/dev/null || true
        "$NOTIFYCTL" notifyctl release '{"source":"lock"}' >/dev/null 2>&1 || true
    fi
    [ -z "$LOCK_TEMP" ] || rm -f -- "$LOCK_TEMP"
    [ -z "$LOCK_UPGRADE" ] || rm -f -- "$LOCK_UPGRADE"
}
trap release_lock_resources 0

# A Restart/Shut down arm must never carry over between locks. Resolve its
# private path once for the polling labels and the click handlers (the same
# rule as lock-confirm.sh's arm_path, without starting another shell).
if [ "$runtime_ok" = true ]; then
    MINIMAL_LOCK_ARM="$XDG_RUNTIME_DIR/minimal-lock-arm"
else
    MINIMAL_LOCK_ARM="$HOME/.cache/minimal/lock-arm"
fi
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
rm -f -- "$MINIMAL_LOCK_ARM"

# Publish the power-tab hover index; hyprlock has no onhover colour, so the
# caption polls this file. The watcher exits by itself when hyprlock goes away.
# 9>&- keeps the single-instance guard out of the watcher too: if lock.sh is
# killed before the cleanup below, an orphan watcher must not block the next
# Super+L for its whole polling interval.
"$SCRIPT_DIR/lock-hover.sh" watch 9>&- >/dev/null 2>&1 &
HOVER_PID=$!

# A soft close as the lock appears and an open when it goes (Settings →
# Sounds). sound.sh returns at once; in the background it never delays
# the lock. Hyprlock itself cannot play sounds.
# A lock on the way to sleep or from the lid stays quiet (awayctl.sh marks
# those): the tone would be cut off by the suspend.
quiet_lock=false
for mark in "${XDG_RUNTIME_DIR:-/nonexistent}/minimal/quiet-lock" \
        "${XDG_CACHE_HOME:-$HOME/.cache}/minimal/away/quiet-lock"; do
    [ -f "$mark" ] && [ ! -L "$mark" ] || continue
    marked=$(cat -- "$mark" 2>/dev/null)
    rm -f -- "$mark"
    case "$marked" in ''|*[!0-9]*) continue ;; esac
    [ $(( $(date +%s) - marked )) -le 15 ] && quiet_lock=true
done
if ! $quiet_lock && [ -x "$SCRIPT_DIR/sound.sh" ]; then
    "$SCRIPT_DIR/sound.sh" lock 9>&- >/dev/null 2>&1 &
fi

# Not exec: the shell must survive so it can release the stack on unlock.
# 9>&- keeps the flock out of hyprlock, so a killed lock.sh can never leave
# the guard held by a surviving locker.
# The SDDM greeter mirror is launched once hyprlock has had time to map its
# first frame, so even its one jq pass cannot compete with the lock's start-up
# on a 2-core machine. The snapshot itself no longer probes NetworkManager,
# playerctl or sysfs (the greeter reads only the cached weather block). The
# delay runs detached from the lock's critical path and never holds the guard
# fd (9>&-).
( sleep 0.5; exec $LOW "$SCRIPT_DIR/lock-status.sh" snapshot ) 9>&- >/dev/null 2>&1 &
if [ -n "$LOCK_CONFIG" ]; then
    hyprlock --config "$LOCK_CONFIG" 9>&-
else
    hyprlock 9>&-
fi
LOCK_STATUS=$?
if [ "$LOCK_STATUS" -eq 0 ] && [ -x "$SCRIPT_DIR/sound.sh" ]; then
    "$SCRIPT_DIR/sound.sh" unlock 9>&- >/dev/null 2>&1 &
fi
rm -f -- "$MINIMAL_LOCK_ARM"

kill "$HOVER_PID" 2>/dev/null || true
wait "$HOVER_PID" 2>/dev/null || true

# The exit trap releases only the lock hold; a hovered card stays held.
# Report a locker launch failure rather than returning the watcher's status.
exit "$LOCK_STATUS"
