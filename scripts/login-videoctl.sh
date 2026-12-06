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
        if ! ffprobe -v error -select_streams v:0 -show_entries stream=codec_type \
                -of csv=p=0 -- "$selected" 2>/dev/null | grep -qx video; then
            fail 'This file does not contain a readable video. The previous login video was kept.'
        fi
        tmp=$(mktemp "$shared/.login-video.XXXXXXXX") || fail 'Could not prepare the login video.'
        trap 'rm -f -- "$tmp"' EXIT
        # Normalize to a widely supported, silent H.264 MP4. Bound dimensions and
        # frame rate to avoid decoding oversized videos at the greeter.
        if ! ffmpeg -nostdin -v error -y -i "$selected" -map 0:v:0 -an -sn -dn \
            -vf "scale=w='max(2,trunc(min(1,min(1920/iw,1080/ih))*iw/2)*2)':h='max(2,trunc(min(1,min(1920/iw,1080/ih))*ih/2)*2)'" \
            -r 30 -c:v libx264 -preset veryfast -crf 23 -pix_fmt yuv420p \
            -movflags +faststart -f mp4 "$tmp"; then
            fail 'Video conversion failed. The previous login video was kept.'
        fi
        [[ -s $tmp ]] || fail 'Video conversion produced an empty file.'
        chmod 644 "$tmp" && mv -f -- "$tmp" "$target" || fail 'Could not publish the login video.'
        printf 'Login video updated. It will appear at the next login screen.\n'
        ;;
    *) fail 'Usage: login-videoctl.sh {library|seed|reset|choose|set}' ;;
esac
