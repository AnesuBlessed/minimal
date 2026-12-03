#!/usr/bin/env bash
set -euo pipefail
helper="$(dirname -- "$(readlink -f -- "$0")")/displayctl.sh"
# Allow Hyprland to finish enumerating outputs and loading personal rules.
sleep 3
: "${XDG_RUNTIME_DIR:?}" "${HYPRLAND_INSTANCE_SIGNATURE:?}"
[[ $HYPRLAND_INSTANCE_SIGNATURE =~ ^[A-Za-z0-9._-]{1,160}$ ]] || exit 0
[[ -d $XDG_RUNTIME_DIR && -O $XDG_RUNTIME_DIR && ! -L $XDG_RUNTIME_DIR ]] || exit 0
session="$XDG_RUNTIME_DIR/zenith-display-$HYPRLAND_INSTANCE_SIGNATURE"
[[ ! -L $session ]] || exit 0
mkdir -p -- "$session"
[[ -d $session && -O $session ]] || exit 0
chmod 700 "$session"
[[ ! -L $session/auto-start.lock && ! -L $session/auto-start.done ]] || exit 0
exec 7>"$session/auto-start.lock"
flock -x 7
[[ ! -e $session/auto-start.done ]] || exit 0
: > "$session/auto-start.done"
name=$("$helper" auto-probe 7>&-) || exit 0
[[ -n $name ]] || exit 0
# Preview arms an independent watchdog first. Verify the exact transaction;
# another client must never have its preview accidentally confirmed here.
result=$("$helper" preview-auto "$name" 7>&-) || exit 0
token=$(jq -er --arg name "$name" 'select(.state=="preview" and .name==$name and .kind=="profile") | .token | select(type=="string" and test("^[A-Za-z0-9]+$"))' <<< "$result") || exit 0
"$helper" keep "$token" 7>&- >/dev/null || true
