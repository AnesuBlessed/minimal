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
else
    skip 'ffmpeg/ffprobe unavailable: real login video conversion'
fi

grep -Fq 'background = "/var/lib/minimal/login-background.mp4"' "$root/sddm/silent/configs/minimal.conf"
grep -Fq 'file://' "$root/sddm/silent/Main.qml"
printf 'Login video library and conversion tests passed.\n'
