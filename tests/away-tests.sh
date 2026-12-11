#!/usr/bin/env bash
# Stepping away (scripts/awayctl.sh) against mock playerctl, loginctl, pactl,
# systemctl, hyprctl, pgrep and pkill: media pauses on a manual lock but not
# on an idle lock, sleep pauses even when already locked, a recording is
# stopped and saved, sleep waits for music to stop, and the lid switches the
# built-in panel off when another display is in use. Nothing real is touched.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
command -v jq >/dev/null 2>&1 || fail "jq is required"
tmp=$(mktemp -d)
trap 'pkill -f "$tmp/scripts/awayctl.sh" 2>/dev/null || true; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/scripts" "$tmp/run" "$tmp/config/hypr"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/awayctl.sh" "$tmp/scripts/"
export MOCK_LOG=$tmp/log MOCK_DIR=$tmp XDG_RUNTIME_DIR=$tmp/run XDG_CONFIG_HOME=$tmp/config
export PATH="$tmp/bin:$PATH" MINIMAL_AWAY_POLL=0.1
: > "$MOCK_LOG"

# Processes "running" are listed in $tmp/running, one name per line.
cat > "$tmp/bin/pgrep" <<'MOCK'
#!/usr/bin/env bash
name=${*: -1}
grep -qx -- "$name" "$MOCK_DIR/running" 2>/dev/null || exit 1
if [[ $1 == -ax ]]; then
    case $name in
        mpvpaper) cat "$MOCK_DIR/mpvpaper-args" ;;
        *) echo "41 $name" ;;
    esac
else
    echo 41
fi
MOCK
for cmd in playerctl loginctl pkill systemctl; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "$MOCK_LOG"\n' "$cmd" > "$tmp/bin/$cmd"
done
# pactl: "playing" while $tmp/playing holds a positive count (decremented
# per query), otherwise only a corked (paused) stream.
cat > "$tmp/bin/pactl" <<'MOCK'
#!/usr/bin/env bash
[[ $* == "list sink-inputs" ]] || exit 2
n=$(cat "$MOCK_DIR/playing" 2>/dev/null || echo 0)
if [[ $n == forever ]] || (( n > 0 )); then
    [[ $n == forever ]] || echo $((n - 1)) > "$MOCK_DIR/playing"
    printf 'Sink Input #7\n\tDriver: PipeWire\n\tCorked: no\n'
else
    printf 'Sink Input #7\n\tDriver: PipeWire\n\tCorked: yes\n'
fi
MOCK
# hyprctl: the monitor list comes from $tmp/monitors.json; eval answers ok.
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
echo "hyprctl $*" >> "$MOCK_LOG"
case $1 in
    -j) cat "$MOCK_DIR/monitors.json" ;;
    eval) echo ok ;;
    dispatch) echo ok ;;
esac
MOCK
cat > "$tmp/scripts/qs-ipc.sh" <<'MOCK'
#!/usr/bin/env bash
echo "qs-ipc $*" >> "$MOCK_LOG"
cat "$MOCK_DIR/ipc-answer" 2>/dev/null
MOCK
cat > "$tmp/scripts/lock.sh" <<'MOCK'
#!/usr/bin/env bash
echo "lock.sh" >> "$MOCK_LOG"
MOCK
chmod +x "$tmp/bin/"* "$tmp/scripts/"*
away() { bash "$tmp/scripts/awayctl.sh" "$@"; }
logged() { grep -Fxq -- "$1" "$MOCK_LOG"; }
reset() { : > "$MOCK_LOG"; : > "$tmp/running"; rm -f "$tmp/playing" "$tmp/ipc-answer"; }

section "a manual lock pauses media"
reset
away lock-prep
logged "playerctl --all-players pause" || fail "Super+L did not pause media: $(cat "$MOCK_LOG")"

section "an idle lock leaves music playing; the next manual lock pauses"
reset
away idle-lock
logged "loginctl lock-session" || fail "idle-lock did not lock"
[[ -f $XDG_RUNTIME_DIR/minimal/idle-lock ]] || fail "idle lock was not marked"
away lock-prep
! logged "playerctl --all-players pause" || fail "an idle lock paused the music"
[[ ! -e $XDG_RUNTIME_DIR/minimal/idle-lock ]] || fail "the idle mark was not consumed"
away lock-prep
logged "playerctl --all-players pause" || fail "a later manual lock did not pause"
# A stale mark (an idle lock that never happened) must not stop a pause.
reset
echo $(( $(date +%s) - 60 )) > "$XDG_RUNTIME_DIR/minimal/idle-lock"
away lock-prep
logged "playerctl --all-players pause" || fail "a stale idle mark skipped the pause"

