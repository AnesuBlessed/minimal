#!/usr/bin/env bash
# Behavioural tests for the two theme writers the shell drives from QML:
# scripts/export-theme.sh and scripts/terminal-integrations.sh.
#
# Both used to write their consumer files in place and had no suite at all.
# These tests check the published content, that a failed export cannot damage
# the previous files, that no temporary files are left behind, and that
# export-theme.sh finds Minimal's helpers from its own checkout rather than
# guessing ~/.config/minimal (which ignores XDG_CONFIG_HOME).
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/config" XDG_STATE_HOME="$tmp/state"
export XDG_CACHE_HOME="$tmp/cache"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME/minimal"
unset MINIMAL_ROOT

palette="$XDG_STATE_HOME/minimal/palette.json"
cat > "$palette" <<'JSON'
{
  "mode": "dark",
  "dark": {
    "primary": "#7c3aed",
    "surface": "#121217",
    "onSurface": "#e6e1e9",
    "onSurfaceVariant": "#a8a2b0",
    "surfaceContainer": "#1c1720",
    "outline": "#77707d",
    "outlineVariant": "#3a3440",
    "surfaceContainerHigh": "#241e2a",
    "error": "#f4c46b",
    "success": "#5ec27a",
    "warning": "#e0a33e",
    "secondary": "#59a9c2",
    "tertiary": "#b07de0"
  }
}
JSON

export_dir="$XDG_STATE_HOME/minimal/theme-exports"

section "export-theme publishes every consumer file"
out=$("$ROOT/scripts/export-theme.sh" "$palette" dark "$export_dir" false)
[[ $out == "EXPORTED=$export_dir" ]]
for file in colors.conf hyprland-colors.lua palette.json mode; do
    [[ -s "$export_dir/$file" ]] || fail "export did not write $file"
done
grep -qx '    accent        = "0xff7c3aed",' "$export_dir/hyprland-colors.lua" \
    || fail 'hyprland-colors.lua does not carry the accent'
grep -q '^\$accent = rgb(124, 58, 237)$' "$export_dir/colors.conf" \
    || fail 'colors.conf does not carry the accent as rgb()'
[[ $(jq -r '.dark.primary' "$export_dir/palette.json") == '#7c3aed' ]]
[[ $(< "$export_dir/mode") == dark ]]

section "light mode selects the light table"
cat > "$palette" <<'JSON'
{
  "mode": "light",
  "dark": { "primary": "#111111" },
  "light": { "primary": "#eeeeee", "surface": "#ffffff", "onSurface": "#101010" }
}
JSON
"$ROOT/scripts/export-theme.sh" "$palette" light "$export_dir" false >/dev/null
grep -q '^\$accent = rgb(238, 238, 238)$' "$export_dir/colors.conf" \
    || fail 'light palette was not exported'
[[ $(< "$export_dir/mode") == light ]]

section "a failed export leaves the previous files intact"
before_conf=$(< "$export_dir/colors.conf")
before_palette=$(< "$export_dir/palette.json")
printf 'not json\n' > "$palette"
if "$ROOT/scripts/export-theme.sh" "$palette" dark "$export_dir" false >/dev/null 2>&1; then
    fail 'a corrupt palette was accepted'
fi
[[ $(< "$export_dir/colors.conf") == "$before_conf" ]] \
    || fail 'a failed export rewrote colors.conf'
[[ $(< "$export_dir/palette.json") == "$before_palette" ]] \
    || fail 'a failed export truncated palette.json'

section "no temporary files are left behind"
# shellcheck disable=SC2012 # a simple count is enough here
leftovers=$(find "$export_dir" -name '.*' -type f | wc -l)
[[ $leftovers == 0 ]] || fail "export left $leftovers temporary file(s) behind"

section "export-theme uses its own checkout, not ~/.config/minimal"
# A stand-in checkout: the real script plus stub helpers that only log. With
# HOME/XDG_CONFIG_HOME pointing at a directory that has no minimal/ in it, the
# old ${MINIMAL_ROOT:-$HOME/.config/minimal} fallback could never find them.
fake_root="$tmp/fake-root"
mkdir -p "$fake_root/scripts"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/export-theme.sh" "$fake_root/scripts/"
printf '#!/usr/bin/env bash\nprintf "refresh %%s\\n" "$*" >> "%s/helpers.log"\n' "$tmp" \
    > "$fake_root/scripts/manage-theme-integration.sh"
chmod +x "$fake_root/scripts/"*.sh
cat > "$palette" <<'JSON'
{ "mode": "dark", "dark": { "primary": "#7c3aed" } }
JSON
"$fake_root/scripts/export-theme.sh" "$palette" dark "$export_dir" true >/dev/null
# The helper may be started in the background; give it a moment to run.
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -f "$tmp/helpers.log" ]] && break; sleep 0.1; done
[[ -f "$tmp/helpers.log" ]] || fail 'export-theme.sh did not reach the checkout helpers'
grep -q '^refresh hyprlock refresh$' "$tmp/helpers.log" \
    || fail 'export-theme.sh did not refresh the Hyprlock palette'

