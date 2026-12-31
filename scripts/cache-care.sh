#!/usr/bin/env bash
# A low-priority pass over Minimal's own generated files. Never read clipboard
# contents or follow picker links. Report mode does not write anything.
set -uo pipefail
export LC_ALL=C
mode=${1:---report}
case $mode in
    --report|--auto) ;;
    *) echo 'Usage: cache-care.sh [--report|--auto]' >&2; exit 2 ;;
esac
root=${XDG_CACHE_HOME:-$HOME/.cache}/minimal
[[ $root == /* && ! -L $root ]] || exit 1
if [[ ! -d $root ]]; then echo 'Minimal cache is empty.'; exit 0; fi
[[ -O $root ]] && cd -P -- "$root" || exit 1
# Serialize even across overlapping logins, without creating a lock file.
exec 8<. || exit 1
flock -n 8 || { echo 'Cache check already running.'; exit 0; }

mib=1048576
high=128
low=96
# Redirect outside the substitution so Bash can exec df and du directly.
{ free=$(df -B1 --output=avail .); } 2>/dev/null || free=""
free=${free##*$'\n'}
free=${free// /}
if [[ $free =~ ^[0-9]+$ ]] && (( free < 2 * 1024 * mib )); then
    high=32
    low=24
fi
# The scheduled pass needs just one total. Only the manual report needs
# a breakdown by directory, with fixed labels to keep private names out.
if [[ $mode == --auto ]]; then
    { usage=$(du -sx -B1 -- .); } 2>/dev/null || exit 1
    size=${usage%%$'\t'*}
    [[ $usage == "$size"$'\t.' && $size =~ ^[0-9]+$ ]] || exit 1
else
    usage=$(du -x -B1 --max-depth=1 -0 -- . 2>/dev/null | awk -v RS='\0' -F '\t' '
        $2 == "."                   { total=$1 }
        $2 == "./thumbs"            { cards=$1 }
        $2 == "./picker"            { picker=$1 }
        $2 == "./clipboard-thumbs"  { clips=$1 }
        $2 == "./lock-date"         { dates=$1 }
        $2 == "./quickshell-build"  { build=$1 }
        END {
            if (total == "") exit 1
            printf "%.0f %.0f %.0f %.0f %.0f %.0f", total, cards, picker, clips, dates, build
        }') || exit 1
    read -r size cards picker clips dates build <<< "$usage"
fi
printf 'Minimal cache   %d KiB, trim above %d MiB toward %d MiB\n' "$((size/1024))" "$high" "$low"
if [[ $mode == --report ]]; then
    printf '  Wallpaper previews   %8d KiB (indexed cards kept)\n' "$((cards/1024))"
    printf '  Picker index         %8d KiB (kept)\n' "$((picker/1024))"
    printf '  Clipboard previews   %8d KiB (managed by clipboard history)\n' "$((clips/1024))"
    printf '  Lock date artwork    %8d KiB (managed by the lock screen)\n' "$((dates/1024))"
    printf '  Quickshell build     %8d KiB (old compiler files eligible)\n' "$((build/1024))"
    printf '  Other files          %8d KiB (only abandoned video frames eligible)\n' \
        "$(((size-cards-picker-clips-dates-build)/1024))"
fi
if (( size <= high*mib )); then
    echo 'Within budget. Keeping cached previews and startup files.'
    exit 0
fi

# Keep healthy caches even above budget. The picker regenerates every
# missing indexed thumbnail on its next scan, including video stills.
private_dir() { [[ -d $1 && -O $1 && ! -L $1 ]]; }
idle_lock() {
    [[ -f $1 && ! -L $1 && -O $1 ]] || return 1
    exec 9<"$1" || return 1
    flock -n 9
}

released=0
count=0
trim() {
    local kind=$1 row path blocks inode meta name pid
    local initial=$released
    while IFS= read -r -d '' row; do
        (( size - released > low*mib )) || break
        # Records are NUL-delimited. Names may contain spaces or newlines.
        row=${row#* }
        inode=${row%% *}; row=${row#* }
        blocks=${row%% *}; path=${row#* }
        name=${path##*/}
        case $kind in
            scratch|video)
                [[ $name =~ ^video-seed-([0-9]+)\.png$ || $name =~ ^\..+\.tmp-([0-9]+)$ ]] || continue
                pid=${BASH_REMATCH[1]}
                [[ ! -e /proc/$pid ]] || continue ;;
            orphan)
                [[ ${name,,} =~ \.(jpg|jpeg|webp|png)$ ]] || continue
                [[ ! -L picker/$name && ! -e picker/$name ]] || continue
                # A video uses a JPEG named for its stem, not its extension.
                if [[ $name == *.jpg && -n ${video_cards[$name]+present} ]]; then continue; fi ;;
        esac
        [[ -f $path && -O $path && ! -L $path ]] || continue
        meta=$(stat -c '%i %h %b' -- "$path" 2>/dev/null) || continue
        [[ $meta == "$inode 1 $blocks" ]] || continue
        if [[ $mode == --auto ]]; then unlink -- "$path" 2>/dev/null || continue; fi
        ((released += blocks * 512, count += 1))
    done
    printf '  %-15s %d KiB\n' "$kind" "$(((released-initial)/1024))"
}

# Only retired compiler intermediates from quickshellctl's private work tree.
# Preserve installable packages, sources, logs and any active rebuild.
if private_dir quickshell-build && private_dir quickshell-build/src &&
    idle_lock quickshell-build.lock; then
    trim compiler < <(find -P quickshell-build/src -xdev -type f -links 1 -uid "$UID" \
        -mtime +1 -atime +1 \( -name '*.o' -o -name '*.o.d' -o -name '*.pch' -o -name '*.gch' \) \
        -printf '%T@ %i %b %p\0' | sort -zn)
    exec 9<&-
fi
if (( size - released > low*mib )) && private_dir thumbs && idle_lock thumbs.lock; then
    trim scratch < <(find -P thumbs -maxdepth 1 -type f -links 1 -uid "$UID" \
        -name '.*.tmp-*' -mtime +0 -printf '%T@ %i %b %p\0' | sort -zn)
    if (( size - released > low*mib )) && private_dir picker && [[ -r picker && -x picker ]]; then
        declare -A video_cards=()
        for link in picker/*; do
            [[ -L $link ]] || continue
            name=${link#picker/}
            ext=${name##*.}
            case ${ext,,} in
                mp4|webm|mov|mkv|avi|m4v|gif|flv|wmv|mpeg|mpg|3gp)
                    video_cards["${name%.*}.jpg"]=1 ;;
            esac
        done
        trim orphan < <(find -P thumbs -maxdepth 1 -type f -links 1 -uid "$UID" \
            ! -name '.*' -mtime +6 -atime +6 -printf '%T@ %i %b %p\0' | sort -zn)
    fi
    exec 9<&-
fi
trim video < <(find -P . -maxdepth 1 -type f -links 1 -uid "$UID" \
    -name 'video-seed-*.png' -mtime +0 -printf '%T@ %i %b %p\0' | sort -zn)
verb='Would remove'
[[ $mode == --auto ]] && verb=Removed
printf '%s %d files (%d KiB). Indexed previews and other protected files stay cached.\n' \
    "$verb" "$count" "$((released/1024))"
