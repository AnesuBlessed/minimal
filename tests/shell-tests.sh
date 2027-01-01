#!/usr/bin/env bash
# Isolated behavioral tests: no real systemctl, capture tools or desktop needed.
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/state/minimal"
export HOME="$tmp/home" XDG_STATE_HOME="$tmp/state"
export XDG_PICTURES_DIR="$tmp/pictures" XDG_VIDEOS_DIR="$tmp/videos"
export XDG_CACHE_HOME="$tmp/cache" PATH="$tmp/bin:$PATH"

cat > "$tmp/bin/busctl" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  *CanSuspend*) echo 's "yes"';;
  *CanHibernate*) echo 's "challenge"';;
  *) exit 1;;
esac
MOCK
cat > "$tmp/bin/grim" <<'MOCK'
#!/usr/bin/env bash
printf 'image' > "${@: -1}"
MOCK
# Never post test cards into the live session's notification center.
cat > "$tmp/bin/notify-send" <<'MOCK'
#!/usr/bin/env bash
printf 'notify-send %s\n' "$*" >> "${MOCK_LOG:-/dev/null}"
MOCK
chmod +x "$tmp/bin/"*
probe=$(bash "$ROOT/scripts/sessionctl.sh" probe)
grep -qx 'SUSPEND=ready' <<< "$probe"
grep -qx 'HIBERNATE=ready' <<< "$probe"
sed -i 's/s "challenge"/s "no"/' "$tmp/bin/busctl"
probe=$(bash "$ROOT/scripts/sessionctl.sh" probe)
grep -qx 'HIBERNATE=missing' <<< "$probe"

# Exercise every session dispatch with harmless stand-ins, never the host.
section "session actions"
export SESSION_LOG="$tmp/session-log" MINIMAL_ROOT="$tmp/session-root"
mkdir -p "$MINIMAL_ROOT/scripts"
for tool in systemctl hyprctl hyprlock loginctl; do
    cat > "$tmp/bin/$tool" <<'MOCK'
#!/usr/bin/env bash
printf '%s %s\n' "$(basename "$0")" "$*" >> "$SESSION_LOG"
[[ ${MOCK_FAIL:-} != "$(basename "$0")" ]]
MOCK
    chmod +x "$tmp/bin/$tool"
done
cat > "$MINIMAL_ROOT/scripts/lock.sh" <<'MOCK'
#!/usr/bin/env bash
printf 'lock-helper\n' >> "$SESSION_LOG"
MOCK
chmod +x "$MINIMAL_ROOT/scripts/lock.sh"
# Ending the session stops the wallpaper daemon and hypridle first (both
# abort with a core dump when Hyprland closes their socket) and marks this Hyprland instance as
# ending so the watcher does not restart it. pkill finding nothing ends it.
cat > "$tmp/bin/pkill" <<'MOCK'
#!/usr/bin/env bash
printf 'pkill %s\n' "$*" >> "$SESSION_LOG"
exit 1
MOCK
chmod +x "$tmp/bin/pkill"
mkdir -p "$tmp/runtime"
for action in lock logout suspend hibernate reboot shutdown; do
    XDG_RUNTIME_DIR="$tmp/runtime" HYPRLAND_INSTANCE_SIGNATURE=test-instance \
        bash "$ROOT/scripts/sessionctl.sh" "$action"
done
# The session helpers (systemd user services) stop with the session too,
# and the vendor polkit agent Minimal masked is unmasked again: this
# logout path stops the target directly, bypassing session-services.sh.
stop="systemctl --user stop minimal-session.target
systemctl --user unmask hyprpolkitagent.service
pkill -TERM -u $(id -u) -x awww-daemon|swww-daemon|hypridle"
printf '%s\n' 'lock-helper' "$stop" 'hyprctl dispatch hl.dsp.exit()' 'systemctl suspend' \
    'systemctl hibernate' "$stop" 'systemctl reboot' "$stop" 'systemctl poweroff' \
    > "$tmp/expected-session"
cmp "$SESSION_LOG" "$tmp/expected-session"
[[ $(cat "$tmp/runtime/minimal-session-ending") == test-instance ]] \
    || fail "session end marker"
# Hyprland before 0.57 only knows the legacy dispatcher name; logout must
# still work there when the Lua form is rejected.
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
printf 'hyprctl %s\n' "$*" >> "$SESSION_LOG"
[[ "$*" != *'hl.dsp.exit()'* ]]
MOCK
chmod +x "$tmp/bin/hyprctl"
: > "$SESSION_LOG"
XDG_RUNTIME_DIR="$tmp/runtime" HYPRLAND_INSTANCE_SIGNATURE=test-legacy \
    bash "$ROOT/scripts/sessionctl.sh" logout
printf '%s\n' "$stop" 'hyprctl dispatch hl.dsp.exit()' 'hyprctl dispatch exit' \
    > "$tmp/expected-legacy"
cmp "$SESSION_LOG" "$tmp/expected-legacy"
if XDG_RUNTIME_DIR="$tmp/runtime" HYPRLAND_INSTANCE_SIGNATURE=test-instance \
    MOCK_FAIL=systemctl bash "$ROOT/scripts/sessionctl.sh" reboot; then
    echo 'failed reboot incorrectly reported success' >&2; exit 1
fi
if XDG_RUNTIME_DIR="$tmp/runtime" HYPRLAND_INSTANCE_SIGNATURE=test-instance \
    bash "$ROOT/scripts/sessionctl.sh" unknown >/dev/null 2>&1; then
    echo 'unknown session action accepted' >&2; exit 1
fi
unset MINIMAL_ROOT SESSION_LOG
rm -f "$tmp/bin/systemctl" "$tmp/bin/hyprctl" "$tmp/bin/hyprlock" "$tmp/bin/loginctl" \
    "$tmp/bin/pkill"

shot1=$(bash "$ROOT/scripts/capturectl.sh" screenshot full '' save | sed -n 's/^PATH=//p')
shot2=$(bash "$ROOT/scripts/capturectl.sh" screenshot full '' save | sed -n 's/^PATH=//p')
[[ "$shot1" != "$shot2" && -s "$shot1" && -s "$shot2" ]]
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == 'activewindow -j' ]] && printf '%s\n' '{"mapped":true,"at":[-200,45],"size":[800,600]}'
MOCK
cat > "$tmp/bin/grim" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$CAPTURE_ARGS"
printf 'image' > "${@: -1}"
MOCK
chmod +x "$tmp/bin/hyprctl" "$tmp/bin/grim"
export CAPTURE_ARGS="$tmp/capture-args"
bash "$ROOT/scripts/capturectl.sh" screenshot active '' save >/dev/null
grep -q -- '-g -200,45 800x600' "$CAPTURE_ARGS"
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
echo '{}'
MOCK
if bash "$ROOT/scripts/capturectl.sh" screenshot active '' save >/dev/null 2>&1; then
    echo 'active capture falsely succeeded without a window' >&2; exit 1
fi
cat > "$tmp/bin/wl-copy" <<'MOCK'
#!/usr/bin/env bash
exit 1
MOCK
chmod +x "$tmp/bin/wl-copy"
if bash "$ROOT/scripts/capturectl.sh" screenshot full '' copy >/dev/null 2>&1; then
    echo 'copy-only capture falsely succeeded after clipboard failure' >&2; exit 1
fi
# Region selection must be passed to grim, and cancellation must not capture.
cat > "$tmp/bin/slurp" <<'MOCK'
#!/usr/bin/env bash
printf 'selected\n' >> "$SLURP_LOG"
[[ ${CANCEL_SELECTION:-0} == 1 ]] && exit 1
printf '%s\n' "${SLURP_GEOMETRY:-12,34 500x300}"
MOCK
cat > "$tmp/bin/wl-copy" <<'MOCK'
#!/usr/bin/env bash
cat > "$CLIPBOARD_FILE"
MOCK
chmod +x "$tmp/bin/slurp" "$tmp/bin/wl-copy"
export CLIPBOARD_FILE="$tmp/clipboard" SLURP_LOG="$tmp/slurp-log"
# The full-screen shortcut uses this direct path: it must not launch slurp,
# even when a region selection would be cancelled, and must copy the result.
rm -f "$CAPTURE_ARGS" "$CLIPBOARD_FILE"
CANCEL_SELECTION=1 bash "$ROOT/scripts/capturectl.sh" screenshot full '' copy > "$tmp/full-shot-result"
[[ ! -e "$SLURP_LOG" ]]
grep -Fxq "$XDG_CACHE_HOME/minimal/last-screenshot.png" "$CAPTURE_ARGS"
[[ $(cat "$CLIPBOARD_FILE") == image ]]
grep -qx 'COPIED=true' "$tmp/full-shot-result"
grep -qx 'SAVED=false' "$tmp/full-shot-result"
bash "$ROOT/scripts/capturectl.sh" screenshot region '' copy > "$tmp/shot-result"
grep -q -- '-g 12,34 500x300' "$CAPTURE_ARGS"
[[ $(cat "$CLIPBOARD_FILE") == image ]]
grep -qx 'COPIED=true' "$tmp/shot-result"
rm "$CAPTURE_ARGS"
cancel_status=0
CANCEL_SELECTION=1 bash "$ROOT/scripts/capturectl.sh" screenshot region '' copy >/dev/null 2>&1 || cancel_status=$?
[[ $cancel_status == 2 && ! -e "$CAPTURE_ARGS" ]]
# The shell's own selector passes the area it drew: no slurp at all.
rm -f "$SLURP_LOG"
CANCEL_SELECTION=1 bash "$ROOT/scripts/capturectl.sh" screenshot region '' copy '5,6 70x80' > "$tmp/shot-result"
grep -q -- '-g 5,6 70x80' "$CAPTURE_ARGS" && [[ ! -e "$SLURP_LOG" ]] || fail "a chosen region must skip slurp"
if bash "$ROOT/scripts/capturectl.sh" screenshot region '' copy 'nonsense' >/dev/null 2>&1; then
    fail "a malformed region was accepted"
fi
# "This screen" without a name is the display in use.
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
echo '[{"name":"eDP-1","focused":false},{"name":"HDMI-A-1","focused":true}]'
MOCK
chmod +x "$tmp/bin/hyprctl"
bash "$ROOT/scripts/capturectl.sh" screenshot monitor '' copy >/dev/null
grep -q -- '-o HDMI-A-1' "$CAPTURE_ARGS" || fail "monitor screenshot must use the focused display: $(cat "$CAPTURE_ARGS")"
# A fullscreen window is direct-scanned around the compositor, so
# wf-recorder records nothing and ignores SIGTERM. Recording must disable
# direct scanout and restore the configured value afterwards.
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SCANOUT_LOG"
case "$*" in
  'getoption render:direct_scanout -j') printf '%s\n' '{"int":1}' ;;
  eval*) printf '%s\n' ok ;;
esac
MOCK
chmod +x "$tmp/bin/hyprctl"
export XDG_RUNTIME_DIR="$tmp/runtime" SCANOUT_LOG="$tmp/scanout-log"
: > "$SCANOUT_LOG"
bash "$ROOT/scripts/capturectl.sh" scanout on || fail "scanout on failed"
bash "$ROOT/scripts/capturectl.sh" scanout on || fail "scanout on was not idempotent"
[[ $(grep -c 'direct_scanout = 0' "$SCANOUT_LOG") == 1 ]] \
    || fail "direct scanout must be disabled once per recording"
bash "$ROOT/scripts/capturectl.sh" scanout off || fail "scanout off failed"
grep -qx 'eval hl.config({ render = { direct_scanout = 1 } })' "$SCANOUT_LOG" \
    || fail "direct scanout must be restored to its configured value"
[[ ! -e "$XDG_RUNTIME_DIR/minimal-direct-scanout" ]] \
    || fail "scanout state must be cleared after restoring"
rm -f "$tmp/bin/hyprctl"
# Copy text: the words land on the clipboard; an area without text leaves
# the clipboard alone.
cat > "$tmp/bin/tesseract" <<'MOCK'
#!/usr/bin/env bash
printf '%b' "${OCR_TEXT-Hello world\n\n}"
MOCK
chmod +x "$tmp/bin/tesseract"
: > "$CLIPBOARD_FILE"
bash "$ROOT/scripts/capturectl.sh" ocr '1,2 30x40' || fail "ocr failed"
[[ $(cat "$CLIPBOARD_FILE") == 'Hello world' ]] || fail "ocr text: $(cat "$CLIPBOARD_FILE")"
printf 'keep' > "$CLIPBOARD_FILE"
ocr_status=0
OCR_TEXT='  \n' bash "$ROOT/scripts/capturectl.sh" ocr '1,2 30x40' || ocr_status=$?
[[ $ocr_status == 3 && $(cat "$CLIPBOARD_FILE") == keep ]] || fail "an area without text must not touch the clipboard"
rm -f "$tmp/bin/tesseract"
cat > "$tmp/bin/grim" <<'MOCK'
#!/usr/bin/env bash
exit 1
MOCK
chmod +x "$tmp/bin/grim"
failure_status=0
bash "$ROOT/scripts/capturectl.sh" screenshot full '' copy >/dev/null 2>&1 || failure_status=$?
[[ $failure_status == 1 ]]

rec1=$(bash "$ROOT/scripts/capturectl.sh" prepare-recording monitor HDMI-A-1 | sed -n 's/^PATH=//p')
rec2=$(bash "$ROOT/scripts/capturectl.sh" prepare-recording monitor HDMI-A-1 | sed -n 's/^PATH=//p')
[[ "$rec1" != "$rec2" && -f "$rec1" && -f "$rec2" ]]

# A region recording records the display the selection is on and crops it
# (wf-recorder -o <display> -F crop=...): wf-recorder's own -g region
# capture started late and then failed on Hyprland. Logical selections are
# scaled to the display's pixels and clipped to it; a rotated display keeps
# the -g fallback.
section "region recording"
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
cat <<JSON
[{"name":"eDP-1","x":0,"y":0,"width":1366,"height":768,"scale":1.0,"transform":${MOCK_TRANSFORM:-0},"focused":true,"disabled":false},
 {"name":"HDMI-A-1","x":1366,"y":0,"width":3840,"height":2160,"scale":2.0,"transform":0,"focused":false,"disabled":false}]
JSON
MOCK
chmod +x "$tmp/bin/hyprctl"
region_rec=$(bash "$ROOT/scripts/capturectl.sh" prepare-recording region eDP-1)
grep -qx 'TARGET=eDP-1' <<< "$region_rec" && grep -qx 'FILTER=crop=500:300:12:34' <<< "$region_rec" \
    && grep -qx 'REGION=12,34 500x300' <<< "$region_rec" || fail "region crop: $region_rec"
region_rec=$(SLURP_GEOMETRY='1400,10 101x51' bash "$ROOT/scripts/capturectl.sh" prepare-recording region eDP-1)
grep -qx 'TARGET=HDMI-A-1' <<< "$region_rec" && grep -qx 'FILTER=crop=200:100:68:20' <<< "$region_rec" \
    || fail "scaled region on the second display: $region_rec"
region_rec=$(SLURP_GEOMETRY='1300,700 300x200' bash "$ROOT/scripts/capturectl.sh" prepare-recording region eDP-1)
grep -qx 'FILTER=crop=66:68:1300:700' <<< "$region_rec" || fail "selection past the edge must be clipped: $region_rec"
region_rec=$(CANCEL_SELECTION=1 bash "$ROOT/scripts/capturectl.sh" prepare-recording region eDP-1 '12,34 500x300')
grep -qx 'FILTER=crop=500:300:12:34' <<< "$region_rec" || fail "a chosen recording region must skip slurp: $region_rec"
region_rec=$(MOCK_TRANSFORM=1 bash "$ROOT/scripts/capturectl.sh" prepare-recording region eDP-1)
grep -qx 'FILTER=' <<< "$region_rec" && grep -qx 'REGION=12,34 500x300' <<< "$region_rec" \
    || fail "rotated display must fall back to -g: $region_rec"
rm -f -- "$XDG_VIDEOS_DIR"/Recordings/*.mp4
# A grim -g the compositor never answers gives up quickly, and the area is
# cut from a full capture instead (region-png feeds the annotate and OCR keys).
cat > "$tmp/bin/grim" <<'MOCK'
#!/usr/bin/env bash
[[ $1 == -g ]] && exec sleep 30
printf 'full' > "${@: -1}"
MOCK
cat > "$tmp/bin/magick" <<'MOCK'
#!/usr/bin/env bash
out=${*: -1}; printf 'cropped %s' "$3" > "${out#png:}"
MOCK
chmod +x "$tmp/bin/grim" "$tmp/bin/magick"
started=$SECONDS
png=$(MINIMAL_GRIM_REGION_TIMEOUT=1 bash "$ROOT/scripts/capturectl.sh" region-png) || fail "region-png failed"
(( SECONDS - started < 5 )) || fail "a stalled grim -g must not hold the selection"
# grim's full capture uses the highest display scale (2 here).
[[ $png == 'cropped 1000x600+24+68' ]] || fail "region-png: $png"
rm -f "$tmp/bin/magick" "$tmp/bin/hyprctl"
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/bin/grim"
if bash "$ROOT/scripts/capturectl.sh" screenshot full '' invalid >/dev/null 2>&1; then
    echo 'invalid screenshot output accepted' >&2; exit 1
fi

cat > "$tmp/state/minimal/weather.json" <<'JSON'
{"temperatureUnit":"fahrenheit","temperature":70,"highTemperature":75,"lowTemperature":55,"apparentTemperature":72}
JSON
[[ $(sh "$ROOT/scripts/lock-status.sh" temp) == *'70°F'* ]]
[[ $(sh "$ROOT/scripts/lock-status.sh" hilo) == 'H 75°F  L 55°F · feels 72°F' ]]
# Older caches have no wind or sun times: the lines shrink instead of lying.
[[ $(sh "$ROOT/scripts/lock-status.sh" tonight) == 'Tonight 55°F' ]]  # falls back to the daily low
[[ -z $(sh "$ROOT/scripts/lock-status.sh" sun) ]]
cat > "$tmp/state/minimal/weather.json" <<'JSON'
{"temperatureUnit":"celsius","lowTemperature":11,"tonightLowTemperature":14.4,"windSpeed":9,"windDirection":"NE","sunrise":"05:32","sunset":"18:47","weatherCode":2,"isDay":true}
JSON
[[ $(sh "$ROOT/scripts/lock-status.sh" tonight) == 'Wind 9 km/h NE · tonight 14°C' ]]
[[ $(sh "$ROOT/scripts/lock-status.sh" sun) == *'05:32'*'18:47'* ]]

# Lock clock follows the shared 12/24-hour setting, with a safe default.
# The lock screen's date images: minimal-native paints every day and
# weekday with the palette; lock-day.sh only names today's files.
section "lock day image"
# While today's image is missing, the image widgets get a transparent pixel
# (Hyprlock keeps the previous image when reload_cmd names a missing file).
day_home=$tmp/dayhome
mkdir -p "$day_home"
blank=$(HOME="$day_home" sh "$ROOT/scripts/lock-day.sh" path)
[[ $blank == "$day_home/.cache/minimal/lock-blank.png" ]] || fail "missing day image must name the blank: $blank"
[[ $(head -c 8 "$blank" | od -An -tx1 | tr -d ' \n') == 89504e470d0a1a0a && $(wc -c < "$blank") == 68 ]] \
    || fail "blank pixel must be a PNG"
[[ $(HOME="$day_home" sh "$ROOT/scripts/lock-day.sh" weekday-path) == "$blank" ]] \
    || fail "a missing weekday image must name the blank"
printf 'stale' > "$day_home/.cache/minimal/lock-day.png"
HOME="$day_home" sh "$ROOT/scripts/lock-day.sh" link
[[ $(readlink "$day_home/.cache/minimal/lock-day.png") == lock-blank.png ]] \
    || fail "a stale lock-day.png must point at the blank"
[[ $(readlink "$day_home/.cache/minimal/lock-weekday.png") == lock-blank.png ]] \
    || fail "lock-weekday.png must point at the blank while it is missing"
grep -F '"$SCRIPT_DIR/lock-day.sh" link 9>&-' "$ROOT/scripts/lock.sh" >/dev/null || fail "lock.sh must link the day image"
grep -F '$LOW "$SCRIPT_DIR/lock-day.sh"' "$ROOT/scripts/lock.sh" >/dev/null \
    && fail "lock.sh must not paint the date behind a running lock (plain, then faded)"
# A painted set: today's files by name, linked, and the fallback steps aside.
mkdir -p "$tmp/daybin"
printf '#!/bin/sh\n[ "$1" = "+%%d %%u" ] && { echo "07 3"; exit 0; }\n[ "$1" = +%%d ] && { echo 07; exit 0; }\nexec /bin/date "$@"\n' > "$tmp/daybin/date"
chmod +x "$tmp/daybin/date"
set_dir="$day_home/.cache/minimal/lock-date/2-336699-e4ebf5"
mkdir -p "$set_dir"
printf 'day' > "$set_dir/day-07.png"
printf 'weekday' > "$set_dir/weekday-3.png"
printf '%s\n' "$set_dir" > "$day_home/.cache/minimal/lock-date/current"
(
    export HOME="$day_home" PATH="$tmp/daybin:$PATH"
    sh "$ROOT/scripts/lock-day.sh" fresh || fail "a painted set must be fresh"
    [[ $(sh "$ROOT/scripts/lock-day.sh" path) == "$set_dir/day-07.png" ]] || fail "path must name today's day"
    [[ $(sh "$ROOT/scripts/lock-day.sh" weekday-path) == "$set_dir/weekday-3.png" ]] \
        || fail "weekday-path must name today's weekday"
    sh "$ROOT/scripts/lock-day.sh" link-if-fresh || fail "a painted pair should link without repainting"
    [[ $(readlink "$HOME/.cache/minimal/lock-day.png") == "$set_dir/day-07.png" ]] || fail "lock-day.png must link today's day"
    [[ $(readlink "$HOME/.cache/minimal/lock-weekday.png") == "$set_dir/weekday-3.png" ]] \
        || fail "lock-weekday.png must link today's weekday"
    # Never empty: Hyprlock keeps a label's old texture when its text is empty.
    [[ $(sh "$ROOT/scripts/lock-date.sh" day) == $'\302\240' ]] || fail "the plain number must step aside"
    # A missing day image: the plain number shows, and nothing is built
    # behind it (that build used to swap the number while locked).
    rm -f "$set_dir/day-07.png"
    sh "$ROOT/scripts/lock-day.sh" fresh && fail "a set without today must not be fresh"
    day_code=0
    sh "$ROOT/scripts/lock-day.sh" link-if-fresh || day_code=$?
    [[ $day_code == 1 ]] || fail "a missing date needs one repaint"
    [[ $(sh "$ROOT/scripts/lock-date.sh" day) == *'>07<'* ]] || fail "the plain number must fill in"
    [[ ! -e "$set_dir/day-07.png" ]] || fail "lock-date.sh must not paint"
    exit 0
) || fail "lock day image"
# The no-argument form asks minimal-native to paint a missing set.
day_root=$tmp/dayroot
mkdir -p "$day_root/scripts" "$day_root/build"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/lock-day.sh" "$day_root/scripts/"
cat > "$day_root/build/minimal-native" <<MOCK
#!/bin/sh
[ "\$1" = lock-date ] || exit 1
d="\$HOME/.cache/minimal/lock-date/2-aabbcc-e4ebf5"
mkdir -p "\$d" && : > "\$d/.complete"
printf x > "\$d/day-07.png"; printf x > "\$d/weekday-3.png"
printf '%s\n' "\$d" > "\$HOME/.cache/minimal/lock-date/current"
MOCK
chmod +x "$day_root/build/minimal-native"
rm -rf "$day_home/.cache/minimal/lock-date"
: > "$day_home/.cache/minimal/lock-day-1-07-a5d8c8.png"
painted=$(HOME="$day_home" PATH="$tmp/daybin:$PATH" sh "$day_root/scripts/lock-day.sh")
[[ $painted == "$day_home/.cache/minimal/lock-date/2-aabbcc-e4ebf5/day-07.png" ]] \
    || fail "lock-day.sh must paint a missing set through minimal-native: $painted"
[[ $(readlink "$day_home/.cache/minimal/lock-day.png") == "$painted" ]] || fail "the painted day must be linked"
[[ ! -e "$day_home/.cache/minimal/lock-day-1-07-a5d8c8.png" ]] || fail "old ImageMagick images must be removed"
# The layout: the weekday is an image with a fixed foot, not stacked text.
grep -F 'lock-day.sh weekday-path' "$ROOT/hypr/hyprlock.conf" >/dev/null || fail "hyprlock.conf must show the weekday image"
grep -F 'lock-date.sh weekday' "$ROOT/hypr/hyprlock.conf" >/dev/null && fail "the stacked weekday label must be gone"
for mask in "$ROOT"/assets/lock-date/day-{01..31}.png "$ROOT"/assets/lock-date/weekday-{1..7}.png; do
    [[ -s $mask ]] || fail "missing date mask ${mask##*/}"
done

section "lock clock"
mkdir -p "$tmp/clockbin" "$tmp/clockconfig/minimal"
cat > "$tmp/clockbin/date" <<'MOCK'
#!/bin/sh
case "$1" in
  +%H) printf 13 ;;
  +%I) printf 01 ;;
  +%M) printf 05 ;;
  '+%H %M %I') printf '13 05 01' ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/clockbin/date"
clock_env=(env PATH="$tmp/clockbin:$PATH" XDG_CONFIG_HOME="$tmp/clockconfig")
[[ $("${clock_env[@]}" sh "$ROOT/scripts/lock-clock.sh") == *'>13</span>'*'>:</span>'*'>05</span>'* ]]
printf '%s\n' '{"appearance":{"use24HourClock":false}}' > "$tmp/clockconfig/minimal/settings.json"
[[ $("${clock_env[@]}" sh "$ROOT/scripts/lock-clock.sh") == *'>1</span>'*'>:</span>'*'>05</span>'*' PM</span>'* ]]
printf 'invalid\n' > "$tmp/clockconfig/minimal/settings.json"
[[ $("${clock_env[@]}" sh "$ROOT/scripts/lock-clock.sh") == *'>13</span>'* ]]

# Clock typography follows all three palette roles and validates markup colors.
printf '%s\n' '{"mode":"dark","dark":{"primary":"#112233","onSurface":"#ddeeff","onSurfaceVariant":"#778899"}}' > "$tmp/state/minimal/palette.json"
clock=$("${clock_env[@]}" sh "$ROOT/scripts/lock-clock.sh")
[[ $clock == *'foreground="#ddeeff"'* && $clock == *'foreground="#778899"'* && $clock == *'foreground="#112233"'* ]]
# Invalid palette values cannot inject Pango markup into the clock.
printf '%s\n' '{"mode":"dark","dark":{"primary":"<b>unsafe</b>","onSurface":"not-a-color"}}' > "$tmp/state/minimal/palette.json"
clock=$("${clock_env[@]}" sh "$ROOT/scripts/lock-clock.sh")
[[ $clock == *'#a5d8c8'* && $clock == *'#e4ebf5'* && $clock != *unsafe* ]]
# All controls get the same hover lift; reduced motion keeps the color only.
mkdir -p "$tmp/hover-runtime"
printf '2\n' > "$tmp/hover-runtime/minimal-lock-hover"
hover=$(XDG_RUNTIME_DIR="$tmp/hover-runtime" sh "$ROOT/scripts/lock-status.sh" power 2)
reduced_hover=$(XDG_RUNTIME_DIR="$tmp/hover-runtime" MINIMAL_LOCK_REDUCED_MOTION=true sh "$ROOT/scripts/lock-status.sh" power 2)
[[ $hover == *'rise="3072"'* && $reduced_hover == *'rise="0"'* ]]
# Hover names the action in the caption; nothing is shown at rest.
[[ $(XDG_RUNTIME_DIR="$tmp/hover-runtime" sh "$ROOT/scripts/lock-status.sh" powerhint) == *'>LOG OUT<'* ]]
[[ $(XDG_RUNTIME_DIR="$tmp/hover-runtime" MINIMAL_LOCK_ARM="$tmp/hover-runtime/unarmed" sh "$ROOT/scripts/lock-status.sh" powerhint) == *'>LOG OUT<'* ]]
# The icons render once per lock and stay at rest; hover lives in the caption.
icon=$(XDG_RUNTIME_DIR="$tmp/hover-runtime" sh "$ROOT/scripts/lock-status.sh" powericon 2)
[[ $icon == *'alpha="72%"'* && $icon != *rise=* && $icon != *foreground=* ]]
rm -f "$tmp/hover-runtime/minimal-lock-hover"
[[ -z $(XDG_RUNTIME_DIR="$tmp/hover-runtime" sh "$ROOT/scripts/lock-status.sh" powerhint) ]]
# Resting captions skip the rest of the script, including the palette helpers.
cp "$ROOT/scripts/lock-status.sh" "$tmp/hover-runtime/"
printf 'exit 42\n' > "$tmp/hover-runtime/lib-common.sh"
XDG_RUNTIME_DIR="$tmp/hover-runtime" MINIMAL_LOCK_ARM="$tmp/hover-runtime/unarmed" \
    sh "$tmp/hover-runtime/lock-status.sh" powerhint || fail "idle power caption sourced helpers"
idle_hint=$(MINIMAL_LEDS_DIR="$tmp/no-leds" sh "$tmp/hover-runtime/lock-status.sh" unlockhint) || fail "idle unlock caption sourced helpers"
[[ $idle_hint == *'>PRESS ENTER TO UNLOCK<'* ]]
[[ $(XDG_RUNTIME_DIR="$tmp/hover-runtime" sh "$ROOT/scripts/lock-status.sh" powericon 4) == *'alpha="72%"'* ]]
# The legacy V1 layout keeps its own glyph order (cell 2 is Power off there).
[[ $(XDG_RUNTIME_DIR="$tmp/hover-runtime" sh "$ROOT/scripts/lock-status.sh" power 2) == *$'\U000F0425'* ]]
grep -q 'lock-status.sh power 2$' "$ROOT/hypr/legacy/hyprlock-v1.conf"
if grep -q 'lock-status.sh power ' "$ROOT/hypr/hyprlock.conf"; then fail 'new layout uses the legacy power labels'; fi

# Password field: keyhole at rest; Caps Lock swaps the icon and caption to
# the accent. The LED read is fork-free and tolerates missing LEDs.
mkdir -p "$tmp/leds/input3::capslock" "$tmp/leds/input3::numlock" "$tmp/fieldhome/.local/share/fonts/minimal"
printf '0\n' > "$tmp/leds/input3::capslock/brightness"
printf '1\n' > "$tmp/leds/input3::numlock/brightness"
: > "$tmp/fieldhome/.local/share/fonts/minimal/lucide.ttf"
field() { HOME="$tmp/fieldhome" XDG_DATA_HOME="" MINIMAL_LEDS_DIR="$tmp/leds" sh "$ROOT/scripts/lock-status.sh" "$@"; }
[[ $(field lockglyph) == *'font_family="lucide" alpha="60%"'*$'\ue531'* ]]
[[ $(field unlockhint) == *'>PRESS ENTER TO UNLOCK<'* ]]
[[ $(field enterglyph) == *$'\ue0a1'* ]]
printf '1\n' > "$tmp/leds/input3::capslock/brightness"
[[ $(field lockglyph) == *'foreground="#'*$'\ue1e4'* ]]
[[ $(field unlockhint) == *'>CAPS LOCK IS ON<'* ]]
[[ $(HOME="$tmp/fieldhome" XDG_DATA_HOME="" MINIMAL_LEDS_DIR="$tmp/no-leds" sh "$ROOT/scripts/lock-status.sh" unlockhint) == *'PRESS ENTER'* ]]
# Without the Lucide font the Nerd Font glyphs are used instead.
[[ $(HOME="$tmp/nofont" XDG_DATA_HOME="" MINIMAL_LEDS_DIR="$tmp/no-leds" sh "$ROOT/scripts/lock-status.sh" lockglyph) == *'Nerd Font'* ]]
# The field's glyph is drawn once, so it must not follow Caps Lock there:
# the polling caption (and the field's accent ring) show it instead.
[[ $(field lockglyph rest) == *'alpha="60%"'*$'\ue531'* ]]
grep -q '^  text = cmd\[update:0\] .*/lock-status.sh lockglyph rest$' "$ROOT/hypr/hyprlock.conf"
grep -q '^  text = cmd\[update:[0-9]*\] .*/lock-status.sh unlockhint$' "$ROOT/hypr/hyprlock.conf"
# Idle budget: every label tick restarts a shell and redraws the whole lock
# frame. Only the two captions may poll faster than every 10 s. Keep them
# under 4.1 combined updates per second with sub-second feedback.
fast=$(grep -o 'cmd\[update:[0-9]*\].*' "$ROOT/hypr/hyprlock.conf" \
    | awk -F'[]:[]' '$3 > 0 && $3 < 10000' | sed 's/.*scripts\///' | sort | tr '\n' '|')
[[ $fast == 'lock-status.sh powerhint|lock-status.sh unlockhint|' ]] \
    || fail "unexpected fast-polling lock labels: $fast"
awk -F'[]:[]' '/cmd\[update:[0-9]+\].*lock-status.sh (powerhint|unlockhint)$/ {
    if ($3 < 250 || $3 >= 1000) exit 1
    rate += 1000 / $3
} END { if (rate > 4.1) exit 1 }' "$ROOT/hypr/hyprlock.conf" || fail 'lock caption refresh budget'
[[ $(grep -c 'cmd\[update:0\] .*lock-status.sh powericon [1-4]$' "$ROOT/hypr/hyprlock.conf") == 4 ]]
if grep -v '^ *#' "$ROOT/scripts/lock-status.sh" | grep 'fc-list' >/dev/null; then
    fail 'lock labels must not query fontconfig (it runs before the first frame)'
fi
# The lock never touches the network: with no weather data, temp/condition
# stay blank instead of running curl inside hyprlock's synchronous spawn.
mkdir -p "$tmp/nonet/bin" "$tmp/nonet/state" "$tmp/nonet/cache"
printf '#!/bin/sh\ntouch "%s"\nprintf "+20C Sunny"\n' "$tmp/nonet/called" > "$tmp/nonet/bin/curl"
chmod +x "$tmp/nonet/bin/curl"
for label in temp condition weather; do
    out=$(PATH="$tmp/nonet/bin:$PATH" XDG_STATE_HOME="$tmp/nonet/state" XDG_CACHE_HOME="$tmp/nonet/cache" \
        XDG_RUNTIME_DIR="$tmp/nonet" MINIMAL_LOCK_LUCIDE=false sh "$ROOT/scripts/lock-status.sh" "$label")
    [[ -z $out ]] || fail "lock $label without weather data printed: $out"
done
[[ ! -e $tmp/nonet/called ]] || fail 'lock labels must not fetch weather over the network'
if grep -v '^ *#' "$ROOT/scripts/lock-status.sh" | grep -E '\b(curl|wget)\b' >/dev/null; then
    fail 'lock-status.sh must not use curl/wget'
