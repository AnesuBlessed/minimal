#!/usr/bin/env bash
# Read-only comparison of the deployed desktop against this checkout. A
# difference may be intentional; never replace a user's configuration here.
set -u
root=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
config=${XDG_CONFIG_HOME:-$HOME/.config}
warns=0
ok() { printf '  [OK] %s\n' "$*"; }
warn() { printf '  [WARN] %s\n' "$*"; warns=$((warns+1)); }
printf 'Minimal deployment audit (read-only)\n'
printf '  Checkout: %s\n' "$root"
if command -v git >/dev/null 2>&1 && git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    printf '  Revision: '; git -C "$root" log -1 --format='%h %s' 2>/dev/null || true
fi
installed_root=''
[[ -r $config/minimal/root ]] && IFS= read -r installed_root < "$config/minimal/root"
if [[ $installed_root == "$root" ]]; then ok 'Installed checkout matches this checkout'
else warn "Installed checkout is ${installed_root:-not recorded}; it may be different from this checkout"; fi
if [[ $(readlink -f -- "$config/minimal/scripts" 2>/dev/null) == "$root/scripts" ]]; then
    ok 'Installed scripts point to this checkout'
else warn 'Installed scripts do not point to this checkout'; fi
for file in hypr/hyprland.lua hypr/keybinds.lua hypr/autostart.lua foot/foot.ini; do
    if [[ -f $config/$file ]] && cmp -s -- "$root/$file" "$config/$file"; then
        ok "$file matches this checkout"
    else
        warn "$file is missing or differs from this checkout (it may be customized)"
    fi
done
if [[ -f $config/hypr/hyprlock.conf ]] && grep -Eq '^# (MINIMAL|ZENITH)-RESPONSIVE-LAYOUT-V2$' "$config/hypr/hyprlock.conf"; then
    ok 'Installed lock layout has the Minimal V2 marker'
else warn 'Installed lock layout is not Minimal V2 (a custom or older layout may be in use)'; fi
if [[ -f $config/hypr/hypridle.conf ]] && grep -Eq '^[[:space:]]*inhibit_sleep[[:space:]]*=[[:space:]]*3([[:space:]#]|$)' "$config/hypr/hypridle.conf"; then
    ok 'Installed Hypridle config requests lock-before-sleep inhibition'
else warn 'Installed Hypridle config does not explicitly request inhibit_sleep = 3'; fi
if [[ -f $config/fastfetch/config.jsonc ]] && cmp -s -- "$root/fastfetch/config.jsonc" "$config/fastfetch/config.jsonc" && [[ ! -e $config/fastfetch/config.json ]]; then
    ok 'Default Fastfetch config file matches Minimal'
else warn 'Fastfetch config is missing, customized, or has an alternate config.json'; fi
for program in fastfetch magick; do
    if command -v "$program" >/dev/null 2>&1; then ok "$program is installed"
    else warn "$program is missing"; fi
done
if (( warns )); then
    printf '  %s warning(s). Differences can be intentional; this check changes nothing.\n' "$warns"
else
    printf '  No deployment differences detected. A running session may still need a restart.\n'
fi
printf '  This does not verify active configs, live visuals, shortcuts, sleep/wake, SDDM, or Fish startup.\n'
