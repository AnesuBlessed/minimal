#!/usr/bin/env bash
# The core profile (profiles/core/): stock-component configs that must stay
# inside their line budget, free of the invalid forms the review caught,
# and safe to run in an empty environment. No Hyprland/Waybar/rofi binary
# is needed; syntax validation on a real machine stays a manual step
# (profiles/core/README.md lists it).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
profile=$ROOT/profiles/core
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

section "files present"
for file in hypr/hyprland.conf hypr/hypridle.conf hypr/hyprlock.conf \
        waybar/config.jsonc waybar/style.css mako/config \
        rofi/launcher.rasi foot/foot.ini fish/config.fish \
        minimal-core/wallpaper-once.sh minimal-core/measure-idle.sh \
        README.md; do
    [[ -s $profile/$file ]] || fail "missing or empty: profiles/core/$file"
done

section "line budget"
lines=$(cat "$profile"/hypr/hyprland.conf "$profile"/hypr/hypridle.conf \
    "$profile"/hypr/hyprlock.conf "$profile"/waybar/config.jsonc \
    "$profile"/waybar/style.css "$profile"/mako/config \
    "$profile"/rofi/launcher.rasi "$profile"/foot/foot.ini \
    "$profile"/fish/config.fish "$profile"/minimal-core/wallpaper-once.sh \
    "$profile"/minimal-core/measure-idle.sh | wc -l)
(( lines <= 600 )) || fail "core profile is $lines lines, over the 600 budget"
printf 'core profile: %s hand-maintained lines (budget 600)\n' "$lines"

section "no invalid forms from the review"
# workspace_next is not a dispatcher; waybar has no --toggle flag; swww init
# would start the wallpaper daemon this profile deliberately does not run.
# The README names these forms to warn against them; configs must not use them.
if grep -rn --exclude=README.md 'workspace_next\|waybar --toggle\|swww init' "$profile" >/dev/null; then
    fail "invalid form found: $(grep -rn --exclude=README.md 'workspace_next\|waybar --toggle\|swww init' "$profile")"
fi

section "hyprland.conf"
grep -q 'workspace, +1' "$profile/hypr/hyprland.conf" || fail "next-workspace bind must use workspace, +1"
grep -q 'workspace, -1' "$profile/hypr/hyprland.conf" || fail "previous-workspace bind must use workspace, -1"
for resident in 'exec-once = waybar' 'exec-once = mako' 'exec-once = hypridle' 'wallpaper-once.sh'; do
    grep -qF "$resident" "$profile/hypr/hyprland.conf" || fail "autostart missing: $resident"
done
# D-Bus-activated services (portals) need the Wayland env imported, and
# pavucontrol's window class is capitalized — the lowercase form never floats.
grep -qF 'dbus-update-activation-environment --systemd' "$profile/hypr/hyprland.conf" \
    || fail "hyprland.conf must import the session env for D-Bus-activated services"
grep -qF 'class:^(Pavucontrol)$' "$profile/hypr/hyprland.conf" \
    || fail "pavucontrol rule must use its real (capitalized) window class"
grep -q 'xdg-desktop-portal-hyprland' "$profile/README.md" \
    || fail "README package list must include the portal backends"
grep -q 'lock_cmd = hyprlock' "$profile/hypr/hypridle.conf" || fail "hypridle must lock with hyprlock directly"
# Current Hyprland expects the hl.dsp DPMS form; tests/idle-tests.sh rejects
# the legacy `dispatch dpms` name in the Island policy, and core must not
# reintroduce it.
if grep -q 'hyprctl dispatch dpms' "$profile/hypr/hypridle.conf"; then
    fail "core hypridle uses the legacy DPMS dispatcher"
fi
grep -q "hl.dsp.dpms" "$profile/hypr/hypridle.conf" || fail "core hypridle must use the hl.dsp.dpms dispatcher"
grep -Eq '^input-field \{|^label \{|^background \{' "$profile/hypr/hyprlock.conf" \
    || fail "hyprlock.conf lacks its core blocks"

section "waybar config is plain JSON"
python3 - "$profile/waybar/config.jsonc" <<'PY'
import json, sys
config = json.load(open(sys.argv[1], encoding="utf-8"))
for key in ("modules-left", "modules-center", "modules-right"):
    assert config[key], f"{key} is empty"
assert config["modules-center"] == ["clock"]
print("waybar config parses as JSON with the expected layout")
PY

section "scripts are syntactically valid and safe when empty"
bash -n "$profile/minimal-core/wallpaper-once.sh"
bash -n "$profile/minimal-core/measure-idle.sh"
mkdir -p "$tmp/empty-home"
HOME=$tmp/empty-home bash "$profile/minimal-core/wallpaper-once.sh" \
    || fail "wallpaper-once.sh must exit 0 with no wallpaper dir and no swaybg"
out=$(HOME=$tmp/empty-home bash "$profile/minimal-core/measure-idle.sh") \
    || fail "measure-idle.sh failed: $out"
[[ $out == *"resident processes"* ]] || fail "measure-idle.sh output lacks its total line: $out"
[[ $out == *"MiB"* ]] || fail "measure-idle.sh output lacks a memory total: $out"

section "fish prompt forks nothing external"
if grep -Eq '\$\(|`' "$profile/fish/config.fish"; then
    fail "fish/config.fish must stay builtin-only (no command substitution)"
fi

printf 'Core profile tests passed.\n'