section "sleep pauses media even right after an idle lock"
reset
date +%s > "$XDG_RUNTIME_DIR/minimal/idle-lock"
away before-sleep
logged "playerctl --all-players pause" || fail "sleep did not pause media"
logged "loginctl lock-session" || fail "sleep did not lock"
[[ ! -e $XDG_RUNTIME_DIR/minimal/idle-lock ]] || fail "before-sleep left the idle mark"
# The lock on the way to sleep makes no sound (lock.sh reads this mark).
[[ $(cat "$XDG_RUNTIME_DIR/minimal/quiet-lock" 2>/dev/null) =~ ^[0-9]+$ ]] \
    || fail "before-sleep must mark its lock as quiet"
grep -q 'minimal/quiet-lock' "$ROOT/scripts/lock.sh" || fail "lock.sh must read the quiet-lock mark"

section "locking stops and saves a recording"
reset
echo wf-recorder > "$tmp/running"
echo RECORDING_STOP_REQUESTED > "$tmp/ipc-answer"
away lock-prep
logged "qs-ipc call capture stop" || fail "the shell was not asked to stop the recording"
! grep -q '^pkill' "$MOCK_LOG" || fail "the recorder was killed although the shell stopped it"
# No shell answering: SIGTERM lets wf-recorder finish the file itself.
rm -f "$tmp/ipc-answer"
: > "$MOCK_LOG"
away lock-prep
logged "pkill -TERM -x wf-recorder" || fail "an unanswered stop left the recorder running"
# Nothing recording: neither IPC nor signals.
reset
away lock-prep
! grep -q 'qs-ipc\|^pkill' "$MOCK_LOG" || fail "stop attempted with nothing recording"

section "audio-playing reads uncorked streams"
reset
echo forever > "$tmp/playing"
away audio-playing || fail "a playing stream was not seen"
rm -f "$tmp/playing"
if away audio-playing; then fail "a paused (corked) stream counted as playing"; fi

section "sleep waits for music to stop"
reset
away sleep-when-quiet suspend
logged "systemctl suspend" || fail "a quiet machine did not suspend"
reset
printf 'hyprlock\n' > "$tmp/running"
echo 3 > "$tmp/playing"
away sleep-when-quiet hibernate
logged "systemctl hibernate" || fail "sleep did not follow once the music stopped"
(( $(grep -c '' "$tmp/playing") == 1 )) && [[ $(cat "$tmp/playing") == 0 ]] \
    || fail "sleep did not wait for the music"
# Back and unlocked while waiting: no sleep.
reset
echo 2 > "$tmp/playing"
away sleep-when-quiet suspend
! logged "systemctl suspend" || fail "slept although the user came back and unlocked"
if away sleep-when-quiet nap 2>/dev/null; then fail "an unknown sleep mode was accepted"; fi

section "coming back cancels a waiting sleep"
reset
printf 'hyprlock\n' > "$tmp/running"
echo forever > "$tmp/playing"
away sleep-when-quiet suspend & waiter=$!
for _ in $(seq 50); do [[ -f $XDG_RUNTIME_DIR/minimal/sleep-wait-suspend.pid ]] && break; sleep 0.05; done
[[ -f $XDG_RUNTIME_DIR/minimal/sleep-wait-suspend.pid ]] || fail "the waiter left no pid file"
away cancel-sleep
for _ in $(seq 50); do kill -0 "$waiter" 2>/dev/null || break; sleep 0.05; done
if kill -0 "$waiter" 2>/dev/null; then kill "$waiter"; fail "cancel-sleep left the waiter running"; fi
wait "$waiter" 2>/dev/null || true
! logged "systemctl suspend" || fail "a cancelled waiter suspended"
[[ ! -e $XDG_RUNTIME_DIR/minimal/sleep-wait-suspend.pid ]] || fail "the pid file was left behind"
# A pid file naming some other process is never signalled.
sleep 30 & other=$!
echo "$other" > "$XDG_RUNTIME_DIR/minimal/sleep-wait-suspend.pid"
away cancel-sleep
kill -0 "$other" 2>/dev/null || fail "cancel-sleep signalled an unrelated process"
kill "$other"; wait "$other" 2>/dev/null || true

section "the lid with another display switches only the panel off"
reset
cat > "$tmp/monitors.json" <<'JSON'
[{"name":"eDP-1","width":1366,"height":768,"refreshRate":60.004,"x":0,"y":0,"scale":1,"transform":0},
 {"name":"HDMI-A-1","width":1920,"height":1080,"refreshRate":60.0,"x":1366,"y":0,"scale":1,"transform":0}]
