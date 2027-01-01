#!/usr/bin/env bash
# The performance snapshot includes the managed session tree and separately
# supervised daemons, using PSS once per PID (no compositor/client double count).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
proc="$tmp/proc"
export MINIMAL_SYSFS="$tmp/sys"
export TEST_THROTTLE="$MINIMAL_SYSFS/devices/system/cpu/cpu0/thermal_throttle/package_throttle_count"
mkdir -p "$tmp/bin"
for pid in 121 122 123 124 200 201; do mkdir -p "$proc/$pid"; done
# The session-attributable task counter reads loginuid where present; give
# the mock processes this test user's uid, as a real /proc would.
for pid in 121 122 123 124 200 201; do printf '%s\n' "$EUID" > "$proc/$pid/loginuid"; done

# /proc stat fields after the command name: state, PPID, ... utime, stime.
cat > "$proc/123/stat" <<'STAT'
123 (quickshell) S 1 1 1 0 0 0 0 0 0 0 20 10 0
STAT
cat > "$proc/124/stat" <<'STAT'
124 (minimal-native) S 123 123 123 0 0 0 0 0 0 0 5 5 0
STAT
cat > "$proc/200/stat" <<'STAT'
200 (Hyprland) S 1 1 1 0 0 0 0 0 0 0 30 10 0
STAT
cat > "$proc/201/stat" <<'STAT'
201 (hypridle) S 1 1 1 0 0 0 0 0 0 0 3 1 0
STAT
printf 'quickshell\n' > "$proc/123/comm"
printf 'minimal-native\n' > "$proc/124/comm"
printf 'Hyprland\n' > "$proc/200/comm"
printf 'hypridle\n' > "$proc/201/comm"
printf 'quickshell\0-n\0-p\0/home/test/minimal\0' > "$proc/123/cmdline"

# Other Quickshell processes can appear before the desktop shell. Paths
# may contain spaces and the config argument may have trailing options.
for pid in 121 122; do
    printf '%s (quickshell) S 1 1 1 0 0 0 0 0 0 0 1 0 0\n' "$pid" > "$proc/$pid/stat"
    printf 'quickshell\n' > "$proc/$pid/comm"
    printf 'Pss: 8192 kB\n' > "$proc/$pid/smaps_rollup"
done
printf 'quickshell\0-p\0/home/test/my minimal/picker/\0-n\0' > "$proc/121/cmdline"
printf 'quickshell\0-p\0/home/test/my minimal/safe\0' > "$proc/122/cmdline"

# PSS adds to exactly 16 MiB; RSS is deliberately a different total.
for spec in '123 5120 20480' '124 2048 8192' '200 8192 32768' '201 1024 4096'; do
    read -r pid pss rss <<< "$spec"
    printf 'Pss: %s kB\n' "$pss" > "$proc/$pid/smaps_rollup"
    printf 'VmRSS: %s kB\n' "$rss" > "$proc/$pid/status"
done
printf 'Pss_Anon: 3072 kB\nPss_File: 2048 kB\nSwapPss: 2048 kB\n' >> "$proc/123/smaps_rollup"
printf 'processes 100\n' > "$proc/stat"
printf '0.00 0.00 0.00 1/1 1\n' > "$proc/loadavg"

cat > "$tmp/bin/pgrep" <<'MOCK'
#!/usr/bin/env bash
# Session discovery is profiler setup and must happen before the measured
# process-count window begins.
read -r _ count < "$MINIMAL_PROC/stat"
printf 'processes %s\n' "$((count + 1))" > "$MINIMAL_PROC/stat"
case "$*" in
    *'-x quickshell') printf '121\n122\n123\n' ;;
    *'-x qs') exit 1 ;;
    *'-P 123') echo 124 ;;
    *'Hyprland|sway|quickshell|qs|hypridle'*) printf '121\n122\n123\n200\n201\n210\n211\n' ;;
    *'-x awww-daemon|swww-daemon') printf '202\n203\n' ;;
    *) exit 1 ;;
esac
MOCK
cat > "$tmp/bin/sleep" <<'MOCK'
#!/usr/bin/env bash
if [[ -f $TEST_THROTTLE ]]; then echo 15 > "$TEST_THROTTLE"; fi
# Simulate five unrelated starts regardless of the requested sample length.
printf '%s\n' "$*" >> "$MINIMAL_PROC/sleep-log"
read -r _ count < "$MINIMAL_PROC/stat"
printf 'processes %s\n' "$((count + 5))" > "$MINIMAL_PROC/stat"
# One new surviving process owned by this user appears during the window:
# the session-attributable counter must see exactly this one, while the
# whole-host fork counter above also counts the simulated unrelated starts.
mkdir -p "$MINIMAL_PROC/301"
printf '%s (foot) S 1 1 1 0 0 0 0 0 0 0 1 0 0\n' 301 > "$MINIMAL_PROC/301/stat"
printf 'foot\n' > "$MINIMAL_PROC/301/comm"
printf '%s\n' "$EUID" > "$MINIMAL_PROC/301/loginuid"
MOCK
chmod +x "$tmp/bin/pgrep" "$tmp/bin/sleep"

output=$(PATH="$tmp/bin:$PATH" MINIMAL_PROC="$proc" \
    bash "$ROOT/scripts/perf-snapshot.sh" --kv 1)
