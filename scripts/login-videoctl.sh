#!/usr/bin/env bash
# User-owned login video library and atomic, greeter-readable shared copy.
set -euo pipefail
umask 077
fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ -n ${HOME:-} && $HOME == /* ]] || fail 'HOME must be an absolute path.'
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
library="$HOME/Videos/Minimal Login"
shared=${MINIMAL_SHARED_DIR:-/var/lib/minimal}
create_library() {
    mkdir -p -- "$library" || fail 'Could not create ~/Videos/Minimal Login.'
}
shared_target() {
    [[ $shared == /* && -d $shared && ! -L $shared && -O $shared && -w $shared ]] \
        || fail 'Login-screen assets are not writable. Re-run the Minimal installer to set up SDDM.'
    target="$shared/login-background.mp4"
    [[ ! -L $target && ( ! -e $target || -f $target ) ]] \
        || fail 'The existing login video is not a regular file; it was not changed.'
}
publish_default() {
    local source="$root/sddm/silent/backgrounds/rei.mp4" tmp
    [[ -f $source && -r $source ]] || fail 'The bundled login video is missing.'
    tmp=$(mktemp "$shared/.login-video.XXXXXXXX") || fail 'Could not prepare the login video.'
    if cp -- "$source" "$tmp" && chmod 644 "$tmp" && mv -f -- "$tmp" "$target"; then
        return
    fi
    rm -f -- "$tmp"
    fail 'Could not update the shared login video.'
}
# The greeter decodes the video in software unless VA-API is set up for the
# sddm user, and draws it on a 1366x768 panel on the laptops Minimal targets.
# A 1080p file there is ~1.6x the pixels for nothing, so every published video
# is scaled to just cover the largest connected monitor (never up), capped at
# 1080p and 30 fps, and encoded for cheap decoding (-tune fastdecode: no
# CABAC or deblocking). The size is recorded in the file, so `fit` re-encodes
# only when the screen changed or the video predates this.
screen_size() {
    local size=${MINIMAL_LOGIN_VIDEO_SIZE:-} w h
    if [[ -z $size ]] && command -v hyprctl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
        size=$(timeout 2 hyprctl -j monitors 2>/dev/null | jq -r '
            [.[] | select(.disabled != true)
                 | if (.transform // 0) % 2 == 1 then {w: .height, h: .width} else {w: .width, h: .height} end]
            | if length > 0 then "\(map(.w) | max)x\(map(.h) | max)" else empty end' 2>/dev/null) || size=
    fi
    w=${size%x*} h=${size#*x}
    if [[ ! $w =~ ^[0-9]+$ || ! $h =~ ^[0-9]+$ ]] || (( w < 320 || h < 240 )); then w=1920 h=1080; fi
    (( w > 1920 )) && w=1920
    (( h > 1080 )) && h=1080
    printf '%sx%s\n' "$w" "$h"
}
fit_marker() { printf 'minimal-fit=%s' "$(screen_size)"; }
# encode SOURCE DESTINATION: silent H.264 MP4 sized for this screen.
encode() {
    local src=$1 dst=$2 size w h rate filter
    size=$(screen_size) w=${size%x*} h=${size#*x}
    filter="scale=w='max(2,trunc(min(1,max($w/iw,$h/ih))*iw/2)*2)':h='max(2,trunc(min(1,max($w/iw,$h/ih))*ih/2)*2)',setsar=1"
    rate=$(ffprobe -v error -select_streams v:0 -show_entries stream=r_frame_rate \
        -of csv=p=0 -- "$src" 2>/dev/null || true)
    if [[ $rate =~ ^([0-9]+)/([0-9]+)$ ]] && (( BASH_REMATCH[2] > 0 )) \
            && (( BASH_REMATCH[1] > 30 * BASH_REMATCH[2] )); then
        filter+=",fps=30"
    fi
    ffmpeg -nostdin -v error -y -i "$src" -map 0:v:0 -an -sn -dn -vf "$filter" \
        -c:v libx264 -preset veryfast -tune fastdecode -crf 21 -pix_fmt yuv420p -g 60 \
        -metadata comment="minimal-fit=$size" -movflags +faststart -f mp4 "$dst"
}
case ${1:-} in
    library)
        [[ $# == 1 ]] || fail 'Usage: login-videoctl.sh library'
        create_library
        ;;
    seed|reset)
        [[ $# == 1 ]] || fail 'Usage: login-videoctl.sh {seed|reset}'
        shared_target
        if [[ $1 == seed && -s $target ]]; then exit 0; fi
        publish_default
        printf 'Default login video selected. It will appear at the next login screen.\n'
        ;;
    choose|set)
        if [[ $1 == choose ]]; then
            [[ $# == 1 ]] || fail 'Usage: login-videoctl.sh choose'
            create_library
            command -v zenity >/dev/null 2>&1 || fail 'Install zenity to choose a video.'
            selected=''
            result=0
            selected=$(zenity --file-selection --title='Choose login screen video' \
                --filename="$library/" --file-filter='Videos | *.mp4 *.MP4 *.mkv *.MKV *.webm *.WEBM *.mov *.MOV *.m4v *.M4V *.avi *.AVI' \
                --file-filter='All files | *') || result=$?
            if (( result == 1 )); then printf 'No video selected.\n'; exit 0; fi
            (( result == 0 )) || fail 'Could not open the video chooser.'
        else
            [[ $# == 2 ]] || fail 'Usage: login-videoctl.sh set /path/to/video'
            selected=$2
        fi
        [[ $selected == /* && -f $selected && -r $selected ]] || fail 'The selected video cannot be read.'
        size=$(stat -Lc '%s' -- "$selected") || fail 'Could not read video size.'
        (( size > 0 && size <= 1073741824 )) || fail 'Choose a non-empty video no larger than 1 GiB.'
        command -v ffmpeg >/dev/null 2>&1 && command -v ffprobe >/dev/null 2>&1 \
            || fail 'Install ffmpeg to prepare login videos.'
        shared_target
        if ! grep -qx video < <(ffprobe -v error -select_streams v:0 \
                -show_entries stream=codec_type -of csv=p=0 -- "$selected" 2>/dev/null); then
            fail 'This file does not contain a readable video. The previous login video was kept.'
        fi
        tmp=$(mktemp "$shared/.login-video.XXXXXXXX") || fail 'Could not prepare the login video.'
        trap 'rm -f -- "$tmp"' EXIT
        # Normalize to a widely supported, silent H.264 MP4 sized for this screen.
        if ! encode "$selected" "$tmp"; then
            fail 'Video conversion failed. The previous login video was kept.'
        fi
        [[ -s $tmp ]] || fail 'Video conversion produced an empty file.'
        chmod 644 "$tmp" && mv -f -- "$tmp" "$target" || fail 'Could not publish the login video.'
        printf 'Login video updated. It will appear at the next login screen.\n'
        ;;
    fit)
        # Re-encode the published video for this screen unless it already is.
        [[ $# == 1 ]] || fail 'Usage: login-videoctl.sh fit'
        shared_target
        [[ -s $target ]] || exit 0
        command -v ffmpeg >/dev/null 2>&1 && command -v ffprobe >/dev/null 2>&1 || exit 0
        current=$(ffprobe -v error -show_entries format_tags=comment \
            -of default=nw=1:nk=1 -- "$target" 2>/dev/null || true)
        [[ $current == "$(fit_marker)" ]] && exit 0
        tmp=$(mktemp "$shared/.login-video.XXXXXXXX") || fail 'Could not prepare the login video.'
        trap 'rm -f -- "$tmp"' EXIT
        encode "$target" "$tmp" || fail 'Could not fit the login video; the previous one was kept.'
        [[ -s $tmp ]] || fail 'Video conversion produced an empty file.'
        chmod 644 "$tmp" && mv -f -- "$tmp" "$target" || fail 'Could not publish the login video.'
        printf 'Login video fitted to %s for a smoother login screen.\n' "$(screen_size)"
        ;;
    *) fail 'Usage: login-videoctl.sh {library|seed|reset|choose|set|fit}' ;;
esac
