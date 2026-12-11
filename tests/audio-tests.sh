#!/usr/bin/env bash
# Sound system setup and check (scripts/audio-setup.sh) against mock
# systemctl, pactl, pacman, pgrep, ps and lspci, plus the installer's sound
# packages. Nothing on the machine is queried or changed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
command -v jq >/dev/null 2>&1 || fail "jq is required"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/config"
script=$ROOT/scripts/audio-setup.sh

# MOCK_UNITS: "unit=state" pairs for is-enabled. MOCK_ACTIVE: active units.
# MOCK_INSTALLED: package names. MOCK_RT: realtime priority of PipeWire's
# audio thread. MOCK_SERVER / MOCK_SINK / MOCK_MUTE: what pactl reports.
cat > "$tmp/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
echo "systemctl $*" >> "$MOCK_LOG"
[[ $1 == --user ]] || exit 1
shift
[[ ${MOCK_NO_BUS:-0} == 1 ]] && exit 1
case $1 in
    show-environment) exit 0 ;;
    is-enabled)
        for pair in ${MOCK_UNITS:-}; do
            [[ ${pair%%=*} == "$2" ]] && { echo "${pair#*=}"; [[ ${pair#*=} == enabled ]]; exit; }
        done
        echo enabled ;;
    is-active)
        unit=${*: -1}
        [[ " ${MOCK_ACTIVE:-pipewire.service} " == *" $unit "* ]] ;;
    *) exit 0 ;;
esac
MOCK
cat > "$tmp/bin/pacman" <<'MOCK'
#!/usr/bin/env bash
[[ $1 == -Q && " ${MOCK_INSTALLED:-} " == *" $2 "* ]]
MOCK
cat > "$tmp/bin/pgrep" <<'MOCK'
#!/usr/bin/env bash
echo 4242
MOCK
cat > "$tmp/bin/ps" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' '     -' "${MOCK_RT:-     -}" '     -'
MOCK
cat > "$tmp/bin/lspci" <<'MOCK'
#!/usr/bin/env bash
echo '00:0e.0 Multimedia audio controller [0401]: Intel Corporation Celeron/Pentium Silver Processor High Definition Audio [8086:3198] (rev 06)'
MOCK
cat > "$tmp/bin/pactl" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
    info) [[ -n ${MOCK_SERVER:-} ]] && printf 'Server String: /run/user/1000/pulse/native\nServer Name: %s\n' "$MOCK_SERVER" ;;
    get-default-sink) echo "${MOCK_SINK:-}" ;;
    "-f json list sinks") printf '[{"name":"%s","description":"Built-in Audio Analog Stereo"}]\n' "${MOCK_SINK:-}" ;;
    "get-sink-mute @DEFAULT_SINK@") echo "Mute: ${MOCK_MUTE:-no}" ;;
    "get-sink-volume @DEFAULT_SINK@") echo "Volume: front-left: 32768 /  50% / -18.06 dB" ;;
esac
MOCK
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" XDG_CONFIG_HOME="$tmp/config" MOCK_LOG="$tmp/log"
export MINIMAL_ROOT="$ROOT"

section "apply installs the tuning once and restarts only on change"
: > "$MOCK_LOG"
out=$(MOCK_INSTALLED="rtkit" MOCK_RT=88 bash "$script" apply)
grep -qx 'CONFIG=updated' <<< "$out" || fail "first apply: $out"
grep -qx 'RESTARTED=true' <<< "$out" || fail "new tuning must restart PipeWire: $out"
cmp -s "$ROOT/audio/pipewire.conf.d/10-minimal.conf" "$tmp/config/pipewire/pipewire.conf.d/10-minimal.conf" \
    || fail "pipewire tuning not installed"
cmp -s "$ROOT/audio/pipewire-pulse.conf.d/10-minimal.conf" "$tmp/config/pipewire/pipewire-pulse.conf.d/10-minimal.conf" \
    || fail "pipewire-pulse tuning not installed"