fi
# Sunrise/sunset in one jq pass, still validated.
mkdir -p "$tmp/sunstate/minimal"
printf '%s\n' '{"sunrise":"06:12","sunset":"18:40"}' > "$tmp/sunstate/minimal/weather.json"
[[ $(XDG_STATE_HOME="$tmp/sunstate" MINIMAL_LOCK_LUCIDE=false sh "$ROOT/scripts/lock-status.sh" sun) == 'Sunrise 06:12  ·  Sunset 18:40' ]]
printf '%s\n' '{"sunrise":"06:12"}' > "$tmp/sunstate/minimal/weather.json"
[[ -z $(XDG_STATE_HOME="$tmp/sunstate" MINIMAL_LOCK_LUCIDE=false sh "$ROOT/scripts/lock-status.sh" sun) ]]
# The weather labels share one cached jq pass; a newer weather.json, or a
# different weather file, is never answered from the old cache.
mkdir -p "$tmp/wxrun" "$tmp/wxa/minimal" "$tmp/wxb/minimal"
wx() { XDG_RUNTIME_DIR="$tmp/wxrun" XDG_STATE_HOME="$1" MINIMAL_LOCK_LUCIDE=false sh "$ROOT/scripts/lock-status.sh" "$2"; }
printf '%s\n' '{"temperature":21.2,"condition":"Clear","windSpeed":5,"lowTemperature":11}' > "$tmp/wxa/minimal/weather.json"
touch -d '2020-01-01 00:00:00' "$tmp/wxa/minimal/weather.json"
[[ $(wx "$tmp/wxa" temp) == *'>21°C<'* && $(wx "$tmp/wxa" condition) == Clear ]]
[[ -s $tmp/wxrun/minimal-lock-weather ]]
[[ $(wx "$tmp/wxa" tonight) == 'Wind 5 km/h · tonight 11°C' ]]
printf '%s\n' '{"temperature":30,"condition":"Rain","temperatureUnit":"fahrenheit"}' > "$tmp/wxb/minimal/weather.json"
touch -d '2020-01-01 00:00:00' "$tmp/wxb/minimal/weather.json"
[[ $(wx "$tmp/wxb" temp) == *'>30°F<'* && $(wx "$tmp/wxb" condition) == Rain ]]
printf '%s\n' '{"temperature":25,"condition":"Cloudy"}' > "$tmp/wxb/minimal/weather.json"
touch -d '2099-01-01 00:00:00' "$tmp/wxb/minimal/weather.json"
[[ $(wx "$tmp/wxb" temp) == *'>25°C<'* && $(wx "$tmp/wxb" condition) == Cloudy ]]
# The greeter snapshot carries only the properties sddm/silent reads (the
# weather block): nothing in sddm/ reads weather/wifi/battery/media, so the
# snapshot must not probe NetworkManager, playerctl or sysfs at lock time.
# Fake nmcli/playerctl leave a marker: the check fails if either is run.
mkdir -p "$tmp/snapbin" "$tmp/snapout" "$tmp/snapstate/minimal"
printf '#!/bin/sh\ntouch "%s"\n' "$tmp/snapbin/called" > "$tmp/snapbin/nmcli"
cp "$tmp/snapbin/nmcli" "$tmp/snapbin/playerctl"
chmod +x "$tmp/snapbin/nmcli" "$tmp/snapbin/playerctl"
printf '%s\n' '{"temperature":23.4,"temperatureUnit":"celsius","highTemperature":27.2,"lowTemperature":14.8,"condition":"Partly cloudy","icon":"cloud-sun","location":"Harare, Zimbabwe","updatedAt":"2026-12-15T12:00:00.000Z"}' \
    > "$tmp/snapstate/minimal/weather.json"
snapshot() { MINIMAL_LOCK_STATUS_FILE="$2" XDG_STATE_HOME="$1" PATH="$tmp/snapbin:$PATH" \
    MINIMAL_LOCK_LUCIDE=false sh "$ROOT/scripts/lock-status.sh" snapshot; }
snapshot "$tmp/snapstate" "$tmp/snapout/lock-status.qml"
[[ ! -e $tmp/snapbin/called ]] || fail 'lock snapshot ran nmcli/playerctl for text the greeter never reads'
snap=$(cat "$tmp/snapout/lock-status.qml")
[[ $snap == *'import QtQml'* && $snap == *'QtObject {'* && $snap == *'}'* ]] || fail "snapshot is not a QML object: $snap"
for prop in weatherUpdated weatherIcon weatherTemperature weatherCondition weatherDetail; do
    [[ $snap == *"property "*" $prop:"* ]] || fail "snapshot lost $prop: $snap"
done
[[ $snap == *'weatherTemperature: "23°C"'* && $snap == *'weatherDetail: "High 27° · Low 15° · Harare"'* ]] \
    || fail "snapshot weather values: $snap"
for dead in 'property string weather:' 'property string wifi:' 'property string battery:' 'property string media:'; do
    [[ $snap != *"$dead"* ]] || fail "snapshot still writes unused '$dead'"
done
# Missing weather.json still writes a valid empty object (the greeter loads it as text).
snapshot "$tmp/empty-state" "$tmp/snapout/empty.qml"
[[ $(tr -d ' \n' < "$tmp/snapout/empty.qml") == 'importQtQmlQtObject{}' ]] \
    || fail "empty snapshot: $(cat "$tmp/snapout/empty.qml")"
# No weather/wifi/battery/media strings in the snapshot branch.
if sed -n '/^  snapshot)/,/^    ;;/p' "$ROOT/scripts/lock-status.sh" | grep -E '"\$0" (weather|wifi|battery|media)|qml_escape' >/dev/null; then
    fail 'snapshot branch must not call the per-label commands'
fi
# The greeting's first name comes from GECOS without cut pipelines.
mkdir -p "$tmp/hellobin"
printf '#!/bin/sh\necho "anesu:x:1000:1000:Anesu Blessed,,,:/home/anesu:/usr/bin/fish"\n' > "$tmp/hellobin/getent"
# date prints the fields lock-status.sh asks for: "%H %j %u %m%d".
printf '#!/bin/sh\nprintf "%%s\\n" "${FAKE_DATE:-08 336 2 1202}"\n' > "$tmp/hellobin/date"
chmod +x "$tmp/hellobin/getent" "$tmp/hellobin/date"
hello() { PATH="$tmp/hellobin:$PATH" USER=anesu FAKE_DATE=$1 sh "$ROOT/scripts/lock-status.sh" "${2:-hello}"; }
[[ $(hello '08 001 4 0101') == 'Happy New Year, <span weight="semibold">Anesu</span>' ]] || fail "hello: $(hello '08 001 4 0101')"
# Tuesday 1 December, 08:00: morning line (335 + 7) % 10 = 2.
[[ $(hello '08 335 2 1201') == 'Up with the sun, <span weight="semibold">Anesu</span>' ]] || fail "hello: $(hello '08 335 2 1201')"
printf '#!/bin/sh\necho "anesu:x:1000:1000::/home/anesu:/usr/bin/fish"\n' > "$tmp/hellobin/getent"
[[ $(hello '08 335 2 1201') == *'>Anesu</span>' ]]
[[ $(hello '20 364 3 1230' greeting) == *'>The day is done, anesu</span>' ]] || fail "legacy greeting: $(hello '20 364 3 1230' greeting)"
# The lock (lock-status.sh hello) and the power menu (services/Greetings.js)
# pick the same line at every moment: each hour, every weekday, the dates
# with their own line and both ends of the year. Needs node to evaluate the
# JS module; the rest of the lock-clock checks do not.
if command -v node >/dev/null 2>&1; then
node -e '
const fs = require("fs"), vm = require("vm");
const g = {}; vm.createContext(g);
vm.runInContext(fs.readFileSync(process.argv[1], "utf8").replace(/^\.pragma library\s*/, ""), g);
const pad = (n, w) => String(n).padStart(w, "0");
const seen = new Set();
const out = [];
const add = d => {
  const start = new Date(d.getFullYear(), 0, 1);
  const day = Math.round((new Date(d.getFullYear(), d.getMonth(), d.getDate()) - start) / 864e5) + 1;
  const fields = [pad(d.getHours(), 2), pad(day, 3), d.getDay() || 7,
    pad(d.getMonth() + 1, 2) + pad(d.getDate(), 2)].join(" ");
  const line = g.greet(d, "{N}");
  seen.add(g.pickForDate(d));
  out.push(fields + "|" + line);
};
for (let i = 0; i < 160; i++) add(new Date(2026, 0, 1, 0, 0, 0, i * 53 * 3600e3));
for (const [m, dd] of [[0, 1], [11, 25], [11, 31], [11, 30], [1, 29]])
  for (const h of [3, 9, 14, 19, 23]) add(new Date(m === 1 ? 2028 : 2026, m, dd, h));
const total = g.pools.reduce((n, p) => n + p.length, 0);
if (seen.size < total * 0.6) throw new Error("too few distinct greetings: " + seen.size);
console.log(out.join("\n"));
' "$ROOT/services/Greetings.js" > "$tmp/greetings.expected"
while IFS='|' read -r fields expected; do
    got=$(hello "$fields")
    want=${expected/\{N\}/<span weight=\"semibold\">Anesu</span>}
    [[ $got == "$want" ]] || fail "greeting at $fields: lock '$got', power menu '$want'"
done < "$tmp/greetings.expected"
[[ $(wc -l < "$tmp/greetings.expected") -ge 180 ]]
else
    echo 'SKIP: node not installed: lock and power-menu greeting cross-check'
fi
# fontconfig's answer from lock.sh wins over the font file being present.
[[ $(HOME="$tmp/fieldhome" XDG_DATA_HOME="" MINIMAL_LOCK_LUCIDE=false MINIMAL_LEDS_DIR="$tmp/no-leds" sh "$ROOT/scripts/lock-status.sh" lockglyph) == *'Nerd Font'* ]]

# Restart and Shut down need a deliberate second click on the lock screen.
section "lock power confirm"
export MINIMAL_LOCK_CONFIRM_WINDOW_MS=20000  # expiry is tested with explicit timestamps
# A frozen clock: the runner's wall clock can step mid-test (time sync), which
# made arms look expired or from the future on random lines.
export MINIMAL_LOCK_CONFIRM_NOW_MS=1800000000000
mkdir -p "$tmp/powerbin" "$tmp/power-runtime"
chmod 700 "$tmp/power-runtime"
cat > "$tmp/powerbin/systemctl" <<'MOCK'
#!/bin/sh
printf '%s\n' "$*" >> "$POWER_CALLS"
MOCK
chmod +x "$tmp/powerbin/systemctl"
power() { PATH="$tmp/powerbin:$PATH" POWER_CALLS="$tmp/power-calls" XDG_RUNTIME_DIR="$tmp/power-runtime" sh "$ROOT/scripts/lock-confirm.sh" "$@"; }
calls() { cat "$tmp/power-calls" 2>/dev/null; }
power poweroff
[[ -z $(calls) && $(power state) == poweroff ]]
[[ $(XDG_RUNTIME_DIR="$tmp/power-runtime" sh "$ROOT/scripts/lock-status.sh" powerhint) == *'CLICK AGAIN TO SHUT DOWN'* ]]
# The armed prompt is the caption's job; the icon itself does not change.
[[ $(XDG_RUNTIME_DIR="$tmp/power-runtime" sh "$ROOT/scripts/lock-status.sh" powericon 4) == *'alpha="72%"'* ]]
# Timing is driven by explicit timestamps (and a wide gap via the test hook)
# so slow CI runners cannot turn a "too quick" click into a confirmation.
export MINIMAL_LOCK_CONFIRM_GAP_MS=2000
arm_at() {  # action, ms since arming, ms since the last click
    local now=$MINIMAL_LOCK_CONFIRM_NOW_MS
    printf '%s %s %s\n' "$1" "$((now - $2))" "$((now - $3))" > "$tmp/power-runtime/minimal-lock-arm"
}
power poweroff  # a double-click is too quick to count as the confirmation
[[ -z $(calls) && $(power state) == poweroff ]]
arm_at poweroff 2500 0
power poweroff  # a bounce: well after arming but right after the last click
[[ -z $(calls) && $(power state) == poweroff ]]
arm_at poweroff 2500 2500
power reboot    # another button re-arms instead of confirming
[[ -z $(calls) && $(power state) == reboot ]]
arm_at reboot 2500 2500
power reboot
[[ $(calls) == reboot && -z $(power state) ]]
# Sleep clears a pending arm, so it cannot be confirmed after resuming.
arm_at poweroff 2500 2500
power suspend
[[ $(calls) == $'reboot\nsuspend' && -z $(power state) ]]
power poweroff
[[ $(calls) == $'reboot\nsuspend' && $(power state) == poweroff ]]
unset MINIMAL_LOCK_CONFIRM_GAP_MS
power clear
# An expired or malformed arm never confirms, and is removed when seen.
printf 'poweroff 1 1\n' > "$tmp/power-runtime/minimal-lock-arm"
[[ -z $(power state) && ! -e $tmp/power-runtime/minimal-lock-arm ]]
power poweroff
[[ $(calls) == $'reboot\nsuspend' ]]
printf 'reboot; rm\n' > "$tmp/power-runtime/minimal-lock-arm"
[[ -z $(power state) ]]
# Without a private runtime directory the arm lives under ~/.cache, and a
# planted symlink is replaced rather than written through.
mkdir -p "$tmp/powerhome/.cache/minimal"
printf 'keep\n' > "$tmp/power-victim"
ln -s "$tmp/power-victim" "$tmp/powerhome/.cache/minimal/lock-arm"
HOME="$tmp/powerhome" XDG_RUNTIME_DIR="" PATH="$tmp/powerbin:$PATH" sh "$ROOT/scripts/lock-confirm.sh" reboot
[[ $(cat "$tmp/power-victim") == keep && ! -L $tmp/powerhome/.cache/minimal/lock-arm ]]
[[ $(HOME="$tmp/powerhome" XDG_RUNTIME_DIR="" sh "$ROOT/scripts/lock-confirm.sh" state) == reboot ]]
# A runtime directory owned by someone else is not trusted either.
if [[ $(id -u) != 0 ]]; then
    [[ $(HOME="$tmp/powerhome" XDG_RUNTIME_DIR=/ sh "$ROOT/scripts/lock-confirm.sh" path) == "$tmp/powerhome/.cache/minimal/lock-arm" ]]
fi
[[ $(XDG_RUNTIME_DIR="$tmp/power-runtime" sh "$ROOT/scripts/lock-confirm.sh" path) == "$tmp/power-runtime/minimal-lock-arm" ]]
for action in suspend logout reboot poweroff; do
    grep -q "^  onclick = .*/lock-confirm.sh $action$" "$ROOT/hypr/hyprlock.conf"
done
if grep -Eq '^  onclick = systemctl (reboot|poweroff)$' "$ROOT/hypr/hyprlock.conf"; then fail 'one-click power action on the lock screen'; fi
unset MINIMAL_LOCK_CONFIRM_WINDOW_MS MINIMAL_LOCK_CONFIRM_NOW_MS

# Pointer hitboxes use logical dimensions on scaled and rotated monitors.
section "lock hitboxes"
cat > "$tmp/bin/hyprctl" <<'MOCK'
#!/bin/sh
[ "$*" = 'monitors -j' ] && printf '%s\n' "$MOCK_MONITORS"
MOCK
chmod +x "$tmp/bin/hyprctl"
export MOCK_MONITORS='[{"x":0,"y":0,"width":1920,"height":1080,"scale":1.5,"transform":0}]'
[[ $(MINIMAL_HOVER_POS='1214,650' sh "$ROOT/scripts/lock-hover.sh" state) == 4 ]]
[[ $(MINIMAL_HOVER_POS='1214,500' sh "$ROOT/scripts/lock-hover.sh" state) == 0 ]]
export MOCK_MONITORS='[{"x":-720,"y":0,"width":1920,"height":1080,"scale":1.5,"transform":1}]'
[[ $(MINIMAL_HOVER_POS='-66,1210' sh "$ROOT/scripts/lock-hover.sh" state) == 4 ]]

# Performance: no process is spawned on a fixed poll while nothing shows it.
# The NetworkManager owner poll (a busctl every 30 s, log line only) is gone,
# the hardware probes wait for a visible System reading, and login chores
# wait until the shell is up.
! grep -q 'GetNameOwner' "$ROOT/services/NetworkService.qml"
grep -q 'running: false' < <(grep -A2 'id: gpuQuery\|property Process gpuQuery' "$ROOT/services/SystemService.qml")
grep -q 'running: false' < <(grep -A2 'property Process sensorPathQuery' "$ROOT/services/SystemService.qml")
grep -q 'hardwareProbed = true' "$ROOT/services/SystemService.qml"
for chore in wallpaperLibrary loginVideoLibrary appDarkTheme; do
    ! grep -q 'running: true' < <(grep -A2 "id: $chore\$" "$ROOT/shell.qml")
    grep -q "$chore.running = true" "$ROOT/shell.qml"
done
[[ -x $ROOT/scripts/perf-snapshot.sh ]]
snapshot=$(bash "$ROOT/scripts/perf-snapshot.sh" --kv 1)
grep -Eq '^new_processes_per_minute=[0-9]+$' <<< "$snapshot"
grep -q '^shell_running=' <<< "$snapshot"
grep -q '^session_memory_mb=' <<< "$snapshot"
grep -q '^session_cpu_percent=' <<< "$snapshot"
grep -Eq '^session_processes=[0-9]+$' <<< "$snapshot"
grep -q 'perf-snapshot.sh' "$ROOT/scripts/doctor.sh"

# The hover watcher slows down while the pointer rests (a long idle lock
# must not run hyprctl 4x a second for hours) and stays fast while it moves.
mkdir -p "$tmp/hoverwatch/bin"
cat > "$tmp/hoverwatch/bin/hyprctl" <<'MOCK'
#!/bin/sh
case "$1" in
  cursorpos)
    n=$(($(cat "$HOVER_COUNT" 2>/dev/null || echo 0) + 1)); echo "$n" > "$HOVER_COUNT"
    if [ "${HOVER_MOVING:-0}" = 1 ]; then echo "$n, 500"; else echo "1214, 500"; fi ;;
  monitors) echo "$MOCK_MONITORS" ;;
esac
MOCK
cat > "$tmp/hoverwatch/bin/pgrep" <<'MOCK'
#!/bin/sh
exit 0
MOCK
chmod +x "$tmp/hoverwatch/bin/hyprctl" "$tmp/hoverwatch/bin/pgrep"
hover_samples() { # moving? -> cursorpos calls in 5 s
    rm -f "$tmp/hoverwatch/count"
    HOVER_COUNT=$tmp/hoverwatch/count HOVER_MOVING=$1 XDG_RUNTIME_DIR=$tmp/hoverwatch \
        PATH="$tmp/hoverwatch/bin:$PATH" timeout 5 sh "$ROOT/scripts/lock-hover.sh" watch || true
    cat "$tmp/hoverwatch/count"
}
resting=$(hover_samples 0)
moving=$(hover_samples 1)
# Fast only: ~20 in 5 s. Resting: 8 fast ticks, then 2x a second: ~14.
(( moving >= 16 )) || { echo "moving pointer sampled $moving times in 5 s" >&2; exit 1; }
(( resting <= 15 && resting >= 10 )) || { echo "resting pointer sampled $resting times in 5 s" >&2; exit 1; }

# Avatar conversion names a PNG explicitly and atomically mirrors it for SDDM.
section "avatar conversion"
mkdir -p "$tmp/avatarconfig/minimal" "$tmp/avatarcache" "$tmp/avatarshared" "$tmp/avatarbin"
printf 'source' > "$tmp/avatarconfig/minimal/avatar.png"
cat > "$tmp/avatarbin/magick" <<'MOCK'
#!/bin/sh
for arg do output=$arg; done
case "$output" in png:*) printf 'png-image' > "${output#png:}" ;; *) exit 1 ;; esac
MOCK
chmod +x "$tmp/avatarbin/magick"
env PATH="$tmp/avatarbin:$PATH" XDG_CONFIG_HOME="$tmp/avatarconfig" \
    XDG_CACHE_HOME="$tmp/avatarcache" MINIMAL_SHARED_DIR="$tmp/avatarshared" \
    sh "$ROOT/scripts/lock-avatar.sh"
grep -qx 'png-image' "$tmp/avatarcache/minimal/avatar.png"
grep -qx 'png-image' "$tmp/avatarshared/avatar.png"
[[ -z $(find "$tmp/avatarshared" "$tmp/avatarcache" -name '*.tmp.*' -print) ]]

# Slow best-effort avatar/status updates must not delay Hyprlock or keep the
# single-instance flock alive after a lock exits.
section "lock starts without waiting for status helpers"
mkdir -p "$tmp/asynclock/scripts" "$tmp/asyncruntime" "$tmp/asyncbin"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/lock.sh" "$tmp/asynclock/scripts/"
for script in lock-avatar.sh lock-status.sh lock-day.sh; do
    cat > "$tmp/asynclock/scripts/$script" <<'MOCK'
#!/bin/sh
printf '%s\n' "$$" >> "$ASYNC_PIDS"
exec sleep 20
MOCK
done
printf '#!/bin/sh\nexec sleep 20\n' > "$tmp/asynclock/scripts/lock-hover.sh"
cat > "$tmp/asyncbin/hyprlock" <<'MOCK'
#!/bin/sh
printf 'hyprlock-started\n' >> "$ASYNC_LOG"
MOCK
chmod +x "$tmp/asynclock/scripts/"* "$tmp/asyncbin/hyprlock"
export ASYNC_PIDS="$tmp/async-pids" ASYNC_LOG="$tmp/async-log"
for _ in 1 2; do
    env PATH="$tmp/asyncbin:$PATH" XDG_RUNTIME_DIR="$tmp/asyncruntime" \
        timeout 4 sh "$tmp/asynclock/scripts/lock.sh"
done
[[ $(grep -c '^hyprlock-started$' "$ASYNC_LOG") == 2 ]]
if [[ -f $ASYNC_PIDS ]]; then
    while IFS= read -r pid; do kill "$pid" 2>/dev/null || true; done < "$ASYNC_PIDS"
fi
unset ASYNC_PIDS ASYNC_LOG

# A failed locker is not hidden by cleanup; notification holds are released.
section "locker failure"
mkdir -p "$tmp/mocklock/scripts" "$tmp/mocklock/build" "$tmp/lockruntime" "$tmp/lockbin"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/lock.sh" "$tmp/mocklock/scripts/"
for script in lock-avatar.sh lock-status.sh lock-day.sh; do
    printf '#!/bin/sh\nexit 0\n' > "$tmp/mocklock/scripts/$script"
done
printf '#!/bin/sh\nexec sleep 10\n' > "$tmp/mocklock/scripts/lock-hover.sh"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "$LOCK_MOCK_LOG"\n' > "$tmp/mocklock/build/minimal-native"
printf '#!/bin/sh\nexit 23\n' > "$tmp/lockbin/hyprlock"
chmod +x "$tmp/mocklock/scripts/"* "$tmp/mocklock/build/minimal-native" "$tmp/lockbin/hyprlock"
lock_rc=0
env PATH="$tmp/lockbin:$PATH" XDG_RUNTIME_DIR="$tmp/lockruntime" LOCK_MOCK_LOG="$tmp/lock-log" \
    sh "$tmp/mocklock/scripts/lock.sh" || lock_rc=$?
[[ $lock_rc == 23 ]]
grep -q '^notifyctl hold ' "$tmp/lock-log"
grep -q '^notifyctl release ' "$tmp/lock-log"

# The jq-derived layout env is cached on the lock path: a warm Super+L must
# not fork hyprctl + jq again. Monitor/reload changes invalidate it via the
# stamp touched by hyprland.lua.
section "lock layout env cache"
mkdir -p "$tmp/cachelock/scripts" "$tmp/cachelock/build" "$tmp/cachelock/bin" \
    "$tmp/cachelock/config/minimal" "$tmp/cachelock/config/hypr" \
    "$tmp/cachelock/state/minimal" "$tmp/cachelock/run"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/lock.sh" "$tmp/cachelock/scripts/"
cat > "$tmp/cachelock/scripts/lock-layout.sh" <<'MOCK'
#!/bin/sh
printf 'env\n' >> "$ENV_CALLS"
[ -z "${LAYOUT_FAIL:-}" ] || exit 1
printf 'false 24 1 #bbc9e7\n'
MOCK
for script in lock-avatar.sh lock-status.sh; do
    printf '#!/bin/sh\nexit 0\n' > "$tmp/cachelock/scripts/$script"
done
cat > "$tmp/cachelock/scripts/lock-day.sh" <<'MOCK'
#!/bin/sh
printf '%s\n' "${1:-paint}" >> "$ENV_CALLS.day"
if [ "$1" = link-if-fresh ]; then exit "${DAY_STATUS:-0}"; fi
MOCK
cat > "$tmp/cachelock/scripts/lock-hover.sh" <<'MOCK'
#!/bin/sh
if flock -n 9 2>/dev/null; then printf 'hover-fd9-held\n' >> "$ENV_LOCK_LOG"; else printf 'hover-fd9-free\n' >> "$ENV_LOCK_LOG"; fi
exit 0
MOCK
printf '#!/bin/sh\nexit 0\n' > "$tmp/cachelock/build/minimal-native"
cat > "$tmp/cachelock/bin/hyprlock" <<'MOCK'
#!/bin/sh
printf 'CLOCK=%s ACCENT=%s\n' "${MINIMAL_LOCK_CLOCK:-}" "${MINIMAL_LOCK_ACCENT:-}" >> "$ENV_LOCK_LOG"
if flock -n 9 2>/dev/null; then printf 'fd9-held\n' >> "$ENV_LOCK_LOG"; else printf 'fd9-free\n' >> "$ENV_LOCK_LOG"; fi
MOCK
chmod +x "$tmp/cachelock/scripts/"* "$tmp/cachelock/build/minimal-native" "$tmp/cachelock/bin/hyprlock"
printf '{}\n' > "$tmp/cachelock/config/minimal/settings.json"
touch -d '@1700000000.000000001' "$tmp/cachelock/config/minimal/settings.json"
printf '{}\n' > "$tmp/cachelock/config/hypr/monitors.lua"
printf '{}\n' > "$tmp/cachelock/state/minimal/palette.json"
: > "$tmp/cachelock/env-calls"; : > "$tmp/cachelock/env-lock-log"
env_cache_run() {
    env -u MOCK_MONITORS PATH="$tmp/cachelock/bin:$PATH" XDG_RUNTIME_DIR="$tmp/cachelock/run" \
        XDG_CONFIG_HOME="$tmp/cachelock/config" XDG_STATE_HOME="$tmp/cachelock/state" \
        ENV_CALLS="$tmp/cachelock/env-calls" ENV_LOCK_LOG="$tmp/cachelock/env-lock-log" \
        timeout 4 sh "$tmp/cachelock/scripts/lock.sh"
}
env_cache_run
env_cache_run
[[ $(wc -l < "$tmp/cachelock/env-calls") == 1 ]] || fail 'lock layout env cache missed a warm lock'
[[ -f "$tmp/cachelock/run/minimal-lock-env-cache" ]] || fail 'no lock env cache file'
# A second edit in the same second must be visible to the cache.
touch -d '@1700000000.000000002' "$tmp/cachelock/config/minimal/settings.json"
env_cache_run
[[ $(wc -l < "$tmp/cachelock/env-calls") == 2 ]] || fail 'settings change did not invalidate lock env cache'
touch "$tmp/cachelock/run/minimal-lock-env-stamp"
env_cache_run
[[ $(wc -l < "$tmp/cachelock/env-calls") == 3 ]] || fail 'monitor stamp did not invalidate lock env cache'
[[ $(grep -c '^CLOCK=24 ACCENT=#bbc9e7$' "$tmp/cachelock/env-lock-log") == 4 ]] \
    || fail 'cached lock env was not exported to hyprlock'
grep -qx 'fd9-free' "$tmp/cachelock/env-lock-log" || fail 'flock leaked into the locker'
grep -qx 'hover-fd9-free' "$tmp/cachelock/env-lock-log" || fail 'flock leaked into the hover watcher'
# A failed layout pass locks with fallbacks but must not cache them.
rm -f "$tmp/cachelock/run/minimal-lock-env-cache"
LAYOUT_FAIL=1 env_cache_run
[[ ! -e $tmp/cachelock/run/minimal-lock-env-cache ]] || fail 'fallback lock env was cached'
env_cache_run
[[ $(wc -l < "$tmp/cachelock/env-calls") == 5 ]] || fail 'lock after a failed pass did not recompute'
[[ -f $tmp/cachelock/run/minimal-lock-env-cache ]] || fail 'successful pass after a failure was not cached'

# A warm launch uses one helper. Only missing images warrant painting.
[[ $(wc -l < "$tmp/cachelock/env-calls.day") == 6 ]] || fail 'warm locks repeated date preparation'
DAY_STATUS=1 env_cache_run
DAY_STATUS=124 env_cache_run
diff -u <(printf '%s\n' link-if-fresh paint link-if-fresh link) \
    <(tail -n 4 "$tmp/cachelock/env-calls.day") || fail 'unexpected lock image fallback'
# The stamp callback in hyprland.lua runs on monitor changes; a nil `paths`
# there fails silently and leaves the cache stale after a hotplug.
python3 - "$ROOT/hypr/hyprland.lua" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
code = re.sub(r"--[^\n]*", "", text)   # comments may mention paths.quote
use = re.search(r"\bpaths\.\w", code)
assert use, "hyprland.lua no longer uses paths"
local = re.search(r'^local paths = require\("paths"\)', code, re.M)
assert local and local.start() < use.start(), "hyprland.lua uses paths without `local paths = require(\"paths\")`"
for event in ("monitor.added", "monitor.removed", "monitor.layout_changed", "config.reloaded"):
    assert f'"{event}"' in text, f"lock env stamp misses {event}"
PY

# Guard the shared, modest corner values and non-pill lock input.
section "corner values"
grep -q '6 \* Config.appearance.cornerScale' "$ROOT/core/Theme.qml"
grep -q '8 \* Config.appearance.cornerScale' "$ROOT/core/Theme.qml"
grep -q '10 \* Config.appearance.cornerScale' "$ROOT/core/Theme.qml"
grep -q '^  rounding = 6$' "$ROOT/hypr/hyprlock.conf"
grep -q 'radius: Zn.radiusLarge' "$ROOT/picker/layouts/shell-floating.qml"

# Foot's alpha stays in the base config, after the wallpaper-managed include.
section "foot config"
grep -qx 'alpha=0.70' < <(grep -A1 '^\[colors-dark\]$' "$ROOT/foot/foot.ini")
grep -qx 'alpha=0.70' < <(grep -A1 '^\[colors-light\]$' "$ROOT/foot/foot.ini")
grep -q 'enabled.*hardware.blur' "$ROOT/hypr/looknfeel.lua"

# A minimal PATH guarantees that mandatory desktop commands are unavailable.
section "check.sh missing commands"
mkdir "$tmp/minimal"
for c in bash find wc tr dirname grep head sed; do ln -s "$(command -v "$c")" "$tmp/minimal/$c"; done
if MINIMAL_REQUIRE_LUA=0 PATH="$tmp/minimal" bash "$ROOT/scripts/check.sh" >"$tmp/check.log" 2>&1; then
    echo 'verification falsely passed with missing commands' >&2; exit 1
