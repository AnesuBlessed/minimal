#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Sound system setup and check
# =============================================================================
#  The sound path is: apps -> PipeWire (pipewire-pulse for PulseAudio apps,
#  pipewire-alsa for ALSA apps) -> WirePlumber picks the device -> ALSA driver
#  (firmware for Intel/AMD DSPs comes from sof-firmware) -> speakers.
#
#    apply   Installs Minimal's PipeWire tuning (audio/*.conf.d) into
#            ~/.config/pipewire, makes sure the PipeWire user services are
#            enabled and not masked, stops a leftover PulseAudio daemon, and
#            restarts PipeWire when any of that changed (or when it still runs
#            without realtime priority although rtkit is installed). Prints
#            KEY=value lines: CONFIG, SERVICES, RESTARTED.
#    check   One OK/FAIL/NOTE line per link of the chain above, with what to
#            do when a link is broken (used by scripts/self-check.sh).
#
#  Run by install.sh (and so by minimal-update); safe to run again any time.
# =============================================================================
set -uo pipefail

ROOT_DIR=${MINIMAL_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)}

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
UNITS=(pipewire.socket pipewire-pulse.socket wireplumber.service)
CONFIGS=(pipewire.conf.d pipewire-pulse.conf.d)
ASOUND_CARDS=${MINIMAL_ASOUND_CARDS:-/proc/asound/cards}


user_bus() { have systemctl && systemctl --user show-environment >/dev/null 2>&1; }

# True when any PipeWire daemon thread runs with a realtime priority (rtkit
# grants it to the audio thread, not the main one).
pipewire_realtime() {
    local pid
    pid=$(pgrep -u "$(id -u)" -x pipewire 2>/dev/null | head -n 1)
    [[ -n $pid ]] || return 1
    ps -L -o rtprio= -p "$pid" 2>/dev/null | awk '$1 ~ /^[0-9]+$/ && $1 > 0 { found = 1 } END { exit !found }'
}

install_configs() {
    local dir src dst changed=1
    for dir in "${CONFIGS[@]}"; do
        src=$ROOT_DIR/audio/$dir/10-minimal.conf
        dst=$CONFIG_HOME/pipewire/$dir/10-minimal.conf
        [[ -f $src ]] || continue
        if [[ -L $dst ]] || ! cmp -s -- "$src" "$dst"; then
            mkdir -p -- "${dst%/*}" || return 2
            rm -f -- "$dst"
            cp -- "$src" "$dst" || return 2
            changed=0
        fi
    done
    return "$changed"
}

apply() {
    local config=current services=ok restart=false unit state
    install_configs
    case $? in
        0) config=updated; restart=true ;;
        2) config=failed ;;
    esac
    printf 'CONFIG=%s\n' "$config"
    if ! user_bus; then
        # A console without a user session (or a chroot): the files are in
        # place and take effect at the next login.
        printf 'SERVICES=no-user-session\nRESTARTED=false\n'
        return 0
    fi
    for unit in "${UNITS[@]}"; do
        state=$(systemctl --user is-enabled "$unit" 2>/dev/null || true)
        case $state in
            masked|masked-runtime)
                systemctl --user unmask "$unit" >/dev/null 2>&1 || services=failed
                restart=true
                state=$(systemctl --user is-enabled "$unit" 2>/dev/null || true)
                ;;
        esac
        case $state in
            enabled|enabled-runtime|static|indirect|alias|linked|linked-runtime|generated) ;;
            not-found|"") services=missing ;;
            *)
                systemctl --user enable "$unit" >/dev/null 2>&1 || services=failed
                restart=true
                ;;
        esac
    done
    # PulseAudio itself must not hold the sound card next to PipeWire.
    if systemctl --user is-active --quiet pulseaudio.service 2>/dev/null \
            || systemctl --user is-active --quiet pulseaudio.socket 2>/dev/null; then
        systemctl --user disable --now pulseaudio.socket pulseaudio.service >/dev/null 2>&1 || true
        restart=true
    fi
    systemctl --user is-active --quiet pipewire.service 2>/dev/null || restart=true
    # rtkit installed by this update only helps once PipeWire restarts.
    if ! $restart && pacman -Q rtkit >/dev/null 2>&1 && ! pipewire_realtime; then
        restart=true
    fi
    printf 'SERVICES=%s\n' "$services"
    if $restart && [[ $services != missing ]]; then
        systemctl --user start pipewire.socket pipewire-pulse.socket >/dev/null 2>&1
        if systemctl --user restart pipewire.service pipewire-pulse.service wireplumber.service >/dev/null 2>&1; then
            printf 'RESTARTED=true\n'
        else
            printf 'RESTARTED=failed\n'
        fi
    else
        printf 'RESTARTED=false\n'
    fi
}