grep -q 'restart pipewire.service pipewire-pulse.service wireplumber.service' "$MOCK_LOG" || fail "restart call"
: > "$MOCK_LOG"
out=$(MOCK_INSTALLED="rtkit" MOCK_RT=88 bash "$script" apply)
grep -qx 'CONFIG=current' <<< "$out" && grep -qx 'RESTARTED=false' <<< "$out" \
    || fail "an unchanged system must not restart PipeWire: $out"
! grep -q restart "$MOCK_LOG" || fail "restarted although nothing changed"

section "a user-edited copy is replaced, a symlink is not followed"
printf 'edited\n' > "$tmp/config/pipewire/pipewire.conf.d/10-minimal.conf"
out=$(MOCK_INSTALLED="rtkit" MOCK_RT=88 bash "$script" apply)
grep -qx 'CONFIG=updated' <<< "$out" || fail "edited copy not refreshed"
printf 'outside\n' > "$tmp/outside.conf"
ln -sf "$tmp/outside.conf" "$tmp/config/pipewire/pipewire.conf.d/10-minimal.conf"
MOCK_INSTALLED="rtkit" MOCK_RT=88 bash "$script" apply >/dev/null
[[ ! -L $tmp/config/pipewire/pipewire.conf.d/10-minimal.conf && $(cat "$tmp/outside.conf") == outside ]] \
    || fail "a symlinked copy must be replaced, not written through"

section "masked or disabled services are repaired; PulseAudio is stopped"
: > "$MOCK_LOG"
out=$(MOCK_UNITS="pipewire.socket=masked wireplumber.service=disabled" \
    MOCK_ACTIVE="pipewire.service pulseaudio.service" MOCK_INSTALLED="rtkit" MOCK_RT=88 bash "$script" apply)
grep -q 'systemctl --user unmask pipewire.socket' "$MOCK_LOG" || fail "masked socket not unmasked"
grep -q 'systemctl --user enable wireplumber.service' "$MOCK_LOG" || fail "disabled wireplumber not enabled"
grep -q 'disable --now pulseaudio.socket pulseaudio.service' "$MOCK_LOG" || fail "PulseAudio left running"
grep -qx 'RESTARTED=true' <<< "$out" || fail "repairs must restart PipeWire: $out"

section "rtkit without realtime priority restarts PipeWire"
out=$(MOCK_INSTALLED="rtkit" MOCK_RT="     -" bash "$script" apply)
grep -qx 'RESTARTED=true' <<< "$out" || fail "rtkit only helps after a restart: $out"

section "no user session: files only"
: > "$MOCK_LOG"
out=$(MOCK_NO_BUS=1 bash "$script" apply)
grep -qx 'SERVICES=no-user-session' <<< "$out" && grep -qx 'RESTARTED=false' <<< "$out" || fail "no bus: $out"

section "check: a healthy system"
printf ' 0 [PCH            ]: HDA-Intel - HDA Intel PCH\n                      HDA Intel PCH at 0xa1210000 irq 127\n' > "$tmp/cards"
export MINIMAL_ASOUND_CARDS="$tmp/cards"
out=$(MOCK_INSTALLED="rtkit pipewire-alsa sof-firmware" MOCK_RT=88 MOCK_SERVER="PulseAudio (on PipeWire 1.4.9)" \
    MOCK_SINK=alsa_output.pci-0000_00_0e.0.analog-stereo bash "$script" check)
! grep -q '^FAIL' <<< "$out" || fail "healthy check failed: $out"
grep -qx 'OK sound card: HDA Intel PCH' <<< "$out" || fail "card name: $out"
grep -qx 'OK output: Built-in Audio Analog Stereo' <<< "$out" || fail "output: $out"
grep -q '^OK PipeWire runs with realtime priority' <<< "$out" || fail "realtime: $out"

