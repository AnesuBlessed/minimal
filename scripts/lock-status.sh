#!/bin/sh
# lock-status.sh — Dynamic widget data for Zenith lock screen
#
# The individual commands feed hyprlock's cmd[update:] labels. `snapshot`
# writes the same strings into a small QML object that the SDDM greeter loads,
# so the login screen and the lock screen show the same status widgets.
# Output is plain text (or Pango markup for the two-tone clock/chips) so every
# label can use Noto Sans with JetBrainsMono Nerd Font glyphs.

SNAPSHOT_FILE="/var/lib/zenith/lock-status.qml"

qml_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

xml_escape() {
    printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

case "$1" in
  battery)
    # Try upower first, fall back to sysfs
    LEVEL=$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null || \
            cat /sys/class/power_supply/BAT1/capacity 2>/dev/null)
    STATUS=$(cat /sys/class/power_supply/BAT0/status 2>/dev/null || \
             cat /sys/class/power_supply/BAT1/status 2>/dev/null)
    [ -z "$LEVEL" ] && exit 0
    if [ "$STATUS" = "Charging" ]; then
      printf '%s%% charging' "$LEVEL"
    else
      printf '%s%%' "$LEVEL"
    fi
    ;;
  wifi)
    # NetworkManager first (iwgetid needs wireless-tools that many systems lack)
    SSID=$(nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1=="yes"{print $2; exit}')
    [ -z "$SSID" ] && SSID=$(iwgetid -r 2>/dev/null)
    if [ -n "$SSID" ]; then
      STRENGTH=$(nmcli -t -f IN-SSID,SIGNAL dev wifi 2>/dev/null | awk -F: '{if($2>max)max=$2}END{print max}')
      [ -z "$STRENGTH" ] && STRENGTH=$(awk 'NR==3{print int($3*100/70)}' /proc/net/wireless 2>/dev/null)
      if [ "${STRENGTH:-0}" -ge 75 ]; then QUALITY=excellent
      elif [ "${STRENGTH:-0}" -ge 50 ]; then QUALITY=good
      elif [ "${STRENGTH:-0}" -ge 25 ]; then QUALITY=okay
      else QUALITY=weak
      fi
      printf 'WiFi %s (%s)' "$SSID" "$QUALITY"
    else
      printf 'No WiFi'
    fi
    ;;
  weather)
    CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/zenith/weather"
    if [ -f "$CACHE" ] && [ "$(find "$CACHE" -mmin -60 2>/dev/null)" ]; then
      cat "$CACHE"
    else
      # Fetch from wttr.in (temp + condition, no icon glyph)
      DATA=$(curl -sf --max-time 4 "wttr.in/?format=%t+%C" 2>/dev/null)
      if [ -n "$DATA" ]; then
        mkdir -p "$(dirname "$CACHE")"
        printf '%s' "$DATA" > "$CACHE"
        printf '%s' "$DATA"
      fi
    fi
    ;;
  temp)
    # Prefer the same Open-Meteo snapshot the icon and hi/lo use, so the
    # four weather widgets can never disagree. wttr.in is the fallback.
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
    CACHE="$STATE/zenith/weather.json"
    T=$(jq -j '(.temperature|round|tostring) + "°C"' "$CACHE" 2>/dev/null)
    if [ -z "$T" ]; then
      T=$("$0" weather | awk '{print $1}' | sed 's/^+//')
    fi
    [ -n "$T" ] && printf '<span weight="bold">%s</span>' "$T"
    ;;
  condition)
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
    CACHE="$STATE/zenith/weather.json"
    C=$(jq -j '.condition // empty' "$CACHE" 2>/dev/null)
    [ -z "$C" ] && C=$("$0" weather | cut -d' ' -f2-)
    printf '%s' "$C"
    ;;
  hilo)
    # H/L/feels from the Zenith weather cache (Open-Meteo via WeatherService)
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
    CACHE="$STATE/zenith/weather.json"
    [ -f "$CACHE" ] || exit 0
    # -j: no trailing newline. A newline makes hyprlock render a second,
    # empty text line, which collides with the condition line above.
    jq -j '"H " + (.highTemperature|round|tostring) + "°C  L "
        + (.lowTemperature|round|tostring) + "°C · feels "
        + (.apparentTemperature|round|tostring) + "°C"' "$CACHE" 2>/dev/null
    ;;
  wicon)
    # Nerd-font weather glyph stored in the Zenith weather cache
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
    CACHE="$STATE/zenith/weather.json"
    # Pango markup, not bare text: the trailing space must survive hyprlock's
    # cmd-output trim so the icon's ink (wider than its advance) is not clipped.
    if [ -f "$CACHE" ]; then
      printf '<span>%s </span>' "$(jq -j '.icon' "$CACHE" 2>/dev/null)"
    else
      printf '<span>󰖙 </span>'
    fi
    ;;
  ssid)
    SSID=$(nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1=="yes"{print $2; exit}')
    [ -z "$SSID" ] && SSID=$(iwgetid -r 2>/dev/null)
    if [ -n "$SSID" ]; then
      # The chip is monospace, so 12 characters is exactly 139px at 11pt and
      # cannot overflow the 160px pill. Non-ASCII bytes become "?" so a
      # double-width CJK or emoji run cannot break that guarantee either.
      NAME=$(printf '%s' "$SSID" | LC_ALL=C tr -c '[:print:]' '?' \
        | LC_ALL=C tr -d '\n' | cut -c1-12)
    else
      NAME=offline
    fi
    printf '<span font_family="JetBrainsMono Nerd Font"> %s </span> <span font_family="JetBrainsMono Nerd Font">%s</span>' \
      "󰖩" "$(xml_escape "$NAME")"
    ;;
  bt)
    if command -v bluetoothctl >/dev/null 2>&1         && bluetoothctl show 2>/dev/null | grep -q 'Powered: yes'; then
      GLYPH=󰂯; STATE='Bluetooth on'
    else
      GLYPH=󰂲; STATE='Bluetooth off'
    fi
    printf '<span font_family="JetBrainsMono Nerd Font"> %s </span> <span font_family="JetBrainsMono Nerd Font">%s</span>' \
      "$GLYPH" "$STATE"
    ;;
  power)
    # $2 is the power-tab index. lock-hover.sh publishes the index the
    # pointer is over; hyprlock 0.9.7 has no onhover colour, so the labels
    # poll this and mark the hovered glyph with the palette's warning tone.
    case "$2" in
      1) GLYPH=󰗽 ;;
      2) GLYPH=󰐥 ;;
      3) GLYPH=󰖔 ;;
      4) GLYPH=󰜉 ;;
      *) exit 0 ;;
    esac
    HOVER="${XDG_RUNTIME_DIR:-/tmp}/zenith-lock-hover"
    # Builtin read, no fork: these labels run ~7x/second per icon.
    CUR=
    [ -r "$HOVER" ] && read -r CUR < "$HOVER" 2>/dev/null
    if [ "$CUR" = "$2" ]; then
      STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
      PALETTE="$STATE/zenith/palette.json"
      MODE=$(jq -r '.mode // "dark"' "$PALETTE" 2>/dev/null)
      [ "$MODE" = "light" ] || MODE=dark
      # `warning` rather than `primary`: the monochrome scheme's primary
      # (#d5d2cd) is indistinguishable from onSurface (#eeeded), so a primary
      # hover would dim the icon instead of highlighting it. The fallback is
      # only for a missing/broken palette.
      ACCENT=$(jq -r --arg g "$MODE" '.[$g].warning // empty' "$PALETTE" 2>/dev/null)
      [ -n "$ACCENT" ] || ACCENT="#f4c46b"
      # Bold + a 2px lift adds motion without changing the glyph's advance,
      # so the 54px hitbox used by lock-hover.sh stays valid.
      printf '<span foreground="%s" weight="bold" rise="2048"> %s </span>' \
        "$ACCENT" "$GLYPH"
    else
      printf '<span> %s </span>' "$GLYPH"
    fi
    ;;
  greeting)
    # Strip leading zeros so "08" doesn't trip POSIX test (octal) on /bin/sh.
    HOUR=$(date +%H | sed 's/^0*//')
    [ -z "$HOUR" ] && HOUR=0
    if [ "$HOUR" -ge 22 ] || [ "$HOUR" -lt 4 ]; then
      MSG="Burning the midnight oil"
    elif [ "$HOUR" -ge 4 ] && [ "$HOUR" -lt 6 ]; then
      MSG="Early bird"
    elif [ "$HOUR" -ge 6 ] && [ "$HOUR" -lt 12 ]; then
      MSG="Good morning"
    elif [ "$HOUR" -ge 12 ] && [ "$HOUR" -lt 14 ]; then
      MSG="Good day"
    elif [ "$HOUR" -ge 14 ] && [ "$HOUR" -lt 17 ]; then
      MSG="Good afternoon"
    elif [ "$HOUR" -ge 17 ] && [ "$HOUR" -lt 20 ]; then
      MSG="Good evening"
    else
      MSG="Good night"
    fi
    printf '<span font_family="JetBrainsMono Nerd Font">󰌾</span> <span font_family="Noto Sans">%s, %s</span>' \
      "$MSG" "$(xml_escape "$USER")"
    ;;
  media)
    # Requires playerctl
    command -v playerctl >/dev/null 2>&1 || exit 0
    STATUS=$(playerctl status 2>/dev/null)
    [ "$STATUS" = "Playing" ] || [ "$STATUS" = "Paused" ] || exit 0
    ARTIST=$(playerctl metadata artist 2>/dev/null | cut -c1-24)
    TITLE=$(playerctl metadata title 2>/dev/null | cut -c1-28)
    [ -z "$ARTIST" ] || [ -z "$TITLE" ] && exit 0
    printf '%s — %s' "$ARTIST" "$TITLE"
    ;;
  snapshot)
    # Best-effort mirror for the SDDM greeter. The directory is created and
    # owned by install.sh; failure here must never prevent locking.
    [ -d "$(dirname "$SNAPSHOT_FILE")" ] || exit 0
    WEATHER=$("$0" weather 2>/dev/null)
    WIFI=$("$0" wifi 2>/dev/null)
    BATTERY=$("$0" battery 2>/dev/null)
    MEDIA=$("$0" media 2>/dev/null)
    TMP="${SNAPSHOT_FILE}.tmp.$$"
    {
      printf 'import QtQml\n\n'
      printf 'QtObject {\n'
      printf '  readonly property string weather: "%s"\n' "$(qml_escape "$WEATHER")"
      printf '  readonly property string wifi: "%s"\n' "$(qml_escape "$WIFI")"
      printf '  readonly property string battery: "%s"\n' "$(qml_escape "$BATTERY")"
      printf '  readonly property string media: "%s"\n' "$(qml_escape "$MEDIA")"
      printf '}\n'
    } > "$TMP" 2>/dev/null && mv -f "$TMP" "$SNAPSHOT_FILE" 2>/dev/null || {
      rm -f "$TMP" 2>/dev/null || true
      exit 0
    }
    ;;
  *)
    echo "Usage: lock-status.sh battery|wifi|weather|media|snapshot" >&2
    exit 1
    ;;
esac
