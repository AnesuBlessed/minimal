#!/usr/bin/env bash
# Restart the shell (Super+R): stop the supervisor, which stops the
# shell with it, then start the supervisor again. Killing Quickshell
# alone is not a restart: shell-run.sh treats a clean/SIGTERM exit as
# deliberate and stays stopped until the next login.
set -uo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)

# The [.] keeps the pattern from matching this script's own command
# line (same trick as self-check.sh).
pkill -f 'scripts/shell-run[.]sh' 2>/dev/null || true
for _ in {1..30}; do
    pgrep -f 'scripts/shell-run[.]sh' >/dev/null 2>&1 || break
    sleep 0.1
done
nohup bash "$root/scripts/shell-run.sh" </dev/null >/dev/null 2>&1 &
