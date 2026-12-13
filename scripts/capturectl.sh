#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Screen Capture & Recording Helper
# =============================================================================
#  Protocol (consumed by services/CaptureService.qml):
#    probe                          -> SCREENSHOT/CLIPBOARD/RECORDING/REGION=ready
#    screenshot <mode> <monitor> <output> [geometry]
#      mode:   full | monitor | region | active
#      output: save | copy | both
#      monitor: empty means the focused display (the one in use)
#      geometry: a region already chosen in the shell's own selector
#      ("x,y WxH"); without it the region is asked for with slurp
#      -> PATH= SAVED=true|false COPIED=true|false  (exit 2 when cancelled)
#    prepare-recording <monitor|region> <monitor> [geometry]
#      -> PATH= TARGET= REGION= FILTER= AUDIO=      (exit 2 when cancelled)
#      AUDIO is the system-audio source: the default output's monitor.
#      FILTER (region only) is an ffmpeg crop for recording the whole TARGET
#      display: wf-recorder's own region capture (-g) asks the compositor
#      for a part of the screen, which failed on Hyprland (late start, then
#      an error). REGION is the -g fallback when no crop could be worked out.
#    region-png [geometry]
#      -> a PNG of the selection on stdout (asks with slurp without a
#         geometry; exit 2 when cancelled), for the annotate and OCR binds
#    annotate [geometry]
#      -> opens the selection in Swappy to draw on, save or copy
#    ocr [geometry]
#      -> copies the text found in the selection, with a notification
#    check-recording <path>
#      -> SIZE=<bytes>; exit 1 (and the empty file removed) when nothing
#      was recorded, so an empty file is never reported as saved
#    scanout on|off
#      Turns direct scanout off for a recording and restores the configured
#      value afterwards; a fullscreen window bypasses composition otherwise,
#      so wf-recorder records nothing and does not stop.
#    doctor [monitor]
#      Takes real captures and a 3 s recording, printing OK/FAIL/INFO lines
#      with each tool's own error (used by scripts/self-check.sh).
#  Errors go to stderr as "capturectl: <what failed>: <the tool's message>".
# =============================================================================
set -euo pipefail

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"

cmd="${1:-}"
shots_dir="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"
recs_dir="${XDG_VIDEOS_DIR:-$HOME/Videos}/Recordings"
stamp="$(date +%Y-%m-%d_%H-%M-%S)"


# The shutter and the failure tone (Settings → Sounds); returns at once.
sound() {
    local helper
    helper="$(dirname -- "${BASH_SOURCE[0]}")/sound.sh"
    if [[ -x $helper ]]; then "$helper" "$1" >/dev/null 2>&1 || true; fi
}

# The last non-empty line a tool printed, for error messages.
last_line() { sed '/^[[:space:]]*$/d' <<< "$1" | tail -n 1; }

# grim into $2 with the arguments in the rest; on failure print grim's own
# message. $1 names the capture for the message.
run_grim() {
    local what=$1 file=$2 err
    shift 2
    if ! err=$(grim "$@" "$file" 2>&1 >/dev/null) || [[ ! -s $file ]]; then
        rm -f -- "$file"
        printf 'capturectl: %s failed: %s\n' "$what" "$(last_line "${err:-grim wrote no image}")" >&2
        return 1
    fi
}

# System audio is what the speakers play: the default output's monitor
# source. "default" is not a PulseAudio/PipeWire source name.
audio_source() {
    local sink=""
    if have pactl; then sink=$(pactl get-default-sink 2>/dev/null || true); fi
    if [[ -n $sink ]]; then printf '%s.monitor\n' "$sink"; else printf '@DEFAULT_MONITOR@\n'; fi
}

# A selection from slurp, or exit 2 when it was cancelled (Esc or a click
# without a drag). Any other slurp failure is an error with slurp's message.
select_region() {
    local out err rc=0
    err=$(mktemp)
    out=$(slurp 2> "$err") || rc=$?
    if (( rc != 0 )) || [[ -z $out ]]; then
        local message
        message=$(last_line "$(cat -- "$err")")
        rm -f -- "$err"
        if [[ -z $message || $message == *[Cc]ancel* ]]; then exit 2; fi
        printf 'capturectl: region selection failed: %s\n' "$message" >&2
        exit 1
    fi
    rm -f -- "$err"
    printf '%s\n' "$out"
}

