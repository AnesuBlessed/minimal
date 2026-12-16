#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — how much the shell and its managed desktop stack cost right now
# =============================================================================
# A few seconds of measuring, nothing changed:
#   shell memory     resident memory of the running Quickshell (MB)
#   shell CPU        its average CPU use over the sample (% of one core)
#   shell helpers    direct child processes at the end of the sample
#   session memory   summed PSS for Quickshell + its helpers, compositor,
#                    wallpaper daemon, hypridle and Minimal's session helpers
#   session CPU      average CPU use of those same managed processes
#   new tasks        processes and threads started per minute, whole host (/proc/stat)
#   load             1-minute load average
#
# User applications are deliberately excluded from session memory/CPU. PSS
# avoids counting shared Qt/graphics pages at full size in every process.
# The session metric includes separately supervised services, unlike a simple
# read of Quickshell's RSS. If smaps_rollup is unavailable it falls back to RSS.
#
#   perf-snapshot.sh [seconds]        readable lines (default 5 s)
#   perf-snapshot.sh --kv [seconds]   key=value lines (tests, CI budgets)
#
# Run it with the desktop idle (no window busy) for a fair number;
# minimal-doctor includes it.
set -uo pipefail

kv=false
if [[ ${1:-} == --kv ]]; then kv=true; shift; fi
seconds=${1:-5}
[[ $seconds =~ ^[0-9]+$ ]] && (( seconds >= 1 && seconds <= 60 )) || seconds=5
proc=${MINIMAL_PROC:-/proc}
# Headless smoke knows its exact PIDs. Without them this remains a diagnostic
# of the current desktop and its separately supervised services.
profile_shell=${MINIMAL_PERF_SHELL_PID:-}
profile_compositor=${MINIMAL_PERF_COMPOSITOR_PID:-}
uid=$(id -u)

declare -A parent_of=() selected_pids=() expanded_pids=() session_ticks_before=()
declare -a session_pids=()

have() { command -v "$1" >/dev/null 2>&1; }

shell_pid() {
    local pid cmdline
    if [[ -n $profile_shell ]]; then
        [[ $profile_shell =~ ^[1-9][0-9]*$ && -r $proc/$profile_shell/stat ]] || return 1
        printf '%s\n' "$profile_shell"
        return 0
    fi
    for pid in $(pgrep -u "$uid" -x quickshell 2>/dev/null; pgrep -u "$uid" -x qs 2>/dev/null); do
        # The real shell, not safe mode or the standalone picker.
        cmdline=$(tr '\0' ' ' < "$proc/$pid/cmdline" 2>/dev/null || true)
        if ! grep -Eq -- '-p [^ ]*/(safe|picker)/? *$' <<< "$cmdline"; then
            echo "$pid"
            return 0
        fi
    done
    return 1
}

