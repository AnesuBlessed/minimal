#!/usr/bin/env bash
# Guarded display previews, manual presets and opt-in single-display restore.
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
DIR="$XDG_RUNTIME_DIR/minimal-display-$HYPRLAND_INSTANCE_SIGNATURE"
[[ ! -L $DIR ]] || fail 'Unsafe display state directory.'
mkdir -p -- "$DIR"
[[ -d $DIR && -O $DIR ]] || fail 'Unsafe display state directory.'
chmod 700 "$DIR"
STATE="$DIR/preview.json"
exec 9>"$DIR/lock"

snapshot() { timeout 4 hyprctl -j monitors; }
snapshot_all() { timeout 4 hyprctl -j monitors all; }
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

# Minimal owns only this versioned data file, not the user's monitors.lua.
# File data stays in private state; never source it as code. Lock order is
# always session lock (fd 9), then profile lock (fd 8).
open_profiles() {
    local base="${XDG_STATE_HOME:-${HOME:?HOME is required}/.local/state}"
    [[ $base == /* ]] || fail 'State directory must be an absolute path.'
    PROFILE_DIR="$base/minimal"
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

# Automatic persistence is opt-in and requires stable physical identities.
# Never execute state files as Lua.
open_auto() {
    open_profiles
    AUTO_FILE="$PROFILE_DIR/display-auto.json"
    [[ ! -L $AUTO_FILE ]] || fail 'Unsafe automatic display state.'
    if [[ -e $AUTO_FILE ]]; then
        [[ -f $AUTO_FILE && -O $AUTO_FILE ]] || fail 'Unsafe automatic display state.'
        (( $(stat -c %s "$AUTO_FILE") <= 1048576 )) || fail 'Automatic display state is too large.'
        jq -e 'type=="object" and ((.version==1 and (.profile|type)=="object") or (.version==2 and (.layouts|type)=="array" and (.layouts|length)<=32))' "$AUTO_FILE" >/dev/null \
          || fail 'Invalid automatic display state; it was not changed.'
    fi
}
strong_identity() {
    jq -e '(.identity|type)=="array" and (.identity|length)==3 and
      all(.identity[]; type=="string" and length>0 and length<=256)' <<< "$1" >/dev/null
}
write_auto() {
    local profile=$1 temp
    temp=$(mktemp "$PROFILE_DIR/.display-auto.XXXXXX")
    jq -cn --argjson profile "$profile" '{version:1,profile:$profile}' > "$temp"
    (( $(stat -c %s "$temp") <= 1048576 )) || { rm -f -- "$temp"; return 1; }
    mv -f -- "$temp" "$AUTO_FILE"
}
# Topology keys include connector and nonempty physical identity fields. A
# persisted layout is never applied to a replacement or partial topology.
auto_topology_key() {
    local identities
    identities=$(jq -ceS '
      select(type=="array" and length>=1 and length<=16) |
      [ .[] | select((.name|type)=="string" and (.name|test("^[A-Za-z0-9._:-]{1,64}$")) and
        all([.make,.model,.serial][]; type=="string" and length>0 and length<=256)) |
        {name,identity:[.make,.model,.serial]} ] | sort_by(.name)' <<< "$1") || return 1
    jq -en --argjson raw "$1" --argjson ids "$identities" \
      '($ids|length)==($raw|length) and ([$ids[].name]|unique|length)==($ids|length)' >/dev/null || return 1
    printf '%s\n' "$identities" | sha256sum | cut -d' ' -f1
}
# Caller holds the profile lock. Preserve layouts for other dock topologies.
auto_write_layout() {
    local layout=$1 key temp
    key=$(jq -er .key <<< "$layout") || return 1
    temp=$(mktemp "$PROFILE_DIR/.display-auto.XXXXXX") || return 1
    if [[ -f $AUTO_FILE ]] && [[ $(jq -r .version "$AUTO_FILE") == 2 ]]; then
        jq -c --arg key "$key" --argjson layout "$layout" \
          '.layouts = ([.layouts[] | select(.key!=$key)] + [$layout]) | .layouts = .layouts[-32:]' "$AUTO_FILE" > "$temp" || return 1
    else
        jq -cn --argjson layout "$layout" '{version:2,layouts:[$layout]}' > "$temp" || return 1
    fi
    (( $(stat -c %s "$temp") <= 1048576 )) || { rm -f -- "$temp"; return 1; }
    mv -f -- "$temp" "$AUTO_FILE"
}
auto_capture_layout() {
    local raw=$1 key entries='[]' name item mode saved file anchor profile
    key=$(auto_topology_key "$raw") || return 1
    while IFS= read -r name; do
        item=$(jq -ce --arg name "$name" '.[] | select(.name==$name)' <<< "$raw") || return 1
        mode=$(jq -r 'if .disabled==true then "disable" elif ((.mirrorOf // "none")!="none" and (.mirrorOf // "")!="") then "mirror" else "extended" end' <<< "$item")
        anchor=''
        if [[ $mode == extended ]]; then
            profile=$(extract "$name" "$raw") || return 1
        else
            file="$DIR/special-$name.json"
            if [[ -f $file && ! -L $file && -O $file ]] && saved=$(cat "$file") && special_matches "$raw" "$saved"; then :
            else saved=$(external_special_record "$raw" "$name") || return 1; fi
            profile=$(jq -ce '.original' <<< "$saved") || return 1
            anchor=$(jq -er '.special.anchor' <<< "$saved") || return 1
            [[ $anchor =~ ^[A-Za-z0-9._:-]{1,64}$ ]] || return 1
        fi
        strong_identity "$profile" || return 1
        entries=$(jq -cn --argjson entries "$entries" --argjson profile "$profile" --arg mode "$mode" --arg anchor "$anchor" \
            '$entries + [{name:$profile.name,identity:$profile.identity,state:$mode,anchor:$anchor,profile:$profile}]') || return 1
    done < <(jq -r '.[].name' <<< "$raw")
    jq -cn --arg key "$key" --argjson outputs "$entries" '{key:$key,outputs:($outputs|sort_by(.name))}'
}
auto_find_layout() {
    local raw=$1 key layout expected actual
    key=$(auto_topology_key "$raw") || return 1
    layout=$(jq -ce --arg key "$key" '[.layouts[] | select(.key==$key)] | if length==1 then .[0] else empty end' "$AUTO_FILE") || return 1
    expected=$(jq -cS '[.outputs[] | {name,identity}] | sort_by(.name)' <<< "$layout") || return 1
    actual=$(jq -cS '[.[] | {name,identity:[.make,.model,.serial]}] | sort_by(.name)' <<< "$raw") || return 1
    [[ $expected == "$actual" ]] || return 1
    jq -e '(.outputs|type)=="array" and (.outputs|length)>=1 and (.outputs|length)<=16 and
      all(.outputs[]; (.profile|type)=="object" and (.profile.name==.name) and (.profile.identity==.identity) and
        (.state=="extended" or .state=="disable" or .state=="mirror"))' <<< "$layout" >/dev/null || return 1
    printf '%s\n' "$layout"
}
# Auto-initiated transactions must still match the exact layout revision.
auto_request_check() {
    local raw=$1 hash
    [[ -z ${MINIMAL_DISPLAY_AUTO_REVISION:-} ]] && return 0
    [[ $MINIMAL_DISPLAY_AUTO_REVISION =~ ^[0-9a-f]{64}$ ]] || return 1
    open_auto
    [[ -f $AUTO_FILE ]] || return 1
    hash=$(sha256sum "$AUTO_FILE" | cut -d' ' -f1)
    [[ $hash == "$MINIMAL_DISPLAY_AUTO_REVISION" ]] || return 1
    auto_find_layout "$raw" >/dev/null || return 1
    flock -u 8; exec 8>&-
}

# Best-effort save after a user-confirmed change; never convert auto startup
# itself into a new confirmation or accept another monitor's identity.
auto_save_kept() (
    set -e
    local raw=$1 original=$2 proposed=$3 all old
    open_auto
    [[ -f $AUTO_FILE ]] || exit 0
    all=$(snapshot_all)
    if [[ $(jq -r .version "$AUTO_FILE") == 2 ]]; then
        layout=$(auto_capture_layout "$all") || exit 1
        auto_write_layout "$layout"
        exit 0
    fi
    if (( $(jq length <<< "$all") > 1 )); then
        # Upgrade the old one-monitor format without discarding its undocked
        # layout. A new topology is recorded only after an explicit Keep.
        old=$(jq -ce '.profile' "$AUTO_FILE")
        strong_identity "$old" || exit 1
        layout=$(auto_capture_layout "$all") || exit 1
        identity_raw=$(jq -cn --argjson p "$old" '[{name:$p.name,make:$p.identity[0],model:$p.identity[1],serial:$p.identity[2]}]')
        old_key=$(auto_topology_key "$identity_raw") || exit 1
        old_layout=$(jq -cn --arg key "$old_key" --argjson p "$old" '{key:$key,outputs:[{name:$p.name,identity:$p.identity,state:"extended",anchor:"",profile:$p}]}')
        # Both topologies are installed by one atomic rename.
        temp=$(mktemp "$PROFILE_DIR/.display-auto.XXXXXX")
        jq -cn --argjson old "$old_layout" --argjson current "$layout"           '{version:2,layouts:[$old,$current]}' > "$temp"
        (( $(stat -c %s "$temp") <= 1048576 )) || { rm -f -- "$temp"; exit 1; }
        mv -f -- "$temp" "$AUTO_FILE"
        exit 0
    fi
    jq -e 'type=="array" and length==1' <<< "$all" >/dev/null || exit 0
    old=$(jq -ce '.profile' "$AUTO_FILE")
    strong_identity "$original" || exit 0
    jq -en --argjson old "$old" --argjson orig "$original" \
      '$old.name==$orig.name and $old.identity==$orig.identity' >/dev/null || exit 0
    same_snapshot "$all" "$proposed" || exit 1
    write_auto "$proposed"
)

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
# armed by an older Minimal version too, including across a shell upgrade.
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
    [[ ${2:-} == clear-special ]] && command+=', disabled = false, mirror = ""'
    command+=' })'
    output=$(timeout 4 hyprctl eval "$command") || return 1
    [[ $(printf '%s' "$output" | tr -d '\r\n') == ok ]]
}

# Special output modes use `monitors all`: current Hyprland excludes mirrored
# and disabled outputs from its ordinary monitor list. The session record allows
# only Minimal-created changes to be restored without guessing their old rules.
special_others() {
    jq -cS --arg name "$2" '[.[] | select(.name!=$name) |
      {id,name,width,height,x,y,scale,transform,mirrorOf,disabled,currentFormat,make,model,serial}]
      | sort_by(.name)' <<< "$1"
}
special_target() {
    jq -cS --arg name "$2" '[.[] | select(.name==$name) |
      {id,name,width,height,x,y,scale,transform,refreshRate,disabled,mirrorOf,currentFormat,make,model,serial}] |
      if length==1 then .[0] else empty end' <<< "$1"
}
special_matches() {
    local raw=$1 entry=$2 target observed kind anchor aid original
    original=$(jq -ce '.original' <<< "$entry") || return 1
    kind=$(jq -r '.special.kind' <<< "$entry")
    anchor=$(jq -r '.special.anchor' <<< "$entry")
    aid=$(jq -r '.special.anchorId' <<< "$entry")
    target=$(special_target "$raw" "$(jq -r .name <<< "$original")") || return 1
    jq -en --argjson o "$original" --argjson t "$target" --arg kind "$kind" --arg anchor "$anchor" --arg aid "$aid" '
      $t.name==$o.name and $t.id==$o.outputId and
      [($t.make//""),($t.model//""),($t.serial//"")]==$o.identity and
      (if $kind=="disable" then $t.disabled==true
       elif $kind=="mirror" then $t.disabled!=true and (($t.mirrorOf|tostring)==$aid or $t.mirrorOf==$anchor)
       else false end)' >/dev/null || return 1
    observed=$(jq -c '.special.observed // null' <<< "$entry")
    [[ $observed == null || $target == "$observed" ]]
}
apply_special() {
    local kind=$1 name=$2 anchor=${3:-} output command
    [[ $name =~ ^[A-Za-z0-9._:-]{1,64}$ ]] || return 1
    if [[ $kind == disable ]]; then
        command="hl.monitor({ output = \"$name\", disabled = true })"
    elif [[ $kind == mirror && $anchor =~ ^[A-Za-z0-9._:-]{1,64}$ && $anchor != "$name" ]]; then
        command="hl.monitor({ output = \"$name\", mirror = \"$anchor\" })"
    else return 1; fi
    output=$(timeout 4 hyprctl eval "$command") || return 1
    [[ $(printf '%s' "$output" | tr -d '\r\n') == ok ]]
}
# Build a proposed ordinary layout without trusting dimensions supplied by IPC
# for an output that is currently mirrored or disabled.
restored_layout_safe() {
    local raw=$1 original=$2 proposed
    proposed=$(jq -c --argjson o "$original" 'map(if .name==$o.name then
      .disabled=false | .mirrorOf="none" | .width=$o.width | .height=$o.height |
      .x=$o.x | .y=$o.y | .scale=$o.scale | .transform=$o.transform else . end) |
      map(select(.disabled!=true and ((.mirrorOf // "none")=="none" or (.mirrorOf // "")=="")))' <<< "$raw") || return 1
    placement_safe "$proposed" "$original"
}
# For a display managed outside Minimal, construct an explicit temporary
# extended rule using an advertised mode at the right edge. Never guess the
# previous rule: the original disabled/mirror state is the rollback target.
external_special_record() {
    local raw=$1 name=$2 original special observed target anchor base aid
    target=$(special_target "$raw" "$name") || return 1
    base=$(jq -er 'if .disabled==true then "disable" elif ((.mirrorOf // "none") != "none" and (.mirrorOf // "") != "") then "mirror" else empty end' <<< "$target") || return 1
    if [[ $base == mirror ]]; then
        anchor=$(jq -er --argjson t "$target" '[.[] | select(.disabled!=true and ((.id|tostring)==($t.mirrorOf|tostring) or .name==$t.mirrorOf)) | .name] | if length==1 then .[0] else empty end' <<< "$raw") || return 1
    else
        anchor=$(jq -er '[.[] | select(.disabled!=true and ((.mirrorOf // "none")=="none" or (.mirrorOf // "")==""))] | sort_by(.x + ((if (.transform==1 or .transform==3 or .transform==5 or .transform==7) then .height else .width end) / .scale)) | last | .name' <<< "$raw") || return 1
    fi
    [[ $anchor =~ ^[A-Za-z0-9._:-]{1,64}$ && $anchor != "$name" ]] || return 1
    aid=$(jq -er --arg anchor "$anchor" '.[] | select(.name==$anchor and .disabled!=true) | .id | select(type=="number" and .>=0 and floor==.)' <<< "$raw") || return 1
    original=$(jq -nce --argjson raw "$raw" --arg name "$name" '
      [$raw[] | select(.name==$name)] | select(length==1) | .[0] as $t |
      select(($t.id|type)=="number" and $t.id>=0 and ($t.id|floor)==$t.id) |
      [ $raw[] | select(.name!=$name and .disabled!=true and ((.mirrorOf // "none")=="none" or (.mirrorOf // "")=="")) |
        select((.x|type)=="number" and (.y|type)=="number" and (.width|type)=="number" and
          (.height|type)=="number" and (.scale|type)=="number" and .scale>0 and (.transform|type)=="number") |
        . + {right:(.x + ((if (.transform==1 or .transform==3 or .transform==5 or .transform==7) then .height else .width end)/.scale))} ] |
      select(length>0) | sort_by(.right) | last as $anchor |
      [ $t.availableModes[]? | select(type=="string" and test("^[0-9]{1,5}x[0-9]{1,5}@[0-9]{1,3}(\\.[0-9]{1,5})?Hz$")) |
        . as $mode | capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9]+(\\.[0-9]+)?)Hz$") |
        select((.w|tonumber)>0 and (.w|tonumber)<=32768 and (.h|tonumber)>0 and (.h|tonumber)<=32768 and (.r|tonumber)>0 and (.r|tonumber)<1000) |
        {mode:$mode,w:(.w|tonumber),h:(.h|tonumber),r:(.r|tonumber)} ] | first as $m |
      select($m!=null and ($anchor.right|floor)==$anchor.right and ($anchor.y|floor)==$anchor.y and
        ($anchor.right|fabs)<=100000 and ($anchor.y|fabs)<=100000) |
      {name:$name,outputId:$t.id,width:$m.w,height:$m.h,x:$anchor.right,y:$anchor.y,scale:1,transform:0,rate:$m.r,mode:$m.mode,
       identity:[($t.make//""),($t.model//""),($t.serial//"")],bitdepth:(if (($t.currentFormat//"")|contains("2101010")) then 10 else 8 end)}' ) || return 1
    restored_layout_safe "$raw" "$original" || return 1
    observed=$(special_target "$raw" "$name") || return 1
    special=$(jq -cn --arg kind "$base" --arg anchor "$anchor" --argjson id "$aid" --argjson observed "$observed" '{kind:$kind,anchor:$anchor,anchorId:$id,observed:$observed}') || return 1
    jq -cn --argjson original "$original" --argjson special "$special" '{original:$original,special:$special}'
}

# With two outputs on auto placement Hyprland can move the surviving
# display to (0,0) as it disables or mirrors the first. Translate the restore
# position by that same offset. Only accept this on the initial observation,
# with the same output, geometry and identity. Later edits remain protected.
rebased_preview() {
    local raw=$1 entry=$2 name=$3 current adjusted
    current=$(special_others "$raw" "$name") || return 1
    adjusted=$(jq -ce --argjson current "$current" '
      select((.kind=="special-disable" or .kind=="special-mirror") and .special.observed==null) |
      select((.others|length)==1 and .original.x==0 and .original.y==0) |
      .others[0] as $old |
      select($old.disabled!=true and ($old.x!=0 or $old.y!=0) and
             $current==[($old | .x=0 | .y=0)]) |
      .others=$current | .original.x = -$old.x | .original.y = -$old.y |
      .proposed=.original' <<< "$entry") || return 1
    special_matches "$raw" "$adjusted" || return 1
    restored_layout_safe "$raw" "$(jq -c .original <<< "$adjusted")" || return 1
    printf '%s\n' "$adjusted"
}

special_revert() {
    local entry raw original name others action base anchor check record temp observed expected_record
    entry=$(cat "$STATE") || return 1
    original=$(jq -ce '.original' <<< "$entry") || return 1
    name=$(jq -r .name <<< "$original")
    others=$(jq -cS .others <<< "$entry")
    action=$(jq -r .kind <<< "$entry")
    base=$(jq -r .special.kind <<< "$entry")
    anchor=$(jq -r .special.anchor <<< "$entry")
    raw=$(snapshot_all) || return 1
    if [[ $(special_others "$raw" "$name") != "$others" ]]; then
        # Recovery can run before the verifier has published the new origin.
        entry=$(rebased_preview "$raw" "$entry" "$name") || { rm -f -- "$STATE"; return 0; }
        original=$(jq -ce .original <<< "$entry") || return 1
    fi
    if [[ $action == special-restore ]]; then
        if same_snapshot "$raw" "$original"; then
            apply_special "$base" "$name" "$anchor" || return 1
            # The compositor may choose different mirror geometry on reapply.
            check=$(jq -c '.special.observed=null' <<< "$entry")
            for _ in 1 2 3 4 5; do
                raw=$(snapshot_all) || return 1
                if special_matches "$raw" "$check"; then
                    # Reapplying a mirror can produce different geometry. Keep
                    # the session record synchronized, but never overwrite an
                    # independently modified record.
                    record="$DIR/special-$name.json"
                    expected_record=$(jq -cS '{original,special}' <<< "$entry") || return 1
                    [[ -f $record && ! -L $record && -O $record ]] || return 1
                    [[ $(jq -cS . "$record") == "$expected_record" ]] || return 1
                    observed=$(special_target "$raw" "$name") || return 1
                    temp=$(mktemp "$DIR/special-save.XXXXXX") || return 1
                    jq -c --argjson observed "$observed" '.special.observed=$observed' "$record" > "$temp" || return 1
                    mv -f -- "$temp" "$record" || return 1
                    rm -f -- "$STATE"; return 0
                fi
                sleep 0.2
            done
            return 1
        fi
        # It never applied, or another actor changed it; do not overwrite.
        rm -f -- "$STATE"; return 0
    fi
    if special_matches "$raw" "$entry"; then
        restored_layout_safe "$raw" "$original" || return 1
        apply_rule "$original" clear-special || return 1
        for _ in 1 2 3 4 5; do
            raw=$(snapshot_all) || return 1
            if same_snapshot "$raw" "$original"; then rm -f -- "$STATE"; return 0; fi
            sleep 0.2
        done
        return 1
    fi
    # Never replay over an unplug, reconfiguration or a different monitor.
    rm -f -- "$STATE"
}

# Rebuild a session recovery record for a persisted special output. Validate
# saved values against live capabilities before allowing a later restore.
auto_record_special() {
    local raw=$1 item=$2 name profile base anchor target id anchor_id synthetic original proposed special observed record temp
    name=$(jq -er .name <<< "$item") || return 1
    profile=$(jq -ce .profile <<< "$item") || return 1
    base=$(jq -er .state <<< "$item") || return 1
    target=$(special_target "$raw" "$name") || return 1
    id=$(jq -er '.id | select(type=="number" and .>=0 and floor==.)' <<< "$target") || return 1
    if [[ $base == mirror ]]; then anchor=$(jq -er .anchor <<< "$item") || return 1
    else anchor=$(jq -er '[.[] | select(.disabled!=true and ((.mirrorOf//"none")=="none" or (.mirrorOf//"")==""))] | first | .name' <<< "$raw") || return 1; fi
    [[ $anchor =~ ^[A-Za-z0-9._:-]{1,64}$ && $anchor != "$name" ]] || return 1
    anchor_id=$(jq -er --arg anchor "$anchor" '.[] | select(.name==$anchor and .disabled!=true and ((.mirrorOf//"none")=="none" or (.mirrorOf//"")=="")) | .id | select(type=="number" and .>=0 and floor==.)' <<< "$raw") || return 1
    synthetic=$(jq -c --arg name "$name" --argjson p "$profile" 'map(if .name==$name then
       .disabled=false | .mirrorOf="none" | .width=$p.width | .height=$p.height |
       .x=$p.x | .y=$p.y | .scale=$p.scale | .transform=$p.transform | .refreshRate=$p.rate |
       .currentFormat=(if $p.bitdepth==10 then "XRGB2101010" else "XRGB8888" end) else . end)' <<< "$raw") || return 1
    original=$(extract "$name" "$synthetic") || return 1
    proposed=$(profile_proposal "$raw" "$original" "$profile") || return 1
    original=$(jq -c --argjson id "$id" '. + {outputId:$id}' <<< "$proposed") || return 1
    observed=$(special_target "$raw" "$name") || return 1
    special=$(jq -cn --arg kind "$base" --arg anchor "$anchor" --argjson id "$anchor_id" --argjson observed "$observed" '{kind:$kind,anchor:$anchor,anchorId:$id,observed:$observed}') || return 1
    record="$DIR/special-$name.json"
    [[ ! -L $record ]] || return 1
    if [[ -e $record ]]; then [[ -f $record && -O $record ]] || return 1; fi
    temp=$(mktemp "$DIR/special-save.XXXXXX") || return 1
    jq -cn --argjson original "$original" --argjson special "$special" '{original:$original,special:$special}' > "$temp" || return 1
    mv -f -- "$temp" "$record"
}

# Commit is journaled in STATE before either the recovery record or saved
# layout changes. This function is idempotent and may be retried by status or
# the watchdog after interruption; a confirmed change is never rolled back.
finish_committed() {
    local entry kind original proposed name others raw record expected existing temp automatic
    entry=$(cat "$STATE") || return 1
    [[ $(jq -r '.phase // ""' <<< "$entry") == committing ]] || return 1
    original=$(jq -ce '.original' <<< "$entry") || return 1
    proposed=$(proposed_state) || return 1
    name=$(jq -r '.name' <<< "$original")
    others=$(jq -cS '.others' <<< "$entry") || return 1
    kind=$(jq -r '.kind // "scale"' <<< "$entry")
    automatic=$(jq -r '.automatic // false' <<< "$entry")
    case "$kind" in
      special-disable|special-mirror|special-restore)
        raw=$(snapshot_all) || return 1
        if [[ $(special_others "$raw" "$name") != "$others" ]] || {
            if [[ $kind == special-restore ]]; then ! same_snapshot "$raw" "$original"; else ! special_matches "$raw" "$entry"; fi
        }; then
            rm -f -- "$STATE"; return 2
        fi
        record="$DIR/special-$name.json"
        [[ ! -L $record ]] || return 1
        expected=$(jq -cS '{original,special}' <<< "$entry") || return 1
        if [[ -e $record ]]; then
            [[ -f $record && -O $record ]] || return 1
            existing=$(jq -cS . "$record") || return 1
            [[ $existing == "$expected" ]] || return 1
        fi
        if [[ $kind == special-restore ]]; then
            rm -f -- "$record" || return 1
        elif [[ ! -e $record ]]; then
            temp=$(mktemp "$DIR/special-save.XXXXXX") || return 1
            printf '%s\n' "$expected" > "$temp" || return 1
            mv -f -- "$temp" "$record" || return 1
        fi ;;
      *)
        raw=$(snapshot) || return 1
        if [[ $(other_outputs "$name" "$raw") != "$others" ]] || ! same_snapshot "$raw" "$proposed"; then
            rm -f -- "$STATE"; return 2
        fi ;;
    esac
    if [[ $automatic != true ]]; then auto_save_kept "$raw" "$original" "$proposed" || return 1; fi
    rm -f -- "$STATE"
}

# Caller holds flock. Never replay a stale snapshot over an external edit.
revert_locked() {
    [[ -f $STATE && ! -L $STATE ]] || return 0
    if [[ $(jq -r '.phase // "preview"' "$STATE") == committing ]]; then
        finish_committed; return $?
    fi
    local original candidate raw others name kind
    kind=$(jq -r '.kind // "scale"' "$STATE") || return 1
    case "$kind" in special-disable|special-mirror|special-restore) special_revert; return $? ;; esac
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
          {state:"preview", token:.token, name:.original.name, kind:(.kind // "scale"), deadline:.deadline,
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
        if [[ $(jq -r '.phase // "preview"' "$STATE") == committing ]]; then
            finish_committed || fail 'Confirmed change could not be saved; retry status after correcting the display state.'
        fi
    fi
    if [[ -f $STATE && ! -L $STATE ]]; then
        deadline=$(jq -er '.deadline' "$STATE") || fail 'Display recovery state is invalid.'
        if (( $(date +%s) >= deadline )); then
            revert_locked || fail 'Automatic recovery failed; try Revert or reload your Hyprland configuration.'
        fi
    fi
    status_locked
    ;;
  auto-status|auto-enable|auto-disable|auto-probe)
    action=$1
    flock -x 9
    if [[ $action != auto-status && $action != auto-probe && -e $STATE ]]; then
        [[ $action == auto-disable && $(jq -r '.phase // "preview"' "$STATE") == committing ]] \
          || fail 'Finish the current preview first.'
    fi
    if [[ $action == auto-disable ]]; then
        # Allow disabling even if saved JSON is corrupt or too large. Still
        # enforce path ownership and never follow a symlink.
        open_profiles
        AUTO_FILE="$PROFILE_DIR/display-auto.json"
        [[ ! -L $AUTO_FILE ]] || fail 'Unsafe automatic display state.'
        if [[ -e $AUTO_FILE ]]; then [[ -f $AUTO_FILE && -O $AUTO_FILE ]] || fail 'Unsafe automatic display state.'; fi
        rm -f -- "$AUTO_FILE"
        flock -u 8; exec 8>&-
        if [[ -f $STATE && $(jq -r '.phase // "preview"' "$STATE") == committing ]]; then
            finish_committed || fail 'Automatic restore was disabled, but confirmation still needs recovery.'
        fi
        printf '{"enabled":false}\n'; exit 0
    fi
    open_auto
    case "$action" in
      auto-enable)
        raw=$(snapshot_all) || fail 'Could not inspect connected displays.'
        [[ ! -e $AUTO_FILE ]] || fail 'Automatic persistence is already enabled; disable it before replacing.'
        if [[ $(jq length <<< "$raw") == 1 ]]; then
            name=$(jq -er '.[0].name | select(type=="string" and test("^[A-Za-z0-9._:-]{1,64}$"))' <<< "$raw") || fail 'Invalid display name.'
            profile=$(extract "$name" "$raw") || fail 'Display is not active or its mode is unavailable.'
            strong_identity "$profile" || fail 'Automatic persistence requires monitor make, model and serial.'
            write_auto "$profile"
        else
            layout=$(auto_capture_layout "$raw") || fail 'Could not safely save this layout; displays need identifiable hardware and available modes.'
            auto_write_layout "$layout"
        fi ;;
      auto-probe)
        [[ -f $AUTO_FILE ]] || exit 0
        [[ $(jq -r .version "$AUTO_FILE") == 1 ]] || exit 0
        raw=$(snapshot_all) || fail 'Could not inspect displays.'
        jq -e 'type=="array" and length==1' <<< "$raw" >/dev/null || exit 0
        profile=$(jq -ce '.profile' "$AUTO_FILE") || exit 0
        strong_identity "$profile" || exit 0
        name=$(jq -er '.name | select(type=="string" and test("^[A-Za-z0-9._:-]{1,64}$"))' <<< "$profile") || exit 0
        original=$(extract "$name" "$raw") || fail 'Current display information is unavailable.'
        proposed=$(profile_proposal "$raw" "$original" "$profile") || exit 0
        same_snapshot "$raw" "$proposed" && exit 0
        printf '%s\n' "$name"; exit 0 ;;
    esac
    if [[ -f $AUTO_FILE ]]; then
        jq -c '{enabled:true,name:(if .version==1 then .profile.name else "saved display layouts" end)}' "$AUTO_FILE"
    else printf '{"enabled":false}\n'; fi
    ;;
  auto-next)
    flock -x 9
    [[ ! -e $STATE && ! -L $STATE ]] || fail 'A display preview is already in progress.'
    open_auto
    [[ -f $AUTO_FILE && $(jq -r .version "$AUTO_FILE") == 2 ]] || { printf '{"action":"done"}\n'; exit 0; }
    raw=$(snapshot_all) || fail 'Could not inspect displays.'
    layout=$(auto_find_layout "$raw") || { printf '{"action":"done"}\n'; exit 0; }
    revision=$(sha256sum "$AUTO_FILE" | cut -d' ' -f1)
    # Restore extended outputs first, then their modes and positions, then
    # mirror/disable outputs. Each step is separately guarded and confirmed.
    blocked=false
    for pass in restore profile special; do
        while IFS= read -r item; do
            name=$(jq -er '.name' <<< "$item") || fail 'Invalid saved output.'
            desired=$(jq -er '.state' <<< "$item") || fail 'Invalid saved output.'
            current=$(jq -ce --arg name "$name" '.[] | select(.name==$name)' <<< "$raw") || fail 'Display disconnected.'
            actual=$(jq -r 'if .disabled==true then "disable" elif ((.mirrorOf // "none")!="none" and (.mirrorOf // "")!="") then "mirror" else "extended" end' <<< "$current")
            anchor=$(jq -r '.anchor // ""' <<< "$item")
            if [[ $pass == restore && $actual != extended && $desired != "$actual" ]]; then
                jq -cn --arg name "$name" --arg revision "$revision" '{action:"preview-special-restore",name:$name,revision:$revision}'; exit 0
            elif [[ $pass == restore && $actual == mirror && $desired == mirror ]]; then
                target_id=$(jq -r '.mirrorOf|tostring' <<< "$current")
                match=$(jq -r --arg anchor "$anchor" --arg id "$target_id" 'any(.[]; .name==$anchor and .disabled!=true and ((.mirrorOf//"none")=="none" or (.mirrorOf//"")=="") and ((.id|tostring)==$id or .name==$id))' <<< "$raw")
                if [[ $match != true ]]; then
                    jq -cn --arg name "$name" --arg revision "$revision" '{action:"preview-special-restore",name:$name,revision:$revision}'; exit 0
                fi
                auto_record_special "$raw" "$item" || fail 'Saved mirrored display settings are invalid.'
            elif [[ $pass == restore && $actual == disable && $desired == disable ]]; then
                auto_record_special "$raw" "$item" || fail 'Saved disabled display settings are invalid.'
            elif [[ $pass == profile && $actual == extended ]]; then
                original=$(extract "$name" "$raw") || fail 'Current display mode is unavailable.'
                profile=$(jq -ce '.profile' <<< "$item") || fail 'Invalid saved display settings.'
                proposed=$(profile_proposal "$raw" "$original" "$profile") || fail 'Saved display mode or identity no longer matches.'
                if ! same_snapshot "$raw" "$proposed"; then
                    active=$(snapshot) || fail 'Could not inspect active displays.'
                    if jq -en --argjson o "$original" --argjson p "$proposed" '$o.x!=$p.x or $o.y!=$p.y' >/dev/null; then
                        if ! placement_safe "$active" "$proposed"; then blocked=true; continue; fi
                    elif ! geometry_safe "$active" "$original" "$proposed"; then
                        blocked=true; continue
                    fi
                    jq -cn --arg name "$name" --arg revision "$revision" '{action:"preview-auto",name:$name,revision:$revision}'; exit 0
                fi
            elif [[ $pass == special && $desired != extended && $actual == extended ]]; then
                [[ $desired != mirror || $anchor =~ ^[A-Za-z0-9._:-]{1,64}$ ]] || fail 'Invalid saved mirror target.'
                jq -cn --arg name "$name" --arg anchor "$anchor" --arg action "preview-$desired" --arg revision "$revision" \
                  '{action:$action,name:$name,anchor:$anchor,revision:$revision}'; exit 0
            fi
        done < <(jq -c '.outputs[]' <<< "$layout")
    done
    [[ $blocked != true ]] || fail 'Saved layout cannot be safely restored one display at a time.'
    printf '{"action":"done"}\n'
    ;;
  special-list)
    flock -x 9
    raw=$(snapshot_all) || fail 'Could not inspect all connected displays.'
    entries='[]'
    shopt -s nullglob
    for file in "$DIR"/special-*.json; do
        [[ -f $file && ! -L $file && -O $file ]] || continue
        entry=$(cat "$file")
        name=$(jq -er '.original.name | select(type=="string" and test("^[A-Za-z0-9._:-]{1,64}$"))' <<< "$entry" 2>/dev/null) || continue
        [[ $file == "$DIR/special-$name.json" ]] || continue
        special_matches "$raw" "$entry" || continue
        entries=$(jq -c --argjson entry "$entry" '. + [{name:$entry.original.name, kind:$entry.special.kind, anchor:$entry.special.anchor}]' <<< "$entries")
    done
    # Show external disabled/mirrored outputs too. Their enable preview uses an
    # advertised fallback mode; it does not alter personal configuration.
    external=$(jq -c '[.[] | select((.name|type)=="string" and (.name|test("^[A-Za-z0-9._:-]{1,64}$")) and
        (.disabled==true or ((.mirrorOf // "none")!="none" and (.mirrorOf // "")!=""))) |
      {name:.name, kind:(if .disabled==true then "disable" else "mirror" end),
       anchor:""}]' <<< "$raw") || fail 'Invalid monitor information.'
    entries=$(jq -cn --argjson known "$entries" --argjson external "$external" '$known + [$external[] | . as $e | select(any($known[]; .name==$e.name)|not)]')
    jq -cn --argjson entries "$entries" '{entries:$entries}'
    ;;
  preview-disable|preview-mirror|preview-special-restore)
    action=$1; name=${2:-}; anchor=${3:-}
    [[ $name =~ ^[A-Za-z0-9._:-]{1,64}$ ]] || fail 'Invalid display name.'
    if [[ $action == preview-mirror ]]; then
        [[ $anchor =~ ^[A-Za-z0-9._:-]{1,64}$ && $anchor != "$name" ]] || fail 'Invalid mirror reference.'
    fi
    flock -x 9
    [[ ! -e $STATE && ! -L $STATE ]] || fail 'A display preview is already in progress.'
    raw=$(snapshot_all) || fail 'Could not inspect all connected displays.'
    auto_request_check "$raw" || fail 'Saved display layout changed.'
    jq -e 'type=="array" and length>=2 and length<=16 and ([.[].name]|unique|length)==length' <<< "$raw" >/dev/null \
        || fail 'Display preview requires 2 to 16 uniquely named connected outputs.'
    record="$DIR/special-$name.json"
    [[ ! -L $record ]] || fail 'Unsafe display recovery record.'
    if [[ $action == preview-special-restore ]]; then
        if [[ -f $record && -O $record ]]; then
            saved=$(cat "$record")
            if ! special_matches "$raw" "$saved"; then saved=''; fi
        elif [[ ! -e $record ]]; then
            saved=''
        else fail 'Unsafe display recovery record.'; fi
        if [[ -z $saved ]]; then
            saved=$(external_special_record "$raw" "$name") || fail 'Could not safely construct an extended layout for this output.'
            temp=$(mktemp "$DIR/special-save.XXXXXX")
            printf '%s\n' "$saved" > "$temp"
            mv -f -- "$temp" "$record"
        fi
        special_matches "$raw" "$saved" || fail 'Display state changed; refresh and try again.'
        original=$(jq -ce '.original' <<< "$saved") || fail 'Invalid recovery record.'
        [[ $(jq -r .name <<< "$original") == "$name" ]] || fail 'Invalid recovery record.'
        # Check that the original mode is still advertised, and the restored
        # layout is connected and non-overlapping before making any change.
        jq -e --arg name "$name" --arg mode "$(jq -r .mode <<< "$original")" '
          any(.[]; .name==$name and any(.availableModes[]?; .==$mode))' <<< "$raw" >/dev/null \
          || fail 'The original mode is no longer available.'
        restored_layout_safe "$raw" "$original" || fail 'Restoring would overlap or disconnect displays.'
        special=$(jq -c '.special' <<< "$saved")
        kind='special-restore'
    else
        if [[ -e $record ]]; then
            [[ -f $record && -O $record && ! -L $record ]] || fail 'Unsafe display recovery record.'
            existing=$(cat "$record")
            special_matches "$raw" "$existing" && fail 'A recovery record already exists for this display.'
            rm -f -- "$record"
        fi
        original=$(extract "$name" "$raw") || fail 'Select an active extended display.'
        # A mirror source cannot be removed while other outputs depend on it.
        output_id=$(jq -er --arg name "$name" '.[] | select(.name==$name) | .id | select(type=="number" and .>=0 and floor==.)' <<< "$raw") \
          || fail 'Display ID is unavailable.'
        jq -e --arg name "$name" --arg id "$output_id" '
          all(.[]; .name==$name or .disabled==true or (((.mirrorOf // "none")|tostring)!=$id and (.mirrorOf // "")!=$name))' <<< "$raw" >/dev/null \
          || fail 'Stop mirroring dependent displays first.'
        remaining=$(jq -c --arg name "$name" '[.[] | select(.name!=$name and .disabled!=true and ((.mirrorOf // "none")=="none" or (.mirrorOf // "")==""))]' <<< "$raw")
        count=$(jq length <<< "$remaining")
        (( count >= 1 )) || fail 'The last active display cannot be disabled or mirrored.'
        if (( count > 1 )); then
            first=$(jq -c '.[0]' <<< "$remaining")
            placement_safe "$remaining" "$first" || fail 'Removing this display would disconnect the remaining layout.'
        fi
        output_id=$(jq -er --arg name "$name" '.[] | select(.name==$name) | .id | select(type=="number" and .>=0 and floor==.)' <<< "$raw") \
          || fail 'Display ID is unavailable.'
        original=$(jq -c --argjson id "$output_id" '. + {outputId:$id}' <<< "$original")
        restored_layout_safe "$raw" "$original" || fail 'The current display layout is not safe to recover.'
        [[ $action == preview-mirror ]] || anchor=$(jq -er '.[0].name' <<< "$remaining")
        [[ $anchor =~ ^[A-Za-z0-9._:-]{1,64}$ ]] || fail 'Invalid reference display.'
        anchor_id=$(jq -er --arg name "$anchor" '.[] | select(.name==$name and .disabled!=true and ((.mirrorOf // "none")=="none" or (.mirrorOf // "")=="")) | .id | select(type=="number" and .>=0 and floor==.)' <<< "$raw") \
          || fail 'Reference display ID is unavailable.'
        base=${action#preview-}; kind="special-$base"
        special=$(jq -cn --arg kind "$base" --arg anchor "$anchor" --argjson anchorId "$anchor_id" \
          '{kind:$kind,anchor:$anchor,anchorId:$anchorId,observed:null}')
    fi
    others=$(special_others "$raw" "$name") || fail 'Could not inspect neighboring displays.'
    token=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 20 || true)
    [[ ${#token} == 20 ]] || fail 'Could not arm display recovery.'
    deadline=$(( $(date +%s) + 20 ))
    temp=$(mktemp "$DIR/preview.XXXXXX")
    jq -cn --arg token "$token" --arg kind "$kind" --argjson deadline "$deadline" --argjson original "$original" \
      --argjson others "$others" --argjson special "$special" \
      '{token:$token,kind:$kind,deadline:$deadline,original:$original,proposed:$original,others:$others,special:$special}' > "$temp"
    mv -f -- "$temp" "$STATE"
    nohup setsid "$(readlink -f -- "$0")" watchdog "$token" </dev/null >/dev/null 2>&1 9>&- &
    ready=false
    for _ in {1..40}; do [[ -f $DIR/ready.$token ]] && { ready=true; break; }; sleep 0.05; done
    if [[ $ready != true ]]; then rm -f -- "$STATE"; fail 'Could not start display recovery; no change made.'; fi
    raw=$(snapshot_all) || { rm -f -- "$STATE"; fail 'Could not recheck displays.'; }
    entry=$(cat "$STATE")
    if [[ $(special_others "$raw" "$name") != "$others" ]] || ! restored_layout_safe "$raw" "$original"; then
        rm -f -- "$STATE"; fail 'Display layout changed; refresh and try again.'
    fi
    if [[ $kind == special-restore ]]; then
        special_matches "$raw" "$entry" || { rm -f -- "$STATE"; fail 'Display state changed; refresh and try again.'; }
        apply_rule "$original" clear-special || fail 'Hyprland rejected restoration; recovery remains armed.'
    else
        same_snapshot "$raw" "$original" || { rm -f -- "$STATE"; fail 'Display state changed; refresh and try again.'; }
        apply_special "${action#preview-}" "$name" "$anchor" || fail 'Hyprland rejected the preview; recovery remains armed.'
    fi
    verified=false
    for _ in 1 2 3 4 5; do
        raw=$(snapshot_all) || raw='[]'
        if [[ $(special_others "$raw" "$name") != "$others" ]]; then
            if adjusted=$(rebased_preview "$raw" "$entry" "$name"); then
                entry=$adjusted
                verified=true
                break
            fi
        elif {
            if [[ $kind == special-restore ]]; then same_snapshot "$raw" "$original"; else special_matches "$raw" "$entry"; fi
        }; then verified=true; break; fi
        (( $(date +%s) < deadline - 3 )) || break
        sleep 0.2
    done
    [[ $verified == true ]] || fail 'Display did not confirm the preview; recovery remains armed.'
    if [[ $kind != special-restore ]]; then
        observed=$(special_target "$raw" "$name") || fail 'Could not verify display; recovery remains armed.'
        temp=$(mktemp "$DIR/preview.XXXXXX")
        jq -c --argjson observed "$observed" '.special.observed=$observed' <<< "$entry" > "$temp"
        mv -f -- "$temp" "$STATE"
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
  preview|preview-mode|preview-transform|preview-place|preview-position|preview-profile|preview-auto)
    action=$1; name=${2:-}; target=${3:-}
    [[ $name =~ ^[A-Za-z0-9._:-]{1,64}$ ]] || fail 'Invalid display name.'
    if [[ $action == preview ]]; then
        case "$target" in 1|1.25|1.5|1.75|2) ;; *) fail 'Unsupported scale.' ;; esac
    elif [[ $action == preview-mode ]]; then
        [[ $target =~ ^[0-9]{1,5}x[0-9]{1,5}@[0-9]{1,3}([.][0-9]{1,5})?Hz$ ]] || fail 'Invalid display mode.'
    elif [[ $action == preview-transform ]]; then
        [[ $target =~ ^[0-7]$ ]] || fail 'Invalid display orientation.'
    elif [[ $action == preview-position ]]; then
        x=$target; y=${4:-}
        [[ $x =~ ^-?(0|[1-9][0-9]{0,5})$ && $y =~ ^-?(0|[1-9][0-9]{0,5})$ ]] || fail 'Invalid display coordinates.'
        (( x >= -100000 && x <= 100000 && y >= -100000 && y <= 100000 )) || fail 'Display coordinates are out of range.'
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
    elif [[ $action == preview-profile || $action == preview-auto ]]; then
        kind=profile
        if [[ $action == preview-auto ]]; then
            all=$(snapshot_all) || fail 'Could not inspect connected displays.'
            strong_identity "$original" || fail 'Display identity is incomplete.'
            auto_request_check "$all" || fail 'Saved display layout changed.'
            open_auto
            [[ -f $AUTO_FILE ]] || fail 'Automatic persistence is not enabled.'
            auto_version=$(jq -r .version "$AUTO_FILE")
            if [[ $auto_version == 2 ]]; then
                auto_layout=$(auto_find_layout "$all") || fail 'Connected displays do not match a saved layout.'
                profile=$(jq -ce --arg name "$name" '.outputs[] | select(.name==$name) | .profile' <<< "$auto_layout") || fail 'No saved extended display settings.'
            else
                jq -e 'type=="array" and length==1' <<< "$all" >/dev/null || fail 'Automatic restore requires exactly one connected display.'
                profile=$(jq -ce '.profile' "$AUTO_FILE") || fail 'Invalid automatic display state.'
            fi
        else
            open_profiles
            profile=$(read_profile "$name")
        fi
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
    elif [[ $action == preview-position ]]; then
        kind=position
        proposed=$(jq -c --argjson x "$x" --argjson y "$y" '.x=$x | .y=$y' <<< "$original")
        jq -en --argjson o "$original" --argjson p "$proposed" '$o.x != $p.x or $o.y != $p.y' >/dev/null \
          || fail 'This display is already in that position.'
    elif [[ $action == preview-place ]]; then
        kind=position
        proposed=$(placement_proposal "$raw" "$original" "$anchor" "$side" "$alignment") \
          || fail 'Reference display or its logical geometry is unavailable.'
        jq -en --argjson o "$original" --argjson p "$proposed" '$o.x != $p.x or $o.y != $p.y' >/dev/null \
          || fail 'This display is already in that position.'
    elif [[ $action == preview-transform ]]; then
        kind=transform
        # Rotation retains an existing flipped/unflipped state. This control
        # does not silently flip displays.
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
    if [[ $action == preview-auto ]]; then
        all=$(snapshot_all) || { rm -f -- "$STATE"; fail 'Could not recheck connected displays.'; }
        if [[ ${auto_version:-1} == 2 ]]; then
            auto_request_check "$all" || { rm -f -- "$STATE"; fail 'Saved layout changed.'; }
        else
            jq -e 'type=="array" and length==1' <<< "$all" >/dev/null || { rm -f -- "$STATE"; fail 'Display topology changed.'; }
        fi
        same_snapshot "$all" "$original" || { rm -f -- "$STATE"; fail 'Display state changed.'; }
    fi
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
    [[ ${2:-} =~ ^[A-Za-z0-9]{20}$ && $(jq -r '.token' "$STATE") == "$2" ]] || fail 'Preview changed; refusing confirmation.'
    [[ ${3:-} == '' || ${3:-} == --automatic ]] || fail 'Invalid confirmation option.'
    [[ $(jq -r '.phase // "preview"' "$STATE") == preview ]] || fail 'Confirmation is already being saved.'
    deadline=$(jq -er '.deadline' "$STATE")
    if (( $(date +%s) >= deadline )); then revert_locked || true; fail 'Preview expired; recovery was requested.'; fi
    original=$(jq -ce '.original' "$STATE"); proposed=$(proposed_state)
    name=$(jq -r '.name' <<< "$original"); others=$(jq -cS '.others' "$STATE")
    kind=$(jq -r '.kind // "scale"' "$STATE")
    case "$kind" in
      special-disable|special-mirror|special-restore)
        raw=$(snapshot_all) || fail 'Could not verify displays; recovery remains armed.'
        entry=$(cat "$STATE")
        [[ $(special_others "$raw" "$name") == "$others" ]] || fail 'Display layout changed; recovery remains armed.'
        if [[ $kind == special-restore ]]; then
            same_snapshot "$raw" "$original" || fail 'Display restoration was not confirmed.'
        else
            special_matches "$raw" "$entry" || fail 'Display state changed; recovery remains armed.'
        fi ;;
      *)
        raw=$(snapshot) || fail 'Could not verify the display; recovery remains armed.'
        [[ $(other_outputs "$name" "$raw") == "$others" ]] && same_snapshot "$raw" "$proposed" \
          || fail 'Display layout changed or the change was not applied; recovery remains armed.' ;;
    esac
    automatic=false; [[ ${3:-} == --automatic ]] && automatic=true
    temp=$(mktemp "$DIR/commit.XXXXXX")
    jq -c --argjson automatic "$automatic" '.phase="committing" | .automatic=$automatic' "$STATE" > "$temp"
    mv -f -- "$temp" "$STATE"
    finish_committed || fail 'Confirmation was recorded but could not be saved; retry after checking display state.'
    printf '{"state":"idle","message":"Display change kept."}\n'
    ;;
  revert)
    flock -x 9
    if [[ -n ${2:-} && -f $STATE && $(jq -r '.token' "$STATE") != "$2" ]]; then fail 'Preview changed; refusing recovery.'; fi
    revert_locked || fail 'Recovery failed; try Revert again or reload your Hyprland configuration.'
    printf '{"state":"idle","message":"Preview ended."}\n'
    ;;
  *) fail 'Usage: displayctl.sh status|preview OUTPUT SCALE|preview-mode OUTPUT MODE|preview-transform OUTPUT TRANSFORM|preview-place OUTPUT ANCHOR DIRECTION [start|center|end]|preview-position OUTPUT X Y|profile-get OUTPUT|profile-save OUTPUT|profile-delete OUTPUT|preview-profile OUTPUT|special-list|preview-disable OUTPUT|preview-mirror OUTPUT ANCHOR|preview-special-restore OUTPUT|auto-status|auto-enable|auto-disable|keep|revert' ;;
esac
