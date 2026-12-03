#!/usr/bin/env bash
# Guarded session-only display previews and manually restorable Zenith presets.
# Existing user monitor configuration files are not written.
# The detached watchdog is armed before Hyprland is changed; a session-wide
# flock serializes preview, confirmation, recovery, and timeout.
set -euo pipefail
umask 077

fail() { printf '%s\n' "$*" >&2; exit 1; }
command -v jq >/dev/null && command -v flock >/dev/null && command -v hyprctl >/dev/null \
    && command -v setsid >/dev/null || fail 'Display control needs jq, flock, setsid and hyprctl.'
: "${XDG_RUNTIME_DIR:?XDG_RUNTIME_DIR is required}"
: "${HYPRLAND_INSTANCE_SIGNATURE:?A Hyprland session is required}"
[[ $HYPRLAND_INSTANCE_SIGNATURE =~ ^[A-Za-z0-9._-]{1,160}$ ]] || fail 'Invalid Hyprland session identifier.'
[[ -d $XDG_RUNTIME_DIR && -O $XDG_RUNTIME_DIR && ! -L $XDG_RUNTIME_DIR ]] || fail 'Unsafe runtime directory.'
DIR="$XDG_RUNTIME_DIR/zenith-display-$HYPRLAND_INSTANCE_SIGNATURE"
[[ ! -L $DIR ]] || fail 'Unsafe display state directory.'
mkdir -p -- "$DIR"
[[ -d $DIR && -O $DIR ]] || fail 'Unsafe display state directory.'
chmod 700 "$DIR"
STATE="$DIR/preview.json"
exec 9>"$DIR/lock"

