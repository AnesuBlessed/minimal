#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
tmp=$(mktemp -d)
trap 'rm -r -- "$tmp"' EXIT
export HOME="$tmp/home" XDG_CACHE_HOME="$tmp/cache with spaces"
mkdir -p "$tmp/bin" "$XDG_CACHE_HOME/minimal"
cd "$XDG_CACHE_HOME/minimal"
mkdir -p picker thumbs clipboard-thumbs quickshell-build/src/build
touch quickshell-build.lock thumbs.lock
# Simulate large totals without allocating hundreds of MiB on CI.
cat > "$tmp/bin/du" <<'MOCK'
#!/usr/bin/env bash
if [[ " $* " != *" -0 "* ]]; then
    printf '%s\t.\n' "${DU_VALUE:-$((CACHE_MIB * 1048576))}"
else
    printf '4096\t./thumbs\0%s\t.\0' "$((CACHE_MIB * 1048576))"
fi
exit "${DU_STATUS:-0}"
MOCK
cat > "$tmp/bin/df" <<'MOCK'
#!/usr/bin/env bash
printf '     Avail\n%12d\n' "$((FREE_GIB * 1073741824))"
MOCK
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" CACHE_MIB=128 FREE_GIB=20
care() { bash "$ROOT/scripts/cache-care.sh" "$@"; }
old() { printf 'fixture\n' > "$1"; touch -d '14 days ago' "$1"; }
section 'Cache budget and protected files'
old thumbs/retired.png
old 'thumbs/movie card.jpg'
ln -s "$tmp/missing" 'picker/movie card.MP4'
old thumbs/wall.png
ln -s "$tmp/missing" picker/wall.png
old thumbs/.stale.tmp-999999999
old "thumbs/.busy.tmp-$$"
old video-seed-999999999.png
old "video-seed-$$.png"
old thumbs/recent.png
touch -a thumbs/recent.png
old quickshell-build/src/build/preview.o
old quickshell-build/package.pkg.tar.zst
old clipboard-thumbs/1.png
old last-screenshot.png
old launcher-recent
old wall.lock.png
old "$tmp/outside"
ln -s "$tmp/outside" thumbs/link.png
ln "$tmp/outside" thumbs/hard.png
old thumbs/notes.txt
touch thumbs/fresh.png

[[ $(care --auto) == *'Within budget'* ]]
[[ -f thumbs/retired.png ]]
export CACHE_MIB=150
report=$(care --report)
[[ $report == *"Would remove 4 files"* && -f thumbs/retired.png && -f quickshell-build/src/build/preview.o ]] || fail "$report"
[[ $report == *"Wallpaper previews"*" 4 KiB (indexed cards kept)"* ]] || fail "$report"

section 'An incomplete or invalid usage scan never triggers cleanup'
if DU_STATUS=1 care --auto >/dev/null; then fail 'accepted a failed scan'; fi
if DU_VALUE=unknown care --auto >/dev/null; then fail 'accepted an invalid total'; fi
if DU_VALUE=$'9999999999\t.partial' care --auto >/dev/null; then fail 'accepted a partial record'; fi
[[ -f thumbs/retired.png && -f video-seed-999999999.png ]]

section 'A running build and thumbnail generator hold their own locks'
(
    exec 4<thumbs.lock 5<quickshell-build.lock
    flock 4
    flock 5
    care --auto >/dev/null
    [[ -f thumbs/retired.png && -f quickshell-build/src/build/preview.o && ! -f video-seed-999999999.png ]]
)
care --auto >/dev/null
[[ ! -e thumbs/retired.png && ! -e thumbs/.stale.tmp-999999999 && ! -e quickshell-build/src/build/preview.o ]]
for keep in 'thumbs/movie card.jpg' thumbs/wall.png "thumbs/.busy.tmp-$$" "video-seed-$$.png" \
    thumbs/{recent,link,hard,fresh}.png thumbs/notes.txt quickshell-build/package.pkg.tar.zst \
    clipboard-thumbs/1.png last-screenshot.png launcher-recent wall.lock.png "$tmp/outside"; do
    [[ -f $keep ]] || fail "removed protected file $keep"
done
[[ $(care --report) == *"Would remove 0 files"* ]]

section 'Oldest first, stop at the low watermark even when more files could go'
export CACHE_MIB=33 FREE_GIB=1
dd if=/dev/urandom of=thumbs/oldest.png bs=1M count=10 status=none
touch -d '20 days ago' thumbs/oldest.png
old thumbs/newer.png
care --auto >/dev/null
[[ ! -e thumbs/oldest.png && -e thumbs/newer.png ]]
section 'Low free space and symlinked directories'
export CACHE_MIB=48 FREE_GIB=1
old thumbs/cold.jpg
care --auto >/dev/null
[[ ! -e thumbs/cold.jpg ]]
mkdir "$tmp/elsewhere"
old "$tmp/elsewhere/outside.jpg"
mv thumbs original-thumbs
ln -s "$tmp/elsewhere" thumbs
care --auto >/dev/null
[[ -f "$tmp/elsewhere/outside.jpg" ]]
mkdir "$tmp/redirect"
ln -s "$PWD" "$tmp/redirect/minimal"
if XDG_CACHE_HOME="$tmp/redirect" care --auto >/dev/null; then fail 'accepted a redirected root'; fi
printf 'Cache care tests passed.\n'