section "terminal-integrations themes Kitty atomically"
# The stand-in run above left a minimal palette behind; restore the full one.
cat > "$palette" <<'JSON'
{
  "mode": "dark",
  "dark": {
    "primary": "#7c3aed",
    "surface": "#121217",
    "onSurface": "#e6e1e9",
    "onSurfaceVariant": "#a8a2b0",
    "surfaceContainer": "#1c1720",
    "error": "#f4c46b",
    "success": "#5ec27a",
    "warning": "#e0a33e",
    "secondary": "#59a9c2",
    "tertiary": "#b07de0"
  }
}
JSON
kitty_dir="$XDG_CONFIG_HOME/kitty"
mkdir -p "$kitty_dir"
printf 'font_size 11\n' > "$kitty_dir/kitty.conf"
chmod 600 "$kitty_dir/kitty.conf"
out=$("$ROOT/scripts/terminal-integrations.sh" enable)
[[ $out == 'TERMINAL_THEMING=enabled' ]]
grep -qx '# Minimal generated terminal palette — do not edit.' "$kitty_dir/minimal-theme.conf" \
    || fail 'the Kitty palette header is missing'
grep -Eq '^background[[:space:]]+#121217$' "$kitty_dir/minimal-theme.conf" \
    || fail 'the Kitty palette did not use the palette surface colour'
grep -q '^# MINIMAL-MANAGED-TERMINAL$' "$kitty_dir/kitty.conf" \
    || fail 'the managed include marker is missing'
grep -qx "include $kitty_dir/minimal-theme.conf" "$kitty_dir/kitty.conf" \
    || fail 'the managed include line is missing'
[[ $("$ROOT/scripts/terminal-integrations.sh" status) == 'TERMINAL_THEMING=enabled' ]]
# Enabling twice must not append a second include block.
"$ROOT/scripts/terminal-integrations.sh" enable >/dev/null
[[ $(grep -c '^# MINIMAL-MANAGED-TERMINAL$' "$kitty_dir/kitty.conf") == 1 ]] \
    || fail 'enable appended the include twice'

section "terminal-integrations disable restores the user's Kitty config"
out=$("$ROOT/scripts/terminal-integrations.sh" disable)
[[ $out == 'TERMINAL_THEMING=disabled' ]]
[[ ! -e "$kitty_dir/minimal-theme.conf" ]] || fail 'disable kept the generated theme'
[[ $(< "$kitty_dir/kitty.conf") == 'font_size 11' ]] \
    || fail 'disable did not restore the original kitty.conf'
[[ $(stat -c %a "$kitty_dir/kitty.conf") == 600 ]] \
    || fail 'disable changed the permissions of kitty.conf'
[[ $("$ROOT/scripts/terminal-integrations.sh" status) == 'TERMINAL_THEMING=disabled' ]]
# shellcheck disable=SC2012 # a simple count is enough here
[[ $(find "$kitty_dir" -name '*.XXXXXXXX' -o -name '*.tmp' | wc -l) == 0 ]] \
    || fail 'terminal-integrations left a temporary file behind'

section "manage-theme-integration edits only its own hyprlock block"
# The palette file is needed again after the stand-in run removed it.
cat > "$palette" <<'JSON'
{ "mode": "dark", "dark": { "primary": "#7c3aed", "surface": "#121217", "onSurface": "#e6e1e9" } }
JSON
mkdir -p "$XDG_CONFIG_HOME/hypr"
hyprlock="$XDG_CONFIG_HOME/hypr/hyprlock.conf"
# The shipped hypr/hyprlock.conf carries the markers Minimal rewrites; a
# config without them is deliberately left alone (the script cannot know where
# to put the block), so seed the same shape here.
cat > "$hyprlock" <<'CONF'
background {
    path = /tmp/wall.png
}
# >>> MINIMAL PALETTE
$accent   = rgb(165, 216, 200)
# <<< MINIMAL PALETTE
CONF
original_hyprlock=$(< "$hyprlock")
out=$("$ROOT/scripts/manage-theme-integration.sh" hyprlock enable)
[[ $out == 'MANAGED=true' ]] || fail "enable said: $out"
grep -q '^# >>> MINIMAL PALETTE$' "$hyprlock" || fail 'the managed block was not added'
grep -q '^# <<< MINIMAL PALETTE$' "$hyprlock" || fail 'the managed block was not closed'
grep -qx '    path = /tmp/wall.png' "$hyprlock" || fail 'the user configuration was lost'
grep -q '^\$accent   = rgb(124, 58, 237)$' "$hyprlock" || fail 'the palette block has no accent'
# A refresh replaces the block instead of appending a second one.
"$ROOT/scripts/manage-theme-integration.sh" hyprlock refresh >/dev/null
[[ $(grep -c '^# >>> MINIMAL PALETTE$' "$hyprlock") == 1 ]] \
    || fail 'refresh appended a second managed block'
