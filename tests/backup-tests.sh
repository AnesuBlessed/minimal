#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" XDG_STATE_HOME="$tmp/state" XDG_CONFIG_HOME="$tmp/config"
mkdir -p "$HOME" "$XDG_CONFIG_HOME/hypr" "$XDG_CONFIG_HOME/minimal" "$XDG_STATE_HOME/minimal"
printf 'original config\n' > "$XDG_CONFIG_HOME/hypr/hyprland.lua"
printf 'private settings\n' > "$XDG_CONFIG_HOME/minimal/settings.json"
printf 'saved rules\n' > "$XDG_STATE_HOME/minimal/monitors.lua"
printf 'automatic display state\n' > "$XDG_STATE_HOME/minimal/display-auto.json"
ln -s /some/external/target "$XDG_CONFIG_HOME/minimal/scripts"
helper="$ROOT/scripts/backup.sh"
mkdir -p "$XDG_STATE_HOME/minimal-backups"
chmod 755 "$XDG_STATE_HOME/minimal-backups"
output=$("$helper" create)
[[ $(stat -c %a "$XDG_STATE_HOME/minimal-backups") == 700 ]]
id=$(sed -n 's/^Snapshot: //p' <<< "$output")
[[ $id == snapshot-* ]]
snap="$XDG_STATE_HOME/minimal-backups/$id"
[[ $(stat -c %a "$snap") == 700 && -L $snap/config/minimal/scripts ]]
[[ $(readlink "$snap/config/minimal/scripts") == /some/external/target ]]
"$helper" list | grep -Fx "$id" >/dev/null
"$helper" preview "$id" | grep -F 'config/hypr' >/dev/null
printf 'new config\n' > "$XDG_CONFIG_HOME/hypr/hyprland.lua"
if "$helper" restore "$id" config/hypr --yes >/dev/null 2>&1; then echo 'overwrote existing config without --replace' >&2; exit 1; fi
[[ $(cat "$XDG_CONFIG_HOME/hypr/hyprland.lua") == 'new config' ]]
if "$helper" restore "$id" config/hypr --replace </dev/null >/dev/null 2>&1; then echo 'unconfirmed restore accepted' >&2; exit 1; fi
output=$("$helper" restore "$id" config/hypr --replace --yes)
recovery=$(sed -n 's/^Previous item preserved at \(.*\)\/original$/\1/p' <<< "$output")
[[ $(cat "$XDG_CONFIG_HOME/hypr/hyprland.lua") == 'original config' ]]
[[ $(cat "$recovery/original/hyprland.lua") == 'new config' ]]
rm "$XDG_STATE_HOME/minimal/display-auto.json"
"$helper" restore "$id" state/display-auto.json --yes >/dev/null
[[ $(cat "$XDG_STATE_HOME/minimal/display-auto.json") == 'automatic display state' ]]
rm "$XDG_STATE_HOME/minimal/monitors.lua"
"$helper" restore "$id" state/monitors.lua --yes >/dev/null
[[ $(cat "$XDG_STATE_HOME/minimal/monitors.lua") == 'saved rules' ]]
rm -r "$XDG_CONFIG_HOME/minimal"
"$helper" restore "$id" config/minimal --yes >/dev/null
[[ -L $XDG_CONFIG_HOME/minimal/scripts && $(readlink "$XDG_CONFIG_HOME/minimal/scripts") == /some/external/target ]]
if "$helper" restore "$id" config/foot --yes >/dev/null 2>&1; then echo 'missing snapshot item restored' >&2; exit 1; fi
if "$helper" restore '../escape' config/hypr --yes >/dev/null 2>&1; then echo 'invalid snapshot accepted' >&2; exit 1; fi
if "$helper" restore "$id" config/../../escape --yes >/dev/null 2>&1; then echo 'invalid item accepted' >&2; exit 1; fi
# Existing symlinks are preserved as links, never dereferenced.
printf 'outside\n' > "$tmp/outside"
rm "$XDG_STATE_HOME/minimal/monitors.lua"; ln -s "$tmp/outside" "$XDG_STATE_HOME/minimal/monitors.lua"
output=$("$helper" restore "$id" state/monitors.lua --replace --yes)
recovery=$(sed -n 's/^Previous item preserved at \(.*\)\/original$/\1/p' <<< "$output")
[[ -L $recovery/original && $(cat "$tmp/outside") == outside && $(cat "$XDG_STATE_HOME/minimal/monitors.lua") == 'saved rules' ]]
# Existing installer backups can restore their config items (not system files).
installid=install-20251231-123456-AbCd12
mkdir -p "$XDG_STATE_HOME/minimal-backups/$installid"/{config,home,system}
mkdir "$XDG_STATE_HOME/minimal-backups/$installid/config/foot"
printf 'installer backup\n' > "$XDG_STATE_HOME/minimal-backups/$installid/config/foot/foot.ini"
"$helper" list | grep -Fx "$installid" >/dev/null
"$helper" preview "$installid" | grep -F 'config/foot' >/dev/null
"$helper" restore "$installid" config/foot --yes >/dev/null
[[ $(cat "$XDG_CONFIG_HOME/foot/foot.ini") == 'installer backup' ]]
if "$helper" restore "$installid" state/monitors.lua --yes >/dev/null 2>&1; then echo 'missing installer state accepted' >&2; exit 1; fi
# Symlinked backup sources or destination parents are refused.
mv "$snap/config" "$snap/config-real"; ln -s "$snap/config-real" "$snap/config"
if "$helper" preview "$id" >/dev/null 2>&1; then echo 'symlinked snapshot directory accepted' >&2; exit 1; fi
rm "$snap/config"; mv "$snap/config-real" "$snap/config"
mv "$XDG_STATE_HOME/minimal" "$XDG_STATE_HOME/minimal-real"; ln -s "$XDG_STATE_HOME/minimal-real" "$XDG_STATE_HOME/minimal"
if "$helper" restore "$id" state/monitors.lua --replace --yes >/dev/null 2>&1; then echo 'symlinked state directory accepted' >&2; exit 1; fi
printf 'Backup and restore tests passed.\n'