cpu_ticks() { # utime + stime of a pid
    local stat
    stat=$(cat "$proc/$1/stat" 2>/dev/null) || return 1
    # Fields after the ")" of the command name: 14 and 15 overall.
    stat=${stat##*) }
    awk '{ print $12 + $13 }' <<< "$stat"
}

process_memory_kb() { # Prefer proportional set size; RSS is the fallback.
    local pid=$1 value
    value=$(awk '/^Pss:/ { total += $2 } END { if (total > 0) print int(total); else exit 1 }' \
        "$proc/$pid/smaps_rollup" 2>/dev/null) || value=""
    if [[ -z $value ]]; then
        value=$(awk '/^VmRSS:/ { print $2; exit }' "$proc/$pid/status" 2>/dev/null || true)
    fi
    [[ $value =~ ^[0-9]+$ ]] && printf '%s\n' "$value"
}

add_tree() { # Add a process and descendants using the /proc parent snapshot.
    local root=$1 current child index=0
    local -a queue=("$root")
    while (( index < ${#queue[@]} )); do
        current=${queue[index]}
        ((index += 1))
        [[ -r $proc/$current/stat ]] || continue
        selected_pids[$current]=1
        [[ -z ${expanded_pids[$current]+seen} ]] || continue
        expanded_pids[$current]=1
        for child in "${!parent_of[@]}"; do
            [[ ${parent_of[$child]} == "$current" ]] && queue+=("$child")
        done
    done
}

collect_session_pids() {
    local statfile pid raw parent cmdline comm matches shell_root
    parent_of=(); selected_pids=(); expanded_pids=(); session_pids=()
    for statfile in "$proc"/[0-9]*/stat; do
        [[ -r $statfile ]] || continue
        pid=${statfile%/stat}; pid=${pid##*/}
        IFS= read -r raw < "$statfile" || continue
        raw=${raw##*) }
        raw=${raw#* }
        parent=${raw%% *}
        [[ $parent =~ ^[0-9]+$ ]] && parent_of[$pid]=$parent
    done

    shell_root=$(shell_pid || true)
    [[ $shell_root =~ ^[0-9]+$ ]] && add_tree "$shell_root"

    if [[ -n $profile_shell ]]; then
        if [[ $profile_compositor =~ ^[1-9][0-9]*$ && -r $proc/$profile_compositor/stat ]]; then
            selected_pids[$profile_compositor]=1
        fi
        # Wallpaper daemons detach from the shell tree after startup.
        if [[ -n ${XDG_RUNTIME_DIR:-} && -n ${WAYLAND_DISPLAY:-} ]] && have pgrep; then
            matches=$(pgrep -u "$uid" -x 'awww-daemon|swww-daemon' 2>/dev/null || true)
            while IFS= read -r pid; do
                [[ $pid =~ ^[0-9]+$ ]] || continue
                grep -zFxq "XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR" "$proc/$pid/environ" 2>/dev/null || continue
                grep -zFxq "WAYLAND_DISPLAY=$WAYLAND_DISPLAY" "$proc/$pid/environ" 2>/dev/null || continue
                add_tree "$pid"
            done <<< "$matches"
        fi
        session_pids=("${!selected_pids[@]}")
        return
    fi

    # Keep this list to Minimal-owned session infrastructure. Hyprland/Sway
    # are counted as roots only: including their descendants would count every
    # app the user launched. Long-running Minimal helpers are included with
    # their descendants (e.g. wl-paste -> cliphist store).
    if have pgrep; then
        matches=$(pgrep -u "$uid" -x \
            'Hyprland|sway|quickshell|qs|hypridle|awww-daemon|swww-daemon|minimal-native|wl-paste|cliphist' \
            2>/dev/null || true)
        while IFS= read -r pid; do
            [[ $pid =~ ^[0-9]+$ && -r $proc/$pid/comm ]] || continue
            IFS= read -r comm < "$proc/$pid/comm" || continue
            case $comm in
                Hyprland|sway)
                    selected_pids[$pid]=1
                    ;;
                quickshell|qs)
                    cmdline=$(tr '\0' ' ' < "$proc/$pid/cmdline" 2>/dev/null || true)
                    if ! grep -Eq -- '-p [^ ]*/(safe|picker)/? *$' <<< "$cmdline"; then
                        add_tree "$pid"
                    fi
                    ;;
                wl-paste)
                    cmdline=$(tr '\0' ' ' < "$proc/$pid/cmdline" 2>/dev/null || true)
                    if [[ $cmdline == *--watch* && $cmdline == *cliphist* ]]; then
                        add_tree "$pid"
                    fi
                    ;;
                hypridle|awww-daemon|swww-daemon|minimal-native|cliphist)
                    add_tree "$pid"
                    ;;
            esac
        done <<< "$matches"
    fi
    for pid in "${!selected_pids[@]}"; do session_pids+=("$pid"); done
}

forks() { awk '/^processes / { print $2 }' "$proc/stat"; }

pid=$(shell_pid || true)
ticks_per_second=$(getconf CLK_TCK 2>/dev/null || echo 100)
ticks_before=""
[[ -n $pid ]] && ticks_before=$(cpu_ticks "$pid" || true)
collect_session_pids
for session_pid in "${session_pids[@]}"; do
    value=$(cpu_ticks "$session_pid" 2>/dev/null || true)
    [[ $value =~ ^[0-9]+([.][0-9]+)?$ ]] && session_ticks_before[$session_pid]=$value
done
# Do not charge this profiler's own /proc scan and per-PID CPU snapshots to
# the idle process rate. Start the fork-count window only after setup is done.
forks_before=$(forks)
sleep "$seconds"
forks_after=$(forks)
ticks_after=""
[[ -n $pid ]] && ticks_after=$(cpu_ticks "$pid" || true)

new_per_minute=$(( (forks_after - forks_before) * 60 / seconds ))
load=$(cut -d' ' -f1 "$proc/loadavg" 2>/dev/null || echo "?")
memory="" cpu="" helpers="" session_memory="" session_cpu="" session_count=0
if [[ -n $pid ]]; then
    memory=$(awk '/^VmRSS:/ { printf "%d", $2 / 1024 }' "$proc/$pid/status" 2>/dev/null)
    if [[ -n $ticks_before && -n $ticks_after ]]; then
        cpu=$(awk -v a="$ticks_before" -v b="$ticks_after" -v hz="$ticks_per_second" -v s="$seconds" \
            'BEGIN { printf "%.1f", (b - a) * 100 / (hz * s) }')
    fi
    helpers=$(pgrep -P "$pid" 2>/dev/null | wc -l)
fi

collect_session_pids
session_count=${#session_pids[@]}
session_memory_kb=0
session_cpu_ticks=0
for session_pid in "${session_pids[@]}"; do
    value=$(process_memory_kb "$session_pid" || true)
    [[ $value =~ ^[0-9]+$ ]] && session_memory_kb=$((session_memory_kb + value))
    if [[ -n ${session_ticks_before[$session_pid]:-} ]]; then
        ticks_now=$(cpu_ticks "$session_pid" 2>/dev/null || true)
        if [[ $ticks_now =~ ^[0-9]+([.][0-9]+)?$ ]]; then
            delta=$(awk -v before="${session_ticks_before[$session_pid]}" -v now="$ticks_now" \
                'BEGIN { d = now - before; if (d > 0) printf "%.0f", d }')
            [[ $delta =~ ^[0-9]+$ ]] && session_cpu_ticks=$((session_cpu_ticks + delta))
        fi
    fi
done
if (( session_count > 0 )); then
    session_memory=$((session_memory_kb / 1024))
    session_cpu=$(awk -v d="$session_cpu_ticks" -v hz="$ticks_per_second" -v s="$seconds" \
        'BEGIN { printf "%.1f", d * 100 / (hz * s) }')
fi

if $kv; then
    printf 'shell_running=%s\n' "$([[ -n $pid ]] && echo yes || echo no)"
    printf 'shell_memory_mb=%s\n' "${memory:-}"
    printf 'shell_cpu_percent=%s\n' "${cpu:-}"
    printf 'shell_helpers=%s\n' "${helpers:-}"
    printf 'session_memory_mb=%s\n' "${session_memory:-}"
    printf 'session_cpu_percent=%s\n' "${session_cpu:-}"
    printf 'session_processes=%s\n' "$session_count"
    printf 'new_processes_per_minute=%s\n' "$new_per_minute"
    printf 'load=%s\n' "$load"
    exit 0
fi
if [[ -z $pid ]]; then
    printf 'shell           not running\n'
else
    printf 'shell memory    %s MB RSS\n' "${memory:-?}"
    printf 'shell CPU       %s%% of one core (over %ss)\n' "${cpu:-?}" "$seconds"
    printf 'shell helpers   %s direct children\n' "${helpers:-?}"
fi
printf 'session memory  %s MB PSS (%s managed processes)\n' "${session_memory:-?}" "$session_count"
printf 'session CPU     %s%% of one core (over %ss)\n' "${session_cpu:-?}" "$seconds"
printf 'new tasks       %s per minute (processes and threads, whole host)\n' "$new_per_minute"
printf 'load            %s\n' "$load"
