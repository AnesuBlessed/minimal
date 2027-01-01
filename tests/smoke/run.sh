#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — the real shell, headless
# =============================================================================
# Starts the actual Quickshell shell (not stubs) in a headless Wayland session
# (sway, software rendering), then:
#   1. waits for it to answer IPC and records the startup time,
#   2. opens every page and panel the way the keybinds do, screenshots each
#      one and checks it really changed the screen and the shell survived,
#   3. measures the idle cost at rest against tests/smoke/budget.sh,
#   4. starts safe mode and checks it comes up,
#   5. fails on any QML/JavaScript error from Minimal's own files.
#
#   tests/smoke/run.sh            (needs quickshell, sway, grim, magick, dbus)
#
# Results land in build/smoke/: shell.log, screenshots, perf.txt, summary.txt.
# CI runs it in an Arch container (.github/workflows/checks.yml). Every run is
# isolated: its own HOME, runtime directory and session bus.
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
OUT=${MINIMAL_SMOKE_OUT:-$ROOT/build/smoke}

# A private session bus, like a login session has.
if [[ -z ${MINIMAL_SMOKE_INNER:-} ]]; then
    for tool in quickshell sway grim magick dbus-run-session; do
        if ! command -v "$tool" >/dev/null; then
            echo "smoke: $tool is not installed" >&2
            [[ -n ${GITHUB_ACTIONS:-} ]] && echo "::error title=Smoke::$tool is not installed"
            exit 2
        fi
    done
    rm -rf -- "$OUT"; mkdir -p -- "$OUT"
    # D-Bus activations inherit the bus environment. Starting the bus before
    # isolation lets a test document portal replace the real login's FUSE mount.
    # Keep the private Unix socket paths below the Linux 108-byte limit
    # even when the caller has a long TMPDIR.
    work=$(mktemp -d /tmp/minimal-smoke.XXXXXXXX) || exit 1
    export HOME=$work/home XDG_RUNTIME_DIR=$work/runtime
    export XDG_CONFIG_HOME=$HOME/.config XDG_CACHE_HOME=$HOME/.cache
    export XDG_STATE_HOME=$HOME/.local/state XDG_DATA_HOME=$HOME/.local/share
    mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_STATE_HOME" "$XDG_DATA_HOME"
    mkdir -m 700 "$XDG_RUNTIME_DIR" || exit 1
    cleanup_bus() {
        # Portal and GVfs release their mounts asynchronously after bus exit.
        for _ in {1..40}; do
            grep -Fq " $work/runtime/" /proc/self/mountinfo || break
            sleep 0.05
        done
        rm -rf --one-file-system -- "$work"
    }
    trap cleanup_bus EXIT
    unset DISPLAY WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE SWAYSOCK
    MINIMAL_SMOKE_INNER=1 dbus-run-session -- bash "${BASH_SOURCE[0]}" "$@"
    exit $?
fi

# shellcheck source=tests/smoke/budget.sh
source "$ROOT/tests/smoke/budget.sh"

work=${XDG_RUNTIME_DIR%/runtime}
# The shell generates its idle policy at first launch. A private Wayland
# socket and session bus do not isolate process names from the real login.
mkdir "$work/bin"
for command in pkill killall hypridle; do
    ln -s /usr/bin/true "$work/bin/$command"
done
export PATH="$work/bin:$PATH"
export LANG=${LANG:-C.UTF-8} XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=Hyprland
# A headless output, CPU rendering: what a GPU-less CI runner can do.
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
export QT_QPA_PLATFORM=wayland QT_QUICK_BACKEND=software
unset DISPLAY WAYLAND_DISPLAY HYPRLAND_INSTANCE_SIGNATURE