fi
grep -q 'required command(s) or build artefact(s) missing' "$tmp/check.log"
# Managed launcher migration and generation must preserve disabled choices.
section "launcher shortcuts"
export XDG_CONFIG_HOME="$tmp/config"
mkdir -p "$XDG_CONFIG_HOME/hypr"
cat > "$XDG_CONFIG_HOME/hypr/shortcuts.lua" <<'OLD'
-- MINIMAL-MANAGED-SHORTCUTS
hl.bind("SUPER + A", hl.dsp.global("minimal:launcher"))
bind("SUPER + V", "keep-clipboard")
bind("SUPER + comma", "quickshell ipc call settings open")
OLD
bash "$ROOT/scripts/shortcutctl.sh" migrate
grep -Fxq 'bind("SUPER + A", paths.quote(paths.root .. "/build/minimal-native") .. " ctl toggle launcher")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
grep -Fxq 'bind("SUPER + V", "keep-clipboard")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
grep -Fxq 'bind("SUPER + comma", paths.script("qs-ipc.sh") .. " call settings open")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
bash "$ROOT/scripts/shortcutctl.sh" apply '' false true false >/dev/null
grep -Fxq 'pcall(hl.unbind, "SUPER+A")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
grep -Fxq 'pcall(hl.unbind, "SUPER+comma")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
if grep -q 'hl.dsp.global("minimal:launcher")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"; then fail 'shortcuts.lua still binds the old minimal:launcher global'; fi
bash "$ROOT/scripts/shortcutctl.sh" migrate
[[ $(grep -Fc 'pcall(hl.unbind, "SUPER+A")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua") == 1 ]]
section "lock shortcut"
# Super+L is the only lock binding and nothing else claims L.
[[ $(grep -Eic '"[^"]*\+ (ALT \+ )?l"' "$ROOT/hypr/keybinds.lua") == 1 ]]
grep -Fq 'hl.bind(mainMod .. " + L", hl.dsp.exec_cmd(minimal_lock))' "$ROOT/hypr/keybinds.lua"
bash "$ROOT/scripts/shortcutctl.sh" apply '' >/dev/null
grep -Fq 'bind("SUPER + L", paths.quote(paths.root .. "/scripts/lock.sh"))' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
# Quickshell IPC must name the checkout: the shell is started with
# `quickshell -p <checkout>`, so plain `quickshell ipc` finds no instance.
[[ -x "$ROOT/scripts/qs-ipc.sh" ]]
grep -Fq 'quickshell -p "$root" ipc' "$ROOT/scripts/qs-ipc.sh"
grep -Fq 'paths.script("qs-ipc.sh") .. " call settings open"' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
# The one allowed mention is shortcutctl.sh's migration, which rewrites old
# "quickshell ipc call" bindings into the qs-ipc.sh form.
stray_ipc=$(grep -Rs 'quickshell ipc call' "$ROOT/hypr" "$ROOT/scripts" \
    | grep -v '^[^:]*scripts/shortcutctl.sh:.*sed -i ' || true)
[[ -z $stray_ipc ]] || fail "hypr/ or scripts/ still call quickshell ipc directly: $stray_ipc"
# Validate default registrations, managed overrides and per-bind error
# isolation with the actual Lua module and a fake Hyprland API.
lua_bin=""
for candidate in lua lua5.4 lua5.3 luajit; do
    if command -v "$candidate" >/dev/null 2>&1; then lua_bin=$candidate; break; fi
done
if [[ -n $lua_bin ]]; then
    "$lua_bin" "$ROOT/tests/keybind-tests.lua" "$ROOT"
    "$lua_bin" "$ROOT/tests/keybind-tests.lua" "$ROOT" "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
    "$lua_bin" "$ROOT/tests/keybind-tests.lua" "$ROOT" \
        "$XDG_CONFIG_HOME/hypr/shortcuts.lua" simulate-bind-error
    # A shortcut switched off in Settings really goes away...
    bash "$ROOT/scripts/shortcutctl.sh" apply '' false true >/dev/null
    "$lua_bin" "$ROOT/tests/keybind-tests.lua" "$ROOT" \
        "$XDG_CONFIG_HOME/hypr/shortcuts.lua" simulate-disabled
    # ...and switching it back on binds Super+A to the launcher again.
    bash "$ROOT/scripts/shortcutctl.sh" apply '' true true >/dev/null
    grep -Fxq 'bind("SUPER + A", paths.quote(paths.root .. "/build/minimal-native") .. " ctl toggle launcher")' \
        "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
    "$lua_bin" "$ROOT/tests/keybind-tests.lua" "$ROOT" "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
    "$lua_bin" "$ROOT/tests/env-path-tests.lua" "$ROOT"
    "$lua_bin" "$ROOT/tests/hyprland-events-tests.lua" "$ROOT"
else
    skip "Lua not installed: keybinding execution tests"
fi
# The shortcut targets a registered IPC method and the full-screen power menu,
# which Hyprland blurs through its own layer namespace.
grep -Fq 'target: "session-page"' "$ROOT/core/ShellActions.qml"
grep -Fq 'root.sessionToggleRequested()' "$ROOT/core/ShellActions.qml"
# The toggle handler must really open and close the overlay.
awk '/function onSessionToggleRequested\(\)/,/^        }$/' "$ROOT/panels/PowerOverlay.qml" > "$tmp/power-toggle"
grep -Fq 'overlay.hide()' "$tmp/power-toggle"
grep -Fq 'overlay.show()' "$tmp/power-toggle"
grep -Fq 'WlrLayershell.namespace: "minimal:power"' "$ROOT/panels/PowerOverlay.qml"
# ...and the layer rule that matches its namespace must enable blur.
awk '/namespace = "\^\(minimal:power\)\$"/,/^}\)$/' "$ROOT/hypr/rules.lua" > "$tmp/power-rule"
grep -Eq '^ *blur *= *true,' "$tmp/power-rule"
grep -Fq 'source: Qt.resolvedUrl("panels/PowerOverlay.qml")' "$ROOT/shell.qml"

if grep -q 'ALT + L' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"; then fail 'shortcuts.lua still lists ALT + L'; fi
printf '%s\n' '-- MINIMAL-MANAGED-SHORTCUTS' 'bind("SUPER + ALT + L", paths.quote(paths.root .. "/scripts/lock.sh"))' > "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
bash "$ROOT/scripts/shortcutctl.sh" migrate
grep -Fxq 'bind("SUPER + L", paths.quote(paths.root .. "/scripts/lock.sh"))' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
printf '%s\n' '-- MINIMAL-MANAGED-SHORTCUTS' 'pcall(hl.unbind, "SUPER+ALT+L")' > "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
bash "$ROOT/scripts/shortcutctl.sh" migrate
grep -Fxq 'pcall(hl.unbind, "SUPER+L")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
# Generated capture keys move from qs-ipc to minimal-native ctl's fast path.
printf '%s\n' '-- MINIMAL-MANAGED-SHORTCUTS' \
    'bind("SUPER + SHIFT + S", paths.script("qs-ipc.sh") .. " call capture screenshot region copy")' \
    'bind("SUPER + SHIFT + R", paths.script("qs-ipc.sh") .. " call capture record region")' \
    > "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
bash "$ROOT/scripts/shortcutctl.sh" migrate
grep -Fxq 'bind("SUPER + SHIFT + S", paths.quote(paths.root .. "/build/minimal-native") .. " ctl capture region copy")' \
    "$XDG_CONFIG_HOME/hypr/shortcuts.lua" || fail "region shortcut not migrated"
grep -Fxq 'bind("SUPER + SHIFT + R", paths.quote(paths.root .. "/build/minimal-native") .. " ctl capture record")' \
    "$XDG_CONFIG_HOME/hypr/shortcuts.lua" || fail "recording shortcut not migrated"

# Older generated files omitted disabled actions rather than unbinding them.
section "legacy shortcuts"
printf '%s\n' '-- MINIMAL-MANAGED-SHORTCUTS' 'bind("SUPER + V", "keep-clipboard")' > "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
bash "$ROOT/scripts/shortcutctl.sh" migrate
bash "$ROOT/scripts/shortcutctl.sh" migrate
[[ $(grep -Fc 'pcall(hl.unbind, "SUPER+A")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua") == 1 ]]
bash "$ROOT/scripts/shortcutctl.sh" apply '' true >/dev/null
grep -Fxq 'bind("SUPER + A", paths.quote(paths.root .. "/build/minimal-native") .. " ctl toggle launcher")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
printf 'user-owned configuration\n' > "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
bash "$ROOT/scripts/shortcutctl.sh" migrate
grep -Fxq 'user-owned configuration' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
# A shortcut switched off and back on in Settings must launch again: the
# unbind written below keybinds.lua used to outlive it, so Super+A stayed dead.
section "launcher shortcut survives a disable/enable"
bash "$ROOT/scripts/shortcutctl.sh" apply '' false true >/dev/null
grep -qxF 'pcall(hl.unbind, "SUPER+A")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
! grep -q '^bind("SUPER + A"' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
bash "$ROOT/scripts/shortcutctl.sh" apply '' true true >/dev/null
grep -qxF 'bind("SUPER + A", paths.quote(paths.root .. "/build/minimal-native") .. " ctl toggle launcher")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
! grep -qxF 'pcall(hl.unbind, "SUPER+A")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
# Two shortcuts switched off and back on must both bind again, not only the
# first one.
bash "$ROOT/scripts/shortcutctl.sh" apply '' false false true >/dev/null
bash "$ROOT/scripts/shortcutctl.sh" apply '' true true true >/dev/null
grep -qxF 'bind("SUPER + A", paths.quote(paths.root .. "/build/minimal-native") .. " ctl toggle launcher")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
grep -qxF 'bind("SUPER + V", paths.quote(paths.root .. "/build/minimal-native") .. " ctl toggle clipboard")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
! grep -qxF 'pcall(hl.unbind, "SUPER+A")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
! grep -qxF 'pcall(hl.unbind, "SUPER+V")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
# No generated unbind may outlive a bind of the same combo in this file.
[[ $(sed -n 's/^bind("\([^"]*\)", .*/\1/p' "$XDG_CONFIG_HOME/hypr/shortcuts.lua" \
    | tr ' ' '+' | while read -r combo; do
        grep -qxF "pcall(hl.unbind, \"$combo\")" "$XDG_CONFIG_HOME/hypr/shortcuts.lua" && echo "$combo"
    done | wc -l) == 0 ]] || fail 'an unbind outlives the bind of the same combo'
# The released bug: toggling the launcher off and on left an unbind below its
# own bind, so Super+A launched nothing even though the bind looked present.
section "launcher shortcut with a stale unbind"
printf '%s\n' '-- MINIMAL-MANAGED-SHORTCUTS' \
    'bind("SUPER + A", paths.quote(paths.root .. "/build/minimal-native") .. " ctl toggle launcher")' \
    'pcall(hl.unbind, "SUPER+A")' > "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
bash "$ROOT/scripts/shortcutctl.sh" migrate
! grep -q '^pcall(hl.unbind, "SUPER+A")$' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
grep -qxF 'bind("SUPER + A", paths.quote(paths.root .. "/build/minimal-native") .. " ctl toggle launcher")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
# A file written by the old helper (no UNBOUND marker, plist comments) is
# migrated once: the dead launcher unbind goes, the file keeps its binds.
section "launcher shortcut migrated from an old helper"
printf '%s\n' '-- MINIMAL-MANAGED-SHORTCUTS' 'pcall(hl.unbind, "SUPER+A")' 'pcall(hl.unbind, "SUPER+V")' '// plist: SUPER+V' \
    > "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
bash "$ROOT/scripts/shortcutctl.sh" migrate
! grep -q '^pcall(hl.unbind, "SUPER+A")$' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
! grep -q 'plist:' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
grep -qxF 'bind("SUPER + A", paths.quote(paths.root .. "/build/minimal-native") .. " ctl toggle launcher")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
grep -Eq -- '^-- MINIMAL-MANAGED-UNBOUND( .*)? SUPER\+V( |$)' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
bash "$ROOT/scripts/shortcutctl.sh" apply '' true true >/dev/null
# SUPER+V is re-enabled, so its old unbind must not outlive it either.
! grep -q '^pcall(hl.unbind, "SUPER+V")$' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"
grep -Fxq 'bind("SUPER + V", paths.quote(paths.root .. "/build/minimal-native") .. " ctl toggle clipboard")' "$XDG_CONFIG_HOME/hypr/shortcuts.lua"

# Guard the single Rofi path, background cache watcher and rounded thumbnail masks.
section "rofi and picker"
# Desktop cache freshness is checked from a watcher-maintained stamp, never by
# walking installed apps on the Super+A launch path.
grep -Fq 'drun-use-desktop-cache:      true;' "$ROOT/rofi/launcher.rasi"
grep -Fq '"rofi", "-no-config", "-show", "drun"' "$ROOT/native/minimal-ctl.c"
grep -Fq 'rofi-drun-desktop.cache.dirty' "$ROOT/native/minimal-ctl.c" || \
    grep -Fq '"%s.dirty", cache_path' "$ROOT/native/minimal-ctl.c"
if grep -Eq '\b(opendir|readdir|fstatat)\b' "$ROOT/native/minimal-ctl.c"; then
    fail 'launcher hot path must not enumerate application directories'
fi
grep -Fq '"/build/minimal-native", "watch"' "$ROOT/shell.qml"
grep -Fq '"watch" => watch::watch()' "$ROOT/native/src/main.rs"
grep -Fq 'is_desktop_entry' "$ROOT/native/src/rofi_cache_watch.rs"
# Keep the clipboard on the top-right with a negative screen-coordinate
# offset: positive x moves it beyond the edge in Rofi's Wayland backend.
# These checks do not replace real compositor/monitor placement tests.
grep -Eq '^    location:[[:space:]]+north east;' "$ROOT/rofi/clipboard.rasi"
grep -Eq '^    anchor:[[:space:]]+north east;' "$ROOT/rofi/clipboard.rasi"
grep -Eq '^    x-offset:[[:space:]]+-32px;' "$ROOT/rofi/clipboard.rasi"
grep -Eq '^    y-offset:[[:space:]]+36px;' "$ROOT/rofi/clipboard.rasi"
if grep -q 'minimal:launcher\|SUPER + SHIFT + A' "$ROOT/hypr/keybinds.lua"; then fail 'keybinds.lua still binds minimal:launcher or SUPER + SHIFT + A'; fi
# OCR must not wipe the clipboard when the selection is cancelled or no text
# is found: both paths go through `capturectl.sh ocr`, tested above.
ocr_bind=$(grep -F '" + SHIFT + O"' "$ROOT/hypr/keybinds.lua")
[[ $ocr_bind == *'area("ocr")'* ]] \
    || fail 'OCR binding bypasses capturectl ocr'

# Every picker layout shares the quarter-resolution blurred backdrop, and
# the gallery layout keeps its real mirror reflection and date pill.
grep -q '^ *Backdrop {' "$ROOT/picker/layouts/shell-floating.qml"
if grep -q 'sans-serif' "$ROOT/picker/layouts/shell-floating.qml"; then fail "picker layout floating falls back to sans-serif"; fi
grep -q 'width: Math.round(width / 4)\|lowWidth: Math.max(96, Math.round(width / 4))' "$ROOT/picker/theme/Backdrop.qml"
grep -Fq 'sourceSize: Qt.size(root.lowWidth, root.lowHeight)' "$ROOT/picker/theme/Backdrop.qml"
gallery="$ROOT/picker/layouts/shell-floating.qml"
grep -Fq 'fragmentShader: "card.frag.qsb"' "$gallery"
[[ -s "$ROOT/picker/layouts/card.frag.qsb" ]] || fail "missing picker card shader"
grep -Fq 'uv.y = 1.0 - uv.y' "$ROOT/picker/layouts/card.frag"
grep -Fq 'mirror: 1' "$gallery"
grep -Fq 'active: main.unit > 0 && card.fileName.length > 0' "$gallery"
grep -Fq 'ManagedImages.url(Zn.thumbDir + "/" + thumbnailFileName, Zn.thumbRevision)' "$gallery"
grep -Fq 'root.visible ? ManagedImages.url(' "$ROOT/panels/AppLauncher.qml"
grep -Fq 'ManagedImages.url(root.icons[row.clipRow.id], 0)' "$ROOT/panels/ClipboardPanel.qml"
[[ $(grep -Fc 'source: cardImage' "$gallery") -eq 2 ]] || fail "card and mirror must share the thumbnail"
grep -Fq 'visible: !contentRoot.shaders || texture.status === ShaderEffect.Error' "$gallery"
if grep -Eq 'layer.enabled:|OpacityMask' "$gallery"; then fail "card masks must not allocate offscreen layers"; fi
grep -q 'Qt.formatDateTime(clock.date, "dddd").toUpperCase()' "$ROOT/picker/layouts/shell-floating.qml"
# The picker lives in the desktop shell: a layout that quits, or reads its
# config relative to the Quickshell root, would take the shell down or read
# the wrong file once hosted there.
if grep -q 'Qt.quit()\|Quickshell.shellPath' "$ROOT/picker/layouts/shell-floating.qml"; then
    fail "picker layout floating quits or reads its config from the Quickshell root"
fi
grep -q 'Zn.close()' "$ROOT/picker/layouts/shell-floating.qml"
grep -Fq 'source: Qt.resolvedUrl("picker/PickerHost.qml")' "$ROOT/shell.qml"
grep -q 'active: root.open$' "$ROOT/picker/PickerHost.qml"
grep -q 'target: "picker"' "$ROOT/core/ShellActions.qml"
if grep -q 'toggle", "picker"' "$ROOT/core/ShellActions.qml" "$ROOT/panels/DashboardQuickStrip.qml"; then
    fail "the shell still starts a second picker process"
fi
# minimal-native ctl hands Super+W to the shell's socket, and only starts the
# standalone picker when nothing (or a stale or foreign file) answers there.
cat > "$tmp/ctl_wrapper.c" <<'CW'
#include <stdlib.h>
extern int ctl_main(int argc, char **argv);
int main(int argc, char **argv) { return ctl_main(argc, argv); }
CW
gcc -Wall -Wextra -Werror "$ROOT/native/minimal-ctl.c" "$tmp/ctl_wrapper.c" -o "$tmp/minimal-native-ctl-real"
pick_rt="$tmp/picker-rt"
mkdir -p "$pick_rt"
chmod 700 "$pick_rt"
python3 - "$tmp/minimal-native-ctl-real" "$pick_rt" <<'PY'
import os, socket, subprocess, sys
ctl, rt = sys.argv[1], sys.argv[2]
sock = os.path.join(rt, "minimal-shell.sock")
env = dict(os.environ, XDG_RUNTIME_DIR=rt, MINIMAL_ROOT=os.path.join(rt, "no-root"))
server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
server.bind(sock)
server.listen(1)
def toggle():
    # The forked fallback child keeps stderr open, so this also collects
    # its "picker missing" report (there is no picker under no-root).
    result = subprocess.run([ctl, "toggle", "picker"], env=env,
                            capture_output=True, timeout=5)
    assert result.returncode == 0, result
    return b"picker missing" in result.stderr
assert not toggle(), "the shell socket was ignored"
conn, _ = server.accept()
conn.settimeout(2)
assert conn.recv(64) == b"picker toggle\n"
conn.close()
server.close()
# Stale socket: nothing listens, so the standalone picker starts instead.
assert toggle(), "no fallback for a stale socket"
os.unlink(sock)
# A regular file is never a shell socket.
open(sock, "w").close()
assert toggle(), "no fallback for a non-socket"
os.unlink(sock)
assert toggle(), "no fallback without a socket"
PY

# Exercise the actual QML history/queue JavaScript without a compositor.
section "notification JavaScript"
# The daemon creates notify-state.json after the shell starts; a watcher that
# opened before creation must retry instead of staying empty forever.
grep -Fq 'stateRetryTimer.restart()' "$ROOT/services/NotificationBridge.qml"
# The native engine owns expiry and publishes the countdown ring at up to 4 Hz
# (1 Hz with reduced motion); a separate wall clock could drift from expiry.
grep -Fq 'const COUNTDOWN_PUBLISH_MS: u64 = 250;' "$ROOT/native/src/notify.rs"
grep -Fq 'const REDUCED_COUNTDOWN_PUBLISH_MS: u64 = 1000;' "$ROOT/native/src/notify.rs"
grep -Fq 'readonly property real shownRemaining: remaining' "$ROOT/island/NotifyCard.qml"
if grep -Eq 'countdownSince|countdownInterval|Date\.now\(' "$ROOT/island/NotifyCard.qml"; then
    fail "notification countdown must use the native engine clock"
fi
# Only an actual notification card should pause its own timer; the Island head
# and empty stack area must not hold every notification open.
grep -Fq 'function setHoverHeld(hovered: bool)' "$ROOT/island/NotifyCard.qml"
grep -Fq 'onHoveredChanged: root.setHoverHeld(hovered)' "$ROOT/island/NotifyCard.qml"
grep -Fq 'source == "hover" || source.starts_with("hover:")' "$ROOT/native/src/notify.rs"
if grep -Fq 'NotificationBridge.hold("hover")' "$ROOT/island/NotifyStack.qml"; then
    fail "hovering the notification stack must not pause every card"
fi
grep -Fq 'onTriggered: stateFile.reload()' "$ROOT/services/NotificationBridge.qml"
# A missing native socket during startup should retry quickly; new full-state
# syncs supersede queued hover traffic and backoff, without a per-event process storm.
grep -Fq 'property int retryDelay: 100' "$ROOT/services/NotificationBridge.qml"
grep -Fq 'root.pending.unshift(request)' "$ROOT/services/NotificationBridge.qml"
grep -Fq 'root.scheduleCommandRetry()' "$ROOT/services/NotificationBridge.qml"
# Keep one notifyctl process for the event stream; the native protocol test
# exercises multiple commands/replies over stdin/stdout.
grep -Fq 'command: [root.clientBinary, "notifyctl", "--stream"]' \
    "$ROOT/services/NotificationBridge.qml"
grep -Fq 'stdinEnabled: true' "$ROOT/services/NotificationBridge.qml"
grep -Fq 'stdout: SplitParser {' "$ROOT/services/NotificationBridge.qml"
grep -Fq 'commandProcess.write(root.currentRequest.cmd + "\t"' \
    "$ROOT/services/NotificationBridge.qml"
grep -Fq 'root.scheduleClientRestart()' "$ROOT/services/NotificationBridge.qml"
# Auto hide leaves no resting Island, so popups must be free-floating: no
# leftover pill, no drip connector, and no phantom input region on top.
section "detached notification cards"
grep -Fq 'readonly property bool notificationDetached: Config.island.autoHide' \
    "$ROOT/island/IslandController.qml"
grep -Fq 'notificationContentHeight: notificationTopInset' \
    "$ROOT/island/IslandController.qml"
grep -Fq 'readonly property bool detached: Config.island.autoHide' \
    "$ROOT/island/NotifyStack.qml"
grep -Fq 'visible: !root.detached' "$ROOT/island/NotifyStack.qml"
grep -Fq 'property bool detached: false' "$ROOT/island/NotifyCard.qml"
grep -Fq 'visible: !root.detached && root.morph > 0 && root.morph < 0.62' \
    "$ROOT/island/NotifyCard.qml"
grep -Fq 'window.notificationInput && !islandController.notificationDetached' \
    "$ROOT/island/Island.qml"

section "Island wheel scrolling"
for file in panels/SettingsPage.qml panels/ControlCenter.qml panels/DisplayScaleControl.qml \
    panels/NotificationCenter.qml panels/WeatherPage.qml; do
    grep -Fq 'WheelScrollHandler' "$ROOT/$file" || fail "$file has no mouse-wheel scrolling"
done
grep -Fq 'WheelScrollHandler 1.0 WheelScrollHandler.qml' "$ROOT/components/qmldir"

section "display projection and mirror editability"
grep -Fq 'function mirrorReference(value)' "$ROOT/panels/DisplayModel.js"
grep -Fq 'This display is mirroring' "$ROOT/panels/DisplayScaleControl.qml"
grep -Fq 'Projection options' "$ROOT/panels/DisplaySpecialControl.qml"
grep -Fq 'root.display?.mirrored' "$ROOT/panels/DisplayScaleControl.qml"

# The projection cards are the primary control, not decoration: they preview
# Extend/Duplicate/Disable when tapped, and they live in the Displays section
# rather than behind Advanced.
grep -Fq 'function applyProjection(kind: string)' "$ROOT/panels/DisplaySpecialControl.qml"
grep -Fq 'signal activated()' "$ROOT/panels/DisplaySpecialControl.qml"
grep -Fq 'enabled: choice.available' "$ROOT/panels/DisplaySpecialControl.qml"
grep -Fq 'text: "Duplicate on "' "$ROOT/panels/DisplaySpecialControl.qml"
grep -Fq 'source: "SettingsDisplays.qml"' "$ROOT/panels/SettingsPage.qml"
python3 - "$ROOT/panels/SettingsDisplays.qml" <<'PY'
import sys
text = open(sys.argv[1]).read()
projection = text.index("DisplaySpecialControl {")
advanced = text.index('summary: "Exact position')
assert projection < advanced, "projection choices must be outside Advanced"
PY

section "calendar week placement"
grep -Fq 'text: "Week " + root.isoWeek(root.selectedDate)' \
    "$ROOT/panels/CalendarPage.qml"
if grep -Fq '" · Day "' "$ROOT/panels/CalendarPage.qml"; then
    fail "the week/day footnote must not sit under the calendar facts"
fi

section "notification presentation outranks capture feedback"
python3 - "$ROOT/island/IslandController.qml" "$ROOT/island/Island.qml" <<'PY'
import re
import sys

controller = open(sys.argv[1]).read()
island = open(sys.argv[2]).read()


def priority(state):
    match = re.search(r"if \(state === %s\)\s*\n\s*return (\d+)" % state, controller)
    assert match, f"missing {state} priority"
    return int(match.group(1))


assert priority("screenshot") < priority("notification"), (
    "a screenshot confirmation must not replace a real notification")
assert "const waiting = NotificationService.current" in island, (
    "notification presentation must not wait for the native bridge to be active")
assert "if (!presentationTarget || !NotificationBridge.active)" not in island
PY

section "shared empty-media artwork"
grep -Fq 'MediaEmptyArtwork' "$ROOT/panels/DashboardMediaCard.qml"
grep -Fq 'MediaEmptyArtwork' "$ROOT/panels/MediaPage.qml"
grep -Fq 'MediaEmptyArtwork 1.0 MediaEmptyArtwork.qml' "$ROOT/components/qmldir"

section "Island page load recovery"
grep -Fq 'root.isWarm("overview") || (root.active && root.overviewOpen)' \
    "$ROOT/island/IslandExpanded.qml"
grep -Fq 'loadingState.currentLoader.status === Loader.Error' "$ROOT/island/IslandExpanded.qml"
grep -Fq 'pageLoader.status === Loader.Error' "$ROOT/panels/InsightCenter.qml"
grep -Fq 'host.loadFailed = true' "$ROOT/island/IslandHost.qml"
grep -Fq 'host.retrySurface()' "$ROOT/island/IslandHost.qml"
grep -Fq 'implicitWidth: recoveryCard.width' "$ROOT/island/IslandHost.qml"
grep -Fq 'implicitHeight: recoveryCard.height' "$ROOT/island/IslandHost.qml"
grep -Fq 'root.retryCurrentPage()' "$ROOT/island/IslandExpanded.qml"

# A hotplugged output must trigger a wallpaper repaint. HyprlandService
# emits topologyChanged on monitor add/remove/reload, and WallpaperService
# listens to it and calls repaint() directly — no separate process needed.
section "hotplug wallpaper repaint"
grep -Fq 'onTopologyChanged' "$ROOT/services/WallpaperService.qml"
grep -Fq 'root.repaint()' "$ROOT/services/WallpaperService.qml"
grep -Fq '"repaint" => wallpaper::repaint()' "$ROOT/native/src/main.rs"
grep -Fq 'fn connected_outputs()' "$ROOT/native/src/wallpaper.rs"
grep -Fq 'outputs.join(",")' "$ROOT/native/src/wallpaper.rs"
if command -v node >/dev/null 2>&1; then
ROOT="$ROOT" node <<'JS'
const fs = require('fs'), vm = require('vm'), assert = require('assert');
// A single step recycles only the far edge, including across the wrap.
const carousel = {};
vm.createContext(carousel);
vm.runInContext(fs.readFileSync(process.env.ROOT + '/picker/layouts/Carousel.js', 'utf8'), carousel);
for (const count of [0,1,2,3,4,5,6,7,8,9,999,10000]) {
  for (const pos of [-count-1,-1,0,1,count-1,count,count+1]) {
    const cards = carousel.windowFor(pos, count);
    assert.equal(cards.length, Math.min(7, count));
    assert.equal(new Set(cards.map(c => c.row)).size, cards.length);
    if (!count) continue;
    const next = carousel.windowFor(pos+1, count);
    for (const [slot, card] of cards.entries()) {
      assert(Math.abs(card.offset) <= 3);
      assert.equal(card.row, ((pos + card.offset) % count + count) % count);
      if (count >= 7 && card.offset > -3) assert.equal(next[slot].row, card.row);
    }
  }
}
// Rofi/Wayland's northeast placement uses screenWidth - menuWidth + xOffset
// (equivalently, a right layer-shell margin of -xOffset). Check that the
// configured panel remains inside common screen widths; this is not a live
// compositor test and very narrow displays can still be smaller than the panel.
const clipTheme = fs.readFileSync(process.env.ROOT + '/rofi/clipboard.rasi', 'utf8');
const clipWindow = clipTheme.match(/window\s*\{([\s\S]*?)\n\}/)[1];
const clipWidth = Number(clipWindow.match(/\bwidth:\s*(\d+)px/)[1]);
const clipOffset = Number(clipWindow.match(/\bx-offset:\s*(-?\d+)px/)[1]);
for (const screenWidth of [1280, 1366, 1920, 2560]) {
  const left = screenWidth - clipWidth + clipOffset;
  assert(left >= 0 && left + clipWidth <= screenWidth, 'clipboard is clipped');
  assert.equal(screenWidth - (left + clipWidth), 32, 'clipboard right inset');
}
function methods(path, begin, end) {
  const text = fs.readFileSync(process.env.ROOT + path, 'utf8');
  const start = text.indexOf(begin), stop = text.indexOf(end, start);
  assert(start >= 0 && stop > start);
  return text.slice(start, stop)
    .replace(/function (\w+)\(([^)]*)\): (?:void|var|bool|string|int|real)/g, 'function $1($2)')
    .replace(/(\w+): (?:int|double|real|string|bool|var|Notification)/g, '$1');
}
// Resolve the current file before requesting any thumbnails. A late
// index result must leave a manual selection alone.
const galleryPath = '/picker/layouts/shell-floating.qml';
const gallerySource = fs.readFileSync(process.env.ROOT + galleryPath, 'utf8');
const gallery = {position: 0, fileCount: 12, didInitialSync: false, selectionReady: false,
  activeWallpaperFile: {text: () => '/index/Sun #1.jpg\n'},
  folderModel: {indexOf(url) { assert.equal(url, 'file:///index/Sun%20%231.jpg'); return 8; }},
  Carousel: carousel};
vm.createContext(gallery);
vm.runInContext(methods(galleryPath, 'function syncSelection()', 'function activateCurrent()'), gallery);
const galleryCards = gallerySource.match(/readonly property var cards: (.+)/)[1];
gallery.syncSelection();
assert.equal(vm.runInContext(galleryCards, gallery).length, 0);
gallery.selectionReady = true;
gallery.syncSelection();
const firstWindow = vm.runInContext(galleryCards, gallery);
assert.equal(firstWindow.length, 7);
assert.equal(firstWindow.find(c => !c.offset).row, 8, 'picker first shows the current wallpaper');
gallery.position = 0;
gallery.didInitialSync = false;
gallery.step(1);
gallery.syncSelection();
assert.equal(gallery.position, 1, 'manual navigation wins a race with initial selection');
gallery.didInitialSync = false;
gallery.position = 0;
gallery.folderModel.indexOf = () => -1;
gallery.syncSelection();
assert(gallery.didInitialSync && gallery.position === 0, 'deleted file falls back to the first item');
// A hidden selector should neither inspect the workspace nor retain titles
// from the last capture. The chosen geometry survives for the capture helper.
const regionSource = fs.readFileSync(process.env.ROOT + '/panels/RegionSelect.qml', 'utf8');
const windowList = regionSource.match(/readonly property var windows: ([\s\S]*?)\n    readonly property/)[1];
assert.equal(vm.runInNewContext(windowList, {active:false}).length, 0);
const capturePath = '/services/CaptureService.qml';
const captureSource = fs.readFileSync(process.env.ROOT + capturePath, 'utf8');
const selectionHandler = captureSource.match(/onSelectingChanged: (.+)/)[1];
const selectorNeeded = captureSource.match(/readonly property bool selectorNeeded: ([^\n]+(?:\n\s+\|\|[^\n]+)*)/)[1];
const selector = {HyprlandService:{toplevels:[{title:'Test window',
  lastIpcObject:{at:[0,0],size:[320,180],workspace:{id:1}}}]}, selecting:false,
  screenshotDelay:{running:false}, recordingDelay:{running:false}, toolDelay:{running:false},
  selectionTimeout:{restart(){},stop(){}}, afterSelection:{restart(){}}, selectionTitle:'Test'};
vm.createContext(selector);
vm.runInContext(methods(capturePath, 'function beginSelection(', 'function refreshAvailability('), selector);
assert.equal(vm.runInContext(selectorNeeded, selector), false);
for (const [timer, mode] of [['screenshotDelay','pendingScreenshotMode'], ['recordingDelay','pendingRecordingMode']]) {
  selector[timer].running = true;
  selector[mode] = 'monitor';
  assert.equal(vm.runInContext(selectorNeeded, selector), false);
  selector[mode] = 'region';
  assert.equal(vm.runInContext(selectorNeeded, selector), true, 'prepare the overlay before selection starts');
  selector[timer].running = false;
}
selector.toolDelay.running = true;
assert.equal(vm.runInContext(selectorNeeded, selector), true);
selector.toolDelay.running = false;
selector.beginSelection('record');
assert.equal(vm.runInContext(selectorNeeded, selector), true);
vm.runInContext(selectionHandler, selector);
assert.equal(selector.selectionWindows.length, 1);
selector.finishSelection('-320,0 320x180');
assert.equal(vm.runInContext(selectorNeeded, selector), false);
vm.runInContext(selectionHandler, selector);
assert.equal(selector.selectionWindows.length, 0);
assert.equal(selector.selectionGeometry, '-320,0 320x180');
selector.beginSelection('record');
selector.cancelSelection();
assert.equal(vm.runInContext(selectorNeeded, selector), false);
vm.runInContext(selectionHandler, selector);
assert.equal(selector.selectionWindows.length, 0);
const wheel = {scrollArea:{contentY:100, contentHeight:800, height:200}, stepSize:48};
vm.createContext(wheel);
vm.runInContext(methods('/components/WheelScrollHandler.qml', 'function applyScroll(', 'onWheel:'), wheel);
assert.equal(wheel.applyScroll(0, 120), true);
assert.equal(wheel.scrollArea.contentY, 52, 'one wheel notch scrolls the content up');
assert.equal(wheel.applyScroll(-30, 0), true);
assert.equal(wheel.scrollArea.contentY, 82, 'pixel deltas are used for touchpads');
wheel.scrollArea.contentY = 0;
assert.equal(wheel.applyScroll(0, 120), false, 'wheel events propagate at the top edge');
wheel.scrollArea.contentY = 600;
assert.equal(wheel.applyScroll(0, -120), false, 'wheel events propagate at the bottom edge');
wheel.scrollArea.originY = -80;
wheel.scrollArea.contentY = -60;
assert.equal(wheel.applyScroll(0, 120), true);
assert.equal(wheel.scrollArea.contentY, -80, 'a shifted list can reach its actual first row');
wheel.scrollArea.contentY = 510;
wheel.applyScroll(0, -120);
assert.equal(wheel.scrollArea.contentY, 520, 'a shifted list stops at its actual last row');
let saved = '';
const now = Date.now();
const ctx = { history: [], unread: 0, current: null, historyLoaded: false,
  Config: {notifications: {historyLimit: 50}},
  historyFile: {text: () => JSON.stringify({version: 1, unread: 1, history: [
    {id: 9, timestamp: now, active: true, image:'image://qsimage/6/1'},
    {id: 8, timestamp: now - 1, active: false, image:'file:///tmp/preview.png'}
  ]}), setText: text => { saved = text; }}, console };
vm.createContext(ctx);
vm.runInContext(methods('/services/NotificationService.qml', 'function markAllRead()', 'function queueExactFocus('), ctx);
ctx.loadHistory();
assert.equal(ctx.history[0].image, '', 'restored images must not refer to expired handles');
assert.equal(ctx.history[1].image, 'file:///tmp/preview.png');
assert.equal(ctx.serializeEntry({image:'image://qsimage/1/1'}).image, '');
assert.equal(ctx.serializeEntry({active:true}).active, false);
assert.equal(ctx.unread, 1);
assert.equal(ctx.history[0].active, false);
assert.equal(ctx.history[0].popupEligible, false);
ctx.markAllRead();
assert.equal(ctx.unread, 0);
assert.equal(JSON.parse(saved).unread, 0);
assert.equal(JSON.parse(saved).history[0].unread, false);
const deferred = [];
const updates = {history:[], current:null, unread:0, pendingUpdates:{}, updateScheduled:false,
  doNotDisturb:false, NotificationUrgency:{Critical:2},
  Config:{notifications:{allowCriticalAlerts:true,showPopups:true,historyLimit:50}},
  HyprlandService:{identityProvenance:()=>null},
  SoundService:{heard:[], notificationArrived(critical, hints){this.heard.push([critical, hints])}},
  persistHistory(){}, presentationRequested(){}, presentationDismissRequested(){},
  Qt:{callLater: fn => deferred.push(fn)}};
updates.root = updates; vm.createContext(updates);
vm.runInContext(methods('/services/NotificationService.qml', 'function plainText(', 'function markAllRead()'), updates);
const signal = () => ({ handlers:[], connect(fn){this.handlers.push(fn)}, emit(){this.handlers.forEach(fn=>fn())} });
const notification = {id:1, summary:'Building', body:'Starting', urgency:1, actions:[],
  appName:'Build', appIcon:'', desktopEntry:'', image:'', closed:signal()};
for (const name of ['summaryChanged','bodyChanged','appNameChanged','appIconChanged',
  'desktopEntryChanged','imageChanged','urgencyChanged','actionsChanged']) notification[name]=signal();
notification.hints = {'suppress-sound': true};
updates.receive(notification);
// Each new notification asks SoundService once, with the sender's hints.
assert.equal(JSON.stringify(updates.SoundService.heard), JSON.stringify([[false, {'suppress-sound': true}]]));
const originalKey = updates.history[0].key, originalTime = updates.history[0].timestamp;
notification.summary='Complete'; notification.body='Success';
notification.summaryChanged.emit(); notification.bodyChanged.emit();
assert.equal(deferred.length, 1); deferred.shift()();
assert.equal(updates.history[0].title, 'Complete');
assert.equal(updates.history[0].key, originalKey);
assert(updates.history[0].timestamp > originalTime);
// History limits also apply to local cards and settings changes.
vm.runInContext(methods('/services/NotificationService.qml', 'function showCard(', 'function persistentImage('), updates);
vm.runInContext(methods('/services/NotificationService.qml', 'function setHistoryLimit(', 'Component.onCompleted:'), updates);
updates.SettingsStore = {setNotificationHistoryLimit:()=>true, resetNotifications(){}};
updates.preferencesChanged = () => {};
let released = 0;
notification.dismiss = () => { released++; notification.closed.emit(); };
updates.Config.notifications.historyLimit = 1;
updates.doNotDisturb = true;
updates.showCard('One', 'Local', 'Minimal', 1);
assert.equal(released, 1);
assert.equal(updates.current, null);
assert.equal(updates.history.length, 1);
updates.SoundService.heard = [];
updates.showClipboard('Copied “x”', '/tmp/thumb.png');
assert.equal(updates.history[0].image, '/tmp/thumb.png');
assert.equal(JSON.stringify(updates.SoundService.heard), '[[false,{"suppress-sound":true}]]');
const batch = n => Array.from({length:n}, (_,id)=>({id,active:true,unread:true,
  source:{dismiss(){released++}}}));
updates.history = batch(30);
updates.setHistoryLimit(20);
assert.equal(released, 11);
assert.equal(updates.unread, 20);
updates.history = batch(60);
updates.resetPreferences();
assert.equal(released, 21);
assert.equal(updates.history.length, 50);
// Expiry changes only live state. A queued replacement that arrives after
// expiry and a synchronous closed() must not rewrite the history file.
vm.runInContext(methods('/services/NotificationService.qml', 'function persistentImage(', 'function serializeEntry('), updates);
vm.runInContext(methods('/services/NotificationService.qml', 'function markClosed(', 'function visibleActions('), updates);
vm.runInContext(methods('/services/NotificationService.qml', 'function remove(', 'function requestTransientDismiss('), updates);
let writes = 0;
updates.persistHistory = () => { writes++; };
const live = {id:12, timestamp:456, active:true, source:{
  expire(){updates.markClosed(12,456)}, dismiss(){updates.markClosed(12,456); released++}
}};
updates.history = [live];
updates.current = live;
updates.scheduleSourceUpdate(12);
updates.expire(live);
const closedRows = updates.history;
deferred.shift()();
assert.strictEqual(updates.history, closedRows);
assert.equal(updates.history[0].source, null);
assert.equal(updates.current, null);
assert.equal(writes, 0);
updates.history = [live];
updates.remove({...live, timestamp:455});
assert.equal(released, 21, 'a stale dismissal must leave the replacement alone');
updates.remove(live);
assert.equal(released, 22);
assert.equal(updates.history.length, 0);
assert.equal(writes, 1);
// Notification clicks reach the app: loose identity matching, newest window.
const hypr = {toplevels: [], validAddress: a => /^0x[0-9a-f]+$/.test(String(a)), stableClientId: () => ''};
hypr.root = hypr; vm.createContext(hypr);
hypr.lastFocusAddress = "";
vm.runInContext(methods('/services/HyprlandService.qml', 'function focusMoved(', 'function refreshWindows('), hypr);
assert(hypr.focusMoved("1a"));
for (let i = 0; i < 60; ++i) assert(!hypr.focusMoved("1a"), 'title-only change requested a snapshot');
assert(hypr.focusMoved("2b") && hypr.focusMoved("1a"), 'focus switches must refresh');
assert(hypr.focusMoved("") && hypr.focusMoved("1a"), 'losing and regaining focus must refresh');
vm.runInContext(methods('/services/HyprlandService.qml', 'function identityKeys(', 'function snapshotToplevelForPid('), hypr);
const top = (address, cls, focus) => ({lastIpcObject: {address, class: cls, pid: 7, focusHistoryID: focus}});
const tops = [top('0x1', 'thunderbird', 3), top('0x2', 'google-chrome', 5), top('0x3', 'google-chrome', 1)];
assert.equal(hypr.identityProvenance('org.mozilla.Thunderbird.desktop', 'Thunderbird', tops).address, '0x1');
assert.equal(hypr.identityProvenance('', 'Google Chrome', tops).address, '0x3');
assert.equal(hypr.identityProvenance('', 'notify-send', tops), null);
const activations = [];
const notif = {pendingExactFocus: null, activations,
  HyprlandService: {hasValidExactProvenance: p => !!(p && p.exact),
    identityProvenance: (entry, name) => name === 'Open' ? {address: '0x9'} : null},
  DesktopEntries: {byId: id => id === 'closed-app' ? {noDisplay: false, execute() { activations.push('launch'); }} : null,
    heuristicLookup: () => null},
  requestTransientDismiss() { activations.push('dismiss'); }, activationCompleted() {},
  queueExactFocus(p) { activations.push('focus:' + p.address); }};
notif.root = notif; vm.createContext(notif);
vm.runInContext(methods('/services/NotificationService.qml', 'function desktopEntryFor(', 'function invokeAction('), notif);
const invoked = {identifier: 'default', invoke() { activations.push('action'); }};
assert(notif.activate({provenance: {exact: true, address: '0x5'}}));
assert(notif.activate({appName: 'Open', actions: [invoked]}));
assert(notif.activate({appName: 'Gone', actions: [invoked]}));
assert(notif.activate({appName: 'Closed', desktopEntry: 'closed-app.desktop', actions: []}));
assert(!notif.activate({appName: 'notify-send', actions: []}));
assert.deepStrictEqual(activations, ['dismiss', 'focus:0x5', 'action', 'dismiss', 'focus:0x9',
  'action', 'dismiss', 'launch', 'dismiss']);
assert(!notif.canActivate({appName: 'notify-send', actions: []}));
assert(notif.canActivate({appName: 'Closed', desktopEntry: 'closed-app'}));
const commandQueue = {pending:[], retryDelay:400, flushCount:0,
  retryTimer:{running:false, interval:0, stops:0, restarts:0,
    stop(){this.running=false; this.stops++}, restart(){this.running=true; this.restarts++}},
  flush(){this.flushCount++}};
commandQueue.root = commandQueue; vm.createContext(commandQueue);
vm.runInContext(methods('/services/NotificationBridge.qml', 'function enqueue(cmd:',
  'function flush()'), commandQueue);
commandQueue.enqueue('hold', {source:'hover:1'});
commandQueue.enqueue('release', {source:'hover:1'});
assert.equal(commandQueue.pending.length, 1, 'stale hover hold is coalesced');
assert.equal(commandQueue.pending[0].cmd, 'release');
commandQueue.enqueue('hold', {source:'hover:1'});
commandQueue.retryTimer.running = true;
commandQueue.retryTimer.interval = 1600;
commandQueue.enqueue('sync', {cards:[{id:9}]});
assert.equal(commandQueue.pending[0].cmd, 'sync', 'latest notification state jumps ahead of stale pointer traffic');
assert.equal(commandQueue.retryTimer.running, true, 'fresh state keeps the retry throttle active');
assert.equal(commandQueue.retryTimer.interval, 100, 'fresh state shortens a long retry delay');
assert.equal(commandQueue.retryTimer.stops, 0, 'new notifications do not bypass the retry throttle');
assert.equal(commandQueue.retryDelay, 100, 'a fresh sync restores the short retry');
vm.runInContext(methods('/services/NotificationBridge.qml', 'function scheduleCommandRetry()',
  'function commandFailed()'), commandQueue);
commandQueue.scheduleCommandRetry();
assert.equal(commandQueue.retryTimer.interval, 100, 'first daemon-start retry is short');
assert.equal(commandQueue.retryDelay, 200);
commandQueue.scheduleCommandRetry();
assert.equal(commandQueue.retryTimer.interval, 200);
for (let i = 0; i < 8; i++) commandQueue.scheduleCommandRetry();
assert.equal(commandQueue.retryDelay, 2000, 'daemon retries are bounded');
const bridge = {Config: {appearance: {reducedMotion: false}, island: {mediaWidth: 720}, notifications: {
  cardHeight: 74, cardGap: 8, timeout: 5000, criticalTimeout: 9000}},
  plain: x => x, enqueue: (cmd, payload) => { bridge.sent = payload; }};
bridge.root = bridge; vm.createContext(bridge);
vm.runInContext(methods('/services/NotificationBridge.qml', 'function sync(entries:', 'function hold('), bridge);
bridge.sync([{id: 2, timestamp: 2}, {id: 1, timestamp: 1}]);
assert.deepStrictEqual(Array.from(bridge.sent.cards, card => card.id), [1, 2]);
// notify-send -t is honoured (clamped); -1/0 and junk use the settings, and
// a critical alert can only be made to stay longer.
bridge.sync([{id: 1, timestamp: 1, expireTimeout: 3000}, {id: 2, timestamp: 2, expireTimeout: -1},
  {id: 3, timestamp: 3, expireTimeout: 0}, {id: 4, timestamp: 4, expireTimeout: 120000},
  {id: 5, timestamp: 5, expireTimeout: 200}, {id: 6, timestamp: 6, expireTimeout: 'x'},
  {id: 7, timestamp: 7, critical: true, expireTimeout: 2000},
  {id: 8, timestamp: 8, critical: true, expireTimeout: 12000}]);
assert.deepStrictEqual(Object.fromEntries(Array.from(bridge.sent.cards, card => [card.id, card.timeout])),
  {1: 3000, 2: 5000, 3: 5000, 4: 30000, 5: 1000, 6: 5000, 7: 9000, 8: 12000});
const calls = [];
const surface = {presentationTarget:true, notificationSurfaceHeld:false,
  NotificationBridge:{active:true, hold: value => calls.push('hold:'+value),
    release: value => calls.push('release:'+value)},
  NotificationService:{current:{critical:false}},
  islandController:{notification:'notification', visualState:'expanded',
    transientActive:false, expandedActive:true, dismissing:false,
    notificationDismissing:false, showNotification() {this.visualState='notification'}}};
vm.createContext(surface);
vm.runInContext(methods('/island/Island.qml', 'function reconcileNotificationSurface()',
    'onPresentationTargetChanged:'), surface);
surface.reconcileNotificationSurface();
assert.deepStrictEqual(calls, ['hold:surface']);
surface.islandController.expandedActive=false;
surface.islandController.visualState='dormant';
surface.reconcileNotificationSurface();
assert.deepStrictEqual(calls, ['hold:surface', 'release:surface']);
// The resting reservation is restored; hover may overlay apps. User height
// adjustments follow the active compact state, and auto-hide releases space.
const islandSource = fs.readFileSync(process.env.ROOT + '/island/Island.qml', 'utf8');
// A notification can win presentation state before the native bridge starts.
// The one-shot watchdog must start for that empty case, and cancel as soon as
// the bridge or a visible card appears.
const watchdog = {running:false, starts:0, stops:0,
  start(){this.running=true; this.starts++}, stop(){this.running=false; this.stops++}};
const islandController = {notification:'notification', visualState:'notification',
  notificationDismissing:false, notificationWatchdog:watchdog,
  NotificationBridge:{active:false,cards:[]}};
islandController.root = islandController; vm.createContext(islandController);
vm.runInContext(methods('/island/IslandController.qml', 'function updateNotificationWatchdog()',
  'function showCaptureFeedback()'), islandController);
islandController.updateNotificationWatchdog();
assert.equal(watchdog.starts, 1, 'empty notification state starts the watchdog');
islandController.NotificationBridge.active = true;
islandController.updateNotificationWatchdog();
assert.equal(watchdog.running, false, 'active bridge cancels the watchdog');
islandController.NotificationBridge.active = false;
islandController.NotificationBridge.cards = [{}];
islandController.updateNotificationWatchdog();
assert.equal(watchdog.running, false, 'visible cards cancel the watchdog');
islandController.NotificationBridge.cards = [];
islandController.updateNotificationWatchdog();
assert.equal(watchdog.starts, 2, 'an empty, inactive notification state restarts it');
const watchdogSource = fs.readFileSync(process.env.ROOT + '/island/IslandController.qml', 'utf8');
assert.match(watchdogSource, /property Timer notificationWatchdog:[\s\S]*?interval: 1800\s+repeat: false/);
const bodyStart = islandSource.indexOf('        bodyVisible: ') + '        bodyVisible: '.length;
const bodyEnd = islandSource.indexOf('\n        attached:', bodyStart);
assert(bodyStart > 0 && bodyEnd > bodyStart);
const bodyVisibleExpr = islandSource.slice(bodyStart, bodyEnd);
const bodyGuard = {islandController:{visualState:'notification', notification:'notification'},
  notificationStack:{hasVisibleContent:false}};
vm.createContext(bodyGuard);
assert.equal(vm.runInContext(bodyVisibleExpr, bodyGuard), true,
  'empty detached notification stack keeps the Island body visible');
bodyGuard.notificationStack.hasVisibleContent = true;
assert.equal(vm.runInContext(bodyVisibleExpr, bodyGuard), false,
  'visible notification stack hides the Island body');
bodyGuard.islandController.visualState = 'expanded';
assert.equal(vm.runInContext(bodyVisibleExpr, bodyGuard), true,
  'non-notification state always shows the Island body');
const launcher = {};
vm.createContext(launcher);
vm.runInContext(fs.readFileSync(process.env.ROOT + '/panels/LauncherSearch.js', 'utf8'), launcher);
const catalog = launcher.catalog([
  {id:'calc.desktop', name:'Calculator', keywords:['Numbers']},
  {id:'test',name:'Hidden',noDisplay:true},
  {id:'sheet',name:'Spreadsheet',genericName:'Calculation'},
  {id:'exact',name:'Calc'}]);
const apps = launcher.order(catalog, ['sheet']);
assert.strictEqual(launcher.order(catalog, ['calc'])[0], apps[2]);
assert.deepStrictEqual(Array.from(catalog, r=>r.key), ['exact','calc','sheet']);
assert.deepStrictEqual(Array.from(apps, r=>r.key), ['sheet','exact','calc']);
assert.deepStrictEqual(Array.from(launcher.search(apps,' CALC '),r=>r.key),['exact','calc','sheet']);
assert.equal(launcher.search(apps,'NUM calc')[0].key,'calc');
assert.equal(launcher.search(apps,'[').length,0);
assert.deepStrictEqual(Array.from(launcher.search(apps,'alc'),r=>r.key),['exact','calc','sheet']);
assert.equal(launcher.search(apps,'numbers')[0].key,'calc');
assert.equal(launcher.search(apps,'sheet')[0].key,'sheet');
const launcherSource = fs.readFileSync(process.env.ROOT + '/panels/AppLauncher.qml', 'utf8');
assert(launcherSource.includes('Qt.callLater(root.syncEntries)'));
assert(!launcherSource.includes('Search.catalog(DesktopEntries.applications.values)'));
// A cold theme lookup belongs to the asynchronous image provider. The
// cached check only decides whether its result should replace the initial.
const iconBlock = launcherSource.split('id: iconImage')[1].split('anchors.centerIn: iconImage')[0];
assert(iconBlock.includes('asynchronous: true'));
const iconUrl = iconBlock.match(/source: ([^\n]+\n\s+: [^\n]+)/)[1];
const iconVisible = iconBlock.match(/visible: (.+)/)[1];
let probes = 0;
const fallback = process.env.ROOT + '/assets/empty-icon.svg';
assert(fs.statSync(fallback).size > 0);
const iconCtx = {root:{iconFallback:fallback}, Image:{Ready:1}, status:2, localIcon:false, iconName:'paper', Quickshell:{
  iconPath(...args) { assert.deepStrictEqual(args, ['paper', fallback]); return 'image://icon/paper'; },
  hasThemeIcon(name) { probes++; return name === 'paper'; }
}};
assert.equal(vm.runInNewContext(iconUrl, iconCtx), 'image://icon/paper');
assert.equal(vm.runInNewContext(iconVisible, iconCtx), false);
assert.equal(probes, 0);
iconCtx.status = 1;
assert.equal(vm.runInNewContext(iconVisible, iconCtx), true);
iconCtx.iconName = 'unknown';
assert.equal(vm.runInNewContext(iconVisible, iconCtx), false);
iconCtx.localIcon = true;
iconCtx.iconName = '/tmp/cover #1%.svg';
assert.equal(vm.runInNewContext(iconUrl, iconCtx), 'file:///tmp/cover%20%231%25.svg');
assert.equal(vm.runInNewContext(iconVisible, iconCtx), true);
assert.equal(probes, 2);
const listCount = launcherSource.match(/^\s+model: (.+)$/m)[1];
const viewport = {root: {visible:true, results:apps}, width:-36, height:384};
assert.equal(vm.runInNewContext(listCount, viewport), 0, 'no list before the layer is sized');
viewport.width = 443;
assert.equal(vm.runInNewContext(listCount, viewport), apps.length);
viewport.root.visible = false;
assert.equal(vm.runInNewContext(listCount, viewport), 0, 'closing releases the launcher rows');
const pageLoadingSource = fs.readFileSync(process.env.ROOT + '/island/IslandExpanded.qml', 'utf8');
const unqualifiedLoaderReferences = pageLoadingSource.split('\n').filter(line =>
  line.includes('currentLoader.') && !line.includes('property var currentLoader')
    && !line.includes('.currentLoader.'));
assert.equal(unqualifiedLoaderReferences.length, 0,
  'nested Island loading-state references must qualify their loader owner');
const frameSource = fs.readFileSync(process.env.ROOT + '/island/Island.qml', 'utf8');
// Settings IPC can arrive before the first expansion has finished loading.
// Later requests should navigate in place even if the user changed tabs.
const firstExpansion = vm.createContext({
  window: {presentationTarget: true},
  expandedHost: {item: null, initialSection: 'appearance'},
  islandController: {openPage(page) { this.page = page; }},
});
vm.runInContext(methods('/island/Island.qml', 'function onSettingsOpenRequested(',
  'function onSettingsCloseRequested('), firstExpansion);
firstExpansion.onSettingsOpenRequested('apps');
firstExpansion.onSettingsOpenRequested('displays');
assert.equal(firstExpansion.islandController.page, 'settings');
assert.equal(firstExpansion.expandedHost.initialSection, 'displays');
assert(frameSource.includes('settingsSection: expandedHost.initialSection'));
firstExpansion.expandedHost.item = {settingsSection: 'account'};
firstExpansion.onSettingsOpenRequested('island');
assert.equal(firstExpansion.expandedHost.item.settingsSection, 'island');
firstExpansion.onSettingsOpenRequested('');
assert.equal(firstExpansion.expandedHost.item.settingsSection, 'appearance');
firstExpansion.window.presentationTarget = false;
firstExpansion.onSettingsOpenRequested('apps');
assert.equal(firstExpansion.expandedHost.item.settingsSection, 'appearance');
assert(pageLoadingSource.includes('source: Qt.resolvedUrl("../panels/Dashboard.qml")'));
assert(!pageLoadingSource.includes('Qt.createComponent(Qt.resolvedUrl("../panels/Dashboard.qml")'),
  'do not compile the dashboard just because the navigation is present');
const tallLayer = frameSource.match(/readonly property bool needsTallSurface:([\s\S]*?)\n    readonly property/)[1];
function needsTall(state, height, y = 0, extra = {}) {
  return vm.runInNewContext(tallLayer, {compactHeight:76, surface:{height,y}, liveEditActive:false,
    islandController:{visualState:state, notification:'notification',
      expandedPresentationActive:state === 'expanded', notificationDismissing:false, ...extra}});
}
assert(!needsTall('dormant',28) && !needsTall('hover',54) && !needsTall('media',76));
assert(needsTall('expanded',28) && needsTall('notification',28), 'grow before opening');
assert(needsTall('dormant',260) && needsTall('dormant',54,30),
  'retain room for the closing morph and the live preview offset');
assert(needsTall('dormant',28,0,{notificationDismissing:true}));
assert(!needsTall('dormant',28,-28), 'auto-hide keeps a compact edge target');
const clipCheck = frameSource.match(/readonly property bool fitsSurface:([\s\S]*?)\n +enabled:/)[1];
function fits(bodyWidth, height, scale) {
  return vm.runInNewContext(clipCheck, {surface:{bodyWidth,height},width:800,height:500,
    scale,Theme:{space3:12}});
}
assert(!fits(220,32,1) && !fits(800,150,1) && !fits(600,500,1));
assert(fits(800,500,1) && fits(400,250,0.5));
const dimensions = watchdogSource.slice(watchdogSource.indexOf('readonly property int expandedContentWidth:'),
  watchdogSource.indexOf('readonly property real effectiveExpandedScale:'));
assert(dimensions.includes('expandedContentHeight:') && !dimensions.includes('visualState'),
  'cached pages must retain expanded dimensions when the surface collapses');
assert(pageLoadingSource.includes('anchors.topMargin: parent.contentInset'));
for (const panel of ['AppLauncher', 'ClipboardPanel']) {
  const ui = fs.readFileSync(process.env.ROOT + '/panels/' + panel + '.qml','utf8');
  assert(ui.includes('font.family: Typefaces.soft'), panel + ' should use Island typography');
}
assert(!pageLoadingSource.includes('prewarmTimer'), 'hidden pages must not prewarm');
const shellSource = fs.readFileSync(process.env.ROOT + '/shell.qml', 'utf8');
assert(!/createComponent\(.*panels\//.test(shellSource),
  'large pages must compile asynchronously on demand, not eagerly at startup');
assert(pageLoadingSource.includes('keepHome: presentationTarget && Config.appearance.reducedMotion'),
  'only reduced motion needs Home constructed before opening');
assert(pageLoadingSource.includes('asynchronous: !root.contentVisible || !root.overviewOpen'),
  'finish building Home when the expanding Island can display it');
assert(pageLoadingSource.includes('root.warmPages = root.keepHome ? { "overview": true } : {}'),
  'closing the Island must evict secondary pages after the grace period');
assert(pageLoadingSource.includes('root.retryCurrentPage()'), 'real page load failures need recovery');
assert(!/Loading…|Preparing this page|not visible yet/.test(pageLoadingSource));
assert(!/Preparing this view|Loading this view/.test(fs.readFileSync(process.env.ROOT + '/panels/InsightCenter.qml', 'utf8')));
const insightSource = fs.readFileSync(process.env.ROOT + '/panels/InsightCenter.qml', 'utf8');
assert(!insightSource.includes('markVisited('), 'detail pages load only when selected');
const mediaSource = fs.readFileSync(process.env.ROOT + '/services/MediaService.qml', 'utf8');
assert(!mediaSource.includes('availabilityPoll'), 'player selection should sleep between events');
assert(mediaSource.includes('onSelectablePlayersChanged: resolveActivePlayer()'));
assert(mediaSource.includes('function onMetadataChanged()'));
const mediaCtx = {activePlayer:null, selectionPinned:false, Config:{media:{preferPlaying:true}},
  MprisPlaybackState:{Stopped:0}, players:[]};
vm.createContext(mediaCtx);
vm.runInContext(methods('/services/MediaService.qml', 'function isIdle(', 'function setPresentationsEnabled(')
  .replace(/: MprisPlayer/g, ''), mediaCtx);
vm.runInContext(methods('/services/MediaService.qml', 'function anchorDisplayPosition(', 'function queuePresentation('), mediaCtx);
const selection = mediaSource.match(/readonly property var selectablePlayers: ([\s\S]*?)\n    readonly property int playerCount/)[1];
function resolveMedia() {
  mediaCtx.selectablePlayers = vm.runInContext(selection, mediaCtx);
  mediaCtx.playerCount = mediaCtx.selectablePlayers.length;
  mediaCtx.resolveActivePlayer();
}
const browser = {canControl:true, playbackState:0};
const song = {canControl:true, playbackState:1, trackArtist:'Artist', isPlaying:true};
mediaCtx.players = [browser, {canControl:false, playbackState:1}];
resolveMedia();
assert.equal(mediaCtx.activePlayer, null);
browser.trackTitle = 'Video';
resolveMedia();
assert.equal(mediaCtx.activePlayer, browser);
mediaCtx.players.push(song);
resolveMedia();
assert.equal(mediaCtx.activePlayer, song);
mediaCtx.selectNextPlayer();
assert.equal(mediaCtx.activePlayer, browser);
resolveMedia();
assert.equal(mediaCtx.activePlayer, browser, 'manual selection survives metadata changes');
browser.canControl = false;
resolveMedia();
assert.equal(mediaCtx.activePlayer, song);
mediaCtx.players = [];
resolveMedia();
assert.equal(mediaCtx.activePlayer, null);
// The display position extrapolates between once-a-second reads and is
// clamped at the track end; anchoring snaps it to the authoritative read.
// Units are seconds (Quickshell converts MPRIS microseconds): treating
// elapsed milliseconds as microseconds pegged progress at the track end.
mediaCtx.duration = 60;
mediaCtx.position = 10;
mediaCtx.anchorDisplayPosition();
assert.equal(mediaCtx.displayPosition, 10);
mediaCtx.anchorTimeMs = Date.now() - 5000;
mediaCtx.extrapolateDisplayPosition();
assert.equal(mediaCtx.displayPosition, 15);
mediaCtx.anchorTimeMs = Date.now() - 3600000;
mediaCtx.extrapolateDisplayPosition();
assert.equal(mediaCtx.displayPosition, 60);
// Playback rate scales the extrapolation.
mediaCtx.activePlayer = {rate: 2};
mediaCtx.anchorDisplayPosition();
mediaCtx.anchorTimeMs = Date.now() - 5000;
mediaCtx.extrapolateDisplayPosition();
assert.equal(mediaCtx.displayPosition, 20);
mediaCtx.activePlayer = null;
// AudioSpectrum smoothing: fast attack, slow release, steady at target.
const spectrumCtx = {};
vm.createContext(spectrumCtx);
vm.runInContext(methods('/services/AudioSpectrum.qml', 'function smoothedLevel(',
  '    // The spectrum: overlapping waves'), spectrumCtx);
assert.equal(spectrumCtx.smoothedLevel(0, 1), 0.55);
assert.equal(spectrumCtx.smoothedLevel(1, 0), 0.78);
assert.equal(spectrumCtx.smoothedLevel(0.4, 0.4), 0.4);
const zoneStart = islandSource.indexOf('    exclusiveZone: ');
const zoneEnd = islandSource.indexOf('\n\n    // One namespace per material', zoneStart);
assert(zoneStart >= 0 && zoneEnd > zoneStart);
const zoneExpr = islandSource.slice(zoneStart + '    exclusiveZone: '.length, zoneEnd);
const configSource = fs.readFileSync(process.env.ROOT + '/core/Config.qml', 'utf8');
assert.match(configSource,
  /readonly property int reservedSpace: SettingsStore\.numberValue\(\s*"island", "reservedSpace", 28, 20, 52\)/,
  'resting clearance leaves an eight-pixel gap to the tiled border');
const zone = {monitorEnabled:true, Config:{island:{autoHide:false,reservedSpace:28,
  restHeightIncrease:0,dormantHeight:28,hoverHeight:54,hoverHeightIncrease:0}},
  islandController:{revealOnly:false,overlayWithoutReservation:false,visualState:'dormant'}};
vm.createContext(zone);
zone.islandController.dormant='dormant'; zone.islandController.hover='hover';
assert.equal(vm.runInContext(zoneExpr, zone), 28);
for (const state of ['hover','expanded','notification','brightness']) {
  zone.islandController.visualState=state;
  assert.equal(vm.runInContext(zoneExpr, zone), 28);
}
zone.Config.island.hoverHeightIncrease=10;
zone.islandController.visualState='hover';
assert.equal(vm.runInContext(zoneExpr, zone), 28);
zone.Config.island.restHeightIncrease=20;
zone.islandController.visualState='dormant';
assert.equal(vm.runInContext(zoneExpr, zone), 48);
zone.islandController.visualState='expanded';
assert.equal(vm.runInContext(zoneExpr, zone), 48, 'opening a panel must not resize clients');
zone.Config.island.reservedSpace=31;
assert.equal(vm.runInContext(zoneExpr, zone), 51, 'honour custom clearance');
zone.islandController.revealOnly=true; assert.equal(vm.runInContext(zoneExpr, zone), 0);
zone.islandController.revealOnly=false; zone.Config.island.autoHide=true;
zone.islandController.overlayWithoutReservation=true; assert.equal(vm.runInContext(zoneExpr, zone), 0);
zone.islandController.overlayWithoutReservation=false; zone.monitorEnabled=false;
assert.equal(vm.runInContext(zoneExpr, zone), 0);
const stackSource = fs.readFileSync(process.env.ROOT + '/island/NotifyStack.qml', 'utf8');
const hasContentStart = stackSource.indexOf('readonly property bool hasVisibleContent:')
  + 'readonly property bool hasVisibleContent:'.length;
const hasContentEnd = stackSource.indexOf('    readonly property int topInset:', hasContentStart);
assert(hasContentStart > 0 && hasContentEnd > hasContentStart);
const hasContentExpr = stackSource.slice(hasContentStart, hasContentEnd);
const stackContent = {root:{detached:true}, NotificationBridge:{cards:[],overflow:0}};
vm.createContext(stackContent);
assert.equal(vm.runInContext(hasContentExpr, stackContent), false,
  'detached stack without cards keeps its Island body');
stackContent.NotificationBridge.cards = [{}];
assert.equal(vm.runInContext(hasContentExpr, stackContent), true,
  'detached stack with cards replaces its Island body');
stackContent.NotificationBridge.cards = []; stackContent.NotificationBridge.overflow = 1;
assert.equal(vm.runInContext(hasContentExpr, stackContent), true,
  'detached stack overflow replaces its Island body');
stackContent.root.detached = false;
assert.equal(vm.runInContext(hasContentExpr, stackContent), true,
  'attached resting head replaces its Island body');
const head = stackSource.slice(stackSource.indexOf('id: notificationHead'), stackSource.indexOf('    Repeater {'));
assert(head.includes('IslandDormant {') && head.includes('onTapped: root.openHistory()'));
// Notification input regions follow actual cards, not the transparent stack.
const geometry = {notificationInput:true, surface:{x:100, y:5, width:460},
  islandController:{notificationTopInset:36},
  Config:{island:{dormantHeight:28, restHeightIncrease:0},
    notifications:{cardGap:8, stackMax:3}},
  NotificationBridge:{cards:[
    {width:436,height:74,y:0,morph:1},
    {width:436,height:74,y:82,morph:0.5},
    {width:436,height:74,y:164,morph:1,exiting:true}]}};
vm.createContext(geometry);
vm.runInContext(methods('/island/Island.qml', 'function notificationRegions()',
  'readonly property real notificationHeadHeight:'), geometry);
let regions = geometry.notificationRegions();
assert.equal(regions.length, 3);
assert.equal(regions[0].x, 112); assert.equal(regions[0].y, 41);
assert.equal(regions[0].width, 436); assert.equal(regions[0].height, 74);
assert.equal(regions[1].width, 0); assert.equal(regions[2].width, 0);
geometry.surface.x=200; geometry.surface.y=7;
assert.equal(geometry.notificationRegions()[0].x, 212);
assert.equal(geometry.notificationRegions()[0].y, 43);
// Detached cards sit at the top gap, not under a resting pill.
geometry.islandController.notificationTopInset=8;
assert.equal(geometry.notificationRegions()[0].y, 15);
geometry.notificationInput=false; assert.equal(geometry.notificationRegions().length, 0);

// All popup body and close interactions must go through the same action gate.
const cardCalls = [];
const card = {entry:{id:9, timestamp:20}, ready:false,
  admitAction(){return this.ready},
  NotificationService:{activate(){cardCalls.push('activate'); return false}},
  NotificationBridge:{dismiss(id, timestamp){cardCalls.push('dismiss:'+id+':'+timestamp)}}};
card.root=card; vm.createContext(card);
vm.runInContext(methods('/island/NotifyCard.qml', 'function activateCard()',
  'onCardKeyChanged:'), card);
card.activateCard(); card.dismissCard(); assert.equal(cardCalls.length, 0);
card.ready=true; card.activateCard();
assert.deepStrictEqual(cardCalls, ['activate','dismiss:9:20']);
card.dismissCard(); assert.equal(cardCalls[2], 'dismiss:9:20');
card.NotificationService.activate = () => { cardCalls.push('handled'); return true; };
card.activateCard(); assert.deepStrictEqual(cardCalls.slice(-1), ['handled']);
// Relative dashboard time follows the shared minute clock.
const dashboard = {}; vm.createContext(dashboard);
vm.runInContext(methods('/panels/DashboardHeroRow.qml', 'function timeAgo(',
  '    DashboardCard {'), dashboard);
assert.equal(dashboard.timeAgo(60000, new Date(60000)), 'Now');
assert.equal(dashboard.timeAgo(60000, new Date(181000)), '2m');
assert.equal(dashboard.timeAgo(60000, new Date(7260000)), '2h');
console.log('Notification history and queue JavaScript tests passed.');
// Deferred discovery must respect later cancellation and adapter changes.
const callbacks = [];
const btScan = {available:true, enabled:true, discoveryRequested:true, operationDevice:null,
    adapter:{discovering:false}, Qt:{callLater:fn=>callbacks.push(fn)}};
btScan.root=btScan;
vm.createContext(btScan);
vm.runInContext(methods('/services/BluetoothService.qml', 'function setDiscovering(', 'function deviceBusy('), btScan);
btScan.restoreDiscovery(); btScan.setDiscovering(false); callbacks.shift()();
assert.equal(btScan.adapter.discovering,false);
btScan.discoveryRequested=true; btScan.restoreDiscovery(); callbacks.shift()();
assert.equal(btScan.adapter.discovering,true);
const firstWifi={scannerEnabled:false}, secondWifi={scannerEnabled:false};
const wifiScan={wifiAvailable:true,wifiEnabled:true,wifiDevice:firstWifi,scanDevice:null,scanRequested:false};
vm.createContext(wifiScan);
vm.runInContext(methods('/services/NetworkService.qml', 'function setScanning(', 'function securityLabel('), wifiScan);
wifiScan.setScanning(true); assert(firstWifi.scannerEnabled);
wifiScan.wifiDevice=secondWifi; wifiScan.syncScanner();
assert(!firstWifi.scannerEnabled && secondWifi.scannerEnabled);
wifiScan.wifiAvailable=false; wifiScan.setScanning(false); assert(!secondWifi.scannerEnabled);
// Exercise the real selection and fallback logic without touching NetworkManager.
const security = {Open:0, Owe:1, Unknown:2, WpaPsk:3, Wpa2Psk:4, Sae:5, WpaEap:6, Wpa2Eap:7};
const reasons = {NoSecrets:1, WifiClientFailed:3, WifiAuthTimeout:4, WifiNetworkLost:5};
const timer = () => ({running:false, restart(){this.running=true}, stop(){this.running=false}});
let needs = [], failed = [], attempts = [];
const net = {WifiSecurityType:security, ConnectionFailReason:reasons, wifiEnabled:true,
  savedWifiAttempt:null, wifiConnectionErrorName:'', wifiConnectionError:'',
  passwordAttemptNetwork:null, passwordAttemptPending:false, passwordAttemptStarted:false,
  passwordAttemptSecret:'', savedWifiAttemptTimeout:timer(), passwordAttemptTimeout:timer(),
  savedWifiNeedsPassword(n){needs.push(n.name)}, passwordConnectionFailed(n){failed.push(n.name)},
  closeActiveWifiProfile(){}};
net.root=net; vm.createContext(net);
vm.runInContext(methods('/services/NetworkService.qml', 'function securityLabel(',
  'property Timer savedWifiAttemptTimeout:'), net);
vm.runInContext(methods('/services/NetworkService.qml', 'function connectWithPassword(',
  'property Timer passwordAttemptTimeout:'), net);
const savedHandlers = methods('/services/NetworkService.qml',
  'property Connections savedWifiAttemptConnections:', 'function connectWithPassword(');
vm.runInContext(savedHandlers.slice(savedHandlers.indexOf('function onConnectedChanged()'),
  savedHandlers.indexOf('function onConnectionFailed(')), net);
function wifi(name, known, sec=security.Wpa2Psk) {
  return {name, known, security:sec, connected:false, stateChanging:false,
    connect(){attempts.push(name+':saved')}, connectWithPsk(p){attempts.push(name+':psk:'+p)},
    forget(){throw Error('must not forget a saved profile implicitly')}};
}
const savedWifi=wifi('Saved',true), freshWifi=wifi('New',false), enterprise=wifi('Office',true,security.Wpa2Eap);
const cc = {displayedSection:'wifi', NetworkService:net, wifiCredentialNetwork:null,
  wifiPassword:'', wifiPasswordRejected:false, wifiPasswordFlash:timer()};
cc.root=cc; vm.createContext(cc);
vm.runInContext(methods('/panels/ControlCenter.qml', 'function activateOption(',
  'function clearInformationView()'), cc);
vm.runInContext(methods('/panels/ControlCenter.qml', 'function onSavedWifiNeedsPassword(',
  'function onPasswordConnectionSucceeded('), cc);
net.savedWifiNeedsPassword = n => { needs.push(n.name); cc.onSavedWifiNeedsPassword(n); };
cc.activateOption(savedWifi);
assert.equal(cc.wifiCredentialNetwork, null);
assert.deepStrictEqual(attempts, ['Saved:saved']);
assert.equal(net.savedWifiAttempt, savedWifi);
savedWifi.connected = true; net.onConnectedChanged();
assert.equal(net.savedWifiAttempt, null);
assert.equal(net.savedWifiAttemptTimeout.running, false);
savedWifi.connected = false;
cc.activateOption(savedWifi);
net.failSavedWifiAttempt(reasons.WifiNetworkLost);
assert.deepStrictEqual(needs, []);
assert.equal(net.wifiConnectionError, 'Network not found');
cc.activateOption(savedWifi); net.failSavedWifiAttempt(-1);
assert.equal(net.wifiConnectionError, 'Connection timed out');
assert.deepStrictEqual(needs, []);
cc.activateOption(savedWifi);
net.failSavedWifiAttempt(reasons.NoSecrets);
assert.deepStrictEqual(needs, ['Saved']);
assert.equal(net.savedWifiAttempt, null);
assert.equal(cc.wifiCredentialNetwork, savedWifi);
cc.activateOption(freshWifi);
assert.equal(cc.wifiCredentialNetwork, freshWifi);
assert.equal(attempts.length, 4);
assert(net.connectWithPassword(freshWifi, 'longpassword'));
assert.equal(net.passwordAttemptSecret, '');
net.failPasswordConnection();
assert.deepStrictEqual(failed, ['New']);
assert.equal(net.passwordAttemptPending, false);
cc.activateOption(enterprise);
net.failSavedWifiAttempt(reasons.NoSecrets);
assert.deepStrictEqual(needs, ['Saved']);
assert.equal(net.wifiConnectionError, 'Credentials required; use network settings');
cc.activateOption(savedWifi);
cc.activateOption(freshWifi); // a stale saved failure must not replace the new prompt
net.failSavedWifiAttempt(reasons.NoSecrets);
assert.deepStrictEqual(needs, ['Saved']);
assert.equal(cc.wifiCredentialNetwork, freshWifi);

// Audio routing: identity, ordering and automatic switching use the real
// AudioService functions with plain node objects.
const audio = {Config: {audio: {autoSwitchOutput: true, pauseOnDisconnect: true}}, Icons: {headphones: 'H', monitor: 'M', mic: 'I', volume: 'V'},
  activeOutputKey: '', activeOutputKind: '', previousOutputKey: '', previousOutputKind: '', previousOutputAt: 0,
  MediaService: {pauseAll() { audio.pauses += 1; return 1; }}, pauses: 0,
  portLabels: {}, headphoneJacks: {}, bluetoothCards: {}, devicesSettled: true, jackStateLoaded: true,
  knownOutputKeys: {}, settleAttempts: 0, profileSwitchAddress: '', selected: [], inputDevices: [], Pipewire: {},
  pendingMicAddress: '', pendingInputKey: '', pendingOutputAddress: '', profileQueue: [], helperPath: 'audioctl.sh',
  profileProcess: {running: false}, profileGuard: {restart() {}}, inputKeyGuard: {restart() {}},
  outputSettle: {restart() { audio.settleRestarted = true; }}};
audio.root = audio; vm.createContext(audio);
vm.runInContext(methods('/services/AudioService.qml', 'function displayName(', 'function setVolume('), audio);
vm.runInContext(methods('/services/AudioService.qml', 'function chooseOutputDevice(', 'function refreshRoutingState('), audio);
// The stream must only commit complete snapshots. A delayed PipeWire node
// can require an explicit repeat even if the Pulse routing is unchanged.
const routes = {nativeRouting: true, watcherRestarts: 1, routingRows: '',
  frames: [], requests: [], deferred: 0, stateMinInterval: 1500, lastStateRefreshMs: 0,
  routingWatcher: {running: true, write(line) { routes.requests.push(line); }},
  stateDebounce: {interval: 250, restart() { routes.deferred++; }}, stateProcess: {running: false},
  applyRoutingState(data) { routes.frames.push(data); }};
routes.root = routes;
vm.createContext(routes);
vm.runInContext(methods('/services/AudioService.qml', 'function scheduleStateRefresh(', 'function normalizedIdentity('), routes);
vm.runInContext(methods('/services/AudioService.qml', 'function readRoutingLine(', 'property Process routingWatcher:'), routes);
routes.readRoutingLine('sink\tusb\tHeadphones\t1');
routes.readRoutingLine('card\tAA:BB:CC:DD:EE:FF\t1\t0');
assert.equal(routes.frames.length, 0);
routes.readRoutingLine('end');
assert.equal(routes.watcherRestarts, 0);
routes.readRoutingLine('end');
assert.deepStrictEqual(routes.frames, ['sink\tusb\tHeadphones\t1\ncard\tAA:BB:CC:DD:EE:FF\t1\t0\nend\n', 'end\n']);
routes.refreshRoutingState();
assert.deepStrictEqual(routes.requests, ['refresh\n']);
assert(!routes.stateProcess.running);
routes.readRoutingLine('unavailable');
assert(!routes.nativeRouting);
assert.equal(routes.deferred, 1);
routes.deferred = 0;
routes.readRoutingLine("Event 'new' on client #1");
assert.equal(routes.deferred, 0);
routes.readRoutingLine("Event 'change' on sink #3");
assert.equal(routes.deferred, 1);
routes.refreshRoutingState();
assert(routes.stateProcess.running);
routes.refreshRoutingState();
assert(routes.stateRefreshQueued);
// A burst of fallback signals must be coalesced, not fork one helper each.
routes.stateProcess.running = false;
routes.stateRefreshQueued = false;
routes.deferred = 0;
routes.refreshRoutingState();
assert(!routes.stateProcess.running);
assert(routes.deferred === 1);
assert(routes.stateDebounce.interval >= 250);
routes.lastStateRefreshMs = Date.now() - routes.stateMinInterval;
routes.refreshRoutingState();
assert(routes.stateProcess.running);
audio.setOutputDevice = node => { audio.selected.push(node.name); audio.sink = node; return true; };
const node = (id, name, description, props = {}) => ({id, name, description, properties: props, ready: true});
const mic0 = () => node(50, 'alsa_input.pci-0000_00_1f.3.analog-stereo', 'Built-in Audio Analog Stereo');
const speakers = node(40, 'alsa_output.pci-0000_00_1f.3.analog-stereo', 'Built-in Audio Analog Stereo');
const hdmi = node(41, 'alsa_output.pci-0000_00_1f.3.hdmi-stereo', 'Built-in Audio Digital Stereo (HDMI)');
const pods = node(77, 'bluez_output.AA_BB_CC_DD_EE_FF.1', 'EarPods', {'device.api': 'bluez5'});
const podsCall = node(79, 'bluez_output.AA_BB_CC_DD_EE_FF.1', 'EarPods', {'api.bluez5.address': 'AA:BB:CC:DD:EE:FF'});
const usb = node(90, 'alsa_output.usb-Logitech_G435-00.analog-stereo', 'G435 Headset');
const easy = node(95, 'easyeffects_sink', 'Easy Effects Sink');
assert.equal(audio.bluetoothAddress(pods), 'AA:BB:CC:DD:EE:FF');
// Volume limit: channels above maxVolumePercent are capped one by one (balance
// kept); in-range volumes are left alone.
audio.Config.audio.maxVolumePercent = 100; audio.available = true;
audio.sink = {audio: {volumes: [1.45, 1.2]}};
assert.equal(audio.enforceVolumeLimit(), true);
assert.equal(JSON.stringify(audio.sink.audio.volumes), '[1,1]');
audio.sink = {audio: {volumes: [1.3, 0.8]}}; audio.enforceVolumeLimit();
assert.equal(JSON.stringify(audio.sink.audio.volumes), '[1,0.8]');
const untouched = [0.6, 0.5]; audio.sink = {audio: {volumes: untouched}};
assert.equal(audio.enforceVolumeLimit(), false); assert.equal(audio.sink.audio.volumes, untouched);
audio.available = false; audio.sink = undefined;
// Keybinds never raise past 100% (software amplification distorts speakers).
const binds = fs.readFileSync(process.env.ROOT + '/hypr/keybinds.lua', 'utf8');
const raises = binds.split('\n').filter(line => /set-volume.*%\+/.test(line));
assert(raises.length >= 2, 'volume raise binds found');
for (const line of raises) assert(/set-volume -l 1\.0 /.test(line), 'uncapped volume raise: ' + line);
assert.deepStrictEqual([speakers, hdmi, pods, usb, easy].map(audio.deviceKind),
  ['builtin', 'hdmi', 'bluetooth', 'usb', 'virtual']);
// HDMI on the built-in card and a headset's call profile are not new devices.
assert.equal(audio.deviceKey(speakers), audio.deviceKey(hdmi));
assert.equal(audio.deviceKey(pods), audio.deviceKey(podsCall));
assert.notEqual(audio.deviceKey(usb), audio.deviceKey(speakers));
// Current device first, then headphones-like, built-in, HDMI, virtual: earbuds
// are never pushed out of view behind the built-in outputs.
assert.deepStrictEqual(audio.sortDevices([easy, hdmi, speakers, usb, pods], speakers).map(n => n.id),
  [40, 77, 90, 41, 95]);
// Arrivals: earbuds and USB headsets take over; HDMI and virtual sinks never do.
audio.outputDevices = [speakers]; audio.sink = speakers; audio.evaluateOutputs();
assert.deepStrictEqual(audio.selected, []);
audio.outputDevices = [speakers, hdmi, easy]; audio.evaluateOutputs();
assert.deepStrictEqual(audio.selected, []);
audio.outputDevices = [speakers, hdmi, easy, pods]; audio.evaluateOutputs();
assert.deepStrictEqual(audio.selected, [pods.name]);
audio.evaluateOutputs();  // already known: no repeated switching
assert.deepStrictEqual(audio.selected, [pods.name]);
// Taking the earbuds out and back in (reconnect without Minimal) switches again.
audio.sink = speakers; audio.outputDevices = [speakers]; audio.evaluateOutputs();
audio.outputDevices = [speakers, pods]; audio.evaluateOutputs();
assert.deepStrictEqual(audio.selected, [pods.name, pods.name]);
// A profile change in flight never counts as a new arrival.
audio.sink = speakers; audio.outputDevices = [speakers]; audio.evaluateOutputs();
audio.profileSwitchAddress = 'AA:BB:CC:DD:EE:FF';
audio.outputDevices = [speakers, podsCall]; audio.evaluateOutputs();
assert.equal(audio.selected.length, 2); audio.profileSwitchAddress = '';
// Nodes still binding are waited for rather than judged half-ready.
audio.outputDevices = [speakers, {...usb, ready: false}]; audio.settleRestarted = false;
audio.evaluateOutputs(); assert(audio.settleRestarted); assert.equal(audio.selected.length, 2);
// A USB headset brings its microphone along; nothing else touches the input.
const usbMic = node(91, 'alsa_input.usb-Logitech_G435-00.mono-fallback', 'G435 Headset');
audio.Pipewire = {}; audio.inputDevices = [mic0(), usbMic]; audio.source = audio.inputDevices[0];
audio.outputDevices = [speakers, pods]; audio.sink = speakers; audio.settleAttempts = 0; audio.evaluateOutputs();
audio.outputDevices = [speakers, pods, usb]; audio.evaluateOutputs();
assert.equal(audio.Pipewire.preferredDefaultAudioSource, usbMic);
audio.sink = speakers; audio.outputDevices = [speakers]; audio.evaluateOutputs();
audio.Pipewire = {}; audio.outputDevices = [speakers, pods]; audio.evaluateOutputs();
assert.equal(audio.Pipewire.preferredDefaultAudioSource, undefined);
audio.selected.length = 2;
// Speakers, soundbars and car kits never take over, over Bluetooth or USB.
const btSpeaker = node(96, 'bluez_output.12_34_56_78_9A_BC.1', 'JBL Flip 5', {'device.form-factor': 'speaker'});
const usbBar = node(97, 'alsa_output.usb-Creative_Soundbar-00.analog-stereo', 'Soundbar', {'device.icon-name': 'audio-speakers'});
assert.deepStrictEqual([pods, usb, btSpeaker, usbBar].map(audio.shouldAutoSelect), [true, true, false, false]);
// A manual choice settles everything present, so a pending automatic switch
// for a device that just appeared cannot override it.
audio.outputDevices = [speakers, pods]; audio.knownOutputKeys = audio.keySet([speakers, pods]);
audio.outputDevices = [speakers, pods, usb]; audio.chooseOutputDevice(speakers); audio.evaluateOutputs();
assert.equal(audio.sink, speakers); audio.selected.length = 2;
// The switch can be turned off.
audio.Config.audio.autoSwitchOutput = false; audio.outputDevices = [speakers, usb];
audio.settleAttempts = 0; audio.evaluateOutputs(); assert.equal(audio.selected.length, 2);
audio.Config.audio.autoSwitchOutput = true;
// Wired headphones: plugging the jack moves playback back to the built-in card,
// labelled by its port, but a Bluetooth "headset" port never counts as a jack.
audio.sink = pods; audio.outputDevices = [speakers, pods];
audio.applyRoutingState('sink\t' + speakers.name + '\tSpeakers\t0\nsink\t' + pods.name + '\tHeadset\t1\nend\n');
assert.equal(audio.selected.length, 2);
audio.applyRoutingState('sink\t' + speakers.name + '\tHeadphones\t1\nsink\t' + pods.name + '\tHeadset\t1\n'
  + 'card\tAA:BB:CC:DD:EE:FF\t1\t0\nend\n');
assert.deepStrictEqual(audio.selected.slice(2), [speakers.name]);
assert.equal(audio.deviceLabel(speakers, ''), 'Headphones');
assert.equal(audio.kindLabel(speakers), 'Wired headphones');
assert.equal(audio.deviceIcon(speakers, false), 'H');
assert.equal(audio.headphoneJacks[pods.name], false);
// A jack reported before its output node exists switches once it appears.
const split = node(45, 'alsa_output.pci-0000_00_1f.3.analog-headphones', 'Headphones');
audio.sink = pods; audio.outputDevices = [speakers, pods]; let n0 = audio.selected.length;
const splitState = 'sink\t' + speakers.name + '\tHeadphones\t1\nsink\t' + split.name + '\tHeadphones\t1\ncard\tAA:BB:CC:DD:EE:FF\t1\t0\nend\n';
audio.applyRoutingState(splitState); assert.equal(audio.selected.length, n0);
audio.outputDevices = [speakers, pods, split]; audio.applyRoutingState(splitState);
assert.deepStrictEqual(audio.selected.slice(n0), [split.name]);
audio.sink = speakers; audio.outputDevices = [speakers, pods];
audio.applyRoutingState('sink\t' + speakers.name + '\tHeadphones\t1\ncard\tAA:BB:CC:DD:EE:FF\t1\t0\nend\n');
// A failed query (no "end" line) keeps the last good state.
audio.applyRoutingState('sink\t' + speakers.name + '\tSpeakers\t0\n');
assert.equal(audio.deviceLabel(speakers, ''), 'Headphones');
// Earbuds in music mode have no microphone node: offer them as an input that
// switches profile, but only when the card really has a call profile.
const mic = node(50, 'alsa_input.pci-0000_00_1f.3.analog-stereo', 'Built-in Audio Analog Stereo');
let choices = audio.buildInputChoices([mic], [speakers, pods], audio.bluetoothCards, mic);
assert.deepStrictEqual(choices.map(c => c.id), [50, 'bt-mic:AA:BB:CC:DD:EE:FF']);
assert.equal(choices[1].label, 'EarPods');
assert.equal(audio.buildInputChoices([mic], [speakers, pods], {}, mic).length, 1);
const podsMic = node(80, 'bluez_input.AA_BB_CC_DD_EE_FF.0', 'EarPods');
assert.equal(audio.buildInputChoices([mic, podsMic], [speakers, podsCall], audio.bluetoothCards, mic).length, 2);
// Profile switches queue instead of being dropped, newest per card wins, and
// choosing another microphone cancels a headset mic still on its way.
const ran = [];
audio.profileProcess = {running: false, set command(c) { ran.push(c.slice(2).join(' ')); }};
audio.bluetoothCards = {'AA:BB:CC:DD:EE:FF': {headset: true, headsetActive: false},
  '11:22:33:44:55:66': {headset: true, headsetActive: true}};
audio.sink = pods;
assert(audio.useBluetoothMicrophone('AA:BB:CC:DD:EE:FF'));
assert.deepStrictEqual(ran, ['audioctl.sh profile 11:22:33:44:55:66 hifi']);
assert.equal(audio.profileProcess.running, true);
assert.equal(JSON.stringify(audio.profileQueue), JSON.stringify([{address: 'AA:BB:CC:DD:EE:FF', mode: 'headset'}]));
audio.profileProcess.running = false; audio.runNextProfile();
assert.equal(ran[1], 'audioctl.sh profile AA:BB:CC:DD:EE:FF headset');
assert.equal(audio.pendingOutputAddress, 'AA:BB:CC:DD:EE:FF');  // music follows the earbuds
assert.equal(audio.pendingMicAddress, 'AA:BB:CC:DD:EE:FF');
audio.inputDevices = [mic];
assert(audio.setInputDevice(mic));
assert.equal(audio.pendingMicAddress, '');
audio.inputDevices = [mic, podsMic]; audio.Pipewire = {}; audio.reconcileRouting();
assert.equal(audio.Pipewire.preferredDefaultAudioSource, undefined);
// A USB headset mic that appears after its output is still picked up.
audio.pendingInputKey = audio.deviceKey(usb); audio.inputDevices = [mic]; audio.reconcileRouting();
assert.equal(audio.pendingInputKey, audio.deviceKey(usb));
const lateMic = node(92, 'alsa_input.usb-Logitech_G435-00.mono-fallback', 'G435 Headset');
audio.inputDevices = [mic, lateMic]; audio.reconcileRouting();
assert.equal(audio.Pipewire.preferredDefaultAudioSource, lateMic); assert.equal(audio.pendingInputKey, '');
// Losing the headphones in use pauses playback instead of carrying on through
// the speakers. Other devices coming and going, PipeWire restarting and
// earbud profile switches never pause.
const use = (sink, outs) => { audio.outputDevices = outs; audio.sink = sink; audio.trackActiveOutput();
  audio.settleAttempts = 0; audio.evaluateOutputs(); };
audio.Config.audio.autoSwitchOutput = false; audio.pauses = 0; audio.profileSwitchAddress = '';
audio.knownOutputKeys = {}; audio.activeOutputKey = ''; audio.previousOutputKey = '';
use(pods, [speakers, pods]); use(pods, [speakers, pods]);
use(speakers, [speakers]);                       // earbuds died: default moved to speakers
assert.equal(audio.pauses, 1, 'earbuds leaving did not pause');
use(speakers, [speakers, hdmi]); use(speakers, [speakers]);
assert.equal(audio.pauses, 1, 'an unused HDMI output leaving paused playback');
use(usb, [speakers, usb]); use(usb, [speakers]);   // sink not yet moved: still the active one
assert.equal(audio.pauses, 2, 'the USB headset in use leaving did not pause');
use(speakers, [speakers, pods]); audio.previousOutputAt = Date.now() - 60000; use(speakers, [speakers]);
assert.equal(audio.pauses, 2, 'a device used long ago leaving paused playback');
use(pods, [speakers, pods]); audio.outputDevices = []; audio.evaluateOutputs();
assert.equal(audio.pauses, 2, 'PipeWire restarting (everything gone) paused playback');
audio.knownOutputKeys = audio.keySet([speakers, pods]);
audio.profileSwitchAddress = 'AA:BB:CC:DD:EE:FF'; use(pods, [speakers]);
assert.equal(audio.pauses, 2, 'a profile switch paused playback'); audio.profileSwitchAddress = '';
audio.Config.audio.pauseOnDisconnect = false; use(usb, [speakers, usb]); use(speakers, [speakers]);
assert.equal(audio.pauses, 2, 'pauseOnDisconnect off still paused'); audio.Config.audio.pauseOnDisconnect = true;
// Wired headphones pulled out of the built-in card in use: pause; the jack
// state of a card that is not playing does not matter.
audio.sink = speakers; audio.outputDevices = [speakers, pods];
audio.applyRoutingState('sink\t' + speakers.name + '\tHeadphones\t1\nend\n');
audio.applyRoutingState('sink\t' + speakers.name + '\tSpeakers\t0\nend\n');
assert.equal(audio.pauses, 3, 'pulling the headphone plug did not pause');
audio.applyRoutingState('sink\t' + speakers.name + '\tSpeakers\t0\nend\n');
assert.equal(audio.pauses, 3, 'speakers staying speakers paused again');
audio.sink = pods; audio.applyRoutingState('sink\t' + speakers.name + '\tHeadphones\t1\nend\n');
audio.applyRoutingState('sink\t' + speakers.name + '\tSpeakers\t0\nend\n');
assert.equal(audio.pauses, 3, 'a jack on a card not in use paused playback');
audio.Config.audio.autoSwitchOutput = true;
// Core reusable controls expose labels, roles, and accessibility actions.
for (const file of ['SettingsToggle', 'SettingsSlider', 'TextButton', 'SettingsChoice', 'DeviceOption', 'ConnectivityRow']) {
  const source = fs.readFileSync(process.env.ROOT + '/components/' + file + '.qml', 'utf8');
  assert(source.includes('Accessible.role:')); assert(source.includes('Accessible.name:'));
  assert(source.includes('Accessible.onPressAction:') || source.includes('Accessible.onIncreaseAction:'));
}
const stepperSource = fs.readFileSync(process.env.ROOT + '/components/SettingsStepper.qml', 'utf8');
assert(stepperSource.includes('Decrease ')); assert(stepperSource.includes('Increase '));
// Short settings sidebars scroll focused sections into view without overshooting.
const nav = {sectionScroll: {contentY: 0, contentHeight: 400, height: 100}};
vm.createContext(nav);
vm.runInContext(methods('/panels/SettingsPage.qml', 'function revealSettingsSection(',
  'function saveWeatherLocation('), nav);
nav.revealSettingsSection(150, 30); assert.equal(nav.sectionScroll.contentY, 80);
nav.revealSettingsSection(10, 30); assert.equal(nav.sectionScroll.contentY, 10);
nav.revealSettingsSection(390, 30); assert.equal(nav.sectionScroll.contentY, 300);

// Media position is keyboard-accessible and does nothing without a seekable player.
const seekCalls = [];
const seekUi = {MediaService:{canSeek:true,duration:100,position:50,seekTo:value => seekCalls.push(value)}};
vm.createContext(seekUi);
vm.runInContext(methods('/panels/MediaPage.qml', 'function seekBy(', 'Accessible.onIncreaseAction:'), seekUi);
seekUi.seekBy(5); seekUi.seekBy(-5);
assert.deepStrictEqual(seekCalls, [0.55, 0.45]);
seekUi.MediaService.canSeek=false; seekUi.seekBy(5); assert.equal(seekCalls.length, 2);
seekUi.MediaService.canSeek=true; seekUi.MediaService.duration=0; seekUi.seekBy(5); assert.equal(seekCalls.length, 2);
// Delayed screenshots: the delay is clamped, region shots are not delayed,
// a refused request leaves no countdown, and cancel stops the pending shot.
const shotCalls = [];
const shot = {probed:true, delaySeconds:0, countdownEndsAt:0, countdownRemaining:0,
  statusMessage:'', errorMessage:'', accept:true,
  countdownTicker:{restarts:0, stops:0, restart(){this.restarts++}, stop(){this.stops++}},
  screenshotDelay:{running:false, stop(){this.running=false}},
  // Called unbound from the context, so refer to the object by name.
  scheduleScreenshot(mode, monitor, output) {
    shotCalls.push([mode, shot.delaySeconds]);
    if (shot.accept) shot.screenshotDelay.running = true;
    return shot.accept;
  }};
vm.createContext(shot);
vm.runInContext(methods('/services/CaptureService.qml', 'function scheduleDelayedScreenshot(',
  'function openPath('), shot);
assert.equal(shot.scheduleDelayedScreenshot('full', 'eDP-1', 'both', 30), true);
assert.deepStrictEqual(shotCalls.pop(), ['full', 10]);
assert.equal(shot.countdownRemaining, 10); assert.equal(shot.countdownTicker.restarts, 1);
assert.equal(shot.cancelCountdown(), true);
assert.equal(shot.countdownRemaining, 0); assert.equal(shot.delaySeconds, 0);
assert.equal(shot.screenshotDelay.running, false);
assert.equal(shot.cancelCountdown(), false);
shot.scheduleDelayedScreenshot('region', 'eDP-1', 'copy', 5);
assert.deepStrictEqual(shotCalls.pop(), ['region', 0]); assert.equal(shot.countdownRemaining, 0);
shot.screenshotDelay.running = false; shot.accept = false;
assert.equal(shot.scheduleDelayedScreenshot('monitor', 'eDP-1', 'save', 3), false);
assert.equal(shot.delaySeconds, 0); assert.equal(shot.countdownRemaining, 0);
// Artwork colours: the most vivid hue wins over a larger dull area, a grey
// cover is not vivid, transparent pixels are ignored.
const art = {}; vm.createContext(art);
vm.runInContext(methods('/components/ArtworkPalette.qml', 'function analyse(', 'function finish('), art);
const artPixels = (list) => list.flatMap(([n, px]) => Array(n).fill(px)).flat();
const sunset = art.analyse(artPixels([[700, [40, 20, 50, 255]], [300, [240, 90, 120, 255]]]));
assert.equal(sunset.vivid, true);
assert(sunset.accent[0] > 0.9 && sunset.accent[1] < 0.4, 'pink accent');
assert(Math.abs(sunset.base[0] - (0.7 * 40 + 0.3 * 240) / 255) < 0.01, 'average base');
const fog = art.analyse(artPixels([[1000, [180, 175, 170, 255]]]));
assert.equal(fog.vivid, false);
assert.equal(art.analyse(artPixels([[10, [255, 0, 0, 0]]])), null);
// Battery history: UPower's log is parsed (bad lines dropped, sorted), and
// resampling carries the last reading forward without inventing a past.
const charge = {}; vm.createContext(charge);
vm.runInContext(methods('/services/BatteryService.qml', 'function parseHistory(', 'function mergeHistory('), charge);
const chargeLog = charge.parseHistory('1200\t80.000\tdischarging\nbad line\n600\t90.0\tdischarging\n1800\t70\tcharging\n0\t50\tx\n2400\t140\tx');
// (JSON: arrays made inside the vm context have another Array prototype.)
assert.equal(JSON.stringify(chargeLog.map(e => [e.t, e.p, e.charging])),
  JSON.stringify([[600, 0.9, false], [1200, 0.8, false], [1800, 0.7, true]]));
assert.equal(JSON.stringify(charge.resampleHistory(chargeLog, 2400, 3000, 5)), '[0.9,0.8,0.7,0.7]');
assert.equal(JSON.stringify(charge.resampleHistory([], 2400, 2400, 4)), '[]');
// upowerd's start markers ("unknown", value 0) are not readings.
assert.equal(charge.parseHistory('600\t0.0000\tunknown\n900\t85\tfully-charged').length, 1);
// A steady charge writes no new readings: the newest reading before the
// window is kept, so the graph is drawn across instead of staying empty.
const steady = charge.windowEntries(charge.parseHistory('100\t60\tcharging\n200\t100\tfully-charged'), 5000);
assert.equal(JSON.stringify(steady.map(e => e.t)), '[200]');
assert.equal(JSON.stringify(charge.resampleHistory(steady, 8000, 3000, 3)), '[1,1,1]');
assert.equal(JSON.stringify(charge.windowEntries(chargeLog, 1000).map(e => e.t)), '[600,1200,1800]');
assert.equal(charge.windowEntries([], 1000).length, 0);
// Battery charge limit: the status lines become choices; a change runs the
// script (pkexec behind it) and shows the outcome or why it failed.
const careCtx = () => ({ statusQuery: {running: false}, statusCheckedAt: 0,
  action: {command: [], running: false}, Quickshell: {shellDir: '/shell'}, checked: false,
  supported: false, kind: 'none', optionIds: [], limit: 'off', fixedLevel: 0, plugin: '',
  reason: '', busy: false, pendingLimit: '', message: '', error: '', probeTried: false,
  limitActive: true });
const careCode = methods('/services/BatteryCareService.qml', 'function labelFor(', 'property Process statusQuery');
const care = careCtx(); vm.createContext(care); vm.runInContext(careCode, care);
care.applyStatus('tool=tlp\nhelper=yes\nplugin=thinkpad\nsupported=yes\nkind=percent\noptions=off,90,80,60\nfixed=\nlimit=80\nreason=');
assert(care.checked && care.supported);
assert.equal(JSON.stringify(care.optionIds), '["off","90","80","60"]');
assert.equal(care.limit, '80');
assert.equal(care.labelFor('off') + care.labelFor('60'), 'Off60%');
care.setLimit('85'); care.setLimit('80');
assert.equal(care.busy, false, 'only listed, changed values run');
care.setLimit('60');
assert(care.busy && care.action.running);
assert.equal(JSON.stringify(care.action.command), '["/shell/scripts/battery-care.sh","set","60"]');
care.finish(0, 'Charge limit 60%: charging stops there.\n', '');
assert.equal(care.limit, '60'); assert.equal(care.busy, false); assert.equal(care.error, '');
assert(care.statusQuery.running, 'a change re-reads the status');
care.statusQuery.running = false;
care.setLimit('90');
care.finish(1, '', 'TLP could not set the charge limit (see: sudo tlp-stat -b).\n');
assert.equal(care.limit, '60'); assert.equal(care.error, 'TLP could not set the charge limit (see: sudo tlp-stat -b).');
care.setLimit('off'); care.finish(126, '', '');
assert.equal(care.error, 'Not authorised to change the charge limit');
care.fullChargeOnce();
assert.equal(care.pendingLimit, 'full'); care.finish(0, 'Charging to 100% once\n', '');
assert.equal(care.limit, '60', 'charging to full once keeps the limit');
// Installed but never asked: probe once (no password), then report.
const fresh = careCtx(); vm.createContext(fresh); vm.runInContext(careCode, fresh);
fresh.applyStatus('tool=tlp\nhelper=yes\nplugin=\nsupported=unknown\nkind=none\noptions=\nlimit=off\nreason=Not checked');
assert.equal(fresh.checked, false);
assert.equal(JSON.stringify(fresh.action.command), '["/shell/scripts/battery-care.sh","probe"]');
fresh.busy = false; fresh.action.command = [];
fresh.applyStatus('tool=tlp\nhelper=yes\nplugin=\nsupported=unknown\nkind=none\noptions=\nlimit=off\nreason=Not checked');
assert(fresh.checked && !fresh.supported); assert.equal(fresh.action.command.length, 0, 'probe only once');
fresh.applyStatus('supported=yes\nkind=switch\noptions=off,on\nfixed=80\nlimit=on');
assert.equal(fresh.labelFor('on'), '80%');
// Weather outlook (Dashboard and Weather page share it).
const wx = {feelsLikeLabel: 'Feels like 20°'}; vm.createContext(wx);
vm.runInContext(methods('/services/WeatherService.qml', 'function outlookFor(', 'onLocationKeyChanged:'), wx);
assert.equal(wx.outlookFor([], 20), 'Feels like 20°');
assert.equal(wx.outlookFor([{time: 'Now', temperature: 20, precipitation: 0},
  {time: '18:00', temperature: 19, precipitation: 60}], 20), 'Rain likely around 18:00');
assert.equal(wx.outlookFor([{time: 'Now', temperature: 20, precipitation: 0},
  {time: '14:00', temperature: 24, precipitation: 0}], 20), 'Dry, warming to 24° by 14:00');
// A location edit during an in-flight curl discards that response and starts
// a fresh request using the latest location's captured key and coordinates.
const weatherRace = {configured:true, locationKey:'Harare|-17.8|31',
  requestLocationKey:'', requestLatitude:0, requestLongitude:0,
  pendingLocationRefresh:false, responseDiscarded:false,
  loading:false, available:false, errorMessage:'',
  responseBuffer:'', requestError:'',
  Config:{weather:{latitude:-17.8,longitude:31,requestTimeout:10,temperatureUnit:'celsius'}},
  weatherRequest:{running:false,command:[]},
  Qt:{callLater:fn => fn()}};
weatherRace.requestFailed = detail => { weatherRace.failure = detail };
vm.createContext(weatherRace);
vm.runInContext(methods('/services/WeatherService.qml', 'function handleLocationChanged()',
  '    onLocationKeyChanged:'), weatherRace);
vm.runInContext(methods('/services/WeatherService.qml',
  'function requestMatchesCurrentLocation()', 'function requestUrl('), weatherRace);
vm.runInContext(methods('/services/WeatherService.qml', 'function requestUrl(',
  'function saveLocation('), weatherRace);
vm.runInContext(methods('/services/WeatherService.qml', 'function refresh()',
  'function handleResponse(text)'), weatherRace);
vm.runInContext(methods('/services/WeatherService.qml', 'function handleResponse(text)',
  'function requestFailed(detail)'), weatherRace);
vm.runInContext(methods('/services/WeatherService.qml', 'function finishWeatherRequest(',
  'function tonightLow('), weatherRace);
weatherRace.refresh();
assert.equal(weatherRace.requestLocationKey, 'Harare|-17.8|31');
assert(weatherRace.weatherRequest.command[weatherRace.weatherRequest.command.length - 1]
  .includes('latitude=-17.8&longitude=31'));
weatherRace.Config.weather.latitude = -18.9; weatherRace.Config.weather.longitude = 32.1;
weatherRace.locationKey = 'Mutare|-18.9|32.1';
weatherRace.handleLocationChanged();
weatherRace.refresh();
assert(weatherRace.pendingLocationRefresh, 'changed location queues a follow-up');
weatherRace.handleResponse('not valid JSON');
assert.equal(weatherRace.available, false, 'stale response is discarded before parsing');
weatherRace.weatherRequest.running = false;
weatherRace.finishWeatherRequest(0);
assert.equal(weatherRace.requestLocationKey, 'Mutare|-18.9|32.1');
assert(weatherRace.weatherRequest.command[weatherRace.weatherRequest.command.length - 1]
  .includes('latitude=-18.9&longitude=32.1'));
assert.equal(weatherRace.weatherRequest.running, true, 'fresh location request starts after stale completion');
assert.equal(weatherRace.failure, undefined, 'stale response does not report a current-location error');
// If the user changes back after the old response was already discarded, the
// pending refresh must survive the return to its originating location.
weatherRace.Config.weather.latitude = -20.1; weatherRace.Config.weather.longitude = 30.9;
weatherRace.locationKey = 'Gweru|-20.1|30.9';
weatherRace.handleLocationChanged();
weatherRace.handleResponse('still not valid JSON');
assert.equal(weatherRace.responseDiscarded, true);
weatherRace.Config.weather.latitude = -18.9; weatherRace.Config.weather.longitude = 32.1;
weatherRace.locationKey = 'Mutare|-18.9|32.1';
weatherRace.handleLocationChanged();
assert(weatherRace.pendingLocationRefresh, 'discarded response keeps a refresh queued on return');
weatherRace.weatherRequest.running = false;
weatherRace.finishWeatherRequest(0);
assert.equal(weatherRace.requestLocationKey, 'Mutare|-18.9|32.1');
assert.equal(weatherRace.weatherRequest.running, true, 'returned location still gets a fresh request');
// In-shell wallpaper selection previews the selected source immediately,
// watches the committed cross-process state, and rolls the preview back on error.
const wallpaperSource = fs.readFileSync(process.env.ROOT + '/services/WallpaperService.qml', 'utf8');
assert(wallpaperSource.includes('watchChanges: true')
  && wallpaperSource.includes('onFileChanged: reload()'),
  'the shell must observe wallpaper selections made by the standalone picker');
const wallpaper = {
  Theme: {wallpaperPreview:null, loadPalette(text) { this.saved = JSON.parse(text); }},
  root: null, busy: false, applying: false, currentWallpaper: '/wall/old.jpg',
  pendingWallpaper: '', previousWallpaper: '', operationState: 'idle',
  operationKind: '', operationOutput: '', operationError: '', errorMessage: '',
  helperPath: '/minimal/build/minimal-native', paletteAvailable: false,
  currentWallpaperFile: {text: () => '/wall/old.jpg'},
  operationProcess: {running: false, command: []},
  recoveryTimer: {restart() {}},
  parseStatus() {}, wallpaperApplied(path, palette) { wallpaper.applied = [path, palette]; },
  beginOperation(kind, command) {
    if (wallpaper.operationProcess.running) return false;
    wallpaper.operationKind = kind; wallpaper.operationProcess.command = command;
    wallpaper.operationOutput = ''; wallpaper.operationError = '';
    wallpaper.operationProcess.running = true; return true;
  }
};
wallpaper.root = wallpaper; vm.createContext(wallpaper);
vm.runInContext(methods('/services/WallpaperService.qml', 'function syncCommittedWallpaper(',
  'function beginOperation('), wallpaper);
vm.runInContext(methods('/services/WallpaperService.qml', 'function applyWallpaper(',
  'function bootstrap('), wallpaper);
vm.runInContext(methods('/services/WallpaperService.qml', 'function finishOperation(',
  'property Process operationProcess:'), wallpaper);
assert.equal(wallpaper.applyWallpaper('/wall/new one.jpg', 'fade', 0.9, false, false), true);
assert.equal(wallpaper.currentWallpaper, '/wall/new one.jpg', 'overlay source previews before image processing');
assert(wallpaper.operationProcess.command.includes('/wall/new one.jpg'));
wallpaper.syncCommittedWallpaper('/wall/old.jpg');
assert.equal(wallpaper.currentWallpaper, '/wall/new one.jpg', 'old state cannot overwrite a pending preview');
assert(wallpaper.operationProcess.command.includes('--preview-palette'));
const preview = {dark:{primary:'#123456'}, light:{primary:'#654321'}};
wallpaper.operationLine('PREVIEW=' + JSON.stringify(preview));
assert.equal(wallpaper.Theme.wallpaperPreview.dark.primary, '#123456');
assert.equal(wallpaper.Theme.saved, undefined);
wallpaper.operationLine('COMMITTED=true');
assert(wallpaper.operationOutput.includes('COMMITTED=true'));
wallpaper.operationOutput = 'STATE=ready\\nCOMMITTED=true\\nPALETTE=updated\\n';
wallpaper.operationProcess.running = false; wallpaper.finishOperation(0);
assert.equal(wallpaper.currentWallpaper, '/wall/new one.jpg');
assert.equal(wallpaper.pendingWallpaper, '');
assert.deepStrictEqual(wallpaper.applied, ['/wall/new one.jpg', true]);
assert.equal(wallpaper.Theme.saved.dark.primary, '#123456');
assert.equal(wallpaper.Theme.wallpaperPreview, null);
wallpaper.currentWallpaper = '/wall/old.jpg';
assert.equal(wallpaper.applyWallpaper('/wall/bad.jpg', 'fade', 0.9, false, false), true);
preview.dark.primary = '#abcdef';
wallpaper.operationLine('PREVIEW=' + JSON.stringify(preview));
assert.equal(wallpaper.Theme.wallpaperPreview.dark.primary, '#abcdef');
wallpaper.operationError = 'native failed'; wallpaper.operationProcess.running = false;
wallpaper.finishOperation(1);
assert.equal(wallpaper.Theme.wallpaperPreview, null);
assert.equal(wallpaper.Theme.saved.dark.primary, '#123456');
assert.equal(wallpaper.currentWallpaper, '/wall/old.jpg', 'failed wallpaper changes restore the previous source');
assert.equal(wallpaper.pendingWallpaper, '');
wallpaper.syncCommittedWallpaper('/wall/standalone.jpg');
assert.equal(wallpaper.currentWallpaper, '/wall/standalone.jpg',
  'an external picker commit refreshes the shell without a restart');
const powerOverlaySource = fs.readFileSync(process.env.ROOT + '/panels/PowerOverlay.qml', 'utf8');
assert(powerOverlaySource.includes('current_wallpaper_image')
  && powerOverlaySource.includes('source: overlay.visible')
  && powerOverlaySource.includes('ManagedImages.publishedStill(stillPath.text().trim(), stillPath.revision)')
  && powerOverlaySource.includes('cache: false') && powerOverlaySource.includes('asynchronous: true'),
  'the power menu should decode the published still only while visible');
assert(fs.readFileSync(process.env.ROOT + '/hypr/hyprlock.conf', 'utf8')
  .includes('$HOME/.cache/minimal/wall.lock.png'),
  'the lock screen must use the wallpaper transaction derivative');
// The in-shell picker uses the service; the standalone fallback remains
// detached so its native transaction survives Quickshell exiting.
const pickerApply = {
  root: null, shellHosted: true, settingsTransition: 'fade', settingsDuration: 0.9,
  settingsTargetAll: false, settingsReducedMotion: false, nativeBinary: '/minimal/build/minimal-native',
  Services: {WallpaperService: {applyWallpaper(...args) { this.args = args; return true; }}},
  detached: null, Quickshell: {execDetached(args) { pickerApply.detached = args; }}
};
pickerApply.root = pickerApply; vm.createContext(pickerApply);
vm.runInContext(methods('/picker/theme/Zn.qml', 'function apply(', 'function loadSettings('), pickerApply);
assert.equal(pickerApply.apply('file:///wall/new%20one.jpg'), true);
assert.deepStrictEqual(pickerApply.Services.WallpaperService.args,
  ['/wall/new one.jpg', 'fade', 0.9, false, false]);
pickerApply.shellHosted = false;
assert.equal(pickerApply.apply('/wall/standalone.jpg'), true);
assert(pickerApply.detached.includes('/wall/standalone.jpg'));
// Notification history headings.
const nc = {}; vm.createContext(nc);
vm.runInContext(methods('/panels/NotificationCenter.qml', 'function dayGroup(', '// Opening the center'), nc);
const ncNow = new Date(2026, 11, 5, 16, 0);
assert.equal(nc.dayGroup(new Date(2026, 11, 5, 9, 0).getTime(), ncNow), 'Today');
assert.equal(nc.dayGroup(new Date(2026, 11, 4, 23, 0).getTime(), ncNow), 'Yesterday');
assert.equal(nc.dayGroup(new Date(2026, 11, 1, 12, 0).getTime(), ncNow), 'Earlier');
// The overview uses three live rings and a labeled, rolling CPU graph; the
// detail page pairs CPU/network histories with connection and device context.
const sysCard = fs.readFileSync(process.env.ROOT + '/panels/DashboardSystemCard.qml', 'utf8');
for (const token of ['dashboard-system-cpu', 'dashboard-system-memory',
  'dashboard-system-storage', 'UsageRing {', 'SystemService.cpuUsage',
  'SystemService.memoryUsage', 'SystemService.diskUsage', 'HistoryGraph {',
  'SystemService.cpuHistory', 'SystemService.historyWindowLabel',
  'text: "CPU load"', 'root.compact ? "Up "', 'visible: !root.compact',
  'Layout.fillHeight: true', 'Layout.minimumHeight: root.compact ? 24 : 44', 'Theme.hairline'])
  assert(sysCard.includes(token), 'Dashboard system view missing ' + token);
assert(!/Item\s*\{\s*Layout\.fillHeight:\s*true\s*\}/.test(sysCard),
  'the CPU graph must not be pushed down by a fill-height spacer');
assert(!sysCard.includes('Measuring system load'), 'home graph uses its labeled empty plot, not a loading message');
const sysPage = fs.readFileSync(process.env.ROOT + '/panels/SystemPage.qml', 'utf8');
assert.equal((sysPage.match(/UsageRing {/g) || []).length, 3);
for (const token of ['system-processor-panel', 'system-usage-panel',
  'system-network-panel', 'system-device-panel', 'SystemService.cpuHistory',
  'SystemService.downHistory', 'SystemService.upHistory',
  'SystemService.historyWindowLabel', 'NetworkService.statusLabel',
  'NetworkService.signalPercent', 'HyprlandService.primaryMonitor',
  'SystemService.gpuModel', 'SystemService.osName', 'SystemService.kernelRelease',
  'BatteryService.healthPercentageInt', '0–100%', 'SystemService.memoryUsage', 'SystemService.diskUsage'])
  assert(sysPage.includes(token), 'System details view missing ' + token);
assert(!sysPage.includes('Waiting for network samples')
  && !sysPage.includes('Measuring network traffic'), 'network panel should render its labeled plot without a first-open loading label');
// A first CPU or network sample should be drawable immediately as a point,
// not wait for a fabricated two-point trend.
const graphProbe = {root:{capacity:60, lineWidth:1.5, scaleMax:1}, width:150, height:36};
vm.createContext(graphProbe);
vm.runInContext(methods('/components/HistoryGraph.qml',
  'function points(series: var): var {', '// Midpoint quadratic smoothing'), graphProbe);
const firstGraphPoint = graphProbe.points([0.42]);
assert.equal(firstGraphPoint.length, 1);
assert(firstGraphPoint[0].x >= 145 && firstGraphPoint[0].x < graphProbe.width);
assert(firstGraphPoint[0].y > 0 && firstGraphPoint[0].y < graphProbe.height);
// CPU/RAM gauges should not claim zero before data is available.
const metrics = {cpuUsage:0, cpuAvailable:false, previousCpuTotal:0, previousCpuIdle:0,
  memoryUsage:0, memoryAvailable:false, memoryTotalBytes:0, memoryUsedBytes:0};
vm.createContext(metrics);
vm.runInContext(methods('/services/SystemService.qml', 'function parseCpu(', 'function parseUptime('), metrics);
metrics.parseCpu('cpu 10 0 10 80 0');
assert.equal(metrics.cpuAvailable, false);
metrics.parseCpu('cpu 20 0 20 160 0');
assert.equal(metrics.cpuAvailable, true);
assert(Math.abs(metrics.cpuUsage - 0.2) < 0.001);
metrics.parseCpu('cpu 30 0 30 240 0 0 0 0 10 0\ncpu0 500 0 500 500 0');
assert(Math.abs(metrics.cpuUsage - 0.2) < 0.001, 'guest time is already included in user time');
metrics.parseMemory('MemTotal: 100 kB\nMemAvailable: 25 kB');
assert.equal(metrics.memoryAvailable, true); assert.equal(metrics.memoryUsage, 0.75);
metrics.parseMemory('invalid'); assert.equal(metrics.memoryAvailable, false);
// Network rates: per-second deltas, virtual interfaces ignored, and a
// counter reset clears the rate instead of repeating the last one.
Object.assign(metrics, {networkDownRate:0, networkUpRate:0, networkAvailable:false,
  networkInterface:'', previousNetworkTime:0,
  previousInterfaceBytes:{}, historyLength:3, cpuHistory:[], downHistory:[], upHistory:[],
  virtualInterfacePattern:/^(lo|br|veth|docker|virbr|vnet|tap|tun|wg|tailscale|zt|vmnet|vboxnet|podman|cni|flannel)/});
const iface = (name, rx, tx) => ' ' + name + ': ' + rx + ' 1 0 0 0 0 0 0 ' + tx + ' 1 0 0 0 0 0 0\n';
const netdev = (wlan, eth, virtualBytes) => 'Inter-|   Receive\n face |bytes\n'
  + iface('lo', virtualBytes, virtualBytes) + iface('wlan0', wlan[0], wlan[1])
  + iface('eth0', eth, eth) + iface('docker0', virtualBytes, virtualBytes)
  + iface('br0', virtualBytes, virtualBytes) + iface('wg0', virtualBytes, virtualBytes);
metrics.parseNetwork(netdev([1000, 500], 900000, 1000), 10000);
assert.equal(metrics.networkAvailable, false);
assert.equal(metrics.networkInterface, 'eth0');  // most traffic overall, before any deltas
metrics.parseNetwork(netdev([5096, 2548], 900000, 7777777), 12000);
assert.equal(metrics.networkAvailable, true);
assert.equal(metrics.networkDownRate, 2048); assert.equal(metrics.networkUpRate, 1024);
assert.equal(metrics.networkInterface, 'wlan0');  // the one moving bytes now
metrics.parseNetwork(netdev([5096, 2548], 900000, 9999999), 14000);
assert.equal(metrics.networkDownRate, 0); assert.equal(metrics.networkInterface, 'wlan0');
metrics.parseNetwork(netdev([10, 10], 10, 0), 16000);
assert.equal(metrics.networkDownRate, 0); assert.equal(metrics.networkUpRate, 0);
metrics.parseNetwork(iface('wlan0', 110, 60), 16500);
assert.equal(metrics.networkDownRate, 200); assert.equal(metrics.networkUpRate, 100);
metrics.parseNetwork(netdev([210, 110], 900000, 0), 17000);
assert.equal(metrics.networkDownRate, 200); assert.equal(metrics.networkUpRate, 100);
assert.equal(metrics.networkInterface, 'wlan0');
metrics.parseNetwork('garbage', 18000); assert.equal(metrics.networkAvailable, false);
assert.equal(metrics.formatRate(0), '0 KB/s'); assert.equal(metrics.formatRate(512), '512 B/s');
assert.equal(metrics.formatRate(5427), '5.3 KB/s'); assert.equal(metrics.formatRate(3 * 1048576), '3.0 MB/s');
// Histories keep the newest historyLength samples, oldest first, and keep
// moving (as zeros) while a reading is unavailable.
metrics.cpuAvailable = true; metrics.networkAvailable = true;
metrics.networkDownRate = 100; metrics.networkUpRate = 50;
for (const value of [0.1, 0.2, 0.3, 0.4]) { metrics.cpuUsage = value; metrics.recordHistory(); }
assert.deepStrictEqual(metrics.cpuHistory, [0.2, 0.3, 0.4]);
assert.deepStrictEqual(metrics.downHistory, [100, 100, 100]);
assert.deepStrictEqual(metrics.upHistory, [50, 50, 50]);
metrics.networkAvailable = false; metrics.recordHistory();
assert.deepStrictEqual(metrics.downHistory, [100, 100, 0]);
assert.deepStrictEqual(metrics.upHistory, [50, 50, 0]);
// One reading taken while hidden stands for the intervals it averaged:
// it fills that many points, never more than the graph holds.
metrics.networkAvailable = true; metrics.cpuUsage = 0.9; metrics.recordHistory(2);
assert.deepStrictEqual(metrics.cpuHistory, [0.4, 0.9, 0.9]);
metrics.cpuUsage = 0.5; metrics.recordHistory(50);
assert.deepStrictEqual(metrics.cpuHistory, [0.5, 0.5, 0.5]);
metrics.cpuUsage = 0.7; metrics.recordHistory(0);
assert.deepStrictEqual(metrics.cpuHistory, [0.5, 0.5, 0.7]);
const hardware = {console, storageAvailable:false, temperatureAvailable:false,
  cpuTemperaturePath:'', gpuTemperaturePath:'', gpuLoadPath:'', gpuUsageAvailable:false,
  gpuTemperatureAvailable:false, lastStorageRead:0, storageVisible:true,
  Config:{system:{storageInterval:30000}}, Date:{now:()=>100000},
  storageTimer:{stop(){},start(){this.scheduled=true;}}, diskQuery:{running:false}};
vm.createContext(hardware);
vm.runInContext(methods('/services/SystemService.qml', 'function parseTemperature(', 'function formatBytes('), hardware);
hardware.applySensorPaths(JSON.stringify({thermal:'/sys/cpu',gpuLoad:'/sys/load'}));
assert.equal(hardware.cpuTemperaturePath, '/sys/cpu');
assert.equal(hardware.gpuLoadPath, '/sys/load');
hardware.parseTemperature('65000');
assert.equal(hardware.temperature,65);
hardware.parseTemperature(' ');
assert.equal(hardware.temperatureAvailable,false);
hardware.parseGpuUsage('0');
assert.equal(hardware.gpuUsageAvailable,true);
hardware.parseGpuUsage('');
assert.equal(hardware.gpuUsageAvailable,false);
assert.equal(hardware.parseDisk('header\n100 40 60 40% /'),true);
assert.equal(hardware.diskUsage,0.4);
assert.equal(hardware.parseDisk('bad'),false);
vm.runInContext(methods('/services/SystemService.qml', 'function scheduleStorage(', 'property Timer storageTimer:'), hardware);
hardware.scheduleStorage();
assert(hardware.diskQuery.running);
hardware.diskQuery.running=false;
hardware.lastStorageRead=95000;
hardware.scheduleStorage();
assert(!hardware.diskQuery.running && hardware.storageTimer.scheduled);
assert.equal(hardware.storageTimer.interval,25000);
hardware.lastStorageRead=70000;
hardware.storageVisible=false;
hardware.scheduleStorage();
assert(!hardware.diskQuery.running);
hardware.storageVisible=true;
hardware.scheduleStorage();
assert(hardware.diskQuery.running);
// The standalone wallpaper picker follows the same persisted corner choice.
const picker = {validTransitions:['fade','slide'], settingsCornerStyle:'balanced',
  settingsTransition:'fade', settingsDuration:0.9, settingsReducedMotion:false,
  settingsTargetAll:false, console};
vm.createContext(picker);
vm.runInContext(methods('/picker/theme/Zn.qml', 'function loadSettings(',
  'property FileView settingsFile:'), picker);
picker.loadSettings(JSON.stringify({appearance:{cornerStyle:'round'}, wallpaper:{transition:'slide'}}));
assert.equal(picker.settingsCornerStyle, 'round'); assert.equal(picker.settingsTransition, 'slide');
picker.loadSettings(JSON.stringify({appearance:{cornerStyle:'unexpected'}}));
assert.equal(picker.settingsCornerStyle, 'balanced');
// Battery health: the fuel gauge's figure swings between days (re-learns,
// charge limits); the shown figure is a slow, stable 30-day median.
const health = {};
vm.createContext(health);
vm.runInContext(fs.readFileSync(process.env.ROOT + '/services/BatteryHealth.js', 'utf8')
  .replace(/^\.pragma library\s*/, ''), health);
const healthDay = n => new Date(2026, 0, 1 + n, 12);
const healthRun = (state, key, days, reading, perDay = 4, start = 0) => {
  const shown = [];
  for (let d = start; d < start + days; d++) {
    for (let i = 0; i < perDay; i++) state = health.record(state, key, reading(d, i), healthDay(d));
    const p = health.present(state, healthDay(d)); state = p.state; shown.push(p.shown);
  }
  return {state, shown};
};
// Readings jumping 81..93 around 87: after the first week it sits still.
let jitter = healthRun({}, 'DELL|BAT0', 40, (d, i) => 87 + [6, -6, 3, -4, 5, -2][(d * 4 + i) % 6]
  + (d % 5 === 0 ? -9 : 0));
const settled = jitter.shown.slice(7);
assert.ok(Math.max(...settled) - Math.min(...settled) <= 1, 'jittery gauge must not move the figure: ' + settled);
assert.ok(settled.every(v => v >= 85 && v <= 88), 'jittery gauge: figure near 87: ' + settled);
let changes = 0;
for (let i = 1; i < settled.length; i++) if (settled[i] !== settled[i - 1]) changes++;
assert.ok(changes <= 2, 'the figure must not flicker: ' + settled);
// Real wear (90 -> 84 over 90 days) still shows, a little behind.
let wear = healthRun({}, 'DELL|BAT0', 90, d => 90 - d * 6 / 90);
assert.ok(wear.shown[89] <= 86 && wear.shown[89] >= 84, 'wear must show: ' + wear.shown[89]);
for (let i = 1; i < wear.shown.length; i++)
  assert.ok(wear.shown[i] <= wear.shown[i - 1], 'slow wear never goes up: ' + wear.shown);
// Only 90 days are kept, one entry per day.
assert.ok(wear.state.days.length <= 90 && new Set(wear.state.days.map(e => e.d)).size === wear.state.days.length);
// A new battery of the same model: three days far above, then it follows.
let swap = healthRun(wear.state, 'DELL|BAT0', 4, () => 99, 4, 90);
assert.ok(swap.shown[3] >= 98, 'a replaced battery must show its own health: ' + swap.shown);
// A different battery starts over; over-design readings are 100 %.
let other = healthRun(wear.state, 'LGC|BAT1', 1, () => 104, 1, 90);
assert.equal(other.shown[0], 100); assert.equal(other.state.days.length, 1);
// Junk in the file or readings is ignored.
let junk = health.record({key: 'DELL|BAT0', shown: 'x', days: [{d: 'bad', v: 50, n: 1}, null, {d: '2026-01-01', v: NaN, n: 1}]},
  'DELL|BAT0', 0, healthDay(0));
assert.equal(junk.days.length, 0);
assert.equal(health.present(junk, healthDay(0)).shown, 0);
// Display map: physical modes, negative positions, scale and rotation are
// normalized without applying any compositor changes.
const displayModel = {};
vm.createContext(displayModel);
vm.runInContext(fs.readFileSync(process.env.ROOT + '/panels/DisplayModel.js', 'utf8')
  .replace(/^\.pragma library\s*/, ''), displayModel);
const rawDisplays = [
  {name:'eDP-1', width:1920,height:1080,scale:1.5,x:0,y:0,transform:0,refreshRate:59.94,
    currentFormat:'XRGB2101010', availableModes:['1280x720@60Hz','1920x1080@59.94Hz',
      '1920x1080@144Hz','1920x1080@144Hz','bogus','999999x1@60Hz']},
  {name:'HDMI-A-1',width:1920,height:1080,scale:1.5,x:-720,y:-100,transform:1,refreshRate:144},
  {name:'DP-2',width:1920,height:1080,scale:1,x:0,y:0,transform:0,mirrorOf:'eDP-1'},
  {name:'DP-3',width:1920,height:1080,scale:1,x:0,y:0,transform:0,mirrorOf:1},
  {name:'bad',width:1920,height:1080,scale:0,x:0,y:0,transform:0},
  {name:'disabled',width:1920,height:1080,scale:1,x:0,y:0,transform:0,disabled:true}
];
const islandFitGeometry = {};
vm.createContext(islandFitGeometry);
vm.runInContext(fs.readFileSync(process.env.ROOT + '/island/IslandGeometry.js', 'utf8')
  .replace(/^\.pragma library\s*/, ''), islandFitGeometry);
assert.equal(islandFitGeometry.fitExpanded(1.2, 800, 500, 1600, 900), 1.2);
assert.equal(islandFitGeometry.fitExpanded(1, 800, 500, 400, 1000), 0.5);
assert.equal(islandFitGeometry.fitExpanded(1, 800, 500, 900, 250), 0.5);
assert.equal(islandFitGeometry.fitExpanded(1, 800, 500, 0, 0), 1);
assert.equal(islandFitGeometry.fitExpanded(0.8, 800, 500, 800, 500), 0.8);
const snapLayout = [
  {name:'A',x:0,y:0,logicalWidth:1920,logicalHeight:1080,mirrored:''},
  {name:'B',x:1920,y:0,logicalWidth:1280,logicalHeight:720,mirrored:''}
];
let snap = displayModel.nearestPlacement(snapLayout, 'B', -1270, 355);
assert.equal(snap.anchor, 'A'); assert.equal(snap.side, 'left'); assert.equal(snap.alignment, 'end');
snap = displayModel.nearestPlacement(snapLayout, 'B', 325, -715);
assert.equal(snap.side, 'above'); assert.equal(snap.alignment, 'center');
assert.equal(displayModel.nearestPlacement(snapLayout, 'missing', 0, 0), null);
assert.equal(displayModel.nearestPlacement(snapLayout, 'B', NaN, 0), null);
assert.equal(displayModel.nearestPlacement([{...snapLayout[0],mirrored:'B'}, snapLayout[1]], 'B', 0, 0), null);
assert.equal(displayModel.nearestPlacement([snapLayout[0], {...snapLayout[1],mirrored:'A'}], 'B', 0, 0), null);
const rotatedSnap = [
  {name:'A',x:0,y:0,logicalWidth:720,logicalHeight:1280,mirrored:''},
  {name:'B',x:720,y:0,logicalWidth:1280,logicalHeight:720,mirrored:''}
];
snap = displayModel.nearestPlacement(rotatedSnap, 'B', -1270, 555);
assert.equal(snap.side, 'left'); assert.equal(snap.alignment, 'end');
assert.equal(snap.x, -1280); assert.equal(snap.y, 560);
const parsedDisplays = displayModel.read(JSON.stringify(rawDisplays));
assert.equal(parsedDisplays.length, 4);
assert.equal(displayModel.fromMonitors({length: 1, 0: rawDisplays[0]}).length, 1,
  'QML list-like monitor snapshots are normalized instead of reported as read failures');
assert.throws(() => displayModel.fromMonitors({values: []}),
  /Unexpected display response/, 'unrecognized monitor responses remain genuine errors');
assert.equal(parsedDisplays[0].logicalWidth, 1280);
assert.equal(parsedDisplays[0].logicalHeight, 720);
assert.equal(parsedDisplays[0].modeFormatSupported, false);
assert.equal(parsedDisplays[0].availableModes.length, 3);
assert.equal(parsedDisplays[0].availableModes[0].value, '1920x1080@144Hz');
assert.equal(displayModel.isCurrentMode(parsedDisplays[0].availableModes[1], parsedDisplays[0]), true);
assert.equal(displayModel.isCurrentMode(parsedDisplays[0].availableModes[0], parsedDisplays[0]), false);
const modeUi = {DisplayModel: displayModel, display: parsedDisplays[0], stagedMode: '',
  stagedDisplayName: '', selectedOutputEditable: true};
vm.createContext(modeUi);
vm.runInContext(methods('/panels/DisplayScaleControl.qml', 'function syncMode(',
  'onDisplayChanged:'), modeUi);
modeUi.syncMode();
assert.equal(modeUi.stagedMode, '1920x1080@59.94Hz');
modeUi.stagedMode = '1920x1080@144Hz'; modeUi.syncMode();
assert.equal(modeUi.stagedMode, '1920x1080@144Hz');
modeUi.display = parsedDisplays[1]; modeUi.syncMode();
assert.equal(modeUi.stagedMode, '');
modeUi.displays = parsedDisplays;
modeUi.display = parsedDisplays[0];
modeUi.placementAnchor = '';
vm.runInContext(methods('/panels/DisplayScaleControl.qml', 'function syncPlacementAnchor(',
  'onDisplayChanged:'), modeUi);
modeUi.syncPlacementAnchor();
assert.equal(modeUi.placementAnchor, 'HDMI-A-1');
modeUi.display = parsedDisplays[1]; modeUi.syncPlacementAnchor();
assert.equal(modeUi.placementAnchor, 'eDP-1');
modeUi.displays = []; modeUi.syncPlacementAnchor();
assert.equal(modeUi.placementAnchor, '');
const placementCalls = [];
modeUi.display = parsedDisplays[0]; modeUi.placementAnchor = 'HDMI-A-1';
modeUi.placementAlignment = 'end'; modeUi.snapshotValid = true; modeUi.previewing = false;
modeUi.run = (action, args) => placementCalls.push([action, ...args]);
vm.runInContext(methods('/panels/DisplayScaleControl.qml', 'function startPlacement(',
  'function startMode('), modeUi);
modeUi.startPlacement('left');
assert.deepStrictEqual(placementCalls[0], ['preview-place', 'eDP-1', 'HDMI-A-1', 'left', 'end']);
modeUi.startPlacement('diagonal'); assert.equal(placementCalls.length, 1);
modeUi.previewing = true; modeUi.startPlacement('right'); assert.equal(placementCalls.length, 1);
// A slow status response cannot swallow a confirmation or apply it to a newer preview.
const decisions = [];
const confirmUi = { previewing:true, deciding:false, preview:{token:'hdmi1', deadline:120},
  process:{running:true}, inFlight:true, queuedDecision:'', queuedToken:'', secondsLeft:10,
  Date:{now:()=>110000}, run(action, args){ decisions.push([action,args[0]]); } };
vm.createContext(confirmUi);
vm.runInContext(methods('/panels/DisplayScaleControl.qml', 'function decide(', 'property string stagedMode'), confirmUi);
confirmUi.tick(); assert.equal(confirmUi.secondsLeft,10);
confirmUi.decide('keep'); assert.equal(confirmUi.queuedDecision,'keep');
confirmUi.process.running=false; confirmUi.inFlight=false; confirmUi.finishDecision();
assert.deepStrictEqual(decisions,[['keep','hdmi1']]);
confirmUi.inFlight=true; confirmUi.decide('revert'); confirmUi.preview.token='hdmi2';
confirmUi.inFlight=false; confirmUi.finishDecision(); assert.equal(decisions.length,1);
confirmUi.Date.now=()=>121000; confirmUi.tick(); confirmUi.decide('keep');
assert.equal(decisions.length,1);
confirmUi.decide('revert'); assert.deepStrictEqual(decisions[1],['revert','hdmi2']);
const blockedDisplayEdit = {display: parsedDisplays[3], message: '',
  process:{running:false}, inFlight:false};
blockedDisplayEdit.root = blockedDisplayEdit; vm.createContext(blockedDisplayEdit);
vm.runInContext(methods('/panels/DisplayScaleControl.qml', 'function run(',
  'function refresh()'), blockedDisplayEdit);
blockedDisplayEdit.run('preview-mode', ['DP-3', '1280x720@60Hz']);
assert.match(blockedDisplayEdit.message, /mirroring 1/,
  'a mirrored display should explain why ordinary display edits are refused');
assert.equal(parsedDisplays[1].logicalWidth, 720);
assert.equal(parsedDisplays[1].logicalHeight, 1280);
assert.equal(parsedDisplays[2].mirrored, 'eDP-1');
assert.equal(parsedDisplays[3].mirrored, '1', 'numeric Hyprland mirror ids must stay non-editable');
const bounds = displayModel.bounds(parsedDisplays);
assert.equal(bounds.x, -720); assert.equal(bounds.y, -100);
assert.equal(bounds.width, 2640); assert.equal(bounds.height, 1280);
assert.equal(displayModel.orientation(7), 'Flipped 270°');
assert.equal(displayModel.rotationTransform(0, 1), 1);
assert.equal(displayModel.rotationTransform(4, 1), 5);
assert.equal(displayModel.rotationTransform(7, 0), 4);
assert.equal(displayModel.rotationTransform(8, 0), -1);
assert.equal(displayModel.rotationTransform(0, 4), -1);
assert.equal(displayModel.bounds([]).width, 1);
assert.throws(() => displayModel.read('{}'));
assert.throws(() => displayModel.read('not json'));
const displayRetry = {running:false, interval:120,
  stop() { this.running = false; }, restart() { this.running = true; }};
const overview = {DisplayModel: displayModel, displays: [], selectedName: '',
  loaded: false, initialReadFailures: 0, errorMessage: '', active: true,
  placementCandidate: null, initialReadRetry: displayRetry, console:{warn(){}},
  HyprlandService: {monitors: JSON.parse(JSON.stringify(rawDisplays))}};
vm.createContext(overview);
vm.runInContext(methods('/panels/DisplayOverview.qml', 'function refresh()',
  'onActiveChanged:'), overview);
overview.refresh();
assert.equal(overview.selectedName, 'eDP-1');
overview.selectedName = 'HDMI-A-1';
overview.refresh();
assert.equal(overview.selectedName, 'HDMI-A-1');
overview.HyprlandService.monitors = [];
overview.refresh();
assert.equal(overview.selectedName, '');
assert(overview.errorMessage.length === 0, 'an empty monitor model is a valid no-display state');
overview.HyprlandService.monitors = [rawDisplays[0]];
overview.refresh();
assert.equal(overview.selectedName, 'eDP-1');
// First-frame monitor model timing is retried quietly; a malformed snapshot
// that persists is reported as a display read failure, not a Loader delay.
overview.HyprlandService.monitors = {values: []};
overview.loaded = false; overview.initialReadFailures = 0;
overview.refresh();
assert.equal(overview.errorMessage, '');
assert.equal(overview.initialReadFailures, 1);
assert.equal(displayRetry.running, true);
overview.refresh(); overview.refresh();
assert.equal(overview.errorMessage, '');
overview.refresh();
assert.match(overview.errorMessage, /Could not read the display layout/);
assert.equal(overview.initialReadFailures, 3);
overview.loaded = true;
overview.HyprlandService.monitors = {};
overview.refresh();
assert.match(overview.errorMessage, /Could not read the display layout/);
assert.equal(overview.displays.length, 1, 'a failed refresh preserves the last good layout');
const displayOverviewSource = fs.readFileSync(process.env.ROOT + '/panels/DisplayOverview.qml', 'utf8');
assert(displayOverviewSource.includes('id: refreshDebounce')
  && displayOverviewSource.includes('refreshDebounce.restart()'),
  'topology changes schedule a real debounce timer');
assert(!displayOverviewSource.includes('Loading displays…'),
  'a display Loader timing gap does not show a first-open loading message');
// Saved-preset UI validates presentation and requires confirmation before
// replacing or removing a saved entry.
const profileActions = [];
const profileUi = {selectedName:'eDP-1', saved:false, pendingConfirmation:'',
  run(action) { profileActions.push(action); }};
vm.createContext(profileUi);
vm.runInContext(methods('/panels/DisplayProfileControl.qml', 'function validProfile(',
  'function run('), profileUi);
vm.runInContext(methods('/panels/DisplayProfileControl.qml', 'function requestSave(',
  'onSelectedNameChanged:'), profileUi);
assert(profileUi.validProfile({name:'eDP-1',mode:'1920x1080@60Hz', x:0,y:0,scale:1,transform:0}));
assert(!profileUi.validProfile({name:'eDP-1',mode:'bad', x:0,y:0,scale:1,transform:0}));
assert(!profileUi.validProfile({name:'DP-1',mode:'1920x1080@60Hz', x:0,y:0,scale:1,transform:0}));
profileUi.requestSave(); assert.deepStrictEqual(profileActions, ['profile-save']);
profileUi.saved = true; profileUi.requestSave();
assert.equal(profileUi.pendingConfirmation, 'profile-save'); assert.equal(profileActions.length, 1);
profileUi.confirm(); assert.deepStrictEqual(profileActions, ['profile-save','profile-save']);
profileUi.requestRemove(); assert.equal(profileUi.pendingConfirmation, 'profile-delete');
assert.equal(profileActions.length, 2); profileUi.confirm();
assert.deepStrictEqual(profileActions, ['profile-save','profile-save','profile-delete']);
const mirroredProfile = {active:true, selectedName:'DP-3', display:{mirrored:'1'},
  message:'', profileQuery:{running:false}, inFlight:false, snapshotValid:true,
  previewing:false, controllerBusy:false};
mirroredProfile.root = mirroredProfile; vm.createContext(mirroredProfile);
vm.runInContext(methods('/panels/DisplayProfileControl.qml', 'function run(action:',
  'function reload()'), mirroredProfile);
mirroredProfile.run('profile-save');
assert.match(mirroredProfile.message, /Stop mirroring before saving/);
assert.equal(mirroredProfile.inFlight, false, 'mirrored presets are blocked before starting a helper');
console.log('Display topology model tests passed.');
console.log('Saved Wi-Fi selection/fallback and metric parsing tests passed.');

// AlertService: battery warnings once per stage, suspend at 3% after a
// countdown, cancelled by plugging in; disk warning once, re-armed with room.
const sent = [], spawned = [];
const alertTimer = () => ({running: false, restart() { this.running = true; }, stop() { this.running = false; }});
const alerts = {lowPercent: 10, criticalPercent: 5, suspendPercent: 3, gib: 1073741824,
  started: true, batteryStage: 0, diskWarned: false, portalWarned: false, portalProbe: 'http://neverssl.com',
  highestSeen: -1, confirming: false,
  BatteryService: {available: true, percentageInt: 50, onBattery: true, discharging: true, readingValid: true,
    dischargeMeasured: true, timeToEmpty: 0, formatDuration: () => ''},
  NetworkService: {captivePortal: false, ssid: 'Campus'},
  Quickshell: {shellDir: '/m', execDetached(args) { spawned.push(args); }},
  suspendCountdown: alertTimer(), resumeRearm: alertTimer(), batteryConfirm: alertTimer()};
alerts.root = alerts; vm.createContext(alerts);
vm.runInContext(methods('/services/AlertService.qml', 'function stageFor(', 'property Connections batteryWatch'), alerts);
alerts.notify = (app, urgency, icon, title) => sent.push(urgency + ':' + title);
// Battery warnings have their own sounds (they play even in Do not disturb).
const batterySounds = [];
alerts.notifyBattery = (urgency, icon, title, body, sound) => {
  sent.push(urgency + ':' + title); batterySounds.push(sound);
};
// A new warning waits for batteryConfirm; `hold` lets it fire (the reading
// held), as the timer would 20 s later.
const confirmNow = () => {
  if (!alerts.batteryConfirm.running) return;
  alerts.batteryConfirm.running = false; alerts.confirming = true; alerts.evaluateBattery(); alerts.confirming = false;
};
const level = (percent, onBattery = true, hold = true) => {
  alerts.BatteryService.percentageInt = percent; alerts.BatteryService.onBattery = onBattery;
  alerts.BatteryService.discharging = onBattery; alerts.evaluateBattery();
  if (hold) confirmNow();
};
level(40); level(11); assert.deepStrictEqual(sent, []);
level(10); level(9); level(10); assert.deepStrictEqual(sent, ['normal:Battery low']);
level(5); assert.equal(sent[1], 'critical:Battery very low');
level(3); assert.equal(sent[2], 'critical:Battery almost empty'); assert(alerts.suspendCountdown.running);
assert.deepStrictEqual(batterySounds, ['battery-low', 'battery-critical', 'battery-critical']);
level(3); assert.equal(sent.length, 3, 'one warning per stage');
level(3, false); assert(!alerts.suspendCountdown.running, 'plugging in cancels the suspend');
assert.equal(sent[3], 'normal:Suspend cancelled'); assert.equal(alerts.batteryStage, 0);
// Starting already at 4% skips the low notice; a countdown that ends on an
// empty battery suspends, one that ends after plugging in does not.
sent.length = 0; level(4); assert.deepStrictEqual(sent, ['critical:Battery very low']);
level(2); alerts.suspendNow(); assert.equal(JSON.stringify(spawned.pop()), '["systemctl","suspend"]');
assert(alerts.resumeRearm.running, 'waking on an empty battery warns again later');
alerts.BatteryService.onBattery = false; alerts.BatteryService.discharging = false; alerts.suspendNow(); assert.equal(spawned.length, 0);
// Noise around the threshold does not re-warn; charging back past 13% re-arms.
level(12, false); sent.length = 0; level(10); level(11); level(10); assert.equal(sent.length, 1);
level(13); level(10); assert.equal(sent.length, 2);
// Boot: UPower lists the battery before its charge is known (0%, no
// capacity), then corrects it. Neither that nor a low reading corrected
// before the confirmation delay ends is announced.
level(80, false); sent.length = 0;
alerts.BatteryService.readingValid = false; level(0); assert.deepStrictEqual(sent, [], 'unknown charge is not empty');
alerts.BatteryService.readingValid = true; level(0, true, false);
assert(alerts.batteryConfirm.running, 'a new warning waits'); level(76, true, false);
assert(!alerts.batteryConfirm.running); confirmNow(); assert.deepStrictEqual(sent, [], 'corrected reading');
// A phantom battery (desktop boards) stuck at 4% without any measured draw
// never warns; a real one without a draw reading warns once it falls.
level(80, false); alerts.BatteryService.dischargeMeasured = false;
level(4); level(4); assert.deepStrictEqual(sent, [], 'phantom battery');
level(3); assert.deepStrictEqual(sent, ['critical:Battery almost empty']);
alerts.suspendCountdown.stop(); alerts.BatteryService.dischargeMeasured = true; level(80, false); sent.length = 0;
// Disk: 10% of the disk within 2..10 GiB.
const G = alerts.gib;
assert.equal(alerts.diskThreshold(16 * G), 2 * G); assert.equal(alerts.diskThreshold(32 * G), 3.2 * G);
assert.equal(alerts.diskThreshold(1000 * G), 10 * G);
sent.length = 0; alerts.evaluateDisk('Avail 1B-blocks\n' + 2.5 * G + ' ' + 32 * G + '\n');
alerts.evaluateDisk(2.5 * G + ' ' + 32 * G); assert.deepStrictEqual(sent, ['normal:Disk almost full']);
alerts.evaluateDisk(3.5 * G + ' ' + 32 * G); assert(alerts.diskWarned, 'a little room does not re-arm');
alerts.evaluateDisk(8 * G + ' ' + 32 * G); assert(!alerts.diskWarned);
alerts.evaluateDisk('garbage'); assert.equal(sent.length, 1);
// Captive portal: one card with a Sign in button, again after it clears.
alerts.evaluatePortal(); assert.equal(spawned.length, 0);
alerts.NetworkService.captivePortal = true; alerts.evaluatePortal(); alerts.evaluatePortal();
assert.equal(spawned.length, 1); assert.equal(spawned[0][2], 'http://neverssl.com');
assert.equal(spawned[0][7], 'Sign in'); assert(spawned[0][6].startsWith('Campus asks you'));
alerts.NetworkService.captivePortal = false; alerts.evaluatePortal();
alerts.NetworkService.captivePortal = true; alerts.evaluatePortal(); assert.equal(spawned.length, 2);
console.log('Battery, disk and captive portal alert tests passed.');

// NightLightService: the night window crosses midnight; weather sunrise and
// sunset replace 19:00..07:00; the chip cycles Off -> On -> Auto.
const modes = [];
const night = {defaultStart: 1140, defaultEnd: 420, mode: 'off', available: true, failures: 0,
  SettingsStore: {setNightLightMode(m) { modes.push(m); return true; }}};
night.root = night; vm.createContext(night);
vm.runInContext(methods('/services/NightLightService.qml', 'function minutesOf(', 'function sync()'), night);
const at = (h, m) => new Date(2026, 11, 9, h, m);
assert.equal(night.minutesOf('18:42', 0), 1122); assert.equal(night.minutesOf('Unavailable', 1140), 1140);
assert.equal(night.minutesOf('25:00', 7), 7); assert.equal(night.clockLabel(425), '07:05');
assert(night.isNight(at(23, 0), 1140, 420)); assert(night.isNight(at(3, 0), 1140, 420));
assert(!night.isNight(at(12, 0), 1140, 420)); assert(!night.isNight(at(7, 0), 1140, 420));
assert(night.isNight(at(19, 0), 1140, 420)); assert(!night.isNight(at(10, 0), 600, 600));
assert(night.isNight(at(2, 0), 60, 300), 'a window after midnight');
night.cycleMode(); night.mode = 'on'; night.cycleMode(); night.mode = 'auto'; night.cycleMode();
assert.deepStrictEqual(modes, ['on', 'auto', 'off']);
console.log('Night light schedule tests passed.');

JS
else
    skip 'Node not installed: notification, Wi-Fi, display-model and metrics JavaScript tests'
fi

# Large notification payloads use stdin instead of the per-argument size limit.
section "notification stdin transport"
cat > "$tmp/notifyctl_wrapper.c" <<'CW'
#include <stdlib.h>
extern int notifyctl_main(int argc, char **argv);
int main(int argc, char **argv) { return notifyctl_main(argc, argv); }
CW
gcc -Wall -Wextra -Werror "$ROOT/native/minimal-notifyctl.c" "$tmp/notifyctl_wrapper.c" -o "$tmp/minimal-native-notifyctl"
BENCH_TEST_ROOT="$tmp" python3 <<'PYTEST'
import json, os, pathlib, socket, subprocess, threading
root = pathlib.Path(os.environ['BENCH_TEST_ROOT'])
runtime = root / 'notify-runtime'
(runtime / 'minimal').mkdir(parents=True)
server = socket.socket(socket.AF_UNIX)
server.bind(str(runtime / 'minimal/notify.sock'))
server.listen(1)
received = []
def accept():
    client, _ = server.accept()
    with client:
        data = b''
        while not data.endswith(b'\n'):
            part = client.recv(65536)
            if not part: break
            data += part
        received.append(json.loads(data))
        client.sendall(b'{"ok":true}\n')
thread = threading.Thread(target=accept, daemon=True); thread.start()
payload = {'cards': [{'body': 'x' * 200000}]}
result = subprocess.run([str(root / 'minimal-native-notifyctl'), 'sync', '-'],
    input=json.dumps(payload) + '\n', capture_output=True, text=True,
    env=dict(os.environ, XDG_RUNTIME_DIR=str(runtime)), timeout=5)
thread.join(1); server.close()
assert result.returncode == 0, result.stderr
assert received[0]['cmd'] == 'sync' and len(received[0]['cards'][0]['body']) == 200000
print('Notification stdin transport test passed.')
PYTEST

# Optional real native-daemon test (CI passes the just-built Cargo binary).
section "native notification daemon"
if [[ -n "${MINIMAL_NOTIFY_TEST_BIN:-}" ]]; then
    BENCH_TEST_ROOT="$tmp" python3 <<'PYTEST'
import fcntl, json, os, pathlib, socket, subprocess, threading, time
root = pathlib.Path(os.environ['BENCH_TEST_ROOT'])
runtime = root / 'engine-runtime'
runtime.mkdir()
env = dict(os.environ, XDG_RUNTIME_DIR=str(runtime))
lock = open(runtime / ('minimal-lock-%d.lock' % os.geteuid()), 'w')
fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
process = subprocess.Popen([os.environ['MINIMAL_NOTIFY_TEST_BIN'], 'notify', 'daemon'],
                           env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
def wait(predicate, timeout=5):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        try:
            value = predicate()
            if value: return value
        except (FileNotFoundError, json.JSONDecodeError): pass
        time.sleep(.02)
    raise AssertionError('notification engine condition timed out')
def snapshot():
    return json.loads((runtime / 'minimal/notify-state.json').read_text())
def command(name, payload):
    return subprocess.run([str(root / 'minimal-native-notifyctl'), name, '-'],
        input=json.dumps(payload)+'\n', text=True, capture_output=True,
        env=env, timeout=3, check=True)
try:
    wait(lambda: (runtime / 'minimal/notify.sock').exists())
    # A fresh daemon must publish its session even before the first command.
    wait(lambda: snapshot().get('session'), timeout=3)
    # A local client trickling bytes cannot block the daemon indefinitely.
    slow = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    slow.connect(str(runtime / 'minimal/notify.sock'))
    def trickle():
        try:
            for _ in range(20):
                slow.sendall(b' '); time.sleep(.1)
        except OSError: pass
    thread = threading.Thread(target=trickle, daemon=True); thread.start()
    time.sleep(.1)
    start = time.monotonic(); command('ping', {})
    assert time.monotonic() - start < 1.5, 'slow client blocked notification engine'
    slow.close(); thread.join(timeout=2)
    # Card 4 is critical so it waits for a slot; a plain one would age in
    # the queue and go straight to history (the burst rule).
    command('sync', {'cards': [{'id': i, 'timestamp': i, 'timeout': 1000,
                                'critical': i == 4} for i in range(1, 5)]})
    state = wait(lambda: (v if (v := snapshot()).get('frozen')
                          and len(v.get('cards', [])) == 3 else None))
    assert state['overflow'] == 1
    command('hold', {'source': 'hover'})
    fcntl.flock(lock, fcntl.LOCK_UN); lock.close()
    # Long enough for the daemon's once-a-second lock check (<= 1 s) plus
    # every staggered entrance (~1.7 s) to finish under the hover hold, so
    # cards 1-3 then count down together. A shorter wait made card 4's
    # remaining time depend on where the lock check fell after the unlock.
    time.sleep(3.0)
    assert snapshot()['frozen'], 'releasing lock must not release hover'
    command('release', {'source': 'hover'})
    state = wait(lambda: (v if len((v := snapshot()).get('expired', [])) >= 3 else None))
    assert [x['id'] for x in state['expired'][:3]] == [1, 2, 3], state
    assert [x['id'] for x in state['cards']] == [4], state
    assert state['cards'][0]['remaining'] > 0.8, state
    command('sync', {'cards': [{'id': 4, 'timestamp': 4, 'timeout': 1000,
                                'critical': True}]})
    wait(lambda: not snapshot()['expired'])
    print('Native notification queue, hold and lock recovery tests passed.')
finally:
    if not lock.closed: lock.close()
    process.terminate(); process.wait(timeout=3)
PYTEST
else
    skip 'MINIMAL_NOTIFY_TEST_BIN not set: real native notification daemon test (scripts/test.sh sets it after cargo build)'
fi

# Test Rofi toggle dispatch against a fake Hyprland event socket.
section "benchmark dispatch"
cat > "$tmp/bench_wrapper.c" <<'CW'
#include <stdlib.h>
extern int bench_main(int argc, char **argv);
int main(int argc, char **argv) { return bench_main(argc, argv); }
CW
gcc -Wall -Wextra -Werror "$ROOT/native/minimal-bench.c" "$tmp/bench_wrapper.c" -o "$tmp/minimal-native-bench"
cat > "$tmp/bin/minimal-native" <<'MOCK'
#!/usr/bin/env python3
import json, os, socket, sys
sock = socket.socket(socket.AF_UNIX)
sock.connect(os.environ['MOCK_CONTROL'])
sock.sendall(json.dumps(sys.argv[1:]).encode())
sock.close()
MOCK
chmod +x "$tmp/bin/minimal-native"
BENCH_TEST_ROOT="$tmp" python3 <<'PYTEST'
import json, os, pathlib, select, socket, subprocess, threading
root = pathlib.Path(os.environ['BENCH_TEST_ROOT'])
runtime = root / 'runtime'
instance = runtime / 'hypr/test-instance'
instance.mkdir(parents=True)
events = socket.socket(socket.AF_UNIX)
events.bind(str(instance / '.socket2.sock'))
events.listen(1)
control = socket.socket(socket.AF_UNIX)
control_path = str(root / 'bench-control.sock')
control.bind(control_path)
control.listen(4)
commands = []
errors = []
def server():
    try:
        for _ in range(2):
            peer, _ = events.accept()
            for event in ('openlayer>>rofi\n', 'closelayer>>rofi\n'):
                client, _ = control.accept()
                data = b''
                while True:
                    part = client.recv(4096)
                    if not part: break
                    data += part
                client.close()
                commands.append(json.loads(data))
                peer.sendall(event.encode())
            peer.close()
    except Exception as exc:
        errors.append(exc)
thread = threading.Thread(target=server, daemon=True)
thread.start()
env = dict(os.environ, XDG_RUNTIME_DIR=str(runtime), HYPRLAND_INSTANCE_SIGNATURE='test-instance',
           MOCK_CONTROL=control_path, MINIMAL_CTL=str(root / 'bin/minimal-native'),
           PATH=str(root / 'bin') + ':' + os.environ['PATH'])
result = subprocess.run([str(root / 'minimal-native-bench'), 'launcher', '2'], env=env,
                        capture_output=True, text=True, timeout=8)
thread.join(timeout=1)
events.close(); control.close()
assert not errors, errors
assert result.returncode == 0, result.stderr
assert 'launcher   median' in result.stdout, result.stdout
assert len(commands) == 4, commands
assert all(cmd == ['ctl', 'toggle', 'launcher'] for cmd in commands), commands
print('Rofi launcher benchmark dispatch test passed.')
PYTEST

# audioctl.sh: jack/port state and Bluetooth profile switching, against a mock
# pactl that serves real-shaped JSON (cards keyed by name and as arrays).
mkdir -p "$tmp/audio/bin"
cat > "$tmp/audio/bin/pactl" <<'MOCK'
#!/bin/bash
echo "$*" >> "$PACTL_CALLS"
case "$*" in
  "-f json list sinks") cat <<'J'
[{"name":"alsa_output.pci-0000_00_1f.3.analog-stereo","active_port":"analog-output-headphones","ports":[{"name":"analog-output-speaker","description":"Speakers","type":"Speaker","availability":"availability unknown"},{"name":"analog-output-headphones","description":"Headphones","type":"Headphones","availability":"available"}]},
 {"name":"bluez_output.AA_BB_CC_DD_EE_FF.1","active_port":"headset-output","ports":[{"name":"headset-output","description":"Headset","type":"Headset","availability":"available"}]},
 {"name":"alsa_output.pci-0000_00_1f.3.hdmi-stereo","active_port":"hdmi-output-0","ports":[{"name":"hdmi-output-0","description":"HDMI / DisplayPort","type":"HDMI","availability":"not available"}]}]
J
;;
  "-f json list cards") cat <<'J'
[{"name":"alsa_card.pci-0000_00_1f.3","profiles":{"off":{"priority":0,"available":true}},"active_profile":"off"},
 {"name":"bluez_card.AA_BB_CC_DD_EE_FF","profiles":{"off":{"priority":0,"available":true},"a2dp-sink":{"priority":40,"available":true},"a2dp-sink-aac":{"priority":50,"available":true},"headset-head-unit-cvsd":{"priority":20,"available":true},"headset-head-unit":{"priority":30,"available":true}},"active_profile":"a2dp-sink-aac"},
 {"name":"bluez_card.11_22_33_44_55_66","profiles":[{"name":"a2dp-sink","priority":40,"available":true}],"active_profile":"a2dp-sink"}]
J
;;
  set-card-profile*) exit 0;;
esac
MOCK
chmod +x "$tmp/audio/bin/pactl"
export PACTL_CALLS="$tmp/audio/calls"
audioctl() { PATH="$tmp/audio/bin:$PATH" bash "$ROOT/scripts/audioctl.sh" "$@"; }
state=$(audioctl state)
expected=$(printf '%s\n' \
    $'sink\talsa_output.pci-0000_00_1f.3.analog-stereo\tHeadphones\t1' \
    $'sink\tbluez_output.AA_BB_CC_DD_EE_FF.1\tHeadset\t1' \
    $'sink\talsa_output.pci-0000_00_1f.3.hdmi-stereo\tHDMI / DisplayPort\t0' \
    $'card\tAA:BB:CC:DD:EE:FF\t1\t0' \
    $'card\t11:22:33:44:55:66\t0\t0' \
    end)
[[ "$state" == "$expected" ]] || { printf 'audioctl state mismatch:\n%s\n' "$state" >&2; exit 1; }
audioctl profile aa:bb:cc:dd:ee:ff headset
grep -qx 'set-card-profile bluez_card.AA_BB_CC_DD_EE_FF headset-head-unit' "$PACTL_CALLS"
audioctl profile AA:BB:CC:DD:EE:FF hifi
grep -qx 'set-card-profile bluez_card.AA_BB_CC_DD_EE_FF a2dp-sink-aac' "$PACTL_CALLS"
for case in '3 11:22:33:44:55:66 headset' '4 99:99:99:99:99:99 hifi' '2 not-an-address hifi' '2 AA:BB:CC:DD:EE:FF loud'; do
    read -r want addr mode <<<"$case"
    code=0; audioctl profile "$addr" "$mode" >/dev/null 2>&1 || code=$?
    [[ "$code" == "$want" ]] || { printf 'audioctl profile %s %s: exit %s, want %s\n' "$addr" "$mode" "$code" "$want" >&2; exit 1; }
done
# Without pactl (or jq) the state is valid and empty, never an error loop.
mkdir -p "$tmp/audio/nopactl"
[[ "$(PATH="$tmp/audio/nopactl" "$(command -v bash)" "$ROOT/scripts/audioctl.sh" state)" == end ]]
code=0; PATH="$tmp/audio/nopactl" "$(command -v bash)" "$ROOT/scripts/audioctl.sh" profile AA:BB:CC:DD:EE:FF hifi 2>/dev/null || code=$?
[[ $code == 5 ]]
# Profiles reported as false or "no" are not offered or selected.
sed -i 's/"headset-head-unit":{"priority":30,"available":true}/"headset-head-unit":{"priority":30,"available":false}/;
    s/"headset-head-unit-cvsd":{"priority":20,"available":true}/"headset-head-unit-cvsd":{"priority":20,"available":"no"}/' \
    "$tmp/audio/bin/pactl"
state=$(audioctl state)
grep -qx $'card\tAA:BB:CC:DD:EE:FF\t0\t0' <<<"$state"
code=0; audioctl profile AA:BB:CC:DD:EE:FF headset >/dev/null 2>&1 || code=$?
[[ $code == 3 ]] || { echo "unavailable headset profile was selected (exit $code)" >&2; exit 1; }
# A failing pactl is not an empty state: no "end" line, non-zero exit.
printf '#!/bin/sh\nexit 1\n' > "$tmp/audio/bin/pactl"
code=0; out=$(audioctl state) || code=$?
[[ $code == 1 && $out != *end* ]] || { echo "failed pactl looked like success" >&2; exit 1; }
printf 'Audio routing helper tests passed.\n'

# The shell loads a subset of Lucide (scripts/subset-icons.sh); every icon
# named in core/Icons.qml must be in it, or it renders as a blank box.
ROOT="$ROOT" python3 <<'PYTEST'
import os, re, struct
root = os.environ["ROOT"]
data = open(os.path.join(root, "assets/fonts/lucide-shell.ttf"), "rb").read()
tables = {data[12 + 16 * i:16 + 16 * i]: struct.unpack(">II", data[20 + 16 * i:28 + 16 * i])
          for i in range(struct.unpack(">H", data[4:6])[0])}
cmap = tables[b"cmap"][0]
covered = set()
for i in range(struct.unpack(">H", data[cmap + 2:cmap + 4])[0]):
    offset = cmap + struct.unpack(">I", data[cmap + 8 + 8 * i:cmap + 12 + 8 * i])[0]
    fmt = struct.unpack(">H", data[offset:offset + 2])[0]
    if fmt == 4:
        segs = struct.unpack(">H", data[offset + 6:offset + 8])[0] // 2
        ends = struct.unpack(">%dH" % segs, data[offset + 14:offset + 14 + 2 * segs])
        starts = struct.unpack(">%dH" % segs, data[offset + 16 + 2 * segs:offset + 16 + 4 * segs])
        for start, end in zip(starts, ends):
            covered.update(range(start, end + 1))
    elif fmt == 12:
        for g in range(struct.unpack(">I", data[offset + 12:offset + 16])[0]):
            start, end, _ = struct.unpack(">III", data[offset + 16 + 12 * g:offset + 28 + 12 * g])
            covered.update(range(start, end + 1))
icons = open(os.path.join(root, "core/Icons.qml"), encoding="utf-8").read()
wanted = {int(cp, 16) for cp in re.findall(r"\\u([0-9a-fA-F]{4})", icons)}
assert len(wanted) > 50, len(wanted)
missing = sorted("U+%04X" % cp for cp in wanted - covered)
assert not missing, "run scripts/subset-icons.sh; lucide-shell.ttf lacks " + " ".join(missing)
assert "lucide-shell.ttf" in icons
PYTEST
printf 'Icon font subset tests passed.\n'

# Renaming from Zenith: an old install's folders, paths and markers move to
# the new names; nothing outside the old installer's own paths is touched.
mig="$tmp/migrate"
mh="$mig/home" mroot="$mig/root"
mkdir -p "$mroot/scripts" "$mroot/build" "$mh/.config/zenith/fastfetch" \
    "$mh/.local/state/zenith/picker" "$mh/.local/state/zenith-backups/install-old" \
    "$mh/.local/state/zenith-backups/clash" "$mh/.local/state/minimal-backups/clash" \
    "$mh/.local/share/zenith/wallpapers" "$mh/Videos/Zenith Login" "$mh/.config/hypr" \
    "$mh/.config/kitty" "$mh/.local/bin"
git init -q "$mroot" && git -C "$mroot" remote add origin https://github.com/AnesuBlessed/zenith.git
touch "$mroot/scripts/zenith-fetch.sh" "$mroot/build/zenith-native" "$mh/.config/kitty/zenith-theme.conf"
printf '{"wallpaper":"%s"}\n' "$mh/.local/share/zenith/wallpapers/a.jpg" > "$mh/.config/zenith/settings.json"
ln -s "$mh/.local/share/zenith/wallpapers/a.jpg" "$mh/.local/state/zenith/picker/a.jpg"
ln -s "$mh/.config/zenith/fastfetch" "$mh/.config/fastfetch"
printf '%s\n' '-- ZENITH-MANAGED-SHORTCUTS' 'bind()' > "$mh/.config/hypr/shortcuts.lua"
printf '%s\n' 'font_size 11' '# ZENITH-MANAGED-TERMINAL' "include $mh/.config/kitty/zenith-theme.conf" \
    > "$mh/.config/kitty/kitty.conf"
# The checkout itself moved from $mig/zenith (minimal-update does that).
old_root="$mig/zenith"
printf '%s\n' "$old_root" > "$mh/.config/zenith/root"
printf '%s\n' '# Project Zenith prompt' "[ -f \"$old_root/scripts/prompt.sh\" ] && source \"$old_root/scripts/prompt.sh\"" \
    '# my own zenith notes' > "$mh/.bashrc"
mkdir -p "$mh/.config/fish/functions"
ln -s "$old_root/scripts/prompt.fish" "$mh/.config/fish/functions/fish_prompt.fish"
mkdir -p "$mh/.config/fish/conf.d"
printf '%s\n' 'set -g fish_greeting' "source $mh/zenith/scripts/prompt.fish" > "$mh/.config/fish/config.fish"
printf '%s\n' "  source '~/.config/zenith/scripts/prompt.fish'" 'echo zenith' > "$mh/.config/fish/conf.d/mine.fish"
ln -s "$old_root/scripts/minimal-fetch.sh" "$mh/.local/bin/minimal-fetch"
printf '%s\n' "$old_root/assets/wallpapers/default.jpg" > "$mh/.local/state/zenith/current_wallpaper"
printf '%s\n' "$mig/zenith-other/x" > "$mh/.local/state/zenith/sibling"
ln -s "$mroot/scripts/zenith-fetch.sh" "$mh/.local/bin/zenith-fetch"
ln -s /usr/bin/true "$mh/.local/bin/zenith-login-preview"
run_migration() {
    env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME -u XDG_DATA_HOME \
        HOME="$mh" MINIMAL_ROOT="$mroot" bash "$ROOT/scripts/migrate-legacy.sh"
}
# install.sh writes its live log under the new state folder while this runs.
mkdir -p "$mh/.local/state/minimal/install-logs"
live_log="$mh/.local/state/minimal/install-logs/install-test.log"
printf 'migrate: merged %s into x\n' "$mh/.local/state/zenith" > "$live_log"
live_inode=$(stat -c %i "$live_log")
migration_log=$(run_migration)
[[ $(stat -c %i "$live_log") == "$live_inode" ]] \
    || fail "the live install log must keep its file (the progress view stops otherwise)"
grep -qF "$mh/.local/state/zenith into" "$live_log" || fail "the install log must not be rewritten"
[[ ! -e $mh/.config/zenith && -f $mh/.config/minimal/settings.json ]] || fail "config folder not moved"
grep -qF "$mh/.local/share/minimal/wallpapers/a.jpg" "$mh/.config/minimal/settings.json" \
    || fail "stored wallpaper path not rewritten"
[[ $(readlink "$mh/.local/state/minimal/picker/a.jpg") == "$mh/.local/share/minimal/wallpapers/a.jpg" ]] \
    || fail "picker link not repointed"
[[ $(readlink "$mh/.config/fastfetch") == "$mh/.config/minimal/fastfetch" ]] || fail "fastfetch link"
[[ -d $mh/.local/state/minimal-backups/install-old && -d $mh/.local/state/zenith-backups/clash ]] \
    || fail "backups must merge without overwriting"
grep -q 'stay in' <<< "$migration_log" || fail "a clash must be reported"
[[ -d "$mh/Videos/Minimal Login" && ! -e "$mh/Videos/Zenith Login" ]] || fail "login video folder"
[[ $(sed -n 1p "$mh/.config/hypr/shortcuts.lua") == '-- MINIMAL-MANAGED-SHORTCUTS' ]] || fail "shortcut marker"
grep -qxF "include $mh/.config/kitty/minimal-theme.conf" "$mh/.config/kitty/kitty.conf" || fail "kitty include"
[[ -f $mh/.config/kitty/minimal-theme.conf && ! -e $mh/.config/kitty/zenith-theme.conf ]] || fail "kitty theme"
[[ $(cat "$mh/.bashrc") == "# Project Minimal prompt"$'\n'"[ -f \"$mroot/scripts/prompt.sh\" ] && source \"$mroot/scripts/prompt.sh\""$'\n'"# my own zenith notes" ]] \
    || fail "bashrc lines"
[[ $(readlink "$mh/.config/fish/functions/fish_prompt.fish") == "$mroot/scripts/prompt.fish" ]] || fail "fish prompt link"
[[ $(cat "$mh/.config/fish/config.fish") == $'set -g fish_greeting\nsource ~/.config/minimal/scripts/prompt.fish' ]] \
    || fail "fish source line: $(cat "$mh/.config/fish/config.fish")"
[[ $(cat "$mh/.config/fish/conf.d/mine.fish") == $'  source ~/.config/minimal/scripts/prompt.fish\necho zenith' ]] \
    || fail "fish conf.d line: $(cat "$mh/.config/fish/conf.d/mine.fish")"
[[ $(readlink "$mh/.local/bin/minimal-fetch") == "$mroot/scripts/minimal-fetch.sh" ]] || fail "command link"
[[ $(cat "$mh/.local/state/minimal/current_wallpaper") == "$mroot/assets/wallpapers/default.jpg" ]] \
    || fail "stored checkout path not rewritten"
[[ $(cat "$mh/.local/state/minimal/sibling") == "$mig/zenith-other/x" ]] || fail "a sibling folder must not change"
[[ ! -e $mh/.local/bin/zenith-fetch && -L $mh/.local/bin/zenith-login-preview ]] \
    || fail "only links into the checkout may be removed"
[[ ! -e $mroot/build/zenith-native ]] || fail "old binary kept"
[[ $(git -C "$mroot" remote get-url origin) == https://github.com/AnesuBlessed/minimal.git ]] || fail "remote"
# Leftovers that clash stay behind; later runs neither repeat the note nor
# rewrite anything.
[[ -d $mh/.local/state/zenith-backups/clash ]] || fail "the clashing leftover must still exist"
printf '%s\n' "$mroot" > "$mh/.config/minimal/root"  # install.sh records the checkout
before=$(cd "$mh" && find . -printf '%p %l\n' | sort)
repeat_log=$(run_migration); [[ -z $repeat_log ]] || fail "a repeat run with only clashing leftovers must be silent: $repeat_log"
[[ $(cd "$mh" && find . -printf '%p %l\n' | sort) == "$before" ]] || fail "a second migration must change nothing"
printf 'Legacy name migration tests passed.\n'

# blur-saver.sh: blur off on battery, back on with AC, but only blur it
# turned off itself, and only within the same Hyprland instance.
section "blur saver"
blur=$tmp/blur
mkdir -p "$blur/bin" "$blur/run" "$blur/build"
cat > "$blur/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
echo "$*" >> "$BLUR_LOG"
if [[ $1 == -j ]]; then cat "$BLUR_STATE"; exit 0; fi
if [[ $1 == eval && $2 == hl.window_rule* ]]; then exit 0; fi
if [[ $1 == eval ]]; then
    value=true; [[ $2 == *"enabled = false"* ]] && value=false
    printf '{"option":"decoration:blur:enabled","bool":%s,"set":true}\n' "$value" > "$BLUR_STATE"
    echo ok
fi
MOCK
chmod +x "$blur/bin/hyprctl"
# Mock minimal-native blur: same logic as native/src/blur.rs, in shell so
# the test runs without a Rust toolchain.
cat > "$blur/build/minimal-native" <<'MOCKNATIVE'
#!/usr/bin/env bash
mode=${2:-}
case $mode in on|off) ;; *) exit 2 ;; esac
signature=${HYPRLAND_INSTANCE_SIGNATURE:-}
[[ -n $signature && -n ${XDG_RUNTIME_DIR:-} && -d "$XDG_RUNTIME_DIR" ]] || exit 0
marker="$XDG_RUNTIME_DIR/minimal-blur-saver"
set_blur() {
    local v=$1
    hyprctl eval "hl.config({ decoration = { blur = { enabled = $v } } })" >/dev/null 2>&1 || return 1
    hyprctl eval "hl.window_rule({ name = \"minimal_unblurred_opaque\", enabled = $([ "$v" = true ] && echo false || echo true) })" >/dev/null 2>&1 || true
}
if [[ $mode == off ]]; then
    enabled=$(hyprctl -j getoption decoration:blur:enabled 2>/dev/null)
    case $enabled in *'"int":1'*|*'"bool":true'*) ;; *) exit 0 ;; esac
    set_blur false && echo "$signature" > "$marker"
else
    [[ -f $marker ]] || exit 0
    [[ $(cat "$marker") == "$signature" ]] || { rm -f "$marker"; exit 0; }
    set_blur true && rm -f "$marker"
fi
MOCKNATIVE
chmod +x "$blur/build/minimal-native"
(
    export PATH="$blur/bin:$PATH" BLUR_LOG="$blur/log" BLUR_STATE="$blur/state"
    export XDG_RUNTIME_DIR="$blur/run" HYPRLAND_INSTANCE_SIGNATURE=instance-a
    saver=$blur/build/minimal-native marker=$blur/run/minimal-blur-saver
    echo '{"option":"decoration:blur:enabled","int":1,"set":true}' > "$BLUR_STATE"
    "$saver" blur off || fail "blur saver off"
    grep '"bool":false' "$BLUR_STATE" >/dev/null || fail "blur must be off on battery"
    [[ $(cat "$marker") == instance-a ]] || fail "marker must name the instance"
    # Without blur every window turns opaque, so no text shows through.
    grep -F 'eval hl.window_rule({ name = "minimal_unblurred_opaque", enabled = true })' \
        "$BLUR_LOG" >/dev/null || fail "windows must turn opaque while blur is off"
    "$saver" blur off || fail "second off"
    [[ $(grep -c '^eval hl.config' "$BLUR_LOG") == 1 ]] || fail "blur already off must not be set again"
    "$saver" blur on || fail "blur saver on"
    grep '"bool":true' "$BLUR_STATE" >/dev/null || fail "AC power must restore blur"
    grep -F 'eval hl.window_rule({ name = "minimal_unblurred_opaque", enabled = false })' \
        "$BLUR_LOG" >/dev/null || fail "windows must be translucent again with blur back"
    [[ ! -e $marker ]] || fail "marker must go once blur is restored"
    # Blur the user (or hardware.lua) turned off is never switched on.
    echo '{"option":"decoration:blur:enabled","bool":false,"set":true}' > "$BLUR_STATE"
    : > "$BLUR_LOG"
    "$saver" blur off || fail "off with blur already off"
    "$saver" blur on || fail "on with blur already off"
    if grep '^eval' "$BLUR_LOG" >/dev/null; then fail "blur that was off must stay off"; fi
    # A marker from an earlier Hyprland instance is dropped, not acted on.
    echo '{"option":"decoration:blur:enabled","int":1,"set":true}' > "$BLUR_STATE"
    "$saver" blur off || fail "off before restart"
    HYPRLAND_INSTANCE_SIGNATURE=instance-b "$saver" blur on || fail "on after restart"
    [[ ! -e $marker ]] || fail "stale marker must be removed"
    grep '"bool":false' "$BLUR_STATE" >/dev/null || fail "stale marker must not restore blur"
    rc=0; "$saver" blur sideways 2>/dev/null || rc=$?
    [[ $rc == 2 ]] || fail "bad usage must exit 2, got $rc"
    env -u HYPRLAND_INSTANCE_SIGNATURE "$saver" blur off || fail "outside Hyprland must be a no-op"
)
# Reloading the config re-applies hyprland.lua's blur, so the shell has to
# re-assert the saver on the same event it uses to re-probe the blur.
grep -q 'blurSaver.request(true)' \
    < <(grep -A6 'function onTopologyChanged' "$ROOT/shell.qml") \
    || fail "a config reload must re-apply the blur saver"
grep -q 'blurProbe.running = true' \
    < <(grep -A6 'function onTopologyChanged' "$ROOT/shell.qml") \
    || fail "a config reload must re-probe the blur"

# Clipboard copy confirmation goes to the shell control socket (no per-copy
# notify-send fork) and the shell renders the same silent card.
grep -Fq 'notify clipboard\t' "$ROOT/native/src/clipboard.rs"
grep -Fq 'send_shell_notice_to' "$ROOT/native/src/clipboard.rs"
grep -Fq 'command.startsWith("notify clipboard\t")' "$ROOT/core/ShellActions.qml"
grep -Fq 'NotificationService.showClipboard(' "$ROOT/core/ShellActions.qml"
# clipboard-wipe.sh asks before clearing the history: the notification card's
# "Clear all" action, a zenity dialog when the server has no buttons, and an
# ignored question all keep the history; cliphist wipe runs only on a yes.
section "clipboard wipe asks first"
cw=$tmp/clipwipe
mkdir -p "$cw/bin" "$cw/state"
cat > "$cw/bin/cliphist" <<MOCK
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$cw/calls"
case \$1 in
    list) printf 'entry one\nentry two\n' ;;
    wipe) [[ \${CW_WIPE_FAIL:-0} != 1 ]] ;;
esac
MOCK
cat > "$cw/bin/notify-send" <<MOCK
#!/usr/bin/env bash
printf 'notify-send %s\n' "\$*" >> "$cw/calls"
for a in "\$@"; do
    [[ \$a == --help ]] && { printf 'Usage:\n  --action SPEC  add an action\n'; exit 0; }
done
mode=\$(cat "$cw/notify-mode" 2>/dev/null || echo clear)
case \$mode in
    clear) printf 'clear\n' ;;
    ignored) sleep 40 ;;
    fail) exit 1 ;;