JSON
away lid close
logged 'hyprctl eval hl.monitor({ output = "eDP-1", disabled = true })' \
    || fail "docked lid close did not switch the panel off: $(cat "$MOCK_LOG")"
! logged "lock.sh" || fail "docked lid close locked the session"
away lid open
logged 'hyprctl eval hl.monitor({ output = "eDP-1", mode = "1366x768@60.00Hz", position = "0x0", scale = 1, transform = 0, disabled = false })' \
    || fail "lid open did not restore the panel: $(cat "$MOCK_LOG")"
logged "hyprctl dispatch hl.dsp.dpms({ action = \"on\" })" || fail "lid open did not wake the screen"
[[ ! -e $XDG_RUNTIME_DIR/minimal/lid-panel.json ]] || fail "the saved panel was left behind"

section "the lid on its own locks"
reset
cat > "$tmp/monitors.json" <<'JSON'
[{"name":"eDP-1","width":1366,"height":768,"refreshRate":60.0,"x":0,"y":0,"scale":1,"transform":0}]
JSON
away lid close
logged "lock.sh" || fail "lid close without another display did not lock"
! grep -q 'disabled = true' "$MOCK_LOG" || fail "the only display was switched off"
away lid open
! grep -q 'disabled = false' "$MOCK_LOG" || fail "lid open restored a panel it never switched off"
logged "hyprctl dispatch hl.dsp.dpms({ action = \"on\" })" || fail "lid open did not wake the screen"
# A mirrored external display is not "another display in use".
reset
printf '[{"name":"LVDS-1","width":1366,"height":768,"refreshRate":60,"x":0,"y":0,"scale":1,"transform":0}]\n' \
    > "$tmp/monitors.json"
away lid close
logged "lock.sh" || fail "an LVDS-only laptop did not lock on lid close"

section "self-check lines"
reset
printf 'hypridle\nmpvpaper\n' > "$tmp/running"
echo "42 mpvpaper -p -o no-audio loop hwdec=auto-safe eDP-1 /w.mp4" > "$tmp/mpvpaper-args"
cp "$ROOT/hypr/hypridle.conf" "$XDG_CONFIG_HOME/hypr/hypridle.conf"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/lock.sh" "$tmp/scripts/"
out=$(away check)
for want in "OK locking pauses media players" "OK locking stops and saves a screen recording" \
        "OK media pauses before sleep" "OK an idle lock keeps music playing" \
        "OK sleep waits for music to stop" "OK video wallpaper pauses while hidden"; do
    [[ $out == *"$want"* ]] || fail "check is missing '$want': $out"
done
[[ $out != *FAIL* ]] || fail "check failed on a healthy stand-in: $out"
echo "42 mpvpaper -o no-audio loop eDP-1 /w.mp4" > "$tmp/mpvpaper-args"
: > "$tmp/running"; printf 'mpvpaper\n' > "$tmp/running"
out=$(away check)
[[ $out == *"FAIL the video wallpaper started before the update"* ]] || fail "an old wallpaper process passed: $out"
[[ $out == *"FAIL hypridle is not running"* ]] || fail "a missing hypridle passed: $out"

section "every idle policy routes through awayctl.sh"
for want in "before_sleep_cmd = \$HOME/.config/minimal/scripts/awayctl.sh before-sleep" \
        "on-timeout = \$HOME/.config/minimal/scripts/awayctl.sh idle-lock" \
        "awayctl.sh sleep-when-quiet suspend" "awayctl.sh cancel-sleep"; do
    grep -Fq -- "$want" "$ROOT/hypr/hypridle.conf" || fail "hypridle.conf lacks: $want"
done
grep -q 'awayctl.sh" lock-prep' "$ROOT/scripts/lock.sh" || fail "lock.sh does not run lock-prep"
grep -q 'mpvpaper' "$ROOT/native/src/wallpaper.rs" \
    && grep -q '"no-audio loop hwdec=auto-safe load-scripts=no"' "$ROOT/native/src/wallpaper.rs" \
    && grep -q '\.arg("-p")' "$ROOT/native/src/wallpaper.rs" \
    || fail "the video wallpaper must auto-pause and use hardware decoding"
grep -q 'IdleService.inhibited || CaptureService.recording' "$ROOT/island/Island.qml" \
    || fail "recording must keep the screen from idle-locking"
grep -q 'systemd-inhibit --what=sleep:idle' "$ROOT/install.sh" \
    || fail "the installer must keep the machine awake while it runs"

echo "Away tests passed."
