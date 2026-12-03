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
flock -n 7 || exit 0
if [[ ${1:-} != --hotplug ]]; then
    [[ ! -e $session/auto-start.done ]] || exit 0
    : > "$session/auto-start.done"
fi
# Multi-output layouts are applied one guarded transaction at a time. Refuse
# stale revisions, topology changes, unsafe geometry, or concurrent previews.
for _ in {1..64}; do
    step=$("$helper" auto-next 7>&-) || exit 0
    action=$(jq -r '.action // "done"' <<< "$step")
    [[ $action != done ]] || break
    name=$(jq -er '.name | select(type=="string" and test("^[A-Za-z0-9._:-]{1,64}$"))' <<< "$step") || exit 0
    revision=$(jq -er '.revision | select(type=="string" and test("^[0-9a-f]{64}$"))' <<< "$step") || exit 0
    case "$action" in
      preview-auto|preview-special-restore|preview-disable) args=("$action" "$name") ;;
      preview-mirror)
        anchor=$(jq -er '.anchor | select(type=="string" and test("^[A-Za-z0-9._:-]{1,64}$"))' <<< "$step") || exit 0
        args=("$action" "$name" "$anchor") ;;
      *) exit 0 ;;
    esac
    result=$(ZENITH_DISPLAY_AUTO_REVISION="$revision" "$helper" "${args[@]}" 7>&-) || exit 0
    token=$(jq -er --arg name "$name" 'select(.state=="preview" and .name==$name) | .token | select(type=="string" and test("^[A-Za-z0-9]+$"))' <<< "$result") || exit 0
    "$helper" keep "$token" --automatic 7>&- >/dev/null || exit 0
done
name=$("$helper" auto-probe 7>&-) || exit 0
[[ -n $name ]] || exit 0
# Preview arms an independent watchdog first. Verify the exact transaction;
# another client must never have its preview accidentally confirmed here.
result=$("$helper" preview-auto "$name" 7>&-) || exit 0
token=$(jq -er --arg name "$name" 'select(.state=="preview" and .name==$name and .kind=="profile") | .token | select(type=="string" and test("^[A-Za-z0-9]+$"))' <<< "$result") || exit 0
"$helper" keep "$token" --automatic 7>&- >/dev/null || true