esac
MOCK
cat > "$cw/bin/zenity" <<MOCK
#!/usr/bin/env bash
printf 'zenity %s\n' "\$*" >> "$cw/calls"
[[ \$(cat "$cw/zenity-mode" 2>/dev/null) == yes ]]
MOCK
cat > "$cw/bin/sleep" <<MOCK
#!/usr/bin/env bash
exit 0
MOCK
chmod +x "$cw/bin/"*
cw_run() { PATH="$cw/bin:$PATH" bash "$ROOT/scripts/clipboard-wipe.sh" 2>&1; }
cw_reset() { : > "$cw/calls"; rm -f "$cw/notify-mode" "$cw/zenity-mode" "$cw/state/empty"; }
# The card's Clear all button wipes the history.
cw_reset
previews=$XDG_CACHE_HOME/minimal/clipboard-thumbs
mkdir -p "$previews"
touch "$previews"/{1.png,2.tmp,12-not-mine.png}
out=$(cw_run) || fail "notify card wipe failed: $out"
[[ ! -e $previews/1.png && ! -e $previews/2.tmp && -e $previews/12-not-mine.png ]] \
    || fail "wipe must remove only clipboard previews"
grep -qx 'wipe' "$cw/calls" || fail "Clear all must wipe the history: $(cat "$cw/calls")"
grep -q 'notify-send -a Minimal -t 10000 -A clear=Clear all -w' "$cw/calls" \
    || fail "the card must offer a Clear all action: $(cat "$cw/calls")"
