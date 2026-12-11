#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — music levels for the media ring (services/AudioSpectrum.qml)
# =============================================================================
# Runs cava with a private config that prints one line per frame: <bands>
# numbers from 0 to 100 separated by ';', low frequencies first. It listens
# to what plays (the default output's monitor, through PipeWire's PulseAudio
# side, which Minimal installs). Nothing is recorded or kept.
#
#   cava-feed.sh [bands]     (default 24; exits 127 when cava is missing)
#
# The shell starts it only while music plays and a ring is on screen, and
# stops it as soon as either ends. 30 frames a second, mono.
set -uo pipefail

bands=${1:-24}
[[ $bands =~ ^[0-9]+$ ]] && (( bands >= 4 && bands <= 64 )) || bands=24
command -v cava >/dev/null 2>&1 || exit 127

dir=${XDG_RUNTIME_DIR:-/tmp}/minimal
mkdir -p -- "$dir" || exit 1
config=$dir/cava-$bands.conf
cat > "$config.tmp" <<CONF || exit 1
# Written by Minimal (scripts/cava-feed.sh); replaced on every start.
[general]
framerate = 30
bars = $bands
autosens = 1
sleep_timer = 0
lower_cutoff_freq = 50
higher_cutoff_freq = 10000

[input]
method = pulse
source = auto

[output]
method = raw
channels = mono
mono_option = average
raw_target = /dev/stdout
data_format = ascii
ascii_max_range = 100
bar_delimiter = 59
frame_delimiter = 10

[smoothing]
noise_reduction = 72
CONF
mv -f -- "$config.tmp" "$config" || exit 1
exec cava -p "$config"
