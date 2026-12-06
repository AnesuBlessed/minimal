#!/usr/bin/env bash
# minimal-fetch — the terminal greeting with live readings: uptime, memory
# and disk refresh every two seconds until a key is pressed.
set -u
self=$(readlink -f -- "${BASH_SOURCE[0]}")
exec bash "${self%/*}/minimal-fastfetch.sh" --live "$@"