grep -q 'Clipboard history cleared (2 saved items)' "$cw/calls" \
    || fail "no confirmation after wiping: $(cat "$cw/calls")"
# An ignored card (no answer) keeps the history.
cw_reset
echo ignored > "$cw/notify-mode"
touch "$previews/1.png"
out=$(cw_run) || fail "ignored card failed: $out"
[[ -f $previews/1.png ]] || fail "ignored wipe deleted a preview"
if grep -q '^wipe' "$cw/calls"; then fail "an ignored card must not wipe"; fi
# A server without button support falls back to zenity: yes wipes, Cancel keeps.
cat > "$cw/bin/notify-send" <<MOCK
#!/usr/bin/env bash
printf 'notify-send %s\n' "\$*" >> "$cw/calls"
for a in "\$@"; do [[ \$a == --help ]] && { printf 'Usage:\n  no actions\n'; exit 0; }; done
exit 0
MOCK
chmod +x "$cw/bin/notify-send"
cw_reset
echo yes > "$cw/zenity-mode"
out=$(cw_run) || fail "zenity wipe failed: $out"
grep -q '^zenity --question --title=Clear clipboard history --text=Delete 2 saved items?' "$cw/calls" \
    || fail "zenity dialog missing: $(cat "$cw/calls")"
grep -qx 'wipe' "$cw/calls" || fail "zenity yes must wipe"
cw_reset
echo no > "$cw/zenity-mode"
out=$(cw_run) || fail "zenity cancel failed: $out"
if grep -q '^wipe' "$cw/calls"; then fail "zenity Cancel must keep the history"; fi
# timeout(1), which bounds the card's answer window, must be available.
command -v timeout >/dev/null 2>&1 || fail "timeout is required for the clipboard-wipe test"
# A failed wipe is reported and exits 1.
cw_reset
cat > "$cw/bin/notify-send" <<MOCK
#!/usr/bin/env bash
printf 'notify-send %s\n' "\$*" >> "$cw/calls"
for a in "\$@"; do [[ \$a == --help ]] && { printf 'Use --action SPEC\n'; exit 0; }; done
printf 'clear\n'
MOCK
chmod +x "$cw/bin/notify-send"
touch "$previews/1.png"
rc=0; out=$(CW_WIPE_FAIL=1 cw_run) || rc=$?
[[ -f $previews/1.png ]] || fail "failed wipe deleted a preview"
[[ $rc == 1 ]] || fail "a failed wipe must exit 1, got $rc"
grep -q 'Could not clear the clipboard history' "$cw/calls" || fail "failed wipe not reported"
# An empty history says so and never asks.
cat > "$cw/bin/cliphist" <<MOCK
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$cw/calls"
exit 0
MOCK
chmod +x "$cw/bin/cliphist"
cw_reset
out=$(cw_run) || fail "empty history failed: $out"
grep -q 'Clipboard history is already empty' "$cw/calls" || fail "empty history not reported"
if grep -q '^wipe\|zenity' "$cw/calls"; then fail "an empty history must not ask or wipe"; fi
# No cliphist at all: nothing to do, exit 0.
rm -f "$cw/bin/cliphist"
cw_reset
PATH="$cw/bin" "$BASH" "$ROOT/scripts/clipboard-wipe.sh" || fail "missing cliphist must be a no-op"
[[ ! -s $cw/calls ]] || fail "missing cliphist must not run anything: $(cat "$cw/calls")"

