#!/usr/bin/env bash
# Runtime lock-path checks that do not need a compositor or a password:
# single-instance guard, guard-fd hygiene, cache-only weather labels, and
# the lock benchmark's safety constraints.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

section "Super+L single-instance guard"
mkdir -p "$tmp/scripts" "$tmp/build" "$tmp/bin" "$tmp/run" "$tmp/empty-state/minimal" \
    "$tmp/empty-cache/minimal" "$tmp/empty-run"
cp "$ROOT/scripts/lock.sh" "$tmp/scripts/lock.sh"
for script in lock-avatar.sh lock-status.sh lock-day.sh lock-hover.sh; do
    printf '#!/bin/sh\nexit 0\n' > "$tmp/scripts/$script"
done
printf '#!/bin/sh\nexit 0\n' > "$tmp/build/minimal-notifyctl"
cat > "$tmp/bin/hyprlock" <<'MOCK'
#!/bin/sh
printf 'started\n' >> "$LOCK_START_LOG"
exec sleep 2
MOCK
chmod +x "$tmp/scripts/"* "$tmp/build/minimal-notifyctl" "$tmp/bin/hyprlock"
: > "$tmp/lock-starts"
run_lock() {
    env PATH="$tmp/bin:$PATH" XDG_RUNTIME_DIR="$tmp/run" LOCK_START_LOG="$tmp/lock-starts" \
        sh "$tmp/scripts/lock.sh"
}
run_lock & first=$!
run_lock & second=$!
wait "$first" || true
wait "$second" || true
[[ $(grep -c '^started$' "$tmp/lock-starts") == 1 ]] \
    || fail "two Super+L presses stacked two lock screens"

section "guard held by another process is a no-op"
: > "$tmp/lock-starts"
(
    exec 9>"$tmp/run/minimal-lock-$(id -u).lock"
    flock -n 9
    run_lock
)
[[ ! -s "$tmp/lock-starts" ]] || fail "lock started while the guard was held"

section "no weather cache means blank lock labels and no curl"
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'MOCK'
#!/bin/sh
printf 'curl %s\n' "$*" >> "$CURL_LOG"
MOCK
chmod +x "$tmp/bin/curl"
: > "$tmp/curl-log"
wx() {
    env PATH="$tmp/bin:$PATH" XDG_STATE_HOME="$tmp/empty-state" \
        XDG_CACHE_HOME="$tmp/empty-cache" XDG_RUNTIME_DIR="$tmp/empty-run" \
        MINIMAL_LOCK_LUCIDE=false CURL_LOG="$tmp/curl-log" \
        sh "$ROOT/scripts/lock-status.sh" "$1"
}
# wicon is deliberately a default sun/moon glyph even without a cache.
for field in temp condition hilo tonight sun; do
    [[ -z $(wx "$field") ]] || fail "$field is not blank without weather data"
done
[[ ! -s "$tmp/curl-log" ]] || fail "a lock label tried to fetch weather"

section "lock benchmark does not signal hyprlock"
bench="$ROOT/tools/lock-bench.sh"
[[ -x $bench ]] || fail "tools/lock-bench.sh is missing or not executable"
if grep -Eq '^[[:space:]]*(pkill|kill)[[:space:]].*hyprlock' "$bench"; then
    fail "lock-bench must leave unlocking to the operator"
fi

echo "Lock runtime tests passed."
