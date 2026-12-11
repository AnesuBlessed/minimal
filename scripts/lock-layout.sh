#!/bin/sh
# Fit Minimal's known lock layout to the smallest active logical screen.
# No configuration is edited in place; a caller can use the rendered copy.
set -eu
# The layout factor for the smallest active logical screen: 1 from 800x650
# up, never below 0.25, and an error for invalid monitor data. Shared by the
# `scale` and `env` modes.
SCALE_DEF='def lock_scale:
      if type != "array" then error("invalid monitors") else . end |
      [ .[] | select(.disabled != true) ] as $active |
      select(($active|length)>0 and ($active|length)<=32) |
      [ $active[] |
        select((.width|type)=="number" and (.height|type)=="number" and
          (.scale|type)=="number" and (.transform|type)=="number" and
          .width>0 and .height>0 and .width<=32768 and .height<=32768 and
          .scale>=0.25 and .scale<=8 and
          .transform>=0 and .transform<=7 and (.transform|floor)==.transform) |
        ((.transform==1 or .transform==3 or .transform==5 or .transform==7)) as $r |
        {w:((if $r then .height else .width end)/.scale),
         h:((if $r then .width else .height end)/.scale)} |
        [(.w/800),(.h/650),1] | min ] |
      select(length==($active|length)) | min | select(.>=0.25) | ((.*1000|floor)/1000);'