grep -qx 'shell_running=yes' <<< "$output"
grep -qx 'shell_memory_mb=20' <<< "$output"
grep -qx 'shell_pss_mb=5' <<< "$output"
grep -qx 'shell_anon_pss_mb=3' <<< "$output"
grep -qx 'shell_file_pss_mb=2' <<< "$output"
grep -qx 'shell_swap_pss_mb=2' <<< "$output"
grep -qx 'session_rss_fallbacks=0' <<< "$output"
grep -qx 'session_memory_mb=16' <<< "$output"
grep -qx 'session_processes=4' <<< "$output"
grep -qx 'session_cpu_percent=0.0' <<< "$output"
grep -qx 'new_processes_per_minute=300' <<< "$output"
# One new process for this user in a 1 s window, scaled to a minute; the
# five unrelated host starts above must not inflate the session count.
grep -qx 'session_task_starts_per_minute=60' <<< "$output"
grep -qx 'shell_helpers=1' <<< "$output"

minute=$(PATH="$tmp/bin:$PATH" MINIMAL_PROC="$proc" \
    bash "$ROOT/scripts/perf-snapshot.sh" --kv 60)
diff -u <(printf '1\n60\n') "$proc/sleep-log"
grep -qx 'new_processes_per_minute=5' <<< "$minute"
# The mock process from the first window is in both endpoint snapshots now.
grep -qx 'session_task_starts_per_minute=0' <<< "$minute"
grep -qx 'shell_helpers=1' <<< "$minute"
grep -qx 'session_processes=4' <<< "$minute"

fan=$MINIMAL_SYSFS/class/hwmon/hwmon0/fan1
zone=$MINIMAL_SYSFS/class/thermal/thermal_zone0
mkdir -p "${TEST_THROTTLE%/*}" "${fan%/*}" "$zone"
echo 12 > "$TEST_THROTTLE"
echo 'Processor Fan' > "${fan}_label"
echo 0 > "${fan}_input"
echo x86_pkg_temp > "$zone/type"
echo 81000 > "$zone/temp"
details=$(PATH="$tmp/bin:$PATH" MINIMAL_PROC="$proc" bash "$ROOT/scripts/perf-snapshot.sh" 1)
grep -Fq 'minimal-native  CPU 0.0%  PSS 2048 KiB' <<< "$details"
grep -Fq '3 new throttle events (15 since boot)' <<< "$details"
grep -Fq '81 C at sample end' <<< "$details"
grep -Fq '0 RPM reported at sample end (onboard only, excludes USB cooling)' <<< "$details"
# Only the detached wallpaper daemon on this display belongs in the sample.
for pid in 202 203; do
    mkdir "$proc/$pid"
    printf '%s (awww-daemon) S 1 1 1 0 0 0 0 0 0 0 3 1 0\n' "$pid" > "$proc/$pid/stat"
    printf 'Pss: 2048 kB\n' > "$proc/$pid/smaps_rollup"
    printf 'XDG_RUNTIME_DIR=/test\0WAYLAND_DISPLAY=wayland-%s\0' "$pid" > "$proc/$pid/environ"
done
scoped=$(PATH="$tmp/bin:$PATH" MINIMAL_PROC="$proc" MINIMAL_PERF_SHELL_PID=123 \
    XDG_RUNTIME_DIR=/test WAYLAND_DISPLAY=wayland-202 \
    MINIMAL_PERF_COMPOSITOR_PID=200 bash "$ROOT/scripts/perf-snapshot.sh" --kv 1)
grep -qx "session_memory_mb=17" <<< "$scoped"
grep -qx "session_processes=4" <<< "$scoped"
# A kernel without smaps must not label a fallback RSS as Quickshell PSS.
: > "$proc/123/smaps_rollup"
fallback=$(PATH="$tmp/bin:$PATH" MINIMAL_PROC="$proc" \
    bash "$ROOT/scripts/perf-snapshot.sh" --kv 1)
grep -qx 'shell_memory_mb=20' <<< "$fallback"
grep -qx 'shell_pss_mb=' <<< "$fallback"
grep -qx 'shell_anon_pss_mb=' <<< "$fallback"
grep -qx 'shell_file_pss_mb=' <<< "$fallback"
grep -qx 'shell_swap_pss_mb=' <<< "$fallback"
grep -qx 'session_rss_fallbacks=1' <<< "$fallback"
grep -qx 'session_memory_mb=31' <<< "$fallback"
# Count the cliphist watcher, excluding unrelated clipboard commands.
for pid in 210 211; do
    mkdir "$proc/$pid"
    printf '%s (wl-paste) S 1 1 1 0 0 0 0 0 0 0 3 1 0\n' "$pid" > "$proc/$pid/stat"
    printf 'wl-paste\n' > "$proc/$pid/comm"
    printf 'Pss: 1024 kB\n' > "$proc/$pid/smaps_rollup"
done
printf 'wl-paste\0--watch\0cliphist\0store\0' > "$proc/210/cmdline"
printf 'wl-paste\0--watch\0other\0' > "$proc/211/cmdline"
watcher=$(PATH="$tmp/bin:$PATH" MINIMAL_PROC="$proc" \
    bash "$ROOT/scripts/perf-snapshot.sh" --kv 1)
grep -qx 'session_processes=5' <<< "$watcher"
grep -qx 'session_memory_mb=32' <<< "$watcher"
printf 'Performance snapshot aggregation tests passed.\n'
