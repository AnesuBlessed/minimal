#!/usr/bin/env bash
set -euo pipefail
helper="$(dirname -- "$(readlink -f -- "$0")")/displayctl.sh"
# Allow Hyprland to finish enumerating outputs and loading personal rules.
# (Tests set MINIMAL_DISPLAY_SETTLE=0.)
settle=${MINIMAL_DISPLAY_SETTLE:-3}
[[ $settle =~ ^[0-9]+(\.[0-9]+)?$ ]] || settle=3
sleep "$settle"
: "${XDG_RUNTIME_DIR:?}" "${HYPRLAND_INSTANCE_SIGNATURE:?}"
[[ $HYPRLAND_INSTANCE_SIGNATURE =~ ^[A-Za-z0-9._-]{1,160}$ ]] || exit 1
[[ -d $XDG_RUNTIME_DIR && -O $XDG_RUNTIME_DIR && ! -L $XDG_RUNTIME_DIR ]] || exit 1
session="$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE"
[[ ! -L $session ]] || exit 1
mkdir -p -- "$session"
[[ -d $session && -O $session ]] || exit 1
chmod 700 "$session"
[[ ! -L $session/auto-start.lock && ! -L $session/auto-start.done ]] || exit 1
exec 7>"$session/auto-start.lock"
# Serialize with another shell/restore rather than dropping a settled hotplug.
flock -w 120 7 || exit 1
if [[ ${1:-} != --hotplug ]]; then
    [[ ! -e $session/auto-start.done ]] || exit 0
fi
# Multi-output layouts are applied one guarded transaction at a time. Refuse
# stale revisions, topology changes, unsafe geometry, or concurrent previews.
finished=false
for _ in {1..64}; do
    step=$("$helper" auto-next 7>&-) || exit 1
    action=$(jq -r '.action // "done"' <<< "$step")
    if [[ $action == "done" ]]; then finished=true; break; fi
    name=$(jq -er '.name | select(type=="string" and test("^[A-Za-z0-9._:-]{1,64}$"))' <<< "$step") || exit 1
    revision=$(jq -er '.revision | select(type=="string" and test("^[0-9a-f]{64}$"))' <<< "$step") || exit 1
    case "$action" in
      preview-auto|preview-special-restore|preview-disable) args=("$action" "$name") ;;
      preview-mirror)
        anchor=$(jq -er '.anchor | select(type=="string" and test("^[A-Za-z0-9._:-]{1,64}$"))' <<< "$step") || exit 1
        args=("$action" "$name" "$anchor") ;;
      *) exit 1 ;;
    esac
    result=$(MINIMAL_DISPLAY_AUTO_REVISION="$revision" "$helper" "${args[@]}" 7>&-) || exit 1
    token=$(jq -er --arg name "$name" 'select(.state=="preview" and .name==$name) | .token | select(type=="string" and test("^[A-Za-z0-9]+$"))' <<< "$result") || exit 1
    "$helper" keep "$token" --automatic 7>&- >/dev/null || exit 1
done
[[ $finished == true ]] || exit 1
name=$("$helper" auto-probe 7>&-) || exit 1
if [[ -n $name ]]; then
# Preview arms an independent watchdog first. Verify the exact transaction;
# another client must never have its preview accidentally confirmed here.
result=$("$helper" preview-auto "$name" 7>&-) || exit 1
token=$(jq -er --arg name "$name" 'select(.state=="preview" and .name==$name and .kind=="profile") | .token | select(type=="string" and test("^[A-Za-z0-9]+$"))' <<< "$result") || exit 1
"$helper" keep "$token" --automatic 7>&- >/dev/null || exit 1
fi
if [[ ${1:-} != --hotplug ]]; then : > "$session/auto-start.done"; fi
