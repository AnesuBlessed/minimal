#!/usr/bin/env bash
# Minimal core — idle memory of the profile's resident processes.
#
# Sums PSS (from /proc/<pid>/smaps_rollup) once per PID for the profile's
# long-lived programs, so shared library pages are apportioned instead of
# counted in full per process. Where smaps_rollup is unreadable it falls
# back to VmRSS for that PID and says so in the total line — an RSS sum
# then overstates shared pages, which is exactly why it is labelled.
#
# Run it at idle (no windows busy). Transient programs (foot, rofi,
# hyprlock) are not residents and are not counted while absent.
set -uo pipefail

residents=(Hyprland waybar mako swaybg hypridle wl-paste cliphist)
total_kb=0
count=0
rss_fallbacks=0

read_kb() { # file, prefix -> value in KiB on stdout, empty if unreadable
    local key amount rest
    [[ -r $1 ]] || return 0
    while read -r key amount rest; do
        if [[ $key == "$2" && $amount =~ ^[0-9]+$ ]]; then
            printf '%s' "$amount"
            return 0
        fi
    done < "$1"
}

if ! command -v pgrep >/dev/null 2>&1; then
    printf 'pgrep not found; install procps to measure idle memory.\n'
    exit 0
fi

for name in "${residents[@]}"; do
    for pid in $(pgrep -x "$name" 2>/dev/null); do
        kb=$(read_kb "/proc/$pid/smaps_rollup" "Pss:")
        if [[ -z $kb ]]; then
            kb=$(read_kb "/proc/$pid/status" "VmRSS:")
            [[ -n $kb ]] && ((rss_fallbacks += 1))
        fi
        [[ $kb =~ ^[0-9]+$ ]] || continue
        printf '%-14s %6s KiB PSS\n' "$name($pid)" "$kb"
        total_kb=$((total_kb + kb))
        count=$((count + 1))
    done
done

printf 'total %s MiB (%s resident processes, %s RSS fallbacks)\n' \
    $((total_kb / 1024)) "$count" "$rss_fallbacks"
if [[ -r /proc/loadavg ]]; then
    read -r load1 _ < /proc/loadavg
    printf 'load (1 min): %s\n' "$load1"
fi