snapshot() { timeout 4 hyprctl -j monitors; }
# This extractor also rejects mirroring and malformed/unexpected snapshot data.
# Output names are strictly validated before ever entering Lua source.
extract() {
    local name=$1 raw=$2
    jq -ce --arg name "$name" '
      if type != "array" then error("invalid snapshot") else . end |
      [ .[] | select(.name == $name and (.disabled != true)) ] |
      if length != 1 then error("display disconnected") else .[0] end |
      select((.mirrorOf // "none") == "none" or (.mirrorOf // "") == "") |
      select((.width|type)=="number" and (.height|type)=="number" and
        (.x|type)=="number" and (.y|type)=="number" and (.scale|type)=="number" and
        (.transform|type)=="number" and (.refreshRate|type)=="number") |
      select(.width>0 and .height>0 and .width<=32768 and .height<=32768 and
        .scale>=0.25 and .scale<=8 and .transform>=0 and .transform<=7 and
        (.x|floor)==.x and (.y|floor)==.y and (.transform|floor)==.transform and
        (.x|fabs)<=100000 and (.y|fabs)<=100000 and .refreshRate>0 and .refreshRate<1000) |
      . as $m | [ .availableModes[]? | select(type == "string") |
        select(test("^[0-9]+x[0-9]+@[0-9]+(\\.[0-9]+)?Hz$")) |
        capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9]+(\\.[0-9]+)?)Hz$") |
        select((.w|tonumber)==$m.width and (.h|tonumber)==$m.height and
          (((.r|tonumber)-$m.refreshRate)|fabs)<0.03) ] |
      sort_by(((.r|tonumber)-$m.refreshRate)|fabs) |
      (if length > 0 then .[0] | "\(.w)x\(.h)@\(.r)Hz" else null end) as $mode |
      select($mode != null) |
      {name:$m.name, width:$m.width, height:$m.height, x:$m.x, y:$m.y,
       scale:$m.scale, transform:$m.transform, rate:$m.refreshRate,
       mode:$mode, identity:[($m.make // ""), ($m.model // ""), ($m.serial // "")],
       bitdepth:(if (($m.currentFormat // "") | contains("2101010")) then 10 else 8 end)}
    ' <<< "$raw"
}

# Capture other outputs too: an unplug, scale change or move during preview
# must never be overwritten by a stale rollback of the edited output.
other_outputs() {
    jq -cS --arg name "$1" '[.[] | select(.name != $name) |
      {name,width,height,x,y,scale,transform,mirrorOf,disabled,currentFormat,make,model,serial}]
      | sort_by(.name)' <<< "$2"
}

# Zenith owns only this versioned data file, not the user's monitors.lua.
# File data stays in private state; never source it as code. Lock order is
# always session lock (fd 9), then profile lock (fd 8).
open_profiles() {
    local base="${XDG_STATE_HOME:-${HOME:?HOME is required}/.local/state}"
    [[ $base == /* ]] || fail 'State directory must be an absolute path.'
    PROFILE_DIR="$base/zenith"
    [[ ! -L $PROFILE_DIR ]] || fail 'Unsafe profile directory.'
    mkdir -p -- "$PROFILE_DIR"
    [[ -d $PROFILE_DIR && -O $PROFILE_DIR ]] || fail 'Unsafe profile directory.'
    PROFILE_FILE="$PROFILE_DIR/display-profiles.json"
    [[ ! -L $PROFILE_FILE && ! -L $PROFILE_DIR/.display-profiles.lock ]] || fail 'Unsafe profile file.'
    if [[ -e $PROFILE_DIR/.display-profiles.lock ]]; then
        [[ -f $PROFILE_DIR/.display-profiles.lock && -O $PROFILE_DIR/.display-profiles.lock ]] || fail 'Unsafe profile lock.'
    fi
    exec 8>>"$PROFILE_DIR/.display-profiles.lock"
    flock -x 8
    [[ ! -L $PROFILE_FILE ]] || fail 'Unsafe profile file.'
    if [[ -e $PROFILE_FILE ]]; then
        [[ -f $PROFILE_FILE && -O $PROFILE_FILE ]] || fail 'Unsafe profile file.'
        (( $(stat -c %s "$PROFILE_FILE") <= 1048576 )) || fail 'Display profile file is too large.'
        jq -e 'type == "object" and .version == 1 and (.profiles|type)=="object"
          and (.profiles|length)<=128' "$PROFILE_FILE" >/dev/null \
          || fail 'Unrecognized display profile file; it was not changed.'
    fi
}

read_profile() {
    local name=$1
    if [[ -f $PROFILE_FILE ]]; then
        jq -c --arg name "$name" '.profiles[$name] // null' "$PROFILE_FILE"
    else printf 'null\n'; fi
}

profile_revision() {
    if [[ $1 == null ]]; then printf 'absent\n'; else
        printf '%s\n' "$1" | jq -cS . | sha256sum | cut -d' ' -f1
    fi
}

write_profile() {
    local operation=$1 name=$2 profile=${3:-null} base candidate
    base=$(mktemp "$PROFILE_DIR/.profiles-base.XXXXXX")
    candidate=$(mktemp "$PROFILE_DIR/.profiles-next.XXXXXX")
    if [[ -e $PROFILE_FILE ]]; then
        cp -- "$PROFILE_FILE" "$base"
    else
        printf '%s\n' '{"version":1,"profiles":{}}' > "$base"
    fi
    if [[ $operation == save ]]; then
        jq -c --arg name "$name" --argjson profile "$profile" \
          '.profiles[$name]=$profile' "$base" > "$candidate"
    else
        jq -c --arg name "$name" 'del(.profiles[$name])' "$base" > "$candidate"
    fi
    jq -e '(.profiles|length)<=128' "$candidate" >/dev/null || {
        rm -f -- "$base" "$candidate"
        fail 'Display profile limit reached.'
    }
    # Compare against the version we read, rather than clobber a newer edit.
    if [[ -L $PROFILE_FILE ]] || { [[ -e $PROFILE_FILE ]] && ! cmp -s -- "$base" "$PROFILE_FILE"; }; then
        rm -f -- "$base" "$candidate"
        fail 'Display profile file changed; refresh and try again.'
    fi
    if [[ ! -e $PROFILE_FILE ]] && ! cmp -s -- "$base" <(printf '%s\n' '{"version":1,"profiles":{}}'); then
        rm -f -- "$base" "$candidate"
        fail 'Display profile file changed; refresh and try again.'
    fi
    chmod 600 "$candidate"
    mv -f -- "$candidate" "$PROFILE_FILE"
    rm -f -- "$base"
}

# Validate persisted data as untrusted input. A profile can describe only the
# currently connected connector and identity; all Lua-bound fields are bounded.
profile_proposal() {
    local raw=$1 original=$2 profile=$3
    jq -nce --argjson orig "$original" --argjson p "$profile" --argjson monitors "$raw" '
      select(($p|type)=="object" and $p.name==$orig.name and $p.identity==$orig.identity and
        ($p.width|type)=="number" and ($p.height|type)=="number" and
        ($p.rate|type)=="number" and ($p.x|type)=="number" and ($p.y|type)=="number" and
        ($p.scale|type)=="number" and ($p.transform|type)=="number" and
        ($p.mode|type)=="string" and ($p.bitdepth|type)=="number") |
      select($p.width>0 and $p.width<=32768 and ($p.width|floor)==$p.width and
        $p.height>0 and $p.height<=32768 and ($p.height|floor)==$p.height and
        $p.rate>0 and $p.rate<1000 and ($p.x|fabs)<=100000 and ($p.y|fabs)<=100000 and
        ($p.x|floor)==$p.x and ($p.y|floor)==$p.y and $p.scale>=0.25 and $p.scale<=8 and
        $p.transform>=0 and $p.transform<=7 and ($p.transform|floor)==$p.transform and
        $p.bitdepth==$orig.bitdepth and
        ($p.mode|test("^[0-9]{1,5}x[0-9]{1,5}@[0-9]{1,3}(\\.[0-9]{1,5})?Hz$"))) |
      ($p.mode|capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9]+(\\.[0-9]+)?)Hz$")) as $mode |
      select(($mode.w|tonumber)==$p.width and ($mode.h|tonumber)==$p.height and
        ((($mode.r|tonumber)-$p.rate)|fabs)<0.03) |
      select(any($monitors[]; .name==$orig.name and any(.availableModes[]?; .==$p.mode))) |
      $orig | .width=$p.width | .height=$p.height | .rate=$p.rate | .mode=$p.mode |
        .x=$p.x | .y=$p.y | .scale=$p.scale | .transform=$p.transform
    '
}

# Refuse edits that overlap a neighbor or tear apart an already shared edge.
# Deliberately refuse unsafe geometry instead of silently moving screens.
geometry_safe() {
    local raw=$1 original=$2 target=$3
    jq -e --argjson orig "$original" --argjson target "$target" '
      def box($m; $s):
        (($m.transform == 1 or $m.transform == 3 or $m.transform == 5 or $m.transform == 7)) as $rot |
        {x:$m.x,y:$m.y,w:((if $rot then $m.height else $m.width end)/$s),
         h:((if $rot then $m.width else $m.height end)/$s)};
      def overlap($a;$b):
        ($a.x < $b.x+$b.w-0.5 and $a.x+$a.w > $b.x+0.5 and
         $a.y < $b.y+$b.h-0.5 and $a.y+$a.h > $b.y+0.5);
      def joined($a;$b):
        (((($a.x+$a.w-$b.x)|fabs)<1 or (($b.x+$b.w-$a.x)|fabs)<1) and
         $a.y < $b.y+$b.h-0.5 and $a.y+$a.h > $b.y+0.5) or
        (((($a.y+$a.h-$b.y)|fabs)<1 or (($b.y+$b.h-$a.y)|fabs)<1) and
         $a.x < $b.x+$b.w-0.5 and $a.x+$a.w > $b.x+0.5);
      box($orig;$orig.scale) as $old | box($target;$target.scale) as $new |
      all(.[] | select(.name != $orig.name and .disabled != true);
        ((.mirrorOf // "none") == "none" or (.mirrorOf // "") == "") and
        ((.x|type)=="number" and (.y|type)=="number" and (.width|type)=="number" and
         (.height|type)=="number" and (.scale|type)=="number" and .scale>0 and
         (.transform|type)=="number") and
        (box(.;.scale) as $other | (overlap($new;$other)|not) and
         ((joined($old;$other)|not) or joined($new;$other))))
    ' <<< "$raw" >/dev/null
}

# Place the selected screen against an anchor, aligned along the shared edge.
# Only logical coordinates and a validated connector name enter the Lua rule.
placement_proposal() {
    local raw=$1 original=$2 anchor=$3 side=$4 align=$5
    jq -ce --arg name "$anchor" --arg side "$side" --arg align "$align" --argjson old "$original" '
      def size($m):
        (($m.transform == 1 or $m.transform == 3 or $m.transform == 5 or $m.transform == 7)) as $rot |
        {w:((if $rot then $m.height else $m.width end)/$m.scale),
         h:((if $rot then $m.width else $m.height end)/$m.scale)};
      [ .[] | select(.name == $name and .disabled != true) ] |
      select(length == 1) | .[0] as $a |
      select(($a.x|type)=="number" and ($a.y|type)=="number" and
        ($a.width|type)=="number" and ($a.height|type)=="number" and
        ($a.scale|type)=="number" and $a.scale>=0.25 and $a.scale<=8 and
        ($a.transform|type)=="number" and $a.transform>=0 and $a.transform<=7 and
        ($a.transform|floor)==$a.transform and ($a.x|floor)==$a.x and ($a.y|floor)==$a.y) |
      size($old) as $self | size($a) as $ref |
      select($self.w>0 and $self.h>0 and $ref.w>0 and $ref.h>0 and
        (($self.w-($self.w|round))|fabs)<0.001 and (($self.h-($self.h|round))|fabs)<0.001 and
        (($ref.w-($ref.w|round))|fabs)<0.001 and (($ref.h-($ref.h|round))|fabs)<0.001) |
      def offset($outer; $inner):
        if $align=="start" then 0 elif $align=="end" then $outer-$inner
        else (($outer-$inner)/2|floor) end;
      (if $side=="left" then {x:($a.x-$self.w), y:($a.y+offset($ref.h;$self.h))}
       elif $side=="right" then {x:($a.x+$ref.w), y:($a.y+offset($ref.h;$self.h))}
       elif $side=="above" then {x:($a.x+offset($ref.w;$self.w)), y:($a.y-$self.h)}
       else {x:($a.x+offset($ref.w;$self.w)), y:($a.y+$ref.h)} end) as $p |
      select(($p.x|fabs)<=100000 and ($p.y|fabs)<=100000 and ($p.x|floor)==$p.x and ($p.y|floor)==$p.y) |
      $old | .x=$p.x | .y=$p.y
    ' <<< "$raw"
}

# Validate the entire proposed layout, not just the moved pair. Every active
# display must remain reachable through shared edges and no pair may overlap.
# A bounded graph prevents malformed compositor replies from causing runaway work.
placement_safe() {
    local raw=$1 proposed=$2
    jq -e --argjson proposed "$proposed" '
      def box:
        select((.name|type)=="string" and (.name|test("^[A-Za-z0-9._:-]{1,64}$")) and
          ((.mirrorOf // "none") == "none" or (.mirrorOf // "") == "") and
          (.x|type)=="number" and (.y|type)=="number" and (.width|type)=="number" and
          (.height|type)=="number" and (.scale|type)=="number" and (.transform|type)=="number") |
        select(.width>0 and .height>0 and .width<=32768 and .height<=32768 and
          .scale>=0.25 and .scale<=8 and .transform>=0 and .transform<=7 and
          (.transform|floor)==.transform and (.x|floor)==.x and (.y|floor)==.y and
          (.x|fabs)<=100000 and (.y|fabs)<=100000) |
        ((.transform==1 or .transform==3 or .transform==5 or .transform==7)) as $rot |
        {name:.name,x:.x,y:.y,w:((if $rot then .height else .width end)/.scale),
         h:((if $rot then .width else .height end)/.scale)} |
        select((.w-(.w|round)|fabs)<0.001 and (.h-(.h|round)|fabs)<0.001);
      def overlap($a;$b):
        $a.x < $b.x+$b.w-0.5 and $a.x+$a.w > $b.x+0.5 and
        $a.y < $b.y+$b.h-0.5 and $a.y+$a.h > $b.y+0.5;
      def joined($a;$b):
        (((($a.x+$a.w-$b.x)|fabs)<1 or (($b.x+$b.w-$a.x)|fabs)<1) and
          $a.y < $b.y+$b.h-0.5 and $a.y+$a.h > $b.y+0.5) or
        (((($a.y+$a.h-$b.y)|fabs)<1 or (($b.y+$b.h-$a.y)|fabs)<1) and
          $a.x < $b.x+$b.w-0.5 and $a.x+$a.w > $b.x+0.5);
      def reach($b;$seen):
        [ $b[] | . as $node |
          select(($seen | index($node.name)) != null or
            any($b[]; . as $other | ($seen | index($other.name)) != null and joined($node;$other))) |
          .name ] as $next |
        if ($next|length)==($seen|length) then $next else reach($b;$next) end;
      if type != "array" then error("invalid snapshot") else . end |
      [ .[] | select(.disabled != true) | if .name == $proposed.name
        then .x=$proposed.x | .y=$proposed.y | .width=$proposed.width |
             .height=$proposed.height | .scale=$proposed.scale | .transform=$proposed.transform
        else . end ] as $active |
      select(($active|length)>=2 and ($active|length)<=16) |
      [ $active[] | box ] as $b |
      select(($b|length)==($active|length) and ([$b[].name]|unique|length)==($b|length)) |
      (all(range(0;($b|length)) as $i | range(($i+1);($b|length)) | [$i, .];
        overlap($b[.[0]];$b[.[1]])|not)) and
      ((reach($b;[$b[0].name])|length)==($b|length))
    ' <<< "$raw" >/dev/null
}

same_snapshot() {
    local raw=$1 expected=$2 name
    name=$(jq -r '.name' <<< "$expected")
    local current
    current=$(extract "$name" "$raw") || return 1
    jq -en --argjson now "$current" --argjson expected "$expected" '
      $now.name == $expected.name and $now.width == $expected.width and $now.height == $expected.height and
      $now.x == $expected.x and $now.y == $expected.y and $now.transform == $expected.transform and
      $now.identity == $expected.identity and $now.bitdepth == $expected.bitdepth and
      (($now.rate-$expected.rate)|fabs)<0.03 and (($now.scale-$expected.scale)|fabs)<0.001' >/dev/null
}

# The proposed object was added with mode previews. Recover a scale preview
# armed by an older Zenith version too, including across a shell upgrade.
proposed_state() {
    jq -ce 'if .proposed then .proposed else .candidate as $s | .original | .scale = $s end' "$STATE"
}

apply_rule() {
    local rule=$1 name mode x y scale transform bitdepth command output
    name=$(jq -r '.name' <<< "$rule"); mode=$(jq -r '.mode' <<< "$rule")
    x=$(jq -r '.x' <<< "$rule"); y=$(jq -r '.y' <<< "$rule"); scale=$(jq -r '.scale' <<< "$rule")
    transform=$(jq -r '.transform' <<< "$rule"); bitdepth=$(jq -r '.bitdepth' <<< "$rule")
    [[ $name =~ ^[A-Za-z0-9._:-]{1,64}$ && $mode =~ ^[0-9]+x[0-9]+@[0-9]+([.][0-9]+)?Hz$ && \
       $x =~ ^-?[0-9]+$ && $y =~ ^-?[0-9]+$ && $transform =~ ^[0-7]$ && \
       $scale =~ ^[0-9]+([.][0-9]+)?$ && $bitdepth =~ ^(8|10)$ ]] || return 1
    command="hl.monitor({ output = \"$name\", mode = \"$mode\", position = \"${x}x${y}\", scale = $scale, transform = $transform"
    [[ $bitdepth == 10 ]] && command+=', bitdepth = 10'
    command+=' })'
    output=$(timeout 4 hyprctl eval "$command") || return 1
    [[ $(printf '%s' "$output" | tr -d '\r\n') == ok ]]
}

# Caller holds flock. Never replay a stale snapshot over an external edit.
revert_locked() {
    [[ -f $STATE && ! -L $STATE ]] || return 0
    local original candidate raw others name
    original=$(jq -ce '.original' "$STATE") || return 1
    candidate=$(proposed_state) || return 1
    others=$(jq -cS '.others' "$STATE") || return 1
    name=$(jq -r '.name' <<< "$original")
    raw=$(snapshot) || return 1
    if [[ $(other_outputs "$name" "$raw") != "$others" ]]; then
        rm -f -- "$STATE"
        return 0
    fi
    if same_snapshot "$raw" "$candidate"; then
        local verified=false
        apply_rule "$original" || return 1
        # A successful IPC reply is not proof that the output applied it.
        for _ in 1 2 3 4 5; do
            raw=$(snapshot) || raw='[]'
            if same_snapshot "$raw" "$original"; then verified=true; break; fi
            sleep 0.2
        done
        [[ $verified == true ]] || return 1
    elif ! same_snapshot "$raw" "$original"; then
        # An external edit or unplug owns the newer state. Do not overwrite it.
        rm -f -- "$STATE"
        return 0
    fi
    rm -f -- "$STATE"
}

status_locked() {
    if [[ -f $STATE && ! -L $STATE ]]; then
        jq -c --argjson now "$(date +%s)" '
          (.proposed // (.candidate as $s | .original | .scale = $s)) as $p |
          {state:"preview", name:.original.name, kind:(.kind // "scale"),
           scale:$p.scale, mode:$p.mode, transform:$p.transform, x:$p.x, y:$p.y, seconds:([0, (.deadline - $now)] | max)}' "$STATE"
    else printf '{"state":"idle"}\n'; fi
}

case "${1:-}" in
  watchdog)
    token=${2:-}; [[ $token =~ ^[A-Za-z0-9]+$ ]] || exit 1
    : > "$DIR/ready.$token"
    sleep 20
    flock -x 9
    # A temporary compositor failure must not be mistaken for recovery.
    for _ in 1 2 3; do
        [[ -f $STATE && $(jq -r '.token // ""' "$STATE" 2>/dev/null) == "$token" ]] || break
        revert_locked && break
        flock -u 9
        sleep 1
        flock -x 9
    done
    rm -f -- "$DIR/ready.$token"
    ;;
  status)
    flock -x 9
    if [[ -f $STATE && ! -L $STATE ]]; then
        deadline=$(jq -er '.deadline' "$STATE") || fail 'Display recovery state is invalid.'
        if (( $(date +%s) >= deadline )); then
            revert_locked || fail 'Automatic recovery failed; try Revert or reload your Hyprland configuration.'
        fi
    fi
    status_locked
    ;;
  profile-get|profile-save|profile-delete)
    action=$1; name=${2:-}
    [[ $name =~ ^[A-Za-z0-9._:-]{1,64}$ ]] || fail 'Invalid display name.'
    flock -x 9
    if [[ $action != profile-get && ( -e $STATE || -L $STATE ) ]]; then
        fail 'Finish the active preview before changing saved profiles.'
    fi
    if [[ $action == profile-save ]]; then
        raw=$(snapshot) || fail 'Could not read Hyprland displays.'
        profile=$(extract "$name" "$raw") || fail 'Display mode or geometry is unavailable; no profile was saved.'
    fi
    open_profiles
    if [[ $action != profile-get && -n ${3:-} ]]; then
        current=$(read_profile "$name")
        [[ $(profile_revision "$current") == "$3" ]] || fail 'Saved preset changed; refresh and confirm again.'
    fi
    if [[ $action == profile-save ]]; then
        write_profile save "$name" "$profile"
    elif [[ $action == profile-delete ]]; then
        write_profile delete "$name"
    fi
    profile=$(read_profile "$name")
    revision=$(profile_revision "$profile")
    jq -cn --argjson profile "$profile" --arg revision "$revision" \
        '{state:(if $profile==null then "absent" else "saved" end), profile:$profile, revision:$revision}'
    ;;
  preview|preview-mode|preview-transform|preview-place|preview-profile)
    action=$1; name=${2:-}; target=${3:-}
    [[ $name =~ ^[A-Za-z0-9._:-]{1,64}$ ]] || fail 'Invalid display name.'
    if [[ $action == preview ]]; then
        case "$target" in 1|1.25|1.5|1.75|2) ;; *) fail 'Unsupported scale.' ;; esac
    elif [[ $action == preview-mode ]]; then
        [[ $target =~ ^[0-9]{1,5}x[0-9]{1,5}@[0-9]{1,3}([.][0-9]{1,5})?Hz$ ]] || fail 'Invalid display mode.'
    elif [[ $action == preview-transform ]]; then
        [[ $target =~ ^[0-7]$ ]] || fail 'Invalid display orientation.'
    elif [[ $action == preview-place ]]; then
        anchor=$target; side=${4:-}; alignment=${5:-center}
        [[ $anchor =~ ^[A-Za-z0-9._:-]{1,64}$ && $anchor != "$name" ]] || fail 'Invalid reference display.'
        case "$side" in left|right|above|below) ;; *) fail 'Invalid placement direction.' ;; esac
        case "$alignment" in start|center|end) ;; *) fail 'Invalid edge alignment.' ;; esac
    fi
    flock -x 9
    [[ ! -e $STATE && ! -L $STATE ]] || fail 'A display preview is already in progress.'
    raw=$(snapshot) || fail 'Could not read Hyprland displays.'
    original=$(extract "$name" "$raw") || fail 'Display mode or geometry is unavailable; no change made.'
    if [[ $action == preview ]]; then
        kind=scale
        proposed=$(jq -c --argjson scale "$target" '.scale = $scale' <<< "$original")
        jq -en --argjson o "$original" --argjson p "$proposed" '$o.scale != $p.scale' >/dev/null \
          || fail 'This display already uses that scale.'
    elif [[ $action == preview-profile ]]; then
        kind=profile
        open_profiles
        profile=$(read_profile "$name")
        flock -u 8
        exec 8>&-
        [[ $profile != null ]] || fail 'No saved profile exists for this display.'
        proposed=$(profile_proposal "$raw" "$original" "$profile") \
          || fail 'The saved profile does not match this display or an available mode.'
        if same_snapshot "$raw" "$proposed"; then fail 'This display already matches its saved profile.'; fi
        mode_changed=false
        if ! jq -en --argjson o "$original" --argjson p "$proposed" \
            '$o.width==$p.width and $o.height==$p.height and (($o.rate-$p.rate)|fabs)<0.03' >/dev/null; then
            mode_changed=true
            jq -e --arg name "$name" '
              any(.[]; .name == $name and (.currentFormat | type == "string" and test("8888")))
            ' <<< "$raw" >/dev/null || fail 'Changing the saved mode requires a reported 8-bit output format.'
        fi
    elif [[ $action == preview-place ]]; then
        kind=position
        proposed=$(placement_proposal "$raw" "$original" "$anchor" "$side" "$alignment") \
          || fail 'Reference display or its logical geometry is unavailable.'
        jq -en --argjson o "$original" --argjson p "$proposed" '$o.x != $p.x or $o.y != $p.y' >/dev/null \
          || fail 'This display is already in that position.'
    elif [[ $action == preview-transform ]]; then
        kind=transform
        # Rotation retains an existing flipped/unflipped state. This control
        # does not silently flip displays or expose mirror/enablement editing.
        original_transform=$(jq -r '.transform' <<< "$original")
        if (( (original_transform / 4) != (target / 4) )); then
            fail 'Changing the display flip is not supported.'
        fi
        proposed=$(jq -c --argjson transform "$target" '.transform = $transform' <<< "$original")
        [[ $original_transform != "$target" ]] || fail 'This display already uses that orientation.'
    else
        kind=mode
        # Refuse unknown, 10-bit and other formats rather than guessing whether
        # changing mode could alter the user's output color depth.
        jq -e --arg name "$name" '
          any(.[]; .name == $name and (.currentFormat | type == "string" and test("8888")))
        ' <<< "$raw" >/dev/null || fail 'Mode preview requires a reported 8-bit output format.'
        proposed=$(jq -ce --arg name "$name" --arg mode "$target" --argjson old "$original" '
          [ .[] | select(.name == $name and .disabled != true) | .availableModes[]? |
            select(. == $mode) ] | select(length > 0) |
          ($mode | capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9]+(\\.[0-9]+)?)Hz$")) as $m |
          ($m.w|tonumber) as $w | ($m.h|tonumber) as $h | ($m.r|tonumber) as $r |
          select($w > 0 and $w <= 32768 and $h > 0 and $h <= 32768 and $r > 0 and $r < 1000) |
          $old | .width=$w | .height=$h | .rate=$r | .mode=$mode
        ' <<< "$raw") || fail 'That mode is not available on this display.'
        if same_snapshot "$raw" "$proposed"; then fail 'This display already uses that mode.'; fi
    fi
    needs_placement=false
    if [[ $kind == position ]] || { [[ $kind == profile ]] && jq -en --argjson o "$original" --argjson p "$proposed" '$o.x != $p.x or $o.y != $p.y' >/dev/null; }; then
        needs_placement=true
    fi
    if [[ $needs_placement == true ]]; then
        placement_safe "$raw" "$proposed" || fail 'This placement would overlap, disconnect displays, or involves mirroring. No change made.'
    else
        geometry_safe "$raw" "$original" "$proposed" || fail 'This change would overlap or disconnect neighboring displays, or involves mirroring. No change made.'
    fi
    # Avoid Hyprland silently snapping an invalid fractional scale.
    jq -en --argjson p "$proposed" '
      (($p.width / $p.scale) as $w | ($p.height / $p.scale) as $h |
       (($w - ($w|round))|fabs)<0.001 and (($h - ($h|round))|fabs)<0.001)' >/dev/null \
      || fail 'This mode and scale do not produce whole logical pixels.'
    others=$(other_outputs "$name" "$raw") || fail 'Could not inspect neighboring displays.'
    token=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 20 || true)
    [[ ${#token} == 20 ]] || fail 'Could not arm display recovery.'
    deadline=$(( $(date +%s) + 20 ))
    temp=$(mktemp "$DIR/preview.XXXXXX")
    jq -cn --arg token "$token" --arg kind "$kind" --argjson deadline "$deadline" --argjson original "$original" --argjson proposed "$proposed" --argjson others "$others" \
      '{token:$token, kind:$kind, deadline:$deadline, original:$original, proposed:$proposed, others:$others}' > "$temp"
    mv -f -- "$temp" "$STATE"
    # Close the inherited lock and all output streams so the watchdog survives
    # the invoking QML process. It acknowledges startup before any edit.
    nohup setsid "$(readlink -f -- "$0")" watchdog "$token" </dev/null >/dev/null 2>&1 9>&- &
    ready=false
    for _ in {1..40}; do
        if [[ -f $DIR/ready.$token ]]; then ready=true; break; fi
        sleep 0.05
    done
    if [[ $ready != true ]]; then rm -f -- "$STATE"; fail 'Could not start display recovery; no change made.'; fi
    # Refuse a topology change between capture and application.
    raw=$(snapshot) || { rm -f -- "$STATE"; fail 'Could not recheck displays; no change made.'; }
    if ! same_snapshot "$raw" "$original" || [[ $(other_outputs "$name" "$raw") != "$others" ]]; then
        rm -f -- "$STATE"; fail 'Display layout changed; refresh and try again.'
    fi
    if [[ $needs_placement == true ]]; then
        placement_safe "$raw" "$proposed" || { rm -f -- "$STATE"; fail 'Display layout changed; refresh and try again.'; }
    else
        geometry_safe "$raw" "$original" "$proposed" || { rm -f -- "$STATE"; fail 'Display layout changed; refresh and try again.'; }
    fi
    if [[ $kind == mode ]] && ! jq -e --arg name "$name" --arg mode "$target" '
        any(.[]; .name == $name and (.currentFormat | type == "string" and test("8888"))
          and any(.availableModes[]?; . == $mode))' <<< "$raw" >/dev/null; then
        rm -f -- "$STATE"; fail 'Display capabilities changed; refresh and try again.'
    fi
    if [[ $kind == profile ]]; then
        proposed_check=$(profile_proposal "$raw" "$original" "$profile") || {
            rm -f -- "$STATE"; fail 'Display capabilities changed; refresh and try again.';
        }
        [[ $proposed_check == "$proposed" ]] || { rm -f -- "$STATE"; fail 'Saved profile changed; refresh and try again.'; }
        if [[ $mode_changed == true ]] && ! jq -e --arg name "$name" '
            any(.[]; .name == $name and (.currentFormat | type == "string" and test("8888")))
          ' <<< "$raw" >/dev/null; then
            rm -f -- "$STATE"; fail 'Display color format changed; refresh and try again.'
        fi
    fi
    if ! apply_rule "$proposed"; then
        # A failed command can still apply asynchronously. Keep the independent
        # watchdog armed; if it already applied, request immediate recovery too.
        raw=$(snapshot) || raw='[]'
        if same_snapshot "$raw" "$proposed"; then
            apply_rule "$original" || true
        fi
        fail 'Hyprland rejected the preview. Automatic recovery remains armed.'
    fi
    # Wait briefly for compositor application rather than presenting a false
    # preview based only on an IPC acknowledgement. Recovery stays armed on
    # a timeout because the compositor may still apply the request later.
    verified=false
    for _ in 1 2 3 4; do
        raw=$(snapshot) || raw='[]'
        if same_snapshot "$raw" "$proposed" && [[ $(other_outputs "$name" "$raw") == "$others" ]]; then
            verified=true; break
        fi
        (( $(date +%s) < deadline - 3 )) || break
        sleep 0.25
    done
    [[ $verified == true ]] || fail 'The display did not confirm the preview. Automatic recovery remains armed.'
    status_locked
    ;;
  keep)
    flock -x 9
    [[ -f $STATE && ! -L $STATE ]] || fail 'There is no active display preview.'
    deadline=$(jq -er '.deadline' "$STATE")
    if (( $(date +%s) >= deadline )); then revert_locked || true; fail 'Preview expired; recovery was requested.'; fi
    original=$(jq -ce '.original' "$STATE"); proposed=$(proposed_state)
    name=$(jq -r '.name' <<< "$original"); others=$(jq -cS '.others' "$STATE")
    raw=$(snapshot) || fail 'Could not verify the display; automatic recovery remains armed.'
    if [[ $(other_outputs "$name" "$raw") != "$others" ]] || ! same_snapshot "$raw" "$proposed"; then
        fail 'Display layout changed or the change was not applied; automatic recovery will inspect it.'
    fi
    rm -f -- "$STATE"
    printf '{"state":"idle","message":"Display change kept for this session."}\n'
    ;;
  revert)
    flock -x 9
    revert_locked || fail 'Recovery failed; try Revert again or reload your Hyprland configuration.'
    printf '{"state":"idle","message":"Preview ended."}\n'
    ;;
  *) fail 'Usage: displayctl.sh status|preview OUTPUT SCALE|preview-mode OUTPUT MODE|preview-transform OUTPUT TRANSFORM|preview-place OUTPUT ANCHOR DIRECTION [start|center|end]|profile-get OUTPUT|profile-save OUTPUT|profile-delete OUTPUT|preview-profile OUTPUT|keep|revert' ;;
esac
