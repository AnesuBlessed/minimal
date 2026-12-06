#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
source "$root/tests/lib.sh"
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/config" "$tmp/cache" "$tmp/shared"
export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/config" XDG_CACHE_HOME="$tmp/cache" XDG_STATE_HOME="$tmp/state" MINIMAL_SHARED_DIR="$tmp/shared" PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/zenity" <<'MOCK'
#!/usr/bin/env bash
[[ ${CHOOSER_CANCEL:-0} == 0 ]] || exit "$CHOOSER_CANCEL"
printf '%s\n' "$CHOSEN_IMAGE"
MOCK
cat > "$tmp/bin/magick" <<'MOCK'
#!/usr/bin/env bash
[[ ${BAD_IMAGE:-0} == 0 ]] || exit 1
out=${!#}; out=${out#png:}
printf 'processed image\n' > "$out"
MOCK
chmod +x "$tmp/bin/zenity" "$tmp/bin/magick"
export CHOSEN_IMAGE="$tmp/selected picture.png"
printf 'original\n' > "$CHOSEN_IMAGE"
script="$root/scripts/avatarctl.sh"
section 'successful selection'
bash "$script" choose > "$tmp/result"
grep -q 'Picture updated' "$tmp/result"
for file in "$tmp/config/minimal/avatar.png" "$tmp/cache/minimal/avatar.png" "$tmp/shared/avatar.png" "$tmp/home/.face.icon"; do
    grep -qx 'processed image' "$file"
done
[[ $(stat -c %a "$tmp/config/minimal/avatar.png") == 600 ]]
[[ $(stat -c %a "$tmp/shared/avatar.png") == 644 ]]
section 'cancel and invalid images preserve the existing picture'
CHOOSER_CANCEL=1 bash "$script" choose > "$tmp/result"
grep -q 'No picture selected' "$tmp/result"
BAD_IMAGE=1 bash "$script" choose > "$tmp/result" 2> "$tmp/error" && fail 'bad image accepted'
grep -q 'previous picture was kept' "$tmp/error"
grep -qx 'processed image' "$tmp/config/minimal/avatar.png"
section 'symlinked override is never replaced'
rm "$tmp/config/minimal/avatar.png"
printf 'untouched\n' > "$tmp/target"
ln -s "$tmp/target" "$tmp/config/minimal/avatar.png"
bash "$script" choose > "$tmp/result" 2> "$tmp/error" && fail 'unsafe override accepted'
[[ -L $tmp/config/minimal/avatar.png ]]
grep -qx untouched "$tmp/target"
section 'secondary failures are reported without following links'
rm "$tmp/config/minimal/avatar.png" "$tmp/home/.face.icon" "$tmp/shared/avatar.png"
ln -s "$tmp/target" "$tmp/home/.face.icon"
ln -s "$tmp/target" "$tmp/shared/avatar.png"
bash "$script" choose > "$tmp/result"
grep -q 'Login-screen copy could not be updated' "$tmp/result"
grep -q 'Account face icon could not be updated' "$tmp/result"
grep -qx untouched "$tmp/target"
grep -qx 'processed image' "$tmp/config/minimal/avatar.png"
section 'pending wallpaper recovery blocks publication'
mkdir -p "$tmp/state/minimal/pending-transaction"
bash "$script" choose > "$tmp/result" 2> "$tmp/error" && fail 'pending recovery was ignored'
grep -q 'recovery is pending' "$tmp/error"
grep -qx 'processed image' "$tmp/config/minimal/avatar.png"
rmdir "$tmp/state/minimal/pending-transaction"
section 'publication waits for an active wallpaper mutation'
printf 'previous\n' > "$tmp/config/minimal/avatar.png"
exec 8>>"$tmp/state/minimal/mutation.lock"
flock -x 8
bash "$script" choose 8>&- > "$tmp/result" 2> "$tmp/error" &
pid=$!
sleep 0.2
kill -0 "$pid" || fail 'picture update did not wait for the mutation lock'
grep -qx previous "$tmp/config/minimal/avatar.png"
flock -u 8
exec 8>&-
wait "$pid"
grep -qx 'processed image' "$tmp/config/minimal/avatar.png"
section 'oversized images and inaccessible directories fail safely'
truncate -s 52428801 "$CHOSEN_IMAGE"
bash "$script" choose > "$tmp/result" 2> "$tmp/error" && fail 'oversized image accepted'
grep -q '50 MiB' "$tmp/error"
grep -qx 'processed image' "$tmp/config/minimal/avatar.png"
printf 'Avatar selection tests passed.\n'