check() {
    local info server cards sink sinks description mute volume audio_hw
    # 1. The kernel's sound card (driver + firmware).
    cards=$(sed -n 's/^ *[0-9]\+ \[[^]]*\]: *//p' "$ASOUND_CARDS" 2>/dev/null | sed 's/.* - //' | paste -sd ',' - | sed 's/,/, /g')
    if [[ -n $cards ]]; then
        echo "OK sound card: $cards"
    else
        audio_hw=$(lspci -nn 2>/dev/null | grep -Ei 'audio|multimedia' | head -n 1 | sed 's/^[^ ]* //')
        if [[ -n $audio_hw ]] && ! pacman -Q sof-firmware >/dev/null 2>&1; then
            echo "FAIL the kernel found no sound card for: $audio_hw (sof-firmware is missing; minimal-update installs it, then reboot)"
        elif [[ -n $audio_hw ]]; then
            echo "FAIL the kernel found no sound card for: $audio_hw (reboot after the update; if it stays, run: journalctl -k -b | grep -i -E 'sof|snd')"
        else
            echo "FAIL no sound hardware found"
        fi
    fi
    # 2. PipeWire as the sound server.
    if ! have pactl; then
        echo "FAIL pactl is missing (libpulse); minimal-update installs it"
        return 0
    fi
    info=$(LC_ALL=C pactl info 2>/dev/null)
    server=$(sed -n 's/^Server Name: //p' <<< "$info")
    if [[ $server == *PipeWire* ]]; then
        echo "OK sound server: $server"
    elif [[ -n $server ]]; then
        echo "FAIL the sound server is $server, not PipeWire (run: bash ~/minimal/scripts/audio-setup.sh apply)"
    else
        echo "FAIL no sound server answers (run: bash ~/minimal/scripts/audio-setup.sh apply)"
        return 0
    fi
    # 3. The output WirePlumber chose, and whether it can be heard.
    sink=$(pactl get-default-sink 2>/dev/null)
    if [[ -z $sink || $sink == auto_null ]]; then
        echo "FAIL only the dummy output exists: PipeWire sees no speakers (see the sound card line)"
    else
        sinks=$(pactl -f json list sinks 2>/dev/null)
        description=$(jq -r --arg s "$sink" '.[]? | select(.name == $s) | .description // empty' <<< "$sinks" 2>/dev/null)
        echo "OK output: ${description:-$sink}"
        mute=$(pactl get-sink-mute @DEFAULT_SINK@ 2>/dev/null | awk '{ print $2 }')
        volume=$(pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null | grep -o '[0-9]\+%' | head -n 1)
        if [[ $mute == yes ]]; then
            echo "NOTE the output is muted (press the mute key or Super+backslash)"
        elif [[ ${volume%\%} == 0 ]]; then
            echo "NOTE the output volume is 0%"
        fi
    fi
    # 4. Realtime priority: what keeps sound clean while the CPU is busy.
    if pipewire_realtime; then
        echo "OK PipeWire runs with realtime priority (no crackles under load)"
    elif ! pacman -Q rtkit >/dev/null 2>&1; then
        echo "FAIL PipeWire has no realtime priority: rtkit is missing (minimal-update installs it)"
    else
        echo "FAIL PipeWire has no realtime priority (run: bash ~/minimal/scripts/audio-setup.sh apply)"
    fi
    # 5. Old ALSA-only apps go through PipeWire instead of grabbing the card.
    if pacman -Q pipewire-alsa >/dev/null 2>&1; then
        echo "OK ALSA apps play through PipeWire"
    else
        echo "FAIL pipewire-alsa is missing: ALSA apps can lock the sound card (minimal-update installs it)"
    fi
    # 6. Minimal's tuning.
    local dir ok=true
    for dir in "${CONFIGS[@]}"; do
        cmp -s -- "$ROOT_DIR/audio/$dir/10-minimal.conf" "$CONFIG_HOME/pipewire/$dir/10-minimal.conf" || ok=false
    done
    if $ok; then echo "OK Minimal's PipeWire tuning is installed"
    else echo "FAIL Minimal's PipeWire tuning is not installed (run: bash ~/minimal/scripts/audio-setup.sh apply)"; fi
}

case "${1:-}" in
    apply) apply ;;
    check) check ;;
    *) echo "usage: audio-setup.sh apply | check" >&2; exit 2 ;;
esac
