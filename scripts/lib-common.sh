#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — shared shell helpers
# =============================================================================
#  Small, dependency-free helpers that many of Minimal's scripts need. They
#  live here so every script uses one definition: a fix here fixes all of
#  them, and a script cannot quietly drift from its siblings.
#
#  Source this file (it defines functions only; it never runs anything and
#  never changes the caller's options):
#
#     # shellcheck source=scripts/lib-common.sh
#     source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
#
#  When a script is invoked through a symlink (~/.local/bin/minimal-update
#  points at scripts/minimal-update.sh), readlink -f resolves the real path,
#  so the library is found in the checkout either way.
# =============================================================================

# True when the named command is on PATH. The single definition every Minimal
# script used to carry on its own.
have() { command -v "$1" >/dev/null 2>&1; }

# Run as a background job so $! is Quickshell itself. On builds linked
# with jemalloc, return unused pages even after rendering goes idle. Limit
# thread caches and purge with one worker. Respect explicit overrides,
# including an empty value selecting allocator defaults. The shell gets its
# own session and process group, so stopping or restarting it also closes
# helpers it spawned (players, monitors, thumbnail decoders) instead of
# leaving them behind in the supervisor's group. The background subshell is
# never a group leader, so setsid execs in place and $! stays the shell pid.
minimal_exec_shell() {
    if [[ ! -v MALLOC_CONF ]]; then
        export MALLOC_CONF='narenas:1,tcache_max:4096,thp:never,dirty_decay_ms:500,muzzy_decay_ms:0,background_thread:true,max_background_threads:1'
    fi
    exec setsid -- "$1" -n -p "$2"
}

# Standard XDG path directories. One definition each, so scripts don't repeat
# the `${VAR:-$HOME/default}` boilerplate. Print the path; assign in the
# caller when needed:  config_home=$(config_home)
config_home() { printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}"; }
state_home()  { printf '%s' "${XDG_STATE_HOME:-$HOME/.local/state}"; }
cache_home()  { printf '%s' "${XDG_CACHE_HOME:-$HOME/.cache}"; }
data_home()   { printf '%s' "${XDG_DATA_HOME:-$HOME/.local/share}"; }

# The directory containing the calling script, resolved physically (symlinks
# followed). Replaces the repeated `SCRIPT_DIR=$(CDPATH='' cd -P --
# "$(dirname -- "$0")" && pwd -P)` pattern.
script_dir() { CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[1]:-$0}")" && pwd -P; }

# True when the argument is a #RRGGBB hex colour with six hex digits.
valid_color() {
    case "$1" in
        \#??????) case "${1#\#}" in *[!0-9a-fA-F]*) return 1 ;; *) return 0 ;; esac ;;
        *) return 1 ;;
    esac
}

# Read a colour token out of a group object, falling back to the Minimal
# accent. $group must be a JSON object (the parsed contents of a theme file);
# jq is required, which the callers already depend on.
# shellcheck disable=SC2154 # $group is assigned by the calling script
token() { printf '%s' "$group" | jq -r --arg k "$1" '.[$k] // "#a899e6"'; }

# Escape a string for XML/SVG/Pango markup (& < >). Used by lock-status.sh.
xml_escape() {
    printf '%s' "$1" | sed -e 's/&/\\&amp;/g' -e 's/</\\&lt;/g' -e 's/>/\\&gt;/g'
}

# Read the wallpaper palette's accent colour (#RRGGBB). Sets ACCENT; falls
# back to the Minimal default when the palette is missing, unreadable or the
# accent is not a valid hex colour. One definition shared by every lock-screen
# script that needs the palette accent.
# shellcheck disable=SC2154 # ACCENT is set in the caller
palette_accent() {
    case ${MINIMAL_LOCK_ACCENT:-} in
        \\#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
            ACCENT=$MINIMAL_LOCK_ACCENT; return ;;
    esac
    local palette="${XDG_STATE_HOME:-$HOME/.local/state}/minimal/palette.json"
    ACCENT=$(jq -r '(.mode // "dark") as $m
        | (if $m == "light" then "light" else "dark" end) as $g
        | .[$g].primary // empty' "$palette" 2>/dev/null)
    valid_color "$ACCENT" || ACCENT="#a5d8c8"
}
