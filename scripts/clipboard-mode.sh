#!/usr/bin/env bash
set -euo pipefail
MINIMAL_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
if [[ -x "$MINIMAL_ROOT/build/minimal-native" ]]; then
    exec "$MINIMAL_ROOT/build/minimal-native" clipboard-mode "$@"
else
    exec minimal-native clipboard-mode "$@"
fi