# clipboard-mode.sh runs the native clipboard view from the checkout build, or
# the installed minimal-native when the checkout has not been built.
section "clipboard mode launcher"
cm=$tmp/clipmode
mkdir -p "$cm/scripts" "$cm/build" "$cm/bin"
cp "$ROOT/scripts/clipboard-mode.sh" "$cm/scripts/"
printf '#!/usr/bin/env bash\nprintf "build-clipboard-mode %%s\\n" "$*"' > "$cm/build/minimal-native"
printf '#!/usr/bin/env bash\nprintf "installed-clipboard-mode %%s\\n" "$*"' > "$cm/bin/minimal-native"
chmod +x "$cm/build/minimal-native" "$cm/bin/minimal-native"
[[ $(bash "$cm/scripts/clipboard-mode.sh" about) == 'build-clipboard-mode clipboard-mode about' ]] \
    || fail "clipboard-mode.sh must prefer build/minimal-native"
rm "$cm/build/minimal-native"
# Built without an argument: the wrapper still passes the subcommand.
[[ $(PATH="$cm/bin:$PATH" bash "$cm/scripts/clipboard-mode.sh") == 'installed-clipboard-mode clipboard-mode' ]] \
    || fail "clipboard-mode.sh must fall back to minimal-native on PATH"