# "x,y WxH" -> four integers, or nothing when the geometry is malformed.
parse_geometry() {
    [[ $1 =~ ^(-?[0-9]+),(-?[0-9]+)\ ([0-9]+)x([0-9]+)$ ]] || return 1
    printf '%s %s %s %s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"
}

# Region screenshot. grim crops itself; when that fails, take every display
# and crop the region out of it with ImageMagick, so a region works wherever
# a full screenshot does. Coordinates come from hyprctl in the same logical
# space slurp uses, scaled like grim's full capture (highest output scale).
# grim -g gets a time limit: when the compositor never answers a region
# request, grim waits forever and the selection seemed to do nothing.
grim_region() {
    local file=$1 geometry=$2 err gx gy gw gh layout ox oy scale
    if err=$(timeout "${MINIMAL_GRIM_REGION_TIMEOUT:-2}" grim -g "$geometry" "$file" 2>&1 >/dev/null) \
            && [[ -s $file ]]; then return 0; fi
    [[ -n $err ]] || err="grim -g did not answer"
    rm -f -- "$file"
    if have magick && read -r gx gy gw gh < <(parse_geometry "$geometry") \
            && layout=$(hyprctl monitors -j 2>/dev/null | jq -r '
                [.[] | select(.disabled != true)] | select(length > 0) |
                "\(map(.x) | min) \(map(.y) | min) \(map(.scale) | max)"' 2>/dev/null) \
            && read -r ox oy scale <<< "$layout" \
            && grim "$file.full.png" 2>/dev/null \
            && magick "$file.full.png" -crop "$(awk -v x="$gx" -v y="$gy" -v w="$gw" -v h="$gh" \
                -v ox="$ox" -v oy="$oy" -v s="$scale" 'BEGIN {
                    printf "%dx%d+%d+%d", w * s + 0.5, h * s + 0.5, (x - ox) * s + 0.5, (y - oy) * s + 0.5 }')" \
                +repage "png:$file" 2>/dev/null \
            && [[ -s $file ]]; then
        rm -f -- "$file.full.png"
        return 0
    fi
    rm -f -- "$file" "$file.full.png"
    printf 'capturectl: region screenshot failed: %s\n' "$(last_line "${err:-grim wrote no image}")" >&2
    return 1
}

# The display holding the selection's top-left corner and the ffmpeg crop
# that cuts the selection out of that display's frames, as
# "<monitor> crop=W:H:X:Y". The selection is in Hyprland's logical layout;
# frames are physical pixels, so it is scaled and clipped to the display,
# with an even width and height (libx264/yuv420p). Nothing for a rotated
# display, whose frames wf-recorder turns after the filter.
region_crop() {
    local gx=$1 gy=$2 gw=$3 gh=$4
    have hyprctl && have jq || return 1
    hyprctl monitors -j 2>/dev/null | jq -r --argjson x "$gx" --argjson y "$gy" \
        --argjson w "$gw" --argjson h "$gh" '
        [.[] | select(.disabled != true)
             | . as $m
             | ($m.scale // 1) as $s
             | select($s > 0)
             | select($x >= $m.x and $y >= $m.y
                      and $x < $m.x + ($m.width / $s) and $y < $m.y + ($m.height / $s))]
        | first // empty
        | select((.transform // 0) == 0)
        | (.scale // 1) as $s
        | ((($x - .x) * $s) | round) as $px
        | ((($y - .y) * $s) | round) as $py
        | ([(($w * $s) | round), (.width - $px)] | min) as $pw
        | ([(($h * $s) | round), (.height - $py)] | min) as $ph
        | ($pw - ($pw % 2)) as $ew
        | ($ph - ($ph % 2)) as $eh
        | select($ew >= 2 and $eh >= 2)
        | "\(.name) crop=\($ew):\($eh):\($px):\($py)"' 2>/dev/null | grep .
}

focused_monitor() {
    hyprctl monitors -j 2>/dev/null | jq -r '([.[] | select(.focused)] + .)[0].name // empty' 2>/dev/null || true
}

# wf-recorder copies frames the compositor composes. Direct scanout sends a
# fullscreen window straight to the display, so the recorder never receives
# its frames: the file stays empty and even SIGTERM does not stop it. Turn
# direct scanout off for the recording and put the configured value back
# afterwards. The state file also lets a later run restore it if the shell
# dies while recording.
scanout_state() { printf '%s/minimal-direct-scanout\n' "${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}"; }

scanout_start() {
    have hyprctl && have jq || return 0
    local state prev out
    state=$(scanout_state)
    # Already disabled by an earlier run whose recorder never came back.
    [[ -e $state ]] && return 0
    prev=$(hyprctl getoption render:direct_scanout -j 2>/dev/null \
        | jq -r '.int // empty' 2>/dev/null) || return 0
    [[ $prev =~ ^[0-9]+$ ]] || return 0
    (( prev == 0 )) && return 0
    out=$(hyprctl eval "hl.config({ render = { direct_scanout = 0 } })" 2>/dev/null || true)
    if [[ $(printf '%s' "$out" | tr -d '\r\n') == ok ]]; then
        printf '%s\n' "$prev" > "$state"
    fi
}

scanout_stop() {
    local state prev
    state=$(scanout_state)
    [[ -f $state ]] || return 0
    prev=$(head -n 1 "$state" 2>/dev/null || true)
    rm -f -- "$state"
    [[ $prev =~ ^[0-9]+$ ]] || return 0
    have hyprctl || return 0
    hyprctl eval "hl.config({ render = { direct_scanout = $prev } })" \
        >/dev/null 2>&1 || true
}

# Fire and forget: the shell waits for this helper to exit, so a slow
# notification daemon must never keep the Capture page busy. Captures play
# their own sounds, so the card asks for no notification sound.
notify() {
    if have notify-send; then
        (notify-send -a Minimal -h boolean:suppress-sound:true "$1" "$2" >/dev/null 2>&1 &)
    fi
}

case "$cmd" in
    probe)
        if have grim && have wl-copy; then echo "SCREENSHOT=ready"; else echo "SCREENSHOT=missing"; fi
        if have wl-copy; then echo "CLIPBOARD=ready"; else echo "CLIPBOARD=missing"; fi
        if have wf-recorder; then echo "RECORDING=ready"; else echo "RECORDING=missing"; fi
        if have slurp && have grim; then echo "REGION=ready"; else echo "REGION=missing"; fi
        ;;

    screenshot)
        mode="${2:-full}"
        monitor="${3:-}"
        output="${4:-both}"
        case "$output" in save|copy|both) ;; *) echo "capturectl: unknown output '$output'" >&2; exit 1 ;; esac
        if [[ "$output" != copy ]]; then mkdir -p "$shots_dir"; fi
        args=()
        case "$mode" in
            region)
                geometry=${5:-}
                if [[ -n $geometry ]]; then
                    parse_geometry "$geometry" >/dev/null || {
                        echo "capturectl: invalid region '$geometry'" >&2; exit 1; }
                else
                    geometry="$(select_region)" || exit $?
                fi
                args=(-g "$geometry")
                ;;
            monitor)
                # The display in use when none is named.
                [[ -n $monitor ]] || monitor=$(focused_monitor)
                if [[ -n "$monitor" ]]; then args=(-o "$monitor"); fi
                ;;
            full) args=() ;;
            active)
                # The focused client, not its workspace's entire monitor.
                # Fail explicitly instead of silently capturing the wrong area.
                geometry="$(hyprctl activewindow -j 2>/dev/null | jq -er '
                    select(.mapped == true and (.at | type == "array") and
                        (.size | type == "array") and (.size[0] > 0) and (.size[1] > 0)) |
                    "\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"' 2>/dev/null)" || {
                    echo "capturectl: no focused window available" >&2; exit 1;
                }
                args=(-g "$geometry")
                ;;
            *) echo "capturectl: unknown screenshot mode '$mode'" >&2; exit 1 ;;
        esac
        if [[ "$output" == "copy" ]]; then
            cache_root="$(cache_home)/minimal"
            mkdir -p "$cache_root"
            tmp="$cache_root/last-screenshot.png"
        else
            # Reserve the destination atomically, including for simultaneous
            # captures. --suffix keeps the X's last, which every mktemp accepts.
            tmp="$(mktemp --suffix=.png "$shots_dir/Screenshot_${stamp}_XXXXXXXX")"
        fi
        if [[ $mode == region ]]; then
            grim_region "$tmp" "$geometry" || { sound error; exit 1; }
        else
            run_grim "screenshot" "$tmp" "${args[@]}" || { sound error; exit 1; }
        fi
        sound shutter
        saved=false
        copied=false
        if [[ "$output" == "save" || "$output" == "both" ]]; then
            saved=true
        fi
        if [[ "$output" == "copy" || "$output" == "both" ]]; then
            # wl-copy stays in the background serving the clipboard; it must
            # not hold on to this helper's output pipes.
            if wl-copy --type image/png < "$tmp" >/dev/null 2>&1; then copied=true; fi
        fi
        if [[ "$output" == "copy" && "$copied" != true ]]; then
            echo "capturectl: could not copy screenshot to clipboard" >&2
            sound error
            exit 1
        fi
        printf 'PATH=%s\nSAVED=%s\nCOPIED=%s\n' "$tmp" "$saved" "$copied"
        if [[ "$saved" == true ]]; then
            notify "Screenshot" "Saved $(basename "$tmp")"
        else
            notify "Screenshot" "Copied to clipboard"
        fi
        ;;

    prepare-recording)
        mode="${2:-monitor}"
        monitor="${3:-}"
        mkdir -p "$recs_dir"
        target="$monitor"
        region=""
        filter=""
        if [[ "$mode" == "region" ]]; then
            region=${4:-}
            if [[ -z $region ]]; then region="$(select_region)" || exit $?; fi
            # libx264 encodes yuv420p, which needs an even width and height;
            # an odd selection made every region recording fail.
            if read -r gx gy gw gh < <(parse_geometry "$region"); then
                gw=$(( gw - gw % 2 )); gh=$(( gh - gh % 2 ))
                if (( gw < 2 || gh < 2 )); then exit 2; fi
                region="$gx,$gy ${gw}x${gh}"
                # Record the display the selection is on and crop it.
                if crop=$(region_crop "$gx" "$gy" "$gw" "$gh"); then
                    target=${crop%% *}
                    filter=${crop#* }
                fi
            fi
            if [[ -z "$target" ]]; then
                target="$(focused_monitor)"
            fi
        fi
        if [[ -z "$target" ]]; then
            echo "capturectl: no monitor available for recording" >&2
            exit 1
        fi
        # Reserve a unique pathname before returning it to wf-recorder.
        file="$(mktemp --suffix=.mp4 "$recs_dir/Recording_${stamp}_XXXXXXXX")"
        printf 'PATH=%s\nTARGET=%s\nREGION=%s\nFILTER=%s\nAUDIO=%s\n' "$file" "$target" "$region" "$filter" "$(audio_source)"
        ;;

    check-recording)
        file="${2:-}"
        size=0
        if [[ -n $file && -f $file ]]; then size=$(stat -c %s -- "$file" 2>/dev/null || echo 0); fi
        printf 'SIZE=%s\n' "$size"
        # Under 1 KB holds no video frame: wf-recorder captured nothing.
        if (( size < 1024 )); then
            [[ -n $file && -f $file ]] && rm -f -- "$file"
            echo "capturectl: the recording is empty, no frames were captured" >&2
            exit 1
        fi
        ;;

    scanout)
        case "${2:-}" in
            on) scanout_start ;;
            off) scanout_stop ;;
            *) echo "capturectl: scanout expects on or off" >&2; exit 1 ;;
        esac
        ;;

    doctor)
        monitor="${2:-$(focused_monitor)}"
        work=$(mktemp -d)
        trap 'scanout_stop; rm -rf -- "$work"' EXIT
        for tool in grim slurp wl-copy wf-recorder pactl; do
            if have "$tool"; then echo "INFO $tool installed"; else echo "FAIL $tool is not installed"; fi
        done
        [[ -n $monitor ]] && echo "INFO focused display: $monitor" || echo "FAIL no display reported by hyprctl"
        if have grim; then
            run_grim "all displays" "$work/full.png" 2> "$work/err" \
                && echo "OK screenshot of all displays" || echo "FAIL $(cat "$work/err")"
            if [[ -n $monitor ]]; then
                run_grim "this display" "$work/monitor.png" -o "$monitor" 2> "$work/err" \
                    && echo "OK screenshot of $monitor" || echo "FAIL $(cat "$work/err")"
            fi
            origin=$(hyprctl monitors -j 2>/dev/null | jq -r --arg m "$monitor" \
                '.[] | select(.name == $m) | "\(.x),\(.y)"' 2>/dev/null || true)
            grim_region "$work/region.png" "${origin:-0,0} 64x64" 2> "$work/err" \
                && echo "OK screenshot of a region" || echo "FAIL $(cat "$work/err")"
        fi
        if have wf-recorder && [[ -n $monitor ]]; then
            scanout_start
            # The same command the Capture page runs, for three seconds.
            record_test() {
                local name=$1 file=$work/$1.mp4 pid rc=0 waited=0
                shift
                wf-recorder -y -f "$file" -c libx264 -p preset=veryfast -p crf=20 -o "$monitor" "$@" \
                    > "$work/$name.log" 2>&1 < /dev/null &
                pid=$!
                sleep "${MINIMAL_CAPTURE_TEST_SECONDS:-3}"
                # SIGTERM: wf-recorder finalises the file on it (as on Ctrl+C),
                # and a background job here starts with SIGINT ignored.
                kill -TERM "$pid" 2>/dev/null || true
                while kill -0 "$pid" 2>/dev/null && (( waited < 50 )); do sleep 0.1; waited=$((waited + 1)); done
                if kill -0 "$pid" 2>/dev/null; then
                    kill -KILL "$pid" 2>/dev/null || true
                    echo "FAIL recording ($name): wf-recorder did not stop within 5 s"
                    return
                fi
                wait "$pid" || rc=$?
                if (( rc == 0 )) && [[ -s $file ]]; then
                    echo "OK recording ($name): $(du -k -- "$file" | cut -f1) KB in 3 s"
                else
                    echo "FAIL recording ($name): exit $rc: $(last_line "$(grep -Eiv 'frame=|^\s*$' "$work/$name.log" || true)")"
                fi
            }
            record_test video
            # A region recording: the whole display, cropped (as the Capture
            # page records a selected area).
            record_test region -F crop=64:64:0:0
            source=$(audio_source)
            echo "INFO system audio source: $source"
            record_test audio "--audio=$source"
        fi
        ;;

    region-png)
        geometry=${2:-}
        [[ -n $geometry ]] || geometry="$(select_region)" || exit $?
        work=$(mktemp -d)
        trap 'rm -rf -- "$work"' EXIT
        grim_region "$work/region.png" "$geometry" || exit 1
        cat -- "$work/region.png"
        ;;

    annotate)
        geometry=${2:-}
        [[ -n $geometry ]] || geometry="$(select_region)" || exit $?
        have swappy || { notify "Annotate" "Swappy is not installed."; exit 1; }
        shot="${XDG_RUNTIME_DIR:-/tmp}/minimal-annotate.png"
        grim_region "$shot" "$geometry" || { sound error; notify "Annotate" "Could not capture the area."; exit 1; }
        exec swappy -f "$shot"
        ;;

    ocr)
        geometry=${2:-}
        [[ -n $geometry ]] || geometry="$(select_region)" || exit $?
        have tesseract || { notify "Copy text" "Tesseract is not installed."; exit 1; }
        work=$(mktemp -d)
        trap 'rm -rf -- "$work"' EXIT
        grim_region "$work/region.png" "$geometry" || { sound error; notify "Copy text" "Could not capture the area."; exit 1; }
        text=$(tesseract "$work/region.png" - 2>/dev/null | sed -e 's/[[:space:]]*$//' | sed -e '/./,$!d') || text=''
        # Escape at the selection or an area without text never replaces
        # the clipboard with nothing.
        if [[ -z ${text//[[:space:]]/} ]]; then
            notify "Copy text" "No text found in that area."
            exit 3
        fi
        printf '%s' "$text" | wl-copy
        preview=$(head -c 80 <<< "$text" | tr '\n' ' ')
        notify "Text copied" "$preview"
        ;;

    open-screenshots)
        mkdir -p "$shots_dir"
        xdg-open "$shots_dir" >/dev/null 2>&1 || true
        ;;

    *)
        echo "Usage: capturectl.sh {probe|screenshot|prepare-recording|region-png|annotate|ocr|check-recording|open-screenshots|doctor}" >&2
        exit 1
        ;;
esac