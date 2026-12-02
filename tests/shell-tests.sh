#!/usr/bin/env bash
# Isolated behavioral tests: no real systemctl, capture tools or desktop needed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home" "$tmp/state/zenith"
export HOME="$tmp/home" XDG_STATE_HOME="$tmp/state"
export XDG_PICTURES_DIR="$tmp/pictures" XDG_VIDEOS_DIR="$tmp/videos"
export XDG_CACHE_HOME="$tmp/cache" PATH="$tmp/bin:$PATH"

cat > "$tmp/bin/busctl" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  *CanSuspend*) echo 's "yes"';;
  *CanHibernate*) echo 's "challenge"';;
  *) exit 1;;
esac
MOCK
cat > "$tmp/bin/grim" <<'MOCK'
#!/usr/bin/env bash
printf 'image' > "${@: -1}"
MOCK
chmod +x "$tmp/bin/"*
probe=$(bash "$ROOT/scripts/sessionctl.sh" probe)
grep -qx 'SUSPEND=ready' <<< "$probe"
grep -qx 'HIBERNATE=ready' <<< "$probe"
sed -i 's/s "challenge"/s "no"/' "$tmp/bin/busctl"
probe=$(bash "$ROOT/scripts/sessionctl.sh" probe)
grep -qx 'HIBERNATE=missing' <<< "$probe"

shot1=$(bash "$ROOT/scripts/capturectl.sh" screenshot full '' save | sed -n 's/^PATH=//p')
shot2=$(bash "$ROOT/scripts/capturectl.sh" screenshot full '' save | sed -n 's/^PATH=//p')
[[ "$shot1" != "$shot2" && -s "$shot1" && -s "$shot2" ]]
rec1=$(bash "$ROOT/scripts/capturectl.sh" prepare-recording monitor HDMI-A-1 | sed -n 's/^PATH=//p')
rec2=$(bash "$ROOT/scripts/capturectl.sh" prepare-recording monitor HDMI-A-1 | sed -n 's/^PATH=//p')
[[ "$rec1" != "$rec2" && -f "$rec1" && -f "$rec2" ]]
if bash "$ROOT/scripts/capturectl.sh" screenshot full '' invalid >/dev/null 2>&1; then
    echo 'invalid screenshot output accepted' >&2; exit 1
fi

cat > "$tmp/state/zenith/weather.json" <<'JSON'
{"temperatureUnit":"fahrenheit","temperature":70,"highTemperature":75,"lowTemperature":55,"apparentTemperature":72}
JSON
[[ $(sh "$ROOT/scripts/lock-status.sh" temp) == *'70°F'* ]]
[[ $(sh "$ROOT/scripts/lock-status.sh" hilo) == 'H 75°F  L 55°F · feels 72°F' ]]

# A minimal PATH guarantees that mandatory desktop commands are unavailable.
mkdir "$tmp/minimal"
for c in bash find wc tr dirname grep head sed; do ln -s "$(command -v "$c")" "$tmp/minimal/$c"; done
if PATH="$tmp/minimal" bash "$ROOT/scripts/check.sh" >"$tmp/check.log" 2>&1; then
    echo 'verification falsely passed with missing commands' >&2; exit 1
fi
grep -q 'required command(s) or build artefact(s) missing' "$tmp/check.log"
printf 'Shell regression tests passed.\n'
