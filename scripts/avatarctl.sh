#!/usr/bin/env bash
# Choose and install a Minimal account picture without running privileged code.
set -euo pipefail
umask 077
fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ ${1:-} == choose && $# == 1 ]] || fail 'Usage: avatarctl.sh choose'
command -v zenity >/dev/null 2>&1 || fail 'Image chooser is unavailable. Install zenity and try again.'
command -v magick >/dev/null 2>&1 || fail 'ImageMagick is unavailable. Install imagemagick and try again.'

# Cancellation is normal and must never change an existing picture.
set +e
selected=$(zenity --file-selection --title='Choose account picture' \
    --file-filter='Images | *.png *.PNG *.jpg *.JPG *.jpeg *.JPEG *.webp *.WEBP *.bmp *.BMP' \
    --file-filter='All files | *')
result=$?
set -e
if (( result == 1 )); then printf 'No picture selected.\n'; exit 0; fi
(( result == 0 )) || fail 'Could not open the image chooser.'
[[ -n $selected && $selected == /* && -f $selected && -r $selected ]] || fail 'The selected image cannot be read.'
size=$(stat -Lc '%s' -- "$selected") || fail 'Could not read image size.'
(( size > 0 && size <= 52428800 )) || fail 'Choose an image smaller than 50 MiB.'

config=${XDG_CONFIG_HOME:-$HOME/.config}/minimal
cache=${XDG_CACHE_HOME:-$HOME/.cache}/minimal
shared=${MINIMAL_SHARED_DIR:-/var/lib/minimal}
[[ ! -L $config && ( ! -e $config || -d $config ) ]] || fail 'Minimal configuration directory is unsafe.'
[[ ! -L $cache && ( ! -e $cache || -d $cache ) ]] || fail 'Minimal cache directory is unsafe.'
mkdir -p -- "$config" "$cache" || fail 'Could not create the Minimal picture directories.'
[[ -O $config && -O $cache ]] || fail 'Minimal picture directories are not owned by this user.'
override=$config/avatar.png
[[ ! -L $override && ( ! -e $override || ( -f $override && -O $override ) ) ]] || fail 'Existing account picture is not a regular owned file; it was not changed.'
staged=$(mktemp "$config/.avatar.XXXXXXXX") || fail 'Could not prepare the picture.'
trap 'rm -f -- "$staged"' EXIT
# Limits bound resource usage and only the first image/frame is needed.
if ! magick -limit memory 256MiB -limit map 512MiB -limit disk 1GiB \
    "${selected}[0]" -auto-orient -resize '256x256^' -gravity center -extent 256x256 \
    "png:$staged" >/dev/null 2>&1; then
    fail 'Could not read that image. Your previous picture was kept.'
fi
chmod 600 "$staged"
# Wallpaper changes publish the same derived images. Serialize with their
# mutation lock and do not overwrite data awaiting transaction recovery.
state=${XDG_STATE_HOME:-$HOME/.local/state}/minimal
[[ ! -L $state && ( ! -e $state || -d $state ) ]] || fail 'Minimal state directory is unsafe.'
mkdir -p -- "$state" || fail 'Could not create the Minimal state directory.'
[[ -O $state && ! -L $state/mutation.lock ]] || fail 'Minimal mutation lock is unsafe.'
[[ ! -e $state/mutation.lock || ( -f $state/mutation.lock && -O $state/mutation.lock ) ]] || fail 'Minimal mutation lock is unsafe.'
exec 9>>"$state/mutation.lock"
flock -w 15 9 || fail 'A wallpaper change is still in progress; try again.'
[[ ! -e $state/pending-transaction && ! -L $state/pending-transaction ]] || fail 'Wallpaper recovery is pending; finish it before changing your picture.'
mv -f -- "$staged" "$override" || fail 'Could not save your account picture.'

# Publish derived copies atomically. Never follow a destination symlink.
publish() {
    local source=$1 dest=$2 mode=$3 permit_system_file=${4:-0} dir tmp
    dir=${dest%/*}
    [[ -d $dir && ! -L $dir && -w $dir && -O $dir && ! -L $dest ]] || return 1
    [[ ! -e $dest || ( -f $dest && ( -O $dest || $permit_system_file == 1 ) ) ]] || return 1
    tmp=$(mktemp "$dir/.avatar.XXXXXXXX") || return 1
    if cp -- "$source" "$tmp" && chmod "$mode" "$tmp" && mv -f -- "$tmp" "$dest"; then
        return 0
    fi
    rm -f -- "$tmp"
    return 1
}
warning=''
publish "$override" "$cache/avatar.png" 600 || warning=' Lock-screen copy could not be updated.'
# The installer may have created this one shared file as root in a user-owned directory.
publish "$override" "$shared/avatar.png" 644 1 || warning="$warning Login-screen copy could not be updated."
publish "$override" "$HOME/.face.icon" 644 || warning="$warning Account face icon could not be updated."
if [[ -n $warning ]]; then
    printf 'Picture saved.%s\n' "$warning"
else
    printf 'Picture updated for the lock screen, login screen and .face.icon.\n'
fi