section "check: each broken link is named with its fix"
printf -- '--- no soundcards ---\n' > "$tmp/cards"
out=$(MOCK_SERVER="PulseAudio (on PipeWire 1.4.9)" MOCK_SINK=auto_null MOCK_MUTE=yes bash "$script" check)
grep -q '^FAIL the kernel found no sound card for: .*sof-firmware is missing' <<< "$out" || fail "firmware hint: $out"
grep -q '^FAIL only the dummy output exists' <<< "$out" || fail "dummy output: $out"
grep -q '^FAIL PipeWire has no realtime priority: rtkit is missing' <<< "$out" || fail "rtkit hint: $out"
grep -q '^FAIL pipewire-alsa is missing' <<< "$out" || fail "pipewire-alsa hint: $out"
printf ' 0 [PCH            ]: HDA-Intel - HDA Intel PCH\n' > "$tmp/cards"
out=$(MOCK_SERVER="pulseaudio" MOCK_SINK=x MOCK_MUTE=yes bash "$script" check)
grep -q '^FAIL the sound server is pulseaudio, not PipeWire' <<< "$out" || fail "server: $out"
grep -q '^NOTE the output is muted' <<< "$out" || fail "mute note: $out"
out=$(bash "$script" check)
grep -q '^FAIL no sound server answers' <<< "$out" || fail "no server: $out"

section "installer: sound packages and setup"
for pkg in pipewire pipewire-pulse pipewire-alsa wireplumber alsa-ucm-conf sof-firmware rtkit pavucontrol; do
    grep -Eq "^[[:space:]]+[^#]*\\b$pkg\\b" "$ROOT/scripts/installer-packages.sh" || fail "install.sh must install $pkg"
done
grep -q 'scripts/audio-setup.sh" apply' "$ROOT/install.sh" || fail "install.sh must apply the sound setup"
grep -q 'scripts/audio-setup.sh" check' "$ROOT/scripts/self-check.sh" || fail "self-check must check sound"

section "music levels for the media ring (cava-feed.sh)"
feed=$(mktemp -d)
mkdir -p "$feed/bin" "$feed/run"
cat > "$feed/bin/cava" <<'MOCK'
#!/bin/sh
echo "cava $*"
MOCK
chmod +x "$feed/bin/cava"
out=$(PATH="$feed/bin:/usr/bin:/bin" XDG_RUNTIME_DIR=$feed/run bash "$ROOT/scripts/cava-feed.sh" 24)
[[ $out == "cava -p $feed/run/minimal/cava-24.conf" ]] || fail "cava-feed must exec cava with its own config: $out"
conf=$feed/run/minimal/cava-24.conf
for line in 'bars = 24' 'method = raw' 'raw_target = /dev/stdout' 'data_format = ascii' \
        'ascii_max_range = 100' 'bar_delimiter = 59' 'frame_delimiter = 10' 'channels = mono' \
        'method = pulse' 'framerate = 30'; do
    grep -qx "$line" "$conf" || fail "cava config lacks: $line"
done
PATH="$feed/bin:/usr/bin:/bin" XDG_RUNTIME_DIR=$feed/run bash "$ROOT/scripts/cava-feed.sh" 'x; rm -rf /' >/dev/null
grep -qx 'bars = 24' "$feed/run/minimal/cava-24.conf" || fail "a bad band count falls back to 24"
rm "$feed/bin/cava"
status=0; PATH="$feed/bin:/usr/bin:/bin" XDG_RUNTIME_DIR=$feed/run bash "$ROOT/scripts/cava-feed.sh" 24 || status=$?
if command -v cava >/dev/null 2>&1 && [[ $(command -v cava) == /usr/bin/* ]]; then :; else
    (( status == 127 )) || fail "without cava the feed exits 127 (motion fallback), got $status"
fi
rm -rf "$feed"
grep -qE '^ +cava$' "$ROOT/scripts/installer-packages.sh" || fail "install.sh must install cava for the media ring"

printf 'Audio tests passed.\n'
