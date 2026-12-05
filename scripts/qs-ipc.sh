#!/usr/bin/env bash
# Run Quickshell IPC against the Zenith shell instance.
#
# Zenith launches Quickshell with `quickshell -p <checkout>`, so a plain
# `quickshell ipc ...` cannot locate the instance (it searches the default
# config paths). Always pass the same checkout directory explicitly.
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
exec quickshell -p "$root" ipc "$@"