out=$("$ROOT/scripts/manage-theme-integration.sh" hyprlock disable)
[[ $out == 'MANAGED=false' ]] || fail "disable said: $out"
[[ ! -e "$XDG_STATE_HOME/minimal/hyprlock-managed" ]] || fail 'disable kept the managed marker'
# disable restores the file exactly as it was before enable and drops its state.
[[ $(< "$hyprlock") == "$original_hyprlock" ]] \
    || fail 'disable did not restore the configuration from its backup'
[[ ! -e "$XDG_STATE_HOME/minimal/hyprlock.backup" ]] || fail 'disable kept the backup copy'
if "$ROOT/scripts/manage-theme-integration.sh" quickshell enable >/dev/null 2>&1; then
    fail 'an unsupported target was accepted'
fi

section "minimal-native sensors emits one JSON object"
# Use the real built binary: overwriting build/minimal-native here failed on a
# live desktop (ETXTBSY while the shell or polkit was running it) and could
# replace or delete the installed binary.
native_bin=${MINIMAL_TEST_NATIVE_BIN:-$ROOT/build/minimal-native}
if [[ -x $native_bin ]]; then
    sensors=$("$native_bin" sensors)
    printf '%s\n' "$sensors" | jq -e 'has("thermal") and has("battery")' >/dev/null \
        || fail "minimal-native sensors output is not the documented JSON: $sensors"
else
    skip "build/minimal-native missing: sensors JSON check"
fi

section "sound.sh plays only allowed events and never fails"
sound_tmp=$(mktemp -d)
mkdir -p "$sound_tmp/bin" "$sound_tmp/config/minimal" "$sound_tmp/run"
cat > "$sound_tmp/bin/pw-play" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >> "$sound_tmp/played"
STUB
chmod +x "$sound_tmp/bin/pw-play"
sound() {
    PATH="$sound_tmp/bin:$PATH" XDG_CONFIG_HOME="$sound_tmp/config" \
        XDG_RUNTIME_DIR="$sound_tmp/run" HYPRLAND_INSTANCE_SIGNATURE=test \
        "$ROOT/scripts/sound.sh" "$@" >/dev/null 2>&1 || fail "sound.sh $* failed"
}
sound_played() {
    local _
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        [[ -s $sound_tmp/played ]] && break
        sleep 0.1
    done
    sleep 0.2
    cat "$sound_tmp/played" 2>/dev/null || true
    rm -f "$sound_tmp/played"
}
for wav in notification critical shutter record-start record-stop charger-in \
        charger-out battery-low battery-critical volume lock unlock login \
        device-in device-out error; do
    [[ -s $ROOT/assets/sounds/$wav.wav ]] || fail "assets/sounds/$wav.wav is missing"
done
# No settings file: every event is on, at the default level.
sound shutter
[[ $(sound_played) == *"--volume=0.6 $ROOT/assets/sounds/shutter.wav"* ]] \
    || fail "sound.sh did not play the shutter by default"
sound bogus
sound
[[ -z $(sound_played) ]] || fail "sound.sh played an unknown event"
printf '%s\n' '{"sounds":{"volume":0.3,"capture":false,"lock":"no"}}' \
    > "$sound_tmp/config/minimal/settings.json"
sound shutter
[[ -z $(sound_played) ]] || fail "sound.sh ignored a switched-off event"
# A malformed switch counts as its default (on), as in core/Config.qml.
sound lock
[[ $(sound_played) == *"--volume=0.3 "*"/lock.wav"* ]] \
    || fail "sound.sh did not use the configured level"
printf '%s\n' '{"sounds":{"enabled":false}}' > "$sound_tmp/config/minimal/settings.json"
sound unlock
[[ -z $(sound_played) ]] || fail "sound.sh played with sounds switched off"
sound --play volume 0.45
[[ $(sound_played) == *"--volume=0.45 "*"/volume.wav"* ]] \
    || fail "sound.sh --play did not play at the given level"
sound --login 0.5
sound --login 0.5
[[ $(sound_played | grep -c login.wav) == 1 ]] \
    || fail "the login chime did not play exactly once per session"
rm -rf "$sound_tmp"

section "terminal-integrations refuses to theme without a palette"
rm -f "$palette"
if "$ROOT/scripts/terminal-integrations.sh" enable >/dev/null 2>&1; then
    fail 'enable succeeded without a palette'
fi
if "$ROOT/scripts/terminal-integrations.sh" bogus >/dev/null 2>&1; then
    fail 'an unknown subcommand was accepted'
fi

echo "Theme integration tests passed."
