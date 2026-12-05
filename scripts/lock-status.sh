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

# Lucide is the shell's icon font; install.sh also installs it for fontconfig.
has_lucide() {
    command -v fc-list >/dev/null 2>&1 && fc-list lucide family 2>/dev/null | grep -q .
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
    T=$(jq -j '(.temperature|round|tostring) + (if .temperatureUnit == "fahrenheit" then "°F" else "°C" end)' "$CACHE" 2>/dev/null)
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
    jq -j '(if .temperatureUnit == "fahrenheit" then "°F" else "°C" end) as $unit
        | "H " + (.highTemperature|round|tostring) + $unit + "  L "
        + (.lowTemperature|round|tostring) + $unit + " · feels "
        + (.apparentTemperature|round|tostring) + $unit' "$CACHE" 2>/dev/null
    ;;
  wicon)
    # The shell's Lucide outline icons when the font is installed (install.sh
    # copies it to ~/.local/share/fonts/zenith); Nerd Font glyphs otherwise.
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
    CACHE="$STATE/zenith/weather.json"
    KIND=$(jq -r '(.weatherCode // -1) as $c | (.isDay != false and .isDay != 0) as $d
        | if $c == 0 then (if $d then "sun" else "moon" end)
          elif $c == 1 or $c == 2 then (if $d then "partly" else "partly-night" end)
          elif $c == 3 then "cloud"
          elif $c == 45 or $c == 48 then "fog"
          elif $c >= 51 and $c <= 57 then "drizzle"
          elif $c >= 61 and $c <= 67 then "rain"
          elif $c >= 80 and $c <= 82 then "pour"
          elif ($c >= 71 and $c <= 77) or $c == 85 or $c == 86 then "snow"
          elif $c >= 95 then "storm"
          else "cloud" end' "$CACHE" 2>/dev/null) || KIND=sun
    if has_lucide; then
      case "$KIND" in
        sun) G='' ;; moon) G='' ;; partly) G='' ;;
        partly-night) G='' ;; fog) G='' ;; drizzle) G='' ;;
        rain) G='' ;; pour) G='' ;; snow) G='' ;;
        storm) G='' ;; *) G='' ;;
      esac
      printf '<span font_family="lucide">%s </span>' "$G"
      exit 0
    fi
    case "$KIND" in
      sun) G='󰖙' ;; moon) G='󰖔' ;; partly) G='󰖕' ;;
      partly-night) G='󰼱' ;; fog) G='󰖑' ;; drizzle) G='󰼳' ;;
      rain) G='󰖗' ;; pour) G='󰖖' ;; snow) G='󰖘' ;;
      storm) G='󰖓' ;; *) G='󰖐' ;;
    esac
    # Pango markup, not bare text: the trailing space must survive hyprlock's
    # cmd-output trim so the icon's ink (wider than its advance) is not clipped.
    printf '<span>%s </span>' "$G"
    ;;
  tonight)
    # "Wind 9 km/h NE · tonight 14°C": the wind now and the overnight low
    # (hourly forecast, 19:00–07:00) from the Zenith weather cache.
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
    CACHE="$STATE/zenith/weather.json"
    [ -f "$CACHE" ] || exit 0
    jq -j '(if .temperatureUnit == "fahrenheit" then "°F" else "°C" end) as $unit
        | ((.tonightLowTemperature // .lowTemperature)) as $low
        | [ (if (.windSpeed|type) == "number"
             then "Wind " + (.windSpeed|round|tostring) + " km/h"
               + (if (.windDirection|type) == "string" and .windDirection != ""
                  then " " + .windDirection else "" end)
             else empty end),
            (if ($low|type) == "number"
             then "tonight " + ($low|round|tostring) + $unit else empty end) ]
        | join(" · ") | if length > 0 then (.[0:1] | ascii_upcase) + .[1:] else . end' "$CACHE" 2>/dev/null
    ;;
  sun)
    # Sunrise and sunset, with Lucide's sunrise/sunset icons when available.
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
    CACHE="$STATE/zenith/weather.json"
    [ -f "$CACHE" ] || exit 0
    RISE=$(jq -r '.sunrise // empty' "$CACHE" 2>/dev/null)
    SET=$(jq -r '.sunset // empty' "$CACHE" 2>/dev/null)
    case "$RISE" in [0-9]*:[0-9]*) ;; *) exit 0 ;; esac
    case "$SET" in [0-9]*:[0-9]*) ;; *) exit 0 ;; esac
    if has_lucide; then
      printf '<span font_family="lucide"></span>  %s     <span font_family="lucide"></span>  %s' "$RISE" "$SET"
    else
      printf 'Sunrise %s  ·  Sunset %s' "$RISE" "$SET"
    fi
    ;;
  hello)
    # One quiet line above the lock screen date: "Good evening, Anesu".
    HOUR=$(date +%H | sed 's/^0*//')
    [ -z "$HOUR" ] && HOUR=0
    if [ "$HOUR" -lt 5 ]; then MSG="Still up"
    elif [ "$HOUR" -lt 12 ]; then MSG="Good morning"
    elif [ "$HOUR" -lt 17 ]; then MSG="Good afternoon"
    elif [ "$HOUR" -lt 21 ]; then MSG="Good evening"
    else MSG="Good night"
    fi
    NAME=$(getent passwd "$USER" 2>/dev/null | cut -d: -f5 | cut -d, -f1 | cut -d' ' -f1)
    [ -n "$NAME" ] || NAME=$(printf '%s' "$USER" | awk '{ print toupper(substr($0,1,1)) substr($0,2) }')
    printf '%s, <span weight="semibold">%s</span>' "$MSG" "$(xml_escape "$NAME")"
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
      # The same accent and gentle lift apply to all four controls. Keep
      # the fixed hitboxes, and skip the lift when reduced motion is enabled.
      RISE=3072
      [ "${ZENITH_LOCK_REDUCED_MOTION:-false}" = true ] && RISE=0
      printf '<span foreground="%s" weight="bold" rise="%s"> %s </span>' \
        "$ACCENT" "$RISE" "$GLYPH"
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
    echo "Usage: lock-status.sh battery|wifi|weather|temp|condition|hilo|tonight|sun|wicon|hello|media|snapshot" >&2
    exit 1
    ;;
esac
