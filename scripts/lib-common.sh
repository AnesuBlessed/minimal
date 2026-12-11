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