rc=0; PATH=/usr/bin:/bin bash "$cm/scripts/clipboard-mode.sh" 2>/dev/null || rc=$?
[[ $rc == 127 ]] || fail "clipboard-mode.sh without the binary must fail to exec, got $rc"

# login-preview.sh shows the installed greeter in test mode: argument
# validation, missing greeter or theme, timeout/signal handling and real
# failures with the tail of the greeter's output.
section "login preview"
lp=$tmp/loginpreview
mkdir -p "$lp/bin" "$lp/theme/components"
: > "$lp/theme/components/Minimal.qml"
printf '#!/usr/bin/env bash\nprintf "greeter args: %%s\\n" "$*" >> "$LP_LOG"\nprintf "env %%s|%%s|%%s\\n" "$QML2_IMPORT_PATH" "$QML_XHR_ALLOW_FILE_READ" "$QT_IM_MODULE" >> "$LP_LOG"\nprintf "greeter noise\\n" >&2\nexit "${LP_EXIT:-0}"\n' > "$lp/bin/sddm-greeter-qt6"
chmod +x "$lp/bin/sddm-greeter-qt6"
lp_run() { PATH="$lp/bin:$PATH" MINIMAL_SDDM_THEME="$lp/theme" LP_LOG="$lp/log" bash "$ROOT/scripts/login-preview.sh" "$@"; }
: > "$lp/log"
out=$(lp_run 5) || fail "login preview failed: $out"
grep -qx 'greeter args: --test-mode --theme '"$lp/theme" "$lp/log" || fail "greeter args: $(cat "$lp/log")"
grep -q "^env $lp/theme/components/|1|qtvirtualkeyboard$" "$lp/log" || fail "greeter environment: $(cat "$lp/log")"
[[ $out == 'Showing the login screen for 5s'* ]] || fail "login preview output: $out"
# Default duration is 60 s.
out=$(lp_run) || fail "default duration failed"
[[ $out == 'Showing the login screen for 60s'* ]] || fail "default duration output: $out"
# signal-terminated and timed-out greeters are normal endings.
for code in 124 130 143; do
    LP_EXIT=$code lp_run 1 >/dev/null || fail "greeter exit $code must count as closed"
