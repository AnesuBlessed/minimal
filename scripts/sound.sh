#!/bin/sh
# sound.sh — Minimal's event sounds (assets/sounds, tools/render-sounds.py).
#
#   sound.sh EVENT                 play EVENT when Settings → Sounds allows it
#                                  (scripts: the lock screen, captures)
#   sound.sh --play EVENT VOLUME   play it now; the shell has already checked
#                                  its settings (services/SoundService.qml)
#   sound.sh --login VOLUME        the login chime, once per Hyprland session
#                                  (a restarted shell does not play it again)
#   sound.sh --check               OK|FAIL|NOTE lines for scripts/self-check.sh
#
# Returns at once: the sound plays in the background. The sounds go to the
# default output like any other stream, so muting the output silences them
# and its volume scales them; Settings → Sounds sets their own level on top.
#
# Events and the setting that allows each (all on by default):
#   notification                         notifications
#   critical                             critical
#   shutter record-start record-stop     capture
#   charger-in charger-out               charger
#   battery-low battery-critical         battery
#   volume                               volumeKeys
#   lock unlock                          lock
#   login                                login
#   device-in device-out                 devices
#   error                                errors

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "$0")/.." && pwd -P)
SETTINGS="${XDG_CONFIG_HOME:-$HOME/.config}/minimal/settings.json"

setting_for() {
    case "$1" in
        notification) echo notifications ;;
        critical) echo critical ;;
        shutter|record-start|record-stop) echo capture ;;
        charger-in|charger-out) echo charger ;;
        battery-low|battery-critical) echo battery ;;
        volume) echo volumeKeys ;;
        lock|unlock) echo lock ;;
        login) echo login ;;
        device-in|device-out) echo devices ;;
        error) echo errors ;;
        *) return 1 ;;
    esac
}

play() {
    file="$ROOT/assets/sounds/$1.wav"
    [ -r "$file" ] || return 0
    volume=$2
    case "$volume" in ''|*[!0-9.]*) volume=0.6 ;; esac
    (
        if command -v pw-play >/dev/null 2>&1; then
            exec pw-play --media-role=Notification --volume="$volume" "$file"
        elif command -v paplay >/dev/null 2>&1; then
            exec paplay --volume="$(awk -v v="$volume" 'BEGIN { printf "%d", v * 65536 }')" "$file"
        elif command -v aplay >/dev/null 2>&1; then
            exec aplay -q "$file"
        fi
    ) </dev/null >/dev/null 2>&1 &
}

if [ "${1:-}" = --check ]; then
    missing=""
    for event in notification critical shutter record-start record-stop charger-in \
            charger-out battery-low battery-critical volume lock unlock login \
            device-in device-out error; do
        [ -s "$ROOT/assets/sounds/$event.wav" ] || missing="$missing $event"
    done
    if [ -z "$missing" ]; then
        echo "OK event sounds are installed"
    else
        echo "FAIL event sounds are missing:$missing (run minimal-update)"
    fi
    if command -v pw-play >/dev/null 2>&1 || command -v paplay >/dev/null 2>&1; then
        echo "OK event sounds have a player (PipeWire)"
    else
        echo "FAIL nothing can play event sounds: pw-play is missing (pipewire)"
    fi
    if command -v jq >/dev/null 2>&1 && [ -r "$SETTINGS" ] \
            && [ "$(jq -r '((if (.settings | type) == "object" then .settings else . end).sounds.enabled) == false' "$SETTINGS" 2>/dev/null)" = true ]; then
        echo "NOTE event sounds are switched off (Settings > Sounds)"
    fi
    exit 0
fi

if [ "${1:-}" = --login ]; then
    runtime=${XDG_RUNTIME_DIR:-}
    [ -n "$runtime" ] && [ -d "$runtime" ] || exit 0
    mkdir -p "$runtime/minimal" 2>/dev/null || exit 0
    marker="$runtime/minimal/login-sound-${HYPRLAND_INSTANCE_SIGNATURE:-session}"
    [ -e "$marker" ] && exit 0
    : > "$marker" 2>/dev/null || exit 0
    play login "${2:-0.6}"
    exit 0
fi

if [ "${1:-}" = --play ]; then
    setting_for "${2:-}" >/dev/null || exit 0
    play "$2" "${3:-0.6}"
    exit 0
fi

event=${1:-}
key=$(setting_for "$event") || exit 0
enabled=true allowed=true volume=0.6
if command -v jq >/dev/null 2>&1 && [ -r "$SETTINGS" ]; then
    # Booleans only count when they are booleans, as in core/Config.qml;
    # old releases wrapped the sections in { "settings": … }.
    read -r enabled allowed volume <<EOF
$(jq -r --arg key "$key" '((if (.settings | type) == "object" then .settings else . end).sounds // {}) as $s
    | [ (if ($s.enabled | type) == "boolean" then $s.enabled else true end),
        (if ($s[$key] | type) == "boolean" then $s[$key] else true end),
        (if ($s.volume | type) == "number" then ([[$s.volume, 0.1] | max, 1] | min) else 0.6 end)
      ] | map(tostring) | join(" ")' "$SETTINGS" 2>/dev/null || echo 'true true 0.6')
EOF
fi
[ "$enabled" = true ] && [ "$allowed" = true ] || exit 0
play "$event" "$volume"
exit 0
