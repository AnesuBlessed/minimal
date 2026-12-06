#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Screen Capture & Recording Helper
# =============================================================================
#  Protocol (consumed by services/CaptureService.qml):
#    probe                          -> SCREENSHOT/CLIPBOARD/RECORDING/REGION=ready
#    screenshot <mode> <monitor> <output>
#      mode:   full | monitor | region | active
#      output: save | copy | both
#      -> PATH= SAVED=true|false COPIED=true|false  (exit 2 when cancelled)
#    prepare-recording <monitor|region> <monitor>
#      -> PATH= TARGET= [REGION=]                   (exit 2 when cancelled)
# =============================================================================
set -euo pipefail

cmd="${1:-}"
shots_dir="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"
recs_dir="${XDG_VIDEOS_DIR:-$HOME/Videos}/Recordings"
stamp="$(date +%Y-%m-%d_%H-%M-%S)"

have() { command -v "$1" >/dev/null 2>&1; }

# Fire and forget: the shell waits for this helper to exit, so a slow
# notification daemon must never keep the Capture page busy.
notify() {
    if have notify-send; then (notify-send -a Minimal "$1" "$2" >/dev/null 2>&1 &) ; fi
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
                geometry="$(slurp 2>/dev/null || true)"
                if [[ -z "$geometry" ]]; then exit 2; fi
                args=(-g "$geometry")
                ;;
            monitor)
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
            cache_root="${XDG_CACHE_HOME:-$HOME/.cache}/minimal"
            mkdir -p "$cache_root"
            tmp="$cache_root/last-screenshot.png"
        else
            # Reserve the destination atomically, including for simultaneous captures.
            tmp="$(mktemp "$shots_dir/Screenshot_${stamp}_XXXXXXXX.png")"
        fi
        if ! grim "${args[@]}" "$tmp" 2>/dev/null; then
            rm -f "$tmp"
            echo "capturectl: screenshot capture failed" >&2
            exit 1
        fi
        saved=false
        copied=false
        if [[ "$output" == "save" || "$output" == "both" ]]; then
            saved=true
        fi
        if [[ "$output" == "copy" || "$output" == "both" ]]; then
            if wl-copy < "$tmp" 2>/dev/null; then copied=true; fi
        fi
        if [[ "$output" == "copy" && "$copied" != true ]]; then
            echo "capturectl: could not copy screenshot to clipboard" >&2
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
        if [[ "$mode" == "region" ]]; then
            region="$(slurp 2>/dev/null || true)"
            if [[ -z "$region" ]]; then exit 2; fi
            if [[ -z "$target" ]]; then
                target="$(hyprctl monitors -j 2>/dev/null | sed -n 's/.*"name": "\([^"]*\)".*/\1/p' | head -1)"
            fi
        fi
        if [[ -z "$target" ]]; then
            echo "capturectl: no monitor available for recording" >&2
            exit 1
        fi
        # Reserve a unique pathname before returning it to wf-recorder.
        file="$(mktemp "$recs_dir/Recording_${stamp}_XXXXXXXX.mp4")"
        printf 'PATH=%s\nTARGET=%s\nREGION=%s\n' "$file" "$target" "$region"
        ;;

    open-screenshots)
        mkdir -p "$shots_dir"
        xdg-open "$shots_dir" >/dev/null 2>&1 || true
        ;;

    *)
        echo "Usage: capturectl.sh {probe|screenshot|prepare-recording|open-screenshots}" >&2
        exit 1
        ;;
esac