done
# Any other exit status is a failure that shows the greeter's last messages.
rc=0; err=$(LP_EXIT=3 lp_run 1 2>&1 >/dev/null) || rc=$?
[[ $rc == 1 ]] || fail "greeter exit 3 must fail, got $rc"
[[ $err == *'stopped with status 3'* && $err == *'greeter noise'* ]] || fail "greeter failure output: $err"
# Argument validation and --help.
rc=0; lp_run abc >/dev/null 2>&1 || rc=$?
[[ $rc == 2 ]] || fail "non-numeric seconds must exit 2, got $rc"
rc=0; lp_run 0 >/dev/null 2>&1 || rc=$?
[[ $rc == 2 ]] || fail "zero seconds must exit 2, got $rc"
lp_run --help | grep -F 'Usage: minimal-login-preview [seconds]' >/dev/null || fail "--help output"
# No greeter on PATH (only the tools the script itself needs).
mkdir -p "$lp/nogreeter"
for tool in bash mktemp timeout tail; do
    ln -sf "$(command -v "$tool")" "$lp/nogreeter/$tool"
done
rc=0; err=$(PATH="$lp/nogreeter" MINIMAL_SDDM_THEME="$lp/theme" bash "$ROOT/scripts/login-preview.sh" 2>&1) || rc=$?
[[ $rc == 1 && $err == *'sddm-greeter is not installed'* ]] || fail "missing greeter: rc=$rc $err"
# A greeter but no installed theme (out of date).
rm -rf "$lp/theme/components"
rc=0; err=$(lp_run 1 2>&1) || rc=$?
[[ $rc == 1 && $err == *'out of date; run ./install.sh'* ]] || fail "missing theme: rc=$rc $err"

# power-saver-effects.sh: Power saver pauses window animations, another mode
# brings them back, only when it turned them off itself.
section "power saver effects"
pse=$tmp/pse
mkdir -p "$pse/bin" "$pse/run"
cat > "$pse/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
echo "$*" >> "$PSE_LOG"
if [[ $1 == -j ]]; then cat "$PSE_STATE"; exit 0; fi
if [[ $1 == eval ]]; then
    value=1; [[ $2 == *"enabled = false"* ]] && value=0
    printf '{"option":"animations:enabled","int":%s,"set":true}\n' "$value" > "$PSE_STATE"
    echo ok
fi
MOCK
chmod +x "$pse/bin/hyprctl"
(
    export PATH="$pse/bin:$PATH" PSE_LOG="$pse/log" PSE_STATE="$pse/state"
    export XDG_RUNTIME_DIR="$pse/run" HYPRLAND_INSTANCE_SIGNATURE=instance-a
    effects=$ROOT/scripts/power-saver-effects.sh marker=$pse/run/minimal-power-saver-effects
    echo '{"option":"animations:enabled","int":1,"set":true}' > "$PSE_STATE"
    bash "$effects" on || fail "power saver effects on"
    grep -q '"int":0' "$PSE_STATE" || fail "Power saver must pause animations"
    bash "$effects" on || fail "second on"
    [[ $(grep -c '^eval' "$PSE_LOG") == 1 ]] || fail "animations already paused must not be set again"
    bash "$effects" off || fail "power saver effects off"
    grep -q '"int":1' "$PSE_STATE" || fail "leaving Power saver must bring animations back"
    [[ ! -e $marker ]] || fail "marker must go once animations are back"
    # Animations the user turned off stay off.
    echo '{"option":"animations:enabled","int":0,"set":true}' > "$PSE_STATE"
    : > "$PSE_LOG"
    bash "$effects" on && bash "$effects" off || fail "with animations already off"
    if grep -q '^eval' "$PSE_LOG"; then fail "animations that were off must stay off"; fi
    # A marker from an earlier Hyprland instance is dropped, not acted on.
    printf 'instance-old\n' > "$marker"
    bash "$effects" off || fail "off with a stale marker"
    [[ ! -e $marker ]] || fail "stale marker must be removed"
    if grep -q '^eval' "$PSE_LOG"; then fail "a stale marker must not switch animations on"; fi
    rc=0; bash "$effects" sideways 2>/dev/null || rc=$?
    [[ $rc == 2 ]] || fail "bad usage must exit 2, got $rc"
)
printf 'Power saver effects tests passed.\n'

section "script modes"
# install.sh runs `chmod +x scripts/*.sh`. A script stored without the bit
# then looks locally modified, minimal-update stashed that "change" and
# ~/.local/bin/minimal-update stopped being executable.
if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    while read -r mode _ _ path; do
        [[ $mode == 100755 ]] || fail "$path must be stored executable (git update-index --chmod=+x)"
    done < <(git -C "$ROOT" ls-files -s -- 'scripts/*.sh' 'tools/*.sh' install.sh)
fi
grep -F 'git -c core.fileMode=false status --porcelain' "$ROOT/scripts/minimal-update.sh" >/dev/null \
    || fail "minimal-update must ignore mode-only changes"

section "fast wallpaper and library updates"
# The new wallpaper is shown before its crops, palette and consumers are
# built (they used to delay it by a second or more on 2-core laptops).
python3 - "$ROOT/native/src/wallpaper.rs" <<'PY'
import sys
source = open(sys.argv[1]).read()
body = source[source.index("fn set_locked("):source.index("fn stage_derivatives(")]
shown = body.index("apply_renderer(&wall, shown")
assert shown < body.index("stage_derivatives("), "wallpaper must show before derivatives"
assert shown < body.index("lower_priority()"), "derivatives run at lower priority"
assert "restore_previous_screen" in body, "a failed update must put the old wallpaper back"
ensure = source[source.index("pub fn ensure()"):source.index("fn repaint_locked(")]
assert ensure.index("MutationLock::acquire()") < ensure.index("let current = current()")
assert ensure.index("let current = current()") < ensure.index("set_locked(")
repaint = source[source.index("fn repaint_locked("):source.index("pub fn repaint()")]
assert repaint.index("recover_pending()") < repaint.index("let current = current()"), \
    "repaint must read the selection only after it holds the mutation lock"
alignment = open(sys.argv[1].replace("wallpaper.rs", "wallpaper_align.rs")).read()
assert "const LAUNCHER_WINDOW_BORDER: u32 = 1;" in alignment
assert "launcher_slice_rect(" in alignment
PY
grep -Fq 'border:                      1px;' "$ROOT/rofi/launcher.rasi" || fail "launcher crop geometry and Rofi border must stay in sync"
# New library files are thumbnailed when they land, and the shell reloads.
grep -F '"/build/minimal-native", "watch"' "$ROOT/shell.qml" >/dev/null || fail "shell must watch the library"
grep -F 'WallpaperService.thumbnailRevision++' "$ROOT/shell.qml" >/dev/null || fail "library changes must refresh cached cards"
if grep -Eq 'property var wallpapers:|discoveryProcess|"wallpaper", "list"' "$ROOT/services/WallpaperService.qml"; then
    fail "the idle shell must not duplicate the picker's wallpaper index"
fi

section "self-check"
# The one-command device check runs end to end against stand-ins.
sc=$tmp/selfcheck
mkdir -p "$sc/bin" "$sc/home" "$sc/run" "$sc/state/minimal"
export MINIMAL_CAPTURE_TEST_SECONDS=0.3 WF_ARGS="$sc/wf-args"
cat > "$sc/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == *getoption* ]] && echo '{"option": "decoration:blur:enabled", "int": 1, "set": true}'
[[ "$*" == 'monitors -j' ]] && echo '[{"name":"eDP-1","focused":true,"x":0,"y":0,"scale":1}]'
exit 0
MOCK
# Capture stand-ins: grim writes a picture, wf-recorder writes its file when
# stopped (the real one finalises on SIGTERM and SIGINT), pactl names the sink.
printf '#!/bin/sh\nfor last; do :; done\nprintf image > "$last"\n' > "$sc/bin/grim"
printf '#!/bin/sh\nexit 0\n' > "$sc/bin/slurp"
printf '#!/bin/sh\ncat >/dev/null\n' > "$sc/bin/wl-copy"
cat > "$sc/bin/pactl" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
    info) printf 'Server Name: PulseAudio (on PipeWire 1.4.9)\n' ;;
    "-f json list sinks") echo '[{"name":"speakers","description":"Built-in Audio"}]' ;;
    get-sink-mute*) echo 'Mute: no' ;;
    get-sink-volume*) echo 'Volume: front-left: 32768 /  50% / -18.06 dB' ;;
    *) echo speakers ;;
esac
MOCK
# Sound stand-ins: a card, rtkit and pipewire-alsa installed, PipeWire's audio
# thread realtime, Minimal's tuning in place.
printf ' 0 [PCH            ]: HDA-Intel - HDA Intel PCH\n' > "$sc/asound-cards"
export MINIMAL_ASOUND_CARDS="$sc/asound-cards"
printf '#!/bin/sh\n[ "$1" = -Q ] && case " rtkit pipewire-alsa sof-firmware " in *" $2 "*) exit 0;; esac\nexit 1\n' > "$sc/bin/pacman"
printf '#!/bin/sh\necho "     -"\necho "    88"\n' > "$sc/bin/ps"
for audio_dir in pipewire.conf.d pipewire-pulse.conf.d; do
    mkdir -p "$XDG_CONFIG_HOME/pipewire/$audio_dir"
    cp "$ROOT/audio/$audio_dir/10-minimal.conf" "$XDG_CONFIG_HOME/pipewire/$audio_dir/"
done
cat > "$sc/bin/wf-recorder" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$WF_ARGS"
while [[ $1 != -f ]]; do shift; done
out=$2
trap 'head -c 4096 /dev/zero > "$out"; exit 0' TERM
while :; do sleep 0.1; done
MOCK
cat > "$sc/bin/pgrep" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
    *-ax\ awww-daemon*) echo '42 awww-daemon --quiet' ;;
    *minimal-native*watch*) echo 43 ;;
    *-x\ pipewire*) echo 44 ;;
    *-x\ hypridle*) echo 45 ;;
    *minimal-native*usbd*) echo 46 ;;
    *minimal-native*polkit*) echo 49 ;;
    *-x\ gnome-keyring-d*) echo 47 ;;
    *shell-run*) echo 48 ;;
    *) exit 1 ;;
esac
MOCK
cat > "$sc/bin/busctl" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
    *PowerProfiles*Profiles*)
        echo '{"type":"aa{sv}","data":[{"Profile":{"type":"s","data":"balanced"},"Driver":{"type":"s","data":"tuned"}},{"Profile":{"type":"s","data":"performance"},"Driver":{"type":"s","data":"tuned"}}]}' ;;
    *status*PowerProfiles*) printf 'Comm=tuned-ppd\n' ;;
    *'ReadAlias s default'*) echo 'o /org/freedesktop/secrets/collection/login' ;;
    *'org.freedesktop.Secret.Collection Locked'*) echo 'b false' ;;
    *) echo 'b true' ;;
esac
MOCK
printf '#!/bin/sh\nexit 0\n' > "$sc/bin/notify-send"
printf '#!/bin/sh\nexit 0\n' > "$sc/bin/coredumpctl"
printf '#!/bin/sh\nexit 0\n' > "$sc/bin/playerctl"
# Everyday care stand-ins: cache timer on, clock synced, earlyoom running,
# plenty of disk, keyring and hyprsunset installed, apps for files.
cat > "$sc/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
    "cat paccache.timer"|*is-enabled*paccache.timer*|*is-active*earlyoom.service*) exit 0 ;;
    *) exit 1 ;;
esac
MOCK
cat > "$sc/bin/timedatectl" <<'MOCK'
#!/bin/sh
echo yes
MOCK
cat > "$sc/bin/df" <<'MOCK'
#!/bin/sh
echo '     Avail      1B-blocks'
echo '64424509440 128849018880'
MOCK
printf '#!/bin/sh\necho org.xfce.ristretto.desktop\n' > "$sc/bin/xdg-mime"
for tool in xdg-open gnome-keyring-daemon secret-tool pacman hyprsunset pw-play; do
    printf '#!/bin/sh\nexit 0\n' > "$sc/bin/$tool"
done
chmod +x "$sc/bin/"*
printf -- '--- daemon started (unix time 1)\n[ERROR] real problem\n' > "$sc/state/minimal/wallpaper-daemon.log"
: > "$sc/home/rofi-drun-desktop.cache"
# UPower is mocked out of this stand-in: a static charge history so the live
# daemon (absent in CI and on a headless runner) cannot fail a healthy check.
mkdir -p "$sc/upower"
printf '1700000000\t80\tdischarging\n1700003600\t79\tdischarging\n' \
    > "$sc/upower/history-charge-BAT0.dat"
printf 'auth optional pam_gnome_keyring.so\nsession optional pam_gnome_keyring.so auto_start\n' \
    > "$sc/sddm.pam"
out=$(PATH="$sc/bin:$PATH" HOME="$sc/home" XDG_STATE_HOME="$sc/state" XDG_CACHE_HOME="$sc/home" \
    XDG_RUNTIME_DIR="$sc/run" XDG_DATA_HOME="$sc/home/.local/share" HYPRLAND_INSTANCE_SIGNATURE=x \
    MINIMAL_SDDM_PAM="$sc/sddm.pam" MINIMAL_UPOWER_HISTORY_DIR="$sc/upower" \
    QUICK=1 MINIMAL_CAPTURE_TEST_SECONDS=0.3 WF_ARGS="$sc/wf-args" \
    bash "$ROOT/scripts/self-check.sh" 2>&1) || fail "self-check failed on a healthy stand-in: $out"
[[ $out == *'screenshot of a region'* && $out == *'recording (audio)'* ]] || fail "self-check capture: $out"
[[ $out == *'sound server: PulseAudio (on PipeWire'* && $out == *'realtime priority'* \
    && $out == *'event sounds are installed'* && $out == *'event sounds have a player'* ]] \
    || fail "self-check sound: $out"
[[ $out == *'Lock and sleep'* && $out == *'locking pauses media players'* ]] \
    || fail "self-check lock and sleep: $out"
[[ $out == *'Everyday care'* && $out == *'old packages are cleaned from the cache every week'* \
    && $out == *'low-memory guard: earlyoom'* && $out == *'the clock is synced over the network'* \
    && $out == *'60 GiB free on /'* && $out == *'pictures open with org.xfce.ristretto.desktop'* \
    && $out == *'the shell comes back by itself'* && $out == *'USB drives mount on plug-in, with'* \
    && $out == *'password prompts (polkit) appear in the shell'* \
    && $out == *'night light available'* && $out == *'Secret Service is running on the user session bus'* \
    && $out == *'default keyring collection is unlocked'* \
    && $out == *'XDG Desktop Portal is running on the user session bus'* ]] \
    || fail "self-check everyday care: $out"
grep -q -- '--audio=speakers.monitor' "$sc/wf-args" || fail "system audio must record the default sink's monitor"
[[ $out == *'0 failed'* && $out == *'daemon runs in quiet mode'* ]] || fail "self-check output: $out"
passive=$(PATH="$sc/bin:$PATH" HOME="$sc/home" XDG_STATE_HOME="$sc/state" XDG_CACHE_HOME="$sc/home" \
    XDG_RUNTIME_DIR="$sc/run" XDG_DATA_HOME="$sc/home/.local/share" HYPRLAND_INSTANCE_SIGNATURE=x \
    MINIMAL_SDDM_PAM="$sc/sddm.pam" MINIMAL_UPOWER_HISTORY_DIR="$sc/upower" WF_ARGS="$sc/passive-args" \
    bash "$ROOT/scripts/self-check.sh" --passive 2>&1) || fail "passive self-check failed: $passive"
[[ ! -e $sc/passive-args && $passive != *'Screen capture'* && $passive != *'Launch timings'* \
    && $passive != *'sent a test notification'* && $passive == *'library watcher is running'* ]] \
    || fail "passive diagnostics must leave the session alone"
# Right after a restart the shell takes a moment to own the notification
# service: self-check waits for it instead of failing.
cp "$sc/bin/busctl" "$sc/busctl.real"
cp "$sc/bin/pgrep" "$sc/pgrep.real"
cat > "$sc/bin/busctl" <<MOCK
#!/usr/bin/env bash
if [[ \$* == *NameHasOwner*Notifications* ]]; then
    n=\$(cat "$sc/owner-calls" 2>/dev/null || echo 0); echo \$((n + 1)) > "$sc/owner-calls"
    (( n >= 3 )) && echo 'b true' || echo 'b false'
    exit 0
fi
exec "$sc/busctl.real" "\$@"
MOCK
cat > "$sc/bin/pgrep" <<MOCK
#!/usr/bin/env bash
[[ \$* == *quickshell* ]] && { echo 77; exit 0; }
exec "$sc/pgrep.real" "\$@"
MOCK
chmod +x "$sc/bin/busctl" "$sc/bin/pgrep"
late=$(PATH="$sc/bin:$PATH" HOME="$sc/home" XDG_STATE_HOME="$sc/state" XDG_CACHE_HOME="$sc/home" \
    XDG_RUNTIME_DIR="$sc/run" XDG_DATA_HOME="$sc/home/.local/share" HYPRLAND_INSTANCE_SIGNATURE=x \
    QUICK=1 MINIMAL_CAPTURE_TEST_SECONDS=0.3 WF_ARGS="$sc/wf-args" \
    bash "$ROOT/scripts/self-check.sh" 2>&1) || true
[[ $late == *PASS*'the shell owns the notification service'* && $(cat "$sc/owner-calls") -ge 4 ]] \
    || fail "self-check must wait for a starting shell: $late"
cp "$sc/busctl.real" "$sc/bin/busctl"; cp "$sc/pgrep.real" "$sc/bin/pgrep"
[[ $out == *'power modes from tuned-ppd: balanced,performance'* ]] || fail "self-check power modes: $out"
printf -- '--- daemon started (unix time 1)\n[INFO]  BumpPool\n' > "$sc/state/minimal/wallpaper-daemon.log"
if PATH="$sc/bin:$PATH" HOME="$sc/home" XDG_STATE_HOME="$sc/state" XDG_CACHE_HOME="$sc/home" \
    XDG_RUNTIME_DIR="$sc/run" HYPRLAND_INSTANCE_SIGNATURE=x QUICK=1 \
    bash "$ROOT/scripts/self-check.sh" >/dev/null 2>&1; then
    fail "self-check must fail on daemon log noise"
fi
printf -- '--- daemon started (unix time 1)\n' > "$sc/state/minimal/wallpaper-daemon.log"
cat > "$sc/bin/coredumpctl" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == *--since=@* ]] && echo 'Tue 2026-12-08 16:02:11 CAT 1084 1000 1000 SIGABRT present /usr/bin/awww-daemon 38.5K'
exit 0
MOCK
out=$(PATH="$sc/bin:$PATH" HOME="$sc/home" XDG_STATE_HOME="$sc/state" XDG_CACHE_HOME="$sc/home" \
    XDG_RUNTIME_DIR="$sc/run" HYPRLAND_INSTANCE_SIGNATURE=x QUICK=1 \
    bash "$ROOT/scripts/self-check.sh" 2>&1) && fail "self-check must report a crash after the update"
[[ $out == *'awww-daemon or hypridle crashed since '*'(last 2026-12-08 16:02:11 awww-daemon)'* ]] || fail "crash report: $out"

# A crash from an older login is history, even on the same checkout.
printf '#!/bin/sh\ndate -d tomorrow "+%%Y-%%m-%%d %%T"\n' > "$sc/bin/loginctl"
chmod +x "$sc/bin/loginctl"
cat > "$sc/bin/coredumpctl" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == *--until=@* ]] && echo 'Tue 2026-12-08 16:02:11 CAT 1084 1000 1000 SIGABRT present /usr/bin/hypridle 38.5K'
exit 0
MOCK
out=$(PATH="$sc/bin:$PATH" HOME="$sc/home" XDG_STATE_HOME="$sc/state" XDG_CACHE_HOME="$sc/home" \
    MINIMAL_UPOWER_HISTORY_DIR="$sc/upower" MINIMAL_SDDM_PAM="$sc/sddm.pam" MINIMAL_CAPTURE_TEST_SECONDS=0.3 \
    XDG_RUNTIME_DIR="$sc/run" XDG_SESSION_ID=mock HYPRLAND_INSTANCE_SIGNATURE=x QUICK=1 \
    bash "$ROOT/scripts/self-check.sh" 2>&1) || fail "older crash failed self-check: $out"
[[ $out == *'earlier logins since checkout changed: 1 (last 2026-12-08 16:02:11 hypridle)'* ]] || fail "missing crash history: $out"

# self-check names the Intel VA-API driver for this GPU with the installer's
# own rule (scripts/installer-packages.sh). The rule used to be extracted from
# install.sh with sed, which stopped finding it once it moved, so the check
# silently never fired.
cat >> "$sc/bin/lspci" <<'MOCK'
#!/usr/bin/env bash
echo '00:02.0 VGA compatible controller [0300]: Intel Corporation HD Graphics 5500 [8086:1616] (rev 09)'
MOCK
chmod +x "$sc/bin/lspci"
intel_out=$(PATH="$sc/bin:$PATH" HOME="$sc/home" XDG_STATE_HOME="$sc/state" XDG_CACHE_HOME="$sc/home" \
    XDG_RUNTIME_DIR="$sc/run" HYPRLAND_INSTANCE_SIGNATURE=x QUICK=1 \
    bash "$ROOT/scripts/self-check.sh" 2>&1) || true
[[ $intel_out == *'this Intel GPU needs intel-media-driver for hardware video decoding'* ]] \
    || fail "self-check must name the missing Intel VA-API driver: $intel_out"
rm -f "$sc/bin/lspci"

# blur-bench.sh: applies each candidate live and always restores the
# settings it found, including blur that was off (getoption "bool": false).
section "blur bench"
mkdir -p "$blur/bench/bin"
cat > "$blur/bench/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
echo "$*" >> "$BLUR_LOG"
case "$*" in
    "-j getoption decoration:blur:enabled") echo '{"option":"x","bool":false,"set":true}';;
    "-j getoption decoration:blur:size") echo '{"option":"x","int":7,"set":true}';;
    "-j getoption decoration:blur:passes") echo '{"option":"x","int":3,"set":true}';;
    "-j getoption decoration:blur:vibrancy") echo '{"option":"x","float":0.180000,"set":true}';;
    "-j getoption decoration:blur:noise") echo '{"option":"x","float":0.012000,"set":true}';;
    "-j clients") echo '[{"class":"minimal-blur-bench","address":"0xabc"}]';;
    *) echo ok;;
esac
MOCK
printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$blur/bench/bin/foot"
chmod +x "$blur/bench/bin/"*
echo 1000 > "$blur/bench/rc6"
sleep 30 &
fake_hypr=$!
bench_out=$(PATH="$blur/bench/bin:$PATH" BLUR_LOG="$blur/bench/log" BLUR_BENCH_RC6="$blur/bench/rc6" \
    BLUR_BENCH_PID=$fake_hypr ROUNDS=1 SECONDS_PER_RUN=1 bash "$ROOT/tools/blur-bench.sh") \
    || fail "blur bench failed: $bench_out"
kill "$fake_hypr" 2>/dev/null || true
grep -F '1 pass, size 10' <<< "$bench_out" >/dev/null || fail "bench summary missing"
evals=$(grep '^eval' "$blur/bench/log")
[[ $(sed -n 1p <<< "$evals") == *"enabled = true, size = 7, passes = 3,"* ]] \
    || fail "the current-settings run must have blur on: $evals"
# jq 1.7 keeps the float as written (0.180000), 1.6 shortens it (0.18).
[[ $(tail -n 1 <<< "$evals") =~ "enabled = false, size = 7, passes = 3, vibrancy = 0.18"0*", noise = 0.012"0*" }" ]] \
    || fail "original settings not restored: $evals"
printf 'Blur bench tests passed.\n'

# The other suites (display, app theme, terminal, bench, update, backup,
# lock layout, installer, native clients, QML) run from scripts/test.sh.
printf 'Shell regression tests passed.\n'