failures=()
fail() { failures+=("$*"); printf 'FAIL  %s\n' "$*"; }
pass() { printf 'ok    %s\n' "$*"; }
sway_pid="" shell_pid=""
# CI logs are not always reachable; annotations are. On failure, the tails
# of the logs go there too.
annotate() { # level title text...
    local text
    text=$(printf '%s' "$3" | head -c 7000 | sed -E 's/\x1b\[[0-9;]*m//g' \
        | sed ':a;N;$!ba;s/%/%25/g;s/\r//g;s/\n/%0A/g')
    printf '::%s title=%s::%s\n' "$1" "$2" "$text"
}
cleanup() {
    local status=$?
    [[ -n $shell_pid ]] && kill "$shell_pid" 2>/dev/null
    # Close the temporary wallpaper daemon before its Wayland connection
    # disappears. The real session has a different runtime directory.
    if [[ -n ${WAYLAND_DISPLAY:-} && -S $work/runtime/$WAYLAND_DISPLAY-awww-daemon.sock ]]; then
        timeout 4 awww kill >/dev/null 2>&1 || true
    fi
    [[ -n $sway_pid ]] && kill "$sway_pid" 2>/dev/null
    wait 2>/dev/null
    if [[ -n ${GITHUB_ACTIONS:-} ]] && (( status != 0 || ${#failures[@]} )); then
        local f log
        for f in "${failures[@]}"; do annotate error Smoke "$f"; done
        # Small copies of a few screenshots, readable without the artifact.
        for f in 00-rest 01-dashboard 07-control-center 12-session; do
            [[ -s $OUT/$f.png ]] || continue
            printf '::notice title=screenshot %s::%s\n' "$f" \
                "$(magick "$OUT/$f.png" -resize 640x -colors 48 -strip png8:- | base64 -w0)"
        done
        [[ -s $OUT/ipc.log ]] && annotate warning "ipc.log" "$(head -n 20 "$OUT/ipc.log")"
        [[ -s $OUT/ipc-targets.txt ]] && annotate warning "ipc targets" "$(head -n 30 "$OUT/ipc-targets.txt")"
        for log in sway shell safe provider files devices-provider devices-files; do
            [[ -s $OUT/$log.log ]] && annotate warning "$log.log (tail)" "$(tail -n 50 "$OUT/$log.log")"
        done
    fi
}
trap cleanup EXIT

# --- compositor -------------------------------------------------------------
cat > "$work/sway.conf" <<'EOF'
output HEADLESS-1 resolution 1920x1080 position 0 0 scale 1
default_border none
EOF
sway -c "$work/sway.conf" > "$OUT/sway.log" 2>&1 &
sway_pid=$!
for _ in $(seq 1 100); do
    socket=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -name 'wayland-*' ! -name '*.lock' -printf '%f\n' -quit)
    [[ -n $socket ]] && break
    sleep 0.1
done
if [[ -z ${socket:-} ]]; then
    fail "sway did not start"; tail -n 30 "$OUT/sway.log" >&2; exit 1
fi
export WAYLAND_DISPLAY=$socket
pass "headless Wayland session ($socket)"

ipc() { # target function; succeeds only when the shell answers
    local reply status=0
    reply=$(timeout 10 quickshell ipc -p "$ROOT" call "$@" 2>&1) || status=$?
    printf '%s -> [%s] %s\n' "$*" "$status" "$reply" >> "$OUT/ipc.log"
    (( status == 0 )) && [[ $reply == *SUCCESS* ]]
}
alive() { kill -0 "$shell_pid" 2>/dev/null; }
shot() { grim "$OUT/$1.png" 2>/dev/null; }
# Pixels that differ from the resting screen (fuzz ignores antialiasing).
changed() {
    magick compare -metric AE -fuzz 4% "$OUT/00-rest.png" "$OUT/$1.png" null: 2>&1 >/dev/null \
        | awk '{ printf "%d", $1 }'
}

# --- 1. startup -------------------------------------------------------------
# A video wallpaper publishes a still for the power menu. The overlay
# should be able to draw it without trying to decode the movie as an Image.
mkdir -p "$XDG_STATE_HOME/minimal"
magick -size 320x180 xc:skyblue "$work/still.png" || exit 1
printf '%s\n' "$work/still.png" > "$XDG_STATE_HOME/minimal/current_wallpaper_image"
[[ -x $ROOT/build/minimal-native ]] || echo "note: build/minimal-native missing; run scripts/build-native.sh first"
mkdir -p "$XDG_DATA_HOME/applications" "$XDG_CACHE_HOME/minimal"
magick -size 480x418 gradient:navy-skyblue "$XDG_CACHE_HOME/minimal/wall.launcher.png" || exit 1
printf '[Desktop Entry]\nType=Application\nName=Minimal test launcher\nExec=/usr/bin/true\n' > "$XDG_DATA_HOME/applications/minimal-test.desktop"
start=$(date +%s.%N)
# shellcheck source=scripts/lib-common.sh
source "$ROOT/scripts/lib-common.sh"
minimal_exec_shell quickshell "$ROOT" > "$OUT/shell.log" 2>&1 &
shell_pid=$!
ready=""
for _ in $(seq 1 240); do
    alive || break
    if timeout 5 quickshell ipc -p "$ROOT" show >/dev/null 2>&1; then ready=yes; break; fi
    sleep 0.25
done
startup=$(awk -v a="$start" -v b="$(date +%s.%N)" 'BEGIN { printf "%.1f", b - a }')
if [[ -z $ready ]]; then
    fail "shell did not start (answered no IPC within 60 s)"
    tail -n 60 "$OUT/shell.log"
    exit 1
fi
pass "shell answers IPC after ${startup}s"
timeout 10 quickshell ipc -p "$ROOT" show > "$OUT/ipc-targets.txt" 2>&1 || true
awk -v s="$startup" -v max="$STARTUP_MAX_SECONDS" 'BEGIN { exit !(s <= max) }' \
    || fail "startup took ${startup}s (budget ${STARTUP_MAX_SECONDS}s)"
# The deferred login chores run 4 s in; let them finish.
sleep 8
# Store both idle points at kernel precision. PSS can shift by several
# MiB when another process starts sharing the same Qt or graphics libraries.
record_shell_memory() {
    local stage=$1 rollup=/proc/$shell_pid/smaps_rollup
    if [[ -r $rollup ]]; then
        awk '/^(Rss|Pss|Pss_Anon|Pss_File|Pss_Shmem|SwapPss):/ {print $1, $2, $3}' \
            "$rollup" > "$OUT/$stage.pss"
    fi
}
record_shell_memory startup
shot 00-rest || fail "screenshot failed"
rest_spread=$(magick "$OUT/00-rest.png" -format '%[fx:standard_deviation]' info: 2>/dev/null || echo 0)
if awk -v s="$rest_spread" 'BEGIN { exit !(s > 0.005) }'; then
    pass "resting screen is drawn"
else
    fail "resting screen is blank (no Island drawn?)"
fi

# Exercise the native Super+A path in the isolated session. A fallback
# process must not accidentally pass as a working hosted launcher.
if [[ -S $XDG_RUNTIME_DIR/minimal-launcher.sock ]]; then
    "$ROOT/build/minimal-native" ctl toggle launcher
    sleep 1
    shot launcher
    if grep -Fq '/libminimalquick.so' "/proc/$shell_pid/maps"; then
        pass "the launcher loaded the cache reader"
    else
        fail "the launcher did not load the cache reader"
    fi
    if (( $(changed launcher) > 50000 )) && magick "$OUT/launcher.png" -crop 360x100+540+355 \
            -scale '1x1!' -format '%[fx:b-r]' info: | awk '{exit !($1 > 0.15)}'; then
        pass "launcher opens with its wallpaper banner"
    else
        fail "launcher or its wallpaper banner did not appear"
    fi
    "$ROOT/build/minimal-native" ctl toggle launcher
    sleep 0.5
    shot launcher-closed
    if (( $(changed launcher-closed) > 10000 )); then fail "launcher stayed open"; fi
else
    fail "launcher socket is unavailable"
fi

# --- 2. every page ----------------------------------------------------------
# The notification server tells clients which card features exist. Inline
# replies and image previews only work when they are advertised here.
if have_gdbus=$(timeout 10 gdbus call --session \
        --dest org.freedesktop.Notifications \
        --object-path /org/freedesktop/Notifications \
        --method org.freedesktop.Notifications.GetCapabilities 2>&1); then
    if [[ $have_gdbus == *inline-reply* && $have_gdbus == *icon-static* ]]; then
        pass "notifications advertise inline replies and images"
    else
        fail "notification capabilities: $have_gdbus"
    fi
else
    fail "could not read the notification capabilities: $have_gdbus"
fi

# name | open call | close call. Each must change the screen and leave the
# shell running.
pages=(
    "dashboard|insights dashboard|insights close"
    "weather|insights weather|insights close"
    "calendar|insights calendar|insights close"
    "media|insights media|insights close"
    "system|insights system|insights close"
    "battery|insights battery|insights close"
    "control-center|control-center open|control-center close"
    "notifications|notifications open|notifications close"
    "settings|settings open|settings close"
    "settings-idle|settings idle|settings close"
    "settings-apps|settings apps|settings close"
    "settings-displays|settings displays|settings close"
    "session|session-page open|session-page close"
    "capture|capture-page open|capture-page close"
    "picker|picker open|picker close"
)
i=0
for entry in "${pages[@]}"; do
    IFS='|' read -r name open close <<< "$entry"
    i=$((i + 1)); file=$(printf '%02d-%s' "$i" "$name")
    # shellcheck disable=SC2086 # "target function" is two words on purpose
    if ! ipc $open; then fail "$name: IPC call '$open' failed"; continue; fi
    sleep 2.5
    shot "$file"
    if ! alive; then fail "$name: the shell exited"; break; fi
    pixels=$(changed "$file")
    # 1000 px is far above the noise floor of a resting screen (a few px)
    # and below even a dark overlay sitting on a dark background.
    # The sky-blue fixture must show through the tint across the desktop.
    # A popup alone can also differ from the resting screenshot.
    if [[ $name == session ]] && ! magick "$OUT/$file.png" -scale '1x1!' \
            -format '%[fx:b-r]' info: | awk '{blue = $1} END {exit !(blue > 0.08)}'; then
        fail "power menu did not draw the published still"
    elif (( ${pixels:-0} < 1000 )); then
        fail "$name: opening it did not change the screen (${pixels:-0} px)"
    else
        pass "$name opens (${pixels} px changed)"
    fi
    # shellcheck disable=SC2086
    ipc $close || fail "$name: IPC call '$close' failed"
    sleep 1.5
    if [[ $name == dashboard ]]; then
        shot dashboard-closed || fail "dashboard: screenshot after close failed"
        if (( $(changed dashboard-closed) > 10000 )); then
            fail "dashboard stayed on screen after insights close"
        fi
    fi
done

# Back at rest: the screen matches the first resting screenshot again (the
# clock may have ticked, hence the allowance).
if alive; then
    sleep 2
    shot 99-rest-again
    back=$(changed 99-rest-again)
    if (( ${back:-0} > 60000 )); then
        fail "something stayed open after closing every page (${back} px differ from rest)"
    else
        pass "everything closed again"
    fi
fi

# --- 3. idle cost -----------------------------------------------------------
if alive; then
    sleep 10
    # Count a full minute of process starts. The whole-host kernel counter
    # covers unrelated logins and shared-runner bursts, so the budget below
    # uses the session-attributable count (new surviving processes owned by
    # this user); the host number stays in perf.txt as a diagnostic.
    MINIMAL_PERF_SHELL_PID="$shell_pid" MINIMAL_PERF_COMPOSITOR_PID="$sway_pid" \
        bash "$ROOT/scripts/perf-snapshot.sh" --kv 60 > "$OUT/perf.txt"
    record_shell_memory settled
    # shellcheck disable=SC1090
    source <(grep -E '^[a-z_]+=[0-9.a-z]*$' "$OUT/perf.txt")
    budget() { # label value max unit
        if awk -v v="${2:-}" -v max="$3" 'BEGIN { exit !(v != "" && v <= max) }'; then
            pass "$1 $2$4 (budget $3$4)"
        else
            fail "$1 ${2:-?}$4 is over the budget of $3$4"
        fi
    }
    budget "idle shell CPU" "${shell_cpu_percent:-}" "$SHELL_CPU_MAX" "%"
    budget "shell RSS" "${shell_memory_mb:-}" "$SHELL_MEMORY_MAX_MB" " MB"
    budget "managed session CPU" "${session_cpu_percent:-}" "$SESSION_CPU_MAX" "%"
    budget "managed session PSS" "${session_memory_mb:-}" "$SESSION_MEMORY_MAX_MB" " MB"
    budget "session idle task starts" "${session_task_starts_per_minute:-}" "$SESSION_TASKS_MAX" "/min"
    budget "helper processes" "${shell_helpers:-}" "$SHELL_HELPERS_MAX" ""
fi

# --- 4. thumbnail replacement and safe mode ---------------------------------
if [[ -n $shell_pid ]]; then kill "$shell_pid" 2>/dev/null; wait "$shell_pid" 2>/dev/null; fi
shell_pid=""
# The file loader keeps checkouts without a rebuilt plugin usable.
cache=$XDG_CACHE_HOME/minimal
mkdir -p "$work/probe"
cp -R "$ROOT/picker/images" "$work/probe/"
cp "$ROOT/tests/smoke/images.qml" "$work/probe/shell.qml"
mkdir -p "$cache/thumbs" "$cache/clipboard-thumbs" "$work/without-plugin/native/quick"
cp "$ROOT/native/Images.qml" "$ROOT/native/Listener.qml" "$work/without-plugin/native/"
cp "$ROOT/native/quick/qmldir" "$work/without-plugin/native/quick/"
mkdir -p "$work/device-probe"
cp "$ROOT/services/DeviceWatch.qml" "$work/device-probe/"
cp "$ROOT/tests/smoke/devices.qml" "$work/device-probe/shell.qml"
cat > "$work/bin/udevadm" <<'MOCK'
#!/bin/bash
case "$*" in
    'monitor --kernel --subsystem-match=backlight')
        printf 'KERNEL[1] add /lab (backlight)\nKERNEL[2] change /lab (backlight)\n' ;;
    'monitor --udev --subsystem-match=usb/usb_device')
        printf 'UDEV  [1] change /lab (usb)\nUDEV  [2] add /lab (usb)\nUDEV  [3] remove /lab (usb)\n' ;;
    *) exit 1 ;;
