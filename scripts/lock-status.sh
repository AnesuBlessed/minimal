#!/bin/sh
# lock-status.sh — Dynamic widget data for Minimal lock screen
#
# The individual commands feed hyprlock's cmd[update:] labels. `snapshot`
# writes the same strings into a small QML object that the SDDM greeter loads,
# so the login screen and the lock screen show the same status widgets.
# Output is plain text (or Pango markup for the two-tone clock/chips) so every
# label can use Noto Sans with JetBrainsMono Nerd Font glyphs.

SNAPSHOT_FILE="/var/lib/minimal/lock-status.qml"

qml_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

xml_escape() {
    printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

# The greeting line for this moment, with "{name}" still in it: the same
# lines and the same choice as services/Greetings.js (the power menu), so the
# lock and the power menu agree; tests/shell-tests.sh compares the two. One
# line per part of the day, chosen by the date: it holds still for the whole
# morning and is a different one tomorrow. Sets G_LINE; one fork (date).
# The lines hold no markup characters, so they need no escaping.
greeting_line() {
  # shellcheck disable=SC2046 # the date fields split into $1..$4 on purpose
  set -- $(date '+%H %j %u %m%d')
  G_HOUR=${1#0}; G_DAY=$2; G_WEEKDAY=${3:-1}; G_MD=${4:-0000}
  case $G_HOUR in ''|*[!0-9]*) G_HOUR=0 ;; esac
  while [ "${G_DAY#0}" != "$G_DAY" ]; do G_DAY=${G_DAY#0}; done
  case $G_DAY in ''|*[!0-9]*) G_DAY=1 ;; esac
  if [ "$G_HOUR" -lt 5 ]; then G_PART=0
  elif [ "$G_HOUR" -lt 12 ]; then G_PART=1
  elif [ "$G_HOUR" -lt 17 ]; then G_PART=2
  elif [ "$G_HOUR" -lt 21 ]; then G_PART=3
  else G_PART=4
  fi
  case $G_MD in
    0101) G_LINE='Happy New Year, {name}'; return ;;
    1225) G_LINE='Merry Christmas, {name}'; return ;;
    1231) [ "$G_PART" -ge 3 ] && { G_LINE='Last night of the year, {name}'; return; } ;;
  esac
  case $G_PART in
    0) G_POOL='Still up, {name}
Burning the midnight oil, {name}
The night is yours, {name}
Quiet hours, {name}
Night owl mode, {name}
The stars are out, {name}
Just you and the moon, {name}
Don'"'"'t forget to sleep, {name}
The world'"'"'s asleep, {name}' ;;
    1) G_POOL='Good morning, {name}
Rise and shine, {name}
Up with the sun, {name}
A fresh page, {name}
Coffee first, {name}
The day is young, {name}
Make it a good one, {name}
Top of the morning, {name}
Bright and early, {name}
Morning light suits you, {name}' ;;
    2) G_POOL='Good afternoon, {name}
Keep it rolling, {name}
Halfway there, {name}
Steady does it, {name}
Hope the day is kind, {name}
Time for a stretch, {name}
Still going strong, {name}
Stay in the flow, {name}
A good time for tea, {name}' ;;
    3) G_POOL='Good evening, {name}
Winding down, {name}
Golden hour, {name}
Slow it down, {name}
Well played today, {name}
Lights low, {name}
Easy evening, {name}
The day is done, {name}
Time to unwind, {name}' ;;
    *) G_POOL='Good night, {name}
Sweet dreams soon, {name}
Time to rest, {name}
Moonlit hours, {name}
Almost bedtime, {name}
A calm night, {name}
Rest easy, {name}
Tomorrow can wait, {name}
Stars on, screens off, {name}' ;;
  esac
  # A few lines join on particular weekdays (1 = Monday).
  case $G_WEEKDAY.$G_PART in
    1.1) G_POOL="$G_POOL
Fresh week, {name}
New week, clean slate, {name}" ;;
    5.2|5.3) G_POOL="$G_POOL
Happy Friday, {name}
The weekend is close, {name}" ;;
    6.1|7.1) G_POOL="$G_POOL
Slow weekend morning, {name}
Happy weekend, {name}" ;;
    7.3) G_POOL="$G_POOL
Sunday wind-down, {name}" ;;
  esac
  G_OLDIFS=$IFS
  IFS='
