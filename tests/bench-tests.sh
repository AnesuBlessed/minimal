#!/usr/bin/env bash
# Exercise benchmark arithmetic without a compositor or real process workload.
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/root/scripts" "$tmp/root/build" "$tmp/bin"
cp "$ROOT/scripts/lib-common.sh" "$ROOT/scripts/bench.sh" "$tmp/root/scripts/"
printf '#!/bin/sh\necho "$*" >> "$TEST_DIR/native-calls"\n' > "$tmp/root/build/minimal-native"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/hyprctl"
printf '#!/bin/sh\nprintf "250\\n"\n' > "$tmp/bin/getconf"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/sleep"
cat > "$tmp/bin/pgrep" <<'MOCK'
#!/usr/bin/env bash
[[ ${2:-} == quickshell ]] && printf '%s\n' "$TEST_PID"
MOCK
cat > "$tmp/bin/tr" <<'MOCK'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_DIR/tr-calls"
exec /usr/bin/tr "$@"
MOCK
cat > "$tmp/bin/awk" <<'MOCK'
#!/usr/bin/env bash
file=${*: -1}
case "$file" in
  /proc/*/stat)
    count=0; [[ ! -f $TEST_DIR/stat-count ]] || read -r count < "$TEST_DIR/stat-count"
    ((count+=1)); printf '%s\n' "$count" > "$TEST_DIR/stat-count"
    # Exercise the real field extraction with a space and ')' inside comm.
    if ((count==1)); then ticks='90 10'; else ticks='130 20'; fi
    printf '%s (quick) shell) S 1 1 1 0 0 0 0 0 0 0 %s 0\n' "$TEST_PID" "$ticks" | /usr/bin/awk "$1" ;;
  /proc/*/status)
    count=0; [[ ! -f $TEST_DIR/status-count ]] || read -r count < "$TEST_DIR/status-count"
    ((count+=1)); printf '%s\n' "$count" > "$TEST_DIR/status-count"
    if ((count==1)); then echo 10; else echo 20; fi ;;
  /proc/*/smaps_rollup) echo 42.0 ;;
  *) exec /usr/bin/awk "$@" ;;
esac
MOCK
chmod +x "$tmp/root/build/minimal-native" "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" TEST_PID=$$ TEST_DIR="$tmp"
RUNS=2 bash "$tmp/root/scripts/bench.sh" latency >/dev/null
diff -u <(printf 'bench %s 2\n' launcher clipboard picker) "$tmp/native-calls"
: > "$tmp/tr-calls"
output=$(IDLE=10 bash "$tmp/root/scripts/bench.sh" idle)
grep -F 'vol_cs' <<< "$output" >/dev/null
grep -E '[[:space:]]2\.00[[:space:]]+10[[:space:]]+42\.0' <<< "$output" >/dev/null
[[ ! -s "$tmp/tr-calls" ]] || fail "idle benchmark invoked tr $(wc -l < "$tmp/tr-calls") times"
if IDLE=0 bash "$tmp/root/scripts/bench.sh" idle >/dev/null 2>&1; then
    echo 'invalid idle duration accepted' >&2; exit 1
fi
printf 'Benchmark arithmetic tests passed.\n'
