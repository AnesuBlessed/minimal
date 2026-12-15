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

section "prune keeps the newest snapshots and nothing else"
prune_state="$tmp/prune-state"
prune_store="$prune_state/minimal-backups"
mkdir -p "$prune_store"
for n in 1 2 3 4 5 6 7; do
    dir="$prune_store/snapshot-2026010$n-000000-AbCdEfGh"
    mkdir -p "$dir/config" "$dir/state"
    printf 'minimal-config-snapshot-v1\n' > "$dir/format"
    printf 'snapshot %s\n' "$n" > "$dir/config/marker"
done
# Installer backups live in the same store. They interleave with snapshots by
# timestamp; their names never sort against snapshot-* names (install- <
# snapshot- lexically), so age must come from the timestamp, not the name.
for day in 04 06 08; do
    dir="$prune_store/install-202601$day-120000-AbC123"
    mkdir -p "$dir/config" "$dir/home" "$dir/system"
done
# Entries the tool does not manage must survive a prune untouched.
printf 'notes\n' > "$prune_store/notes.txt"
mkdir -p "$prune_store/snapshot-not-a-snapshot"
printf 'unrelated\n' > "$prune_store/snapshot-not-a-snapshot/marker"
if XDG_STATE_HOME="$prune_state" "$helper" prune --keep 0 >/dev/null 2>&1; then
    fail 'prune accepted --keep 0'
fi
out=$(XDG_STATE_HOME="$prune_state" "$helper" prune --keep 3) || fail 'prune failed'
left=$(printf '%s\n' "$out" | sed -n 's/^Removed //p' | sort | tr '\n' ' ')
[[ $left == 'install-20260104-120000-AbC123 snapshot-20260101-000000-AbCdEfGh snapshot-20260102-000000-AbCdEfGh snapshot-20260103-000000-AbCdEfGh snapshot-20260104-000000-AbCdEfGh snapshot-20260105-000000-AbCdEfGh snapshot-20260106-000000-AbCdEfGh ' ]] \
    || fail "prune removed the wrong snapshots: $left"
[[ -f $prune_store/notes.txt && -d $prune_store/snapshot-not-a-snapshot ]] \
    || fail 'prune removed entries it does not manage'
# The three newest entries by timestamp are kept, whichever kind they are.
[[ -f $prune_store/snapshot-20260107-000000-AbCdEfGh/format \
    && -d $prune_store/install-20260106-120000-AbC123 \
    && -d $prune_store/install-20260108-120000-AbC123 \
    && ! -e $prune_store/snapshot-20260101-000000-AbCdEfGh ]] \
    || fail 'prune kept the wrong end of the history'
XDG_STATE_HOME="$prune_state" "$helper" prune --keep 5 >"$tmp/prune-out" 2>&1 \
    || fail 'prune failed when nothing had to be removed'
grep -q 'Nothing to prune' "$tmp/prune-out" || fail 'prune did not report that nothing was removed'

printf 'Backup and restore tests passed.\n'
