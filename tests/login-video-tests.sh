#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
source "$root/tests/lib.sh"
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/home" "$tmp/shared" "$tmp/bin"
export HOME="$tmp/home" MINIMAL_SHARED_DIR="$tmp/shared" PATH="$tmp/bin:$PATH"
helper="$root/scripts/login-videoctl.sh"
section 'library and default'
bash "$helper" library
[[ -d "$HOME/Videos/Minimal Login" ]]
printf 'keep' > "$HOME/Videos/Minimal Login/favourite.mp4"
bash "$helper" library
[[ $(cat "$HOME/Videos/Minimal Login/favourite.mp4") == keep ]]
bash "$helper" seed >/dev/null
cmp "$root/sddm/silent/backgrounds/rei.mp4" "$tmp/shared/login-background.mp4"
printf custom > "$tmp/shared/login-background.mp4"
bash "$helper" seed
[[ $(cat "$tmp/shared/login-background.mp4") == custom ]]
bash "$helper" reset >/dev/null
cmp "$root/sddm/silent/backgrounds/rei.mp4" "$tmp/shared/login-background.mp4"

section 'chooser cancellation, invalid input and atomic failure'
cat > "$tmp/bin/zenity" <<'MOCK'
#!/usr/bin/env bash
exit 1
MOCK
cat > "$tmp/bin/ffprobe" <<'MOCK'
#!/usr/bin/env bash
[[ ${BAD_INPUT:-0} != 1 ]] || exit 1
printf 'video\n'
MOCK
cat > "$tmp/bin/ffmpeg" <<'MOCK'
#!/usr/bin/env bash
[[ ${FAIL_CONVERSION:-0} != 1 ]] || exit 1
printf 'converted video' > "${@: -1}"
MOCK
chmod +x "$tmp/bin/"*
printf prior > "$tmp/shared/login-background.mp4"
[[ $(bash "$helper" choose) == 'No video selected.' ]]
[[ $(cat "$tmp/shared/login-background.mp4") == prior ]]
printf video > "$tmp/home/quoted name.mp4"
if BAD_INPUT=1 bash "$helper" set "$tmp/home/quoted name.mp4" >/dev/null 2>&1; then fail 'invalid video was accepted'; fi
if FAIL_CONVERSION=1 bash "$helper" set "$tmp/home/quoted name.mp4" >/dev/null 2>&1; then fail 'failed conversion was accepted'; fi
[[ $(cat "$tmp/shared/login-background.mp4") == prior ]]
[[ -z $(find "$tmp/shared" -name '.login-video.*' -print) ]]
bash "$helper" set "$tmp/home/quoted name.mp4" >/dev/null
[[ $(cat "$tmp/shared/login-background.mp4") == 'converted video' ]]
[[ $(stat -c '%a' "$tmp/shared/login-background.mp4") == 644 ]]
rm "$tmp/shared/login-background.mp4"

section 'fit re-encodes only what is not sized for this screen'
cat > "$tmp/bin/ffprobe" <<'MOCK'
#!/usr/bin/env bash
if [[ "$*" == *format_tags=comment* ]]; then printf '%s\n' "${MOCK_COMMENT:-}"; exit 0; fi
[[ "$*" == *r_frame_rate* ]] && { printf '60/1\n'; exit 0; }
printf 'video\n'
MOCK
cat > "$tmp/bin/ffmpeg" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$FFMPEG_ARGS"
printf 'fitted video' > "${@: -1}"
MOCK
chmod +x "$tmp/bin/"*
export FFMPEG_ARGS="$tmp/ffmpeg-args" MINIMAL_LOGIN_VIDEO_SIZE=1366x768
printf 'old 1080p video' > "$tmp/shared/login-background.mp4"
[[ $(bash "$helper" fit) == *'1366x768'* ]] || fail 'fit did not report the screen size'
[[ $(cat "$tmp/shared/login-background.mp4") == 'fitted video' ]] || fail 'fit did not re-encode'
grep -F 'comment=minimal-fit=1366x768' "$FFMPEG_ARGS" >/dev/null || fail 'fit must record the size'
grep -F 'max(1366/iw,768/ih)' "$FFMPEG_ARGS" >/dev/null || fail 'video must just cover the screen'
grep -F ',fps=30' "$FFMPEG_ARGS" >/dev/null || fail '60 fps must be capped at 30'
grep -F -- '-tune fastdecode' "$FFMPEG_ARGS" >/dev/null || fail 'video must be cheap to decode'
[[ $(stat -c '%a' "$tmp/shared/login-background.mp4") == 644 ]]
printf 'already fitted' > "$tmp/shared/login-background.mp4"
MOCK_COMMENT=minimal-fit=1366x768 bash "$helper" fit
[[ $(cat "$tmp/shared/login-background.mp4") == 'already fitted' ]] || fail 'a fitted video was re-encoded'
MINIMAL_LOGIN_VIDEO_SIZE=1920x1080 MOCK_COMMENT=minimal-fit=1366x768 bash "$helper" fit >/dev/null
[[ $(cat "$tmp/shared/login-background.mp4") == 'fitted video' ]] || fail 'a new screen size must re-fit'
MINIMAL_LOGIN_VIDEO_SIZE=3840x2160 bash "$helper" fit >/dev/null
grep -F 'comment=minimal-fit=1920x1080' "$FFMPEG_ARGS" >/dev/null || fail 'size must be capped at 1080p'
rm "$tmp/shared/login-background.mp4"
bash "$helper" fit  # nothing published: nothing to do
[[ ! -e "$tmp/shared/login-background.mp4" ]]
unset FFMPEG_ARGS MINIMAL_LOGIN_VIDEO_SIZE
grep -F 'login-videoctl.sh" fit' "$root/install.sh" >/dev/null || fail 'install.sh must fit the login video'