esac
MOCK
chmod +x "$work/bin/udevadm"
magick -size 64x64 xc:green "$cache/clipboard-thumbs/42.png" || exit 1
for reader in provider files; do
    repo=$ROOT
    [[ $reader == provider ]] || repo=$work/without-plugin
    magick -size 180x320 xc:blue "jpg:$cache/thumbs/空 %23 #?.png" || exit 1
    magick -size 320x180 xc:red "$cache/next.jpg" || exit 1
    magick -size 320x180 xc:green "$cache/frame % #.png" || exit 1
    magick -size 240x180 xc:blue "$cache/frame-2.png" || exit 1
    printf '%s\n' "$cache/frame % #.png" > "$XDG_STATE_HOME/minimal/current_wallpaper_image"
    if MINIMAL_ROOT=$repo timeout 15 quickshell -n -p "$work/probe" > "$OUT/$reader.log" 2>&1 \
        && grep -Fq "reloaded thumbnails via $reader" "$OUT/$reader.log"; then
        pass "thumbnail replacement via $reader"
    else
        fail "thumbnail replacement via $reader"
    fi
    events=udevadm
    if [[ $reader == provider ]] && pkg-config --exists libudev; then events=native; fi
    if MINIMAL_ROOT=$repo timeout 15 quickshell -n -p "$work/device-probe" > "$OUT/devices-$reader.log" 2>&1 \
        && grep -Fq "device events passed via $events" "$OUT/devices-$reader.log"; then
        pass "device events and listener shutdown via $events"
    else
        fail "device events and listener shutdown via $events"
    fi
