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
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/lock.sh" "$tmp/scripts/"
for script in lock-avatar.sh lock-status.sh lock-day.sh lock-hover.sh; do
    printf '#!/bin/sh\nexit 0\n' > "$tmp/scripts/$script"
done
printf '#!/bin/sh\nexit 0\n' > "$tmp/build/minimal-native notifyctl"
cat > "$tmp/bin/hyprlock" <<'MOCK'
#!/bin/sh
printf 'started\n' >> "$LOCK_START_LOG"
exec sleep 2
MOCK
chmod +x "$tmp/scripts/"* "$tmp/build/minimal-native notifyctl" "$tmp/bin/hyprlock"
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

section "locking pauses media through awayctl.sh"
cat > "$tmp/scripts/awayctl.sh" <<'MOCK'
#!/bin/sh
printf '%s\n' "$*" >> "$AWAY_LOG"
MOCK
chmod +x "$tmp/scripts/awayctl.sh"
: > "$tmp/away-log"
env PATH="$tmp/bin:$PATH" XDG_RUNTIME_DIR="$tmp/run" LOCK_START_LOG="$tmp/lock-starts" \
    AWAY_LOG="$tmp/away-log" sh "$tmp/scripts/lock.sh"
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$tmp/away-log" ] && break; sleep 0.1; done
grep -qx 'lock-prep' "$tmp/away-log" || fail "locking did not pause media (awayctl.sh lock-prep)"
rm -f "$tmp/scripts/awayctl.sh"

section "guard held by another process is a no-op"
: > "$tmp/lock-starts"
(
    exec 9>"$tmp/run/minimal-lock-$(id -u).lock"
    flock -n 9
    run_lock
)
[[ ! -s "$tmp/lock-starts" ]] || fail "lock started while the guard was held"

section "the guard never needs a world-writable directory"
# Without XDG_RUNTIME_DIR the guard moves to the user's cache directory. A /tmp
# lock file can be pre-created by another user, or be a symlink this script
# would then truncate.
: > "$tmp/lock-starts"
mkdir -p "$tmp/no-runtime-cache/minimal"
env -u XDG_RUNTIME_DIR PATH="$tmp/bin:$PATH" XDG_CACHE_HOME="$tmp/no-runtime-cache" \
    LOCK_START_LOG="$tmp/lock-starts" sh "$tmp/scripts/lock.sh"
[[ $(grep -c '^started$' "$tmp/lock-starts") == 1 ]] \
    || fail 'the lock did not start without XDG_RUNTIME_DIR'
[[ -e "$tmp/no-runtime-cache/minimal/minimal-lock-$(id -u).lock" ]] \
    || fail 'the single-instance guard was not created beside the user cache'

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

section "lock benchmark end to end (mock compositor)"
# Mock hyprctl: unlocked until the fake lock.sh creates $BENCH/locked, then
# locked for a few polls (the "user" typing the password), then unlocked.
# Mock grim: the lock screen is SMALLER than the desktop, as a blurred
# wallpaper usually is; the old grow-only detector never saw it.
bench_dir=$tmp/bench
mkdir -p "$bench_dir/bin"
cat > "$bench_dir/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
[[ $1 == locked ]] || exit 1
if [[ -e $BENCH/locked ]]; then
    n=$(( $(cat "$BENCH/polls" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$BENCH/polls"
    if (( n > 3 )); then rm -f "$BENCH/locked" "$BENCH/polls"; echo false; else echo true; fi
else
    echo false
fi
MOCK
cat > "$bench_dir/bin/grim" <<'MOCK'
#!/usr/bin/env bash
if [[ -e $BENCH/locked ]]; then size=40000; else size=100000; fi
head -c "$size" /dev/zero > "${@: -1}"
MOCK
printf '#!/bin/sh\nexit 0\n' > "$bench_dir/bin/jq"
cat > "$bench_dir/lock.sh" <<'MOCK'
#!/bin/sh
sleep 0.05
: > "$BENCH/locked"
MOCK
chmod +x "$bench_dir/bin/"* "$bench_dir/lock.sh"
bench_out=$(PATH="$bench_dir/bin:$PATH" BENCH="$bench_dir" LOCK_SH="$bench_dir/lock.sh" \
    MONITOR=eDP-1 RUNS=2 VISUAL=nvim timeout 60 bash "$ROOT/tools/lock-bench.sh" 2>/dev/null) \
    || fail "lock-bench failed (a user's VISUAL editor must not matter): $bench_out"
[[ $(grep -c '^[12],[0-9]*,[0-9]*,[0-9]*$' <<< "$bench_out") == 2 ]] \
    || fail "lock-bench missed the (smaller) lock frame: $bench_out"
grep -E '^median lock_request_ms [0-9]+ +median first_frame_ms [0-9]+' <<< "$bench_out" >/dev/null \
    || fail "lock-bench printed no medians: $bench_out"
rc=0
LOCK_BENCH_VISUAL=bogus LOCK_SH="$bench_dir/lock.sh" PATH="$bench_dir/bin:$PATH" \
    bash "$ROOT/tools/lock-bench.sh" >/dev/null 2>&1 || rc=$?
[[ $rc == 2 ]] || fail "a bad LOCK_BENCH_VISUAL must exit 2, got $rc"

echo "Lock runtime tests passed."