printf untouched > "$tmp/other"
ln -s "$tmp/other" "$tmp/shared/login-background.mp4"
if bash "$helper" set "$tmp/home/quoted name.mp4" >/dev/null 2>&1; then fail 'symlink destination accepted'; fi
if bash "$helper" reset >/dev/null 2>&1; then fail 'reset followed symlink'; fi
[[ $(cat "$tmp/other") == untouched ]]
rm "$tmp/shared/login-background.mp4"

section 'real ffmpeg conversion'
rm "$tmp/bin/ffmpeg" "$tmp/bin/ffprobe"
if command -v ffmpeg >/dev/null 2>&1 && command -v ffprobe >/dev/null 2>&1; then
    ffmpeg -nostdin -v error -y -f lavfi -i color=c=red:s=320x240:r=25 -t 0.5 \
        -c:v libx264 -pix_fmt yuv420p "$tmp/home/sample video.mp4"
    bash "$helper" set "$tmp/home/sample video.mp4" >/dev/null
    [[ $(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of csv=p=0 "$tmp/shared/login-background.mp4") == h264 ]]
    # A 1080p60 clip on a 1366x768 screen: scaled to cover it, 30 fps, marked.
    ffmpeg -nostdin -v error -y -f lavfi -i color=c=blue:s=1920x1080:r=60 -t 0.3 \
        -c:v libx264 -pix_fmt yuv420p "$tmp/home/big.mp4"
    MINIMAL_LOGIN_VIDEO_SIZE=1366x768 bash "$helper" set "$tmp/home/big.mp4" >/dev/null
    probe=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height,r_frame_rate:format_tags=comment \
        -of default=nw=1:nk=1 "$tmp/shared/login-background.mp4" | tr '\n' ' ')
    [[ $probe == '1366 768 30/1 minimal-fit=1366x768 ' ]] || fail "fitted video: $probe"
    before=$(stat -c %Y.%s "$tmp/shared/login-background.mp4")
    sleep 1
    MINIMAL_LOGIN_VIDEO_SIZE=1366x768 bash "$helper" fit
    [[ $(stat -c %Y.%s "$tmp/shared/login-background.mp4") == "$before" ]] || fail 'fit re-encoded a fitted video'
else
    skip 'ffmpeg/ffprobe unavailable: real login video conversion'
fi

grep -Fq 'background = "/var/lib/minimal/login-background.mp4"' "$root/sddm/silent/configs/minimal.conf"
# Config.qml reads these integers even when the lock message is hidden.
message=$(sed -n '/^\[LockScreen.Message\]$/,/^$/p' "$root/sddm/silent/configs/minimal.conf")
for key in font-size font-weight icon-size spacing; do
    grep -Eq "^$key *= *[0-9]+$" <<< "$message" || fail "missing lock message integer $key"
done
grep -Fq 'file://' "$root/sddm/silent/Main.qml"
printf 'Login video library and conversion tests passed.\n'