done
MINIMAL_SAFE_ROOT=$ROOT MINIMAL_SAFE_REASON="smoke test" \
    quickshell -n -p "$ROOT/safe" > "$OUT/safe.log" 2>&1 &
shell_pid=$!
sleep 8
if alive; then
    shot safe-mode
    pass "safe mode starts"
else
    fail "safe mode exited"; tail -n 30 "$OUT/safe.log"
fi

# --- 5. errors from Minimal's own QML ----------------------------------------
# Environment gaps (no NetworkManager, UPower, PipeWire or Hyprland in a
# container) are expected and listed in tests/smoke/allowed.txt; anything
# else naming one of our files is a bug.
pattern='TypeError|ReferenceError|SyntaxError|RangeError|is not a type|is not defined|is not a function|Cannot assign|Unable to assign|Cannot read propert|Cannot call method|Cannot load font|Binding loop|unavailable|is not installed|Failed to load|failed to load|Error:|Could not|Non-existent'
grep -hE "$pattern" "$OUT/shell.log" "$OUT/safe.log" 2>/dev/null \
    | grep -E "$ROOT|file://|qml:|@[a-zA-Z/]+\.qml" \
    | sed -E 's/\x1b\[[0-9;]*m//g' \
    | grep -vEf <(grep -vE '^(#|$)' "$ROOT/tests/smoke/allowed.txt") \
    | sed "s#file://$ROOT/##g; s#$ROOT/##g" | sort | uniq -c | sort -rn > "$OUT/errors.txt"
if [[ -s $OUT/errors.txt ]]; then
    fail "$(wc -l < "$OUT/errors.txt") distinct QML error(s) from Minimal's files:"
    sed 's/^/        /' "$OUT/errors.txt" | head -n 40
else
    pass "no QML errors from Minimal's files"
fi

# --- report -----------------------------------------------------------------
{
    printf 'startup_seconds=%s\n' "$startup"
    cat "$OUT/perf.txt" 2>/dev/null
    printf 'failures=%s\n' "${#failures[@]}"
} > "$OUT/summary.txt"
if [[ -n ${GITHUB_ACTIONS:-} ]]; then
    # Annotations are readable without downloading the artifact.
    printf '::notice title=Smoke summary::%s\n' "$(tr '\n' ' ' < "$OUT/summary.txt")"
    [[ -s $OUT/errors.txt ]] && annotate error "QML errors" "$(cat "$OUT/errors.txt")"
fi
if (( ${#failures[@]} )); then
    printf '\n%d smoke check(s) failed. Screenshots and logs: %s\n' "${#failures[@]}" "${OUT#"$ROOT"/}"
    exit 1
fi
printf '\nReal shell smoke test passed. Screenshots and logs: %s\n' "${OUT#"$ROOT"/}"