case "${1:-}" in
  upgrade)
    # Render the new bundled layout only if the installed V1 layout still
    # matches the old shipped file outside its wallpaper-managed palette.
    # Neither the installed file nor personal configs are ever overwritten.
    [ "$#" = 4 ] || exit 1
    input=$2; legacy=$3; replacement=$4
    for file in "$input" "$legacy" "$replacement"; do
      [ -f "$file" ] && [ ! -L "$file" ] || exit 1
    done
    [ -n "${HOME:-}" ] && [ "$HOME" != / ] || exit 1
    [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] || exit 1
    work=$(umask 077; mktemp -d "$XDG_RUNTIME_DIR/minimal-lock-upgrade.XXXXXXXX") || exit 1
    trap 'rm -rf -- "$work"' EXIT HUP INT TERM
    normalize() {
      awk '
        function literal_replace(s, from, to, out, p) {
          out=""; while ((p=index(s,from)) != 0) {
            out=out substr(s,1,p-1) to; s=substr(s,p+length(from))
          } return out s
        }
        /^# >>> (MINIMAL|ZENITH) PALETTE$/ { if (inside || begin++) exit 1; inside=1; next }
        /^# <<< (MINIMAL|ZENITH) PALETTE$/ { if (!inside || end++) exit 1; inside=0; next }
        !inside { print literal_replace($0, ENVIRON["HOME"], "$HOME") }
        END { if (inside || begin!=1 || end!=1) exit 1 }
      ' "$1"
    }
    normalize "$input" > "$work/installed" || exit 1
    normalize "$legacy" > "$work/legacy" || exit 1
    cmp -s "$work/installed" "$work/legacy" || exit 1
    # Copy the installed palette verbatim, but use the new template elsewhere.
    # V1 configs predate the rename; their ZENITH markers become MINIMAL.
    awk '
      function literal_replace(s, from, to, out, p) {
        out=""; while ((p=index(s,from)) != 0) {
          out=out substr(s,1,p-1) to; s=substr(s,p+length(from))
        } return out s
      }
      FNR==NR {
        if ($0 ~ /^# >>> (MINIMAL|ZENITH) PALETTE$/) { capture=1; $0="# >>> MINIMAL PALETTE" }
        if ($0 ~ /^# <<< (MINIMAL|ZENITH) PALETTE$/) { $0="# <<< MINIMAL PALETTE"; last=1 }
        if (capture) palette=palette $0 "\n"
        if (last) { capture=0; last=0 }
        next
      }
      $0 == "# >>> MINIMAL PALETTE" { printf "%s", palette; inside=1; next }
      $0 == "# <<< MINIMAL PALETTE" { inside=0; next }
      !inside { print literal_replace($0, "$HOME", ENVIRON["HOME"]) }
    ' "$input" "$replacement" ;;
  scale)
    command -v hyprctl >/dev/null && command -v jq >/dev/null && command -v timeout >/dev/null || exit 1
    monitors=$(timeout 2 hyprctl -j monitors all 2>/dev/null) || exit 1
    printf '%s\n' "$monitors" | jq -er "$SCALE_DEF lock_scale" ;;
  env)
    # Everything lock.sh needs before it starts hyprlock, from ONE jq run:
    # jq takes tens of milliseconds to start on a slow CPU, and this sits on
    # the lock's critical path. Prints "REDUCED CLOCK SCALE [ACCENT]"; any
    # unreadable or invalid input falls back to its default (false 24 1 and
    # no accent), so a broken settings file never blocks the lock.
    [ "$#" = 3 ] || exit 1
    settings=$2; palette=$3
    [ -f "$settings" ] && [ -r "$settings" ] || settings=/dev/null
    [ -f "$palette" ] && [ -r "$palette" ] || palette=/dev/null
    command -v jq >/dev/null || exit 1
    monitors=null
    if command -v hyprctl >/dev/null && command -v timeout >/dev/null; then
      monitors=$(timeout 2 hyprctl -j monitors all 2>/dev/null) || monitors=null
    fi
    jq -rn --arg monitors "$monitors" --rawfile settings "$settings" \
        --rawfile palette "$palette" "$SCALE_DEF"'
      (try ($settings | fromjson) catch {}) as $s |
      (try ($palette | fromjson) catch {}) as $p |
      (try ($s.appearance.reducedMotion == true) catch false) as $reduced |
      (try (if $s.appearance.use24HourClock == false then 12 else 24 end)
        catch 24) as $clock |
      ([try ($monitors | fromjson | lock_scale) catch empty] | .[0] // 1) as $scale |
      ([try ((if $p.mode == "light" then "light" else "dark" end) as $g
          | $p[$g].primary
          | select(type == "string" and test("^#[0-9a-fA-F]{6}$")))
        catch empty] | .[0] // "") as $accent |
      "\($reduced) \($clock) \($scale) \($accent)"' ;;
  render)
    [ "$#" = 3 ] || [ "$#" = 4 ] || exit 1
    factor=$2; input=$3; reduced=${4:-false}
    [ "$reduced" = true ] || [ "$reduced" = false ] || exit 1
    [ -f "$input" ] && [ ! -L "$input" ] || exit 1
    # Configs written before the rename carry the old ZENITH- marker.
    grep -Eq '^# (MINIMAL|ZENITH)-RESPONSIVE-LAYOUT-V[12]$' "$input" || exit 1
    # A sourced config can resolve relative paths differently in a temp file.
    if grep -Eq '^[[:space:]]*source[[:space:]]*=' "$input"; then exit 1; fi
    awk -v factor="$factor" -v reduced="$reduced" '
      BEGIN { if (factor !~ /^(0\.[0-9]+|1(\.0+)?)$/ || factor < 0.25 || factor > 1) exit 1; widget=0; animations=0 }
      function round(v) { return int(v + (v < 0 ? -0.5 : 0.5)) }
      function scaled(v, min) { v=round(v*factor); return v < min ? min : v }
      /^[[:space:]]*animations[[:space:]]*\{/ { animations=1 }
      animations && reduced=="true" && /^[[:space:]]*enabled[[:space:]]*=/ { print "  enabled = false"; next }
      animations && /^[[:space:]]*\}/ { animations=0 }
      /^[[:space:]]*(label|shape|image|input-field)[[:space:]]*\{/ { widget=1 }
      widget && /^[[:space:]]*(position|size)[[:space:]]*=/ {
        line=$0; sub(/^[[:space:]]*/, "", line); split(line, pair, "="); key=pair[1]; gsub(/[[:space:]]/, "", key)
        value=pair[2]; gsub(/[[:space:]]/, "", value); n=split(value, a, ",")
        if ((n != 1 && n != 2) || (key=="position" && n!=2)) exit 2
        for (i=1;i<=n;i++) if (a[i] !~ /^-?[0-9]+$/) exit 2
        min=(key=="size" ? 1 : -100000)
        result=scaled(a[1]+0,min); if (n==2) result=result ", " scaled(a[2]+0,min)
        print "  " key " = " result; next
      }
      widget && /^[[:space:]]*(font_size|rounding|border_size|outline_thickness)[[:space:]]*=/ {
        line=$0; sub(/^[[:space:]]*/, "", line); split(line, pair, "="); key=pair[1]; gsub(/[[:space:]]/, "", key)
        value=pair[2]; gsub(/[[:space:]]/, "", value); if (value !~ /^-?[0-9]+$/) exit 2
        v=value+0
        if (v>0) v=scaled(v, key=="font_size" ? 7 : 1)
        print "  " key " = " v; next
      }
      { print }
      widget && /^[[:space:]]*\}/ { widget=0 }
    ' "$input" ;;
  *) echo 'usage: lock-layout.sh scale | render SCALE CONFIG [true|false] | upgrade CONFIG LEGACY REPLACEMENT' >&2; exit 1 ;;
esac