'
  set -f
  # shellcheck disable=SC2086 # split the pool into lines on purpose
  set -- $G_POOL
  set +f
  IFS=$G_OLDIFS
  G_INDEX=$(( (G_DAY + 7 * G_PART) % $# + 1 ))
  eval "G_LINE=\${$G_INDEX}"
}

# The wallpaper accent, as used by the lock screen's day number. Sets ACCENT.
accent() {
    # lock.sh reads the palette once per lock and exports the accent; the
    # captions that use it poll several times a second.
    case ${MINIMAL_LOCK_ACCENT:-} in
      \#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
        ACCENT=$MINIMAL_LOCK_ACCENT; return ;;
    esac
    PALETTE="${XDG_STATE_HOME:-$HOME/.local/state}/minimal/palette.json"
    ACCENT=$(jq -r '(.mode // "dark") as $m
      | (if $m == "light" then "light" else "dark" end) as $g
      | .[$g].primary // empty' "$PALETTE" 2>/dev/null)
    case $ACCENT in
      \#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
      *) ACCENT="#a5d8c8" ;;
    esac
}

# Whether the Lucide icon font is available, without forking: hyprlock runs
# every label command in turn on one thread before its first frame, so a
# fontconfig query here delayed the lock. lock.sh works the answer out once
# per lock and exports it; without it (hyprlock started directly) the
# installer's font path is the hint. Lucide is the shell's icon font and
# install.sh installs it for fontconfig.
lucide_installed() {
    case ${MINIMAL_LOCK_LUCIDE:-} in
        true) return 0 ;;
        false) return 1 ;;
    esac
    [ -f "${XDG_DATA_HOME:-$HOME/.local/share}/fonts/minimal/lucide.ttf" ]
}

# Caps Lock state from the keyboard LEDs, using builtins only.
# MINIMAL_LEDS_DIR is a test hook.
caps_on() {
    for f in "${MINIMAL_LEDS_DIR:-/sys/class/leds}"/*::capslock/brightness; do
        [ -r "$f" ] || continue
        v=0
        read -r v < "$f" 2>/dev/null
        [ "${v:-0}" != 0 ] && return 0
    done
    return 1
}

# Every weather label from ONE jq pass. hyprlock runs its label commands one
# after another before the first frame, and jq costs tens of milliseconds on
# a slow CPU, so five separate passes delayed every lock. The result is cached
# in the private runtime directory until weather.json changes (or another
# weather file is asked for). Sets W_TEMP W_COND W_KIND W_RISE W_SET
# W_TONIGHT; fails when there is no weather file.
weather_fields() {
    W_SRC="${XDG_STATE_HOME:-$HOME/.local/state}/minimal/weather.json"
    [ -f "$W_SRC" ] || return 1
    W_CACHE=
    if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && [ ! -L "$XDG_RUNTIME_DIR" ]; then
        W_CACHE="$XDG_RUNTIME_DIR/minimal-lock-weather"
        if [ -s "$W_CACHE" ] && [ "$W_CACHE" -nt "$W_SRC" ]; then
            {
                read -r W_FOR; read -r W_TEMP; read -r W_COND; read -r W_KIND
                read -r W_RISE; read -r W_SET; read -r W_TONIGHT
            } < "$W_CACHE"
            [ "$W_FOR" = "$W_SRC" ] && return 0
        fi
    fi
    W_LINES=$(jq -r '
        (if .temperatureUnit == "fahrenheit" then "°F" else "°C" end) as $unit
        | (try ((.temperature|round|tostring) + $unit) catch ""),
          (try (.condition // "" | tostring) catch ""),
          (try ((.weatherCode // -1) as $c | (.isDay != false and .isDay != 0) as $d
            | if $c == 0 then (if $d then "sun" else "moon" end)
              elif $c == 1 or $c == 2 then (if $d then "partly" else "partly-night" end)
              elif $c == 3 then "cloud"
              elif $c == 45 or $c == 48 then "fog"
              elif $c >= 51 and $c <= 57 then "drizzle"
              elif $c >= 61 and $c <= 67 then "rain"
              elif $c >= 80 and $c <= 82 then "pour"
              elif ($c >= 71 and $c <= 77) or $c == 85 or $c == 86 then "snow"
              elif $c >= 95 then "storm"
              else "cloud" end) catch "cloud"),
          (try (.sunrise // "" | tostring) catch ""),
          (try (.sunset // "" | tostring) catch ""),
          (try (((.tonightLowTemperature // .lowTemperature)) as $low
            | [ (if (.windSpeed|type) == "number"
                 then "Wind " + (.windSpeed|round|tostring) + " km/h"
                   + (if (.windDirection|type) == "string" and .windDirection != ""
                      then " " + .windDirection else "" end)
                 else empty end),
                (if ($low|type) == "number"
                 then "tonight " + ($low|round|tostring) + $unit else empty end) ]
            | join(" · ") | if length > 0 then (.[0:1] | ascii_upcase) + .[1:] else . end)
            catch "")
        | gsub("[\\n\\r]"; " ")' "$W_SRC" 2>/dev/null) || return 1
    {
        read -r W_TEMP; read -r W_COND; read -r W_KIND
        read -r W_RISE; read -r W_SET; read -r W_TONIGHT
    } <<EOF
$W_LINES
EOF
    if [ -n "$W_CACHE" ]; then
        W_TMP="$W_CACHE.$$"
        if printf '%s\n%s\n' "$W_SRC" "$W_LINES" > "$W_TMP" 2>/dev/null; then
            mv -f -- "$W_TMP" "$W_CACHE" 2>/dev/null || rm -f -- "$W_TMP"
        fi
    fi
    return 0
}

case "$1" in
  battery)
    # Kernel battery (sysfs); prints nothing on a desktop.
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
    # Cache only. hyprlock runs label commands synchronously, so a network
    # fetch here (the old wttr.in curl, up to 4 s) stalled the lock frame
    # whenever weather.json was missing. A fresh legacy wttr.in snapshot is
    # still shown; otherwise the label stays blank until the shell's
    # WeatherService writes weather.json.
    CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/minimal/weather"
    if [ -f "$CACHE" ] && [ "$(find "$CACHE" -mmin -60 2>/dev/null)" ]; then
      cat "$CACHE"
    fi
    ;;
  temp)
    # The same Open-Meteo snapshot as the icon and the other weather lines,
    # so the widgets can never disagree. A cached wttr.in line is the fallback.
    T=
    weather_fields && T=$W_TEMP
    if [ -z "$T" ]; then
      T=$("$0" weather | awk '{print $1}' | sed 's/^+//')
    fi
    if [ -n "$T" ]; then printf '<span weight="bold">%s</span>' "$T"; fi
    ;;
  condition)
    C=
    weather_fields && C=$W_COND
    [ -z "$C" ] && C=$("$0" weather | cut -d' ' -f2-)
    printf '%s' "$C"
    ;;
  hilo)
    # H/L/feels from the Minimal weather cache (Open-Meteo via WeatherService)
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
    CACHE="$STATE/minimal/weather.json"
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
    # copies it to ~/.local/share/fonts/minimal); Nerd Font glyphs otherwise.
    KIND=sun
    weather_fields && KIND=$W_KIND
    if lucide_installed; then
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
    # (hourly forecast, 19:00–07:00) from the Minimal weather cache.
    weather_fields || exit 0
    printf '%s' "$W_TONIGHT"
    ;;
  sun)
    # Sunrise and sunset, with Lucide's sunrise/sunset icons when available.
    weather_fields || exit 0
    RISE=$W_RISE SET=$W_SET
    case "$RISE" in [0-9]*:[0-9]*) ;; *) exit 0 ;; esac
    case "$SET" in [0-9]*:[0-9]*) ;; *) exit 0 ;; esac
    if lucide_installed; then
      printf '<span font_family="lucide"></span>  %s     <span font_family="lucide"></span>  %s' "$RISE" "$SET"
    else
      printf 'Sunrise %s  ·  Sunset %s' "$RISE" "$SET"
    fi
    ;;
  hello)
    # One quiet line above the lock screen date: "Golden hour, Anesu", from
    # the pool above (the power menu shows the same line).
    # Two forks (date, getent): this runs before the lock's first frame.
    greeting_line
    MSG=$G_LINE
    # The first word of the GECOS full name (field 5, before any comma).
    NAME=$(getent passwd "$USER" 2>/dev/null)
    case $NAME in
      *:*:*:*:*) NAME=${NAME#*:*:*:*:}; NAME=${NAME%%:*}; NAME=${NAME%%,*}; NAME=${NAME%% *} ;;
      *) NAME= ;;
    esac
    [ -n "$NAME" ] || NAME=$(printf '%s' "$USER" | awk '{ print toupper(substr($0,1,1)) substr($0,2) }')
    NAME_MARKUP="<span weight=\"semibold\">$(xml_escape "$NAME")</span>"
    printf '%s%s%s' "${MSG%%\{name\}*}" "$NAME_MARKUP" "${MSG#*\{name\}}"
    ;;
  power)
    # Legacy V1 layout (hypr/legacy/hyprlock-v1.conf) kept for customised
    # installs that still use it: Log out, Power off, Suspend, Reboot.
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
    HOVER="${XDG_RUNTIME_DIR:-/tmp}/minimal-lock-hover"
    # Builtin read, no fork: these labels run ~7x/second per icon.
    CUR=
    [ -r "$HOVER" ] && read -r CUR < "$HOVER" 2>/dev/null
    if [ "$CUR" = "$2" ]; then
      STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
      PALETTE="$STATE/minimal/palette.json"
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
      [ "${MINIMAL_LOCK_REDUCED_MOTION:-false}" = true ] && RISE=0
      printf '<span foreground="%s" weight="bold" rise="%s"> %s </span>' \
        "$ACCENT" "$RISE" "$GLYPH"
    else
      printf '<span> %s </span>' "$GLYPH"
    fi
    ;;
  powerhint)
    # The caption above the power row, its one live part. Cells, left to
    # right: Sleep, Log out | Restart, Shut down, matching the onclick
    # hitboxes in hypr/hyprlock.conf and lock-hover.sh's indices.
    # lock-hover.sh publishes the cell under the pointer (hyprlock has no
    # onhover colour) and lock-confirm.sh arms Restart/Shut down on a first
    # click; this label polls both files four times a second, so the resting
    # path is builtins only, with no forks.
    RUN="${XDG_RUNTIME_DIR:-/tmp}"
    CUR=
    [ -r "$RUN/minimal-lock-hover" ] && read -r CUR < "$RUN/minimal-lock-hover" 2>/dev/null
    # Same private arm path as lock-confirm.sh; lock.sh exports it so the
    # polling path does not fork. Only fork for the state when it exists.
    ARM=${MINIMAL_LOCK_ARM:-$("$(dirname -- "$0")/lock-confirm.sh" path)}
    ARMED=
    if [ -e "$ARM" ]; then
      ARMED=$("$(dirname -- "$0")/lock-confirm.sh" state 2>/dev/null)
    fi
    # In the poster's wide capitals: the hovered action, or the
    # confirmation prompt while a button is armed.
    SPACING=1843
    case "$ARMED" in
      reboot) WORD="CLICK AGAIN TO RESTART" ;;
      poweroff) WORD="CLICK AGAIN TO SHUT DOWN" ;;
    esac
    if [ -n "$ARMED" ]; then
      accent
      printf '<span foreground="%s" weight="semibold" letter_spacing="%s">%s</span>' \
        "$ACCENT" "$SPACING" "$WORD"
      exit 0
    fi
    case "$CUR" in
      1) WORD="SLEEP" ;; 2) WORD="LOG OUT" ;;
      3) WORD="RESTART" ;; 4) WORD="SHUT DOWN" ;;
      *) exit 0 ;;
    esac
    printf '<span alpha="72%%" weight="semibold" letter_spacing="%s">%s</span>' "$SPACING" "$WORD"
    ;;
  powericon)
    # The four power icons, drawn once per lock (cmd[update:0]): hyprlock
    # re-runs a label only on its timer, so the icons stay at rest and the
    # caption above (powerhint) shows hover and the armed prompt. Lucide
    # outlines (the shell's session icons) when install.sh has installed the
    # font; Nerd Font glyphs otherwise.
    case "$2" in
      1) L='' N='󰖔' ;;
      2) L='' N='󰗽' ;;
      3) L='' N='󰜉' ;;
      4) L='' N='󰐥' ;;
      *) exit 0 ;;
    esac
    if lucide_installed; then
      printf '<span font_family="lucide" alpha="72%%">%s</span>' "$L"
    else
      printf '<span font_family="JetBrainsMono Nerd Font" alpha="72%%"> %s </span>' "$N"
    fi
    ;;
  lockglyph)
    # The icon inside the password field's left edge: a keyhole lock, which
    # becomes an accent Caps Lock arrow while Caps Lock is on. `lockglyph
    # rest` is the keyhole only, for a label drawn once (update:0): the
    # caption below and the field's accent ring already show Caps Lock.
    if [ "${2:-}" != rest ] && caps_on; then
      accent
      if lucide_installed; then
        printf '<span font_family="lucide" foreground="%s">%s</span>' "$ACCENT" ""
      else
        printf '<span font_family="JetBrainsMono Nerd Font" foreground="%s"> %s </span>' "$ACCENT" "󰘲"
      fi
    elif lucide_installed; then
      printf '<span font_family="lucide" alpha="60%%">%s</span>' ""
    else
      printf '<span font_family="JetBrainsMono Nerd Font" alpha="60%%"> %s </span>' "󰌾"
    fi
    ;;
  enterglyph)
    # The Return key symbol on the keycap at the field's right edge. It is a
    # hint, not a button: Enter is how the password is submitted.
    if lucide_installed; then
      printf '<span font_family="lucide" alpha="70%%">%s</span>' ""
    else
      printf '<span font_family="JetBrainsMono Nerd Font" alpha="70%%"> %s </span>' "󰌑"
    fi
    ;;
  unlockhint)
    # The caption under the field, in the poster's wide capitals.
    if caps_on; then
      accent
      printf '<span foreground="%s" weight="semibold" letter_spacing="1638">CAPS LOCK IS ON</span>' "$ACCENT"
    else
      printf '<span alpha="55%%" weight="semibold" letter_spacing="1638">PRESS ENTER TO UNLOCK</span>'
    fi
    ;;
  greeting)
    # Legacy V1 layout: the same lines as hello, with the login name.
    greeting_line
    MSG=$G_LINE
    USER_ESCAPED=$(xml_escape "$USER")
    MSG="${MSG%%\{name\}*}$USER_ESCAPED${MSG#*\{name\}}"
    printf '<span font_family="JetBrainsMono Nerd Font">󰌾</span> <span font_family="Noto Sans">%s</span>' \
      "$MSG"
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
    # The greeter's poster weather block, straight from the shell's cache in
    # one jq pass. @json strings are valid QML string literals. The greeter
    # hides the block once weatherUpdated is older than six hours.
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
    WEATHER_QML=$(jq -r '
        (if .temperatureUnit == "fahrenheit" then "°F" else "°C" end) as $unit
        | ((.updatedAt // "") | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch 0) as $at
        | ((.location // "") | split(",")[0]) as $place
        | ([ (if .highTemperature != null then "High " + (.highTemperature|round|tostring) + "°" else empty end),
             (if .lowTemperature != null then "Low " + (.lowTemperature|round|tostring) + "°" else empty end),
             (if $place != "" then $place else empty end) ] | join(" · ")) as $detail
        | if .temperature == null then empty else
            "  readonly property real weatherUpdated: \($at)",
            "  readonly property string weatherIcon: \((.icon // "") | @json)",
            "  readonly property string weatherTemperature: \(((.temperature|round|tostring) + $unit) | @json)",
            "  readonly property string weatherCondition: \((.condition // "") | @json)",
            "  readonly property string weatherDetail: \($detail | @json)"
          end' "$STATE/minimal/weather.json" 2>/dev/null) || WEATHER_QML=""
    TMP="${SNAPSHOT_FILE}.tmp.$$"
    {
      printf 'import QtQml\n\n'
      printf 'QtObject {\n'
      printf '  readonly property string weather: "%s"\n' "$(qml_escape "$WEATHER")"
      printf '  readonly property string wifi: "%s"\n' "$(qml_escape "$WIFI")"
      printf '  readonly property string battery: "%s"\n' "$(qml_escape "$BATTERY")"
      printf '  readonly property string media: "%s"\n' "$(qml_escape "$MEDIA")"
      [ -z "$WEATHER_QML" ] || printf '%s\n' "$WEATHER_QML"
      printf '}\n'
    } > "$TMP" 2>/dev/null && mv -f "$TMP" "$SNAPSHOT_FILE" 2>/dev/null || {
      rm -f "$TMP" 2>/dev/null || true
      exit 0
    }
    ;;
  *)
    echo "Usage: lock-status.sh battery|wifi|weather|temp|condition|hilo|tonight|sun|wicon|hello|media|power N|powericon N|powerhint|lockglyph|enterglyph|unlockhint|snapshot" >&2
    exit 1
    ;;
esac
