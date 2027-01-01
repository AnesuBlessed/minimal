#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — how much the shell and its managed desktop stack cost right now
# =============================================================================
# A few seconds of measuring, nothing changed:
#   shell memory     RSS, PSS, anonymous, file and swap PSS of Quickshell (MiB)
#   shell CPU        its average CPU use over the sample (% of one core)
#   shell helpers    direct child processes at the end of the sample
#   session memory   summed PSS for Quickshell + its helpers, compositor,
#                    wallpaper daemon, hypridle and Minimal's session helpers
#   session CPU      average CPU use of those same managed processes
#   new tasks        processes and threads started per minute, whole host (/proc/stat)
#   session tasks    new surviving processes per minute owned by this UID (/proc)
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
uid=$EUID

declare -A parent_of=() selected_pids=() expanded_pids=() session_ticks_before=()
declare -a session_pids=()

have() { command -v "$1" >/dev/null 2>&1; }

# Read NUL-delimited arguments directly. Avoid launching tr and grep
# per process, and keep spaces in the checkout path intact.
desktop_shell() {
    local arg previous=""
    while IFS= read -r -d '' arg; do
        if [[ $previous == -p && ${arg%/} =~ /(safe|picker)$ ]]; then
            return 1
        fi
        previous=$arg
    done < "$proc/$1/cmdline" || return 1
    [[ -n $previous ]]
}

shell_pid() {
    local pid
    if [[ -n $profile_shell ]]; then
        [[ $profile_shell =~ ^[1-9][0-9]*$ && -r $proc/$profile_shell/stat ]] || return 1
        printf '%s\n' "$profile_shell"
        return 0
    fi
    for pid in $(pgrep -u "$uid" -x quickshell 2>/dev/null; pgrep -u "$uid" -x qs 2>/dev/null); do
        # The real shell, not safe mode or the standalone picker.
        if desktop_shell "$pid" 2>/dev/null; then
            echo "$pid"
            return 0
        fi
    done
    return 1
}

# Read counters in this shell. Forking cat and awk per process both slows
# the snapshot and changes the task and CPU counts we're trying to measure.
read_cpu_ticks() {
    local line
    local -a fields
    ticks=""
    IFS= read -r line < "$proc/$1/stat" || return 1
    # After the command name, which may itself contain spaces or parentheses.
    read -r -a fields <<< "${line##*) }"
    [[ ${fields[11]:-} =~ ^[0-9]+$ && ${fields[12]:-} =~ ^[0-9]+$ ]] || return 1
    ticks=$((fields[11] + fields[12]))
}

read_memory_kb() {
    local key amount rest
    pss="" anon_pss="" file_pss="" swap_pss="" rss=""
    if [[ -r $proc/$1/smaps_rollup ]]; then
        while read -r key amount rest; do
            [[ $amount =~ ^[0-9]+$ ]] || continue
            case $key in
                Rss:) rss=$amount ;;
                Pss:) pss=$amount ;;
                Pss_Anon:) anon_pss=$amount ;;
                Pss_File:) file_pss=$amount ;;
                SwapPss:) swap_pss=$amount ;;
            esac
        done < "$proc/$1/smaps_rollup"
    fi
    if [[ -z $rss && ( $1 == "$main_pid" || -z $pss ) ]]; then
        while read -r key amount rest; do
            if [[ $key == VmRSS: && $amount =~ ^[0-9]+$ ]]; then
                rss=$amount
                break
            fi
        done < "$proc/$1/status"
    fi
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
    local statfile pid raw parent comm matches
    local -a args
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

    [[ $main_pid =~ ^[0-9]+$ ]] && add_tree "$main_pid"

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
                    if desktop_shell "$pid" 2>/dev/null; then
                        add_tree "$pid"
                    fi
                    ;;
                wl-paste)
                    mapfile -t -d '' args 2>/dev/null < "$proc/$pid/cmdline" || continue
                    if [[ ${args[*]} == *--watch* && ${args[*]} == *cliphist* ]]; then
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

read_forks() {
    local key value rest
    forks=0
    while read -r key value rest; do
        if [[ $key == processes ]]; then
            forks=$value
            return
        fi
    done < "$proc/stat"
}

# Endpoint snapshot of (pid, starttime) keys for processes owned by this UID.
# /proc/<pid>/loginuid is world-readable on modern kernels; synthetic /proc
# trees without it fall back to processes whose parent is in parent_of.
# Short-lived children that exit inside the window are not seen here, so the
# derived rate is a lower bound on this UID's process starts (the whole-host
# /proc/stat counter remains as the upper bound).
snapshot_tasks() {
    local -n out=$1
    local -n parents=${2:-parent_of}
    local statfile pid raw parent start loginuid
    local -a fields
    out=()
    for statfile in "$proc"/[0-9]*/stat; do
        [[ -r $statfile ]] || continue
        pid=${statfile%/stat}; pid=${pid##*/}
        IFS= read -r raw < "$statfile" || continue
        raw=${raw##*) }
        raw=${raw#* }
        parent=${raw%% *}
        read -r -a fields <<< "$raw"
        start=${fields[19]:-}
        if [[ -r $proc/$pid/loginuid ]]; then
            IFS= read -r loginuid < "$proc/$pid/loginuid" || continue
            [[ $loginuid == "$uid" ]] || continue
        else
            [[ -n ${parents[$parent]:-} ]] || continue
        fi
        # shellcheck disable=SC2034 # filled through the caller's nameref
        out["$pid:$start"]=1
    done
}

# Read sensors only for an explicit human-readable snapshot. A historical
# throttle count alone says nothing about stalls during this sample.
sys=${MINIMAL_SYSFS:-/sys}
throttle=$sys/devices/system/cpu/cpu0/thermal_throttle/package_throttle_count
before=""
if ! $kv && [[ -r $throttle ]]; then
    read -r before 2>/dev/null < "$throttle" || before=""
fi

print_thermals() {
    local path kind value after
    if [[ $before =~ ^[0-9]+$ && -r $throttle ]] &&
        read -r after 2>/dev/null < "$throttle" &&
        [[ $after =~ ^[0-9]+$ ]] && (( after >= before )); then
        printf 'CPU package     %s new throttle events (%s since boot)\n' "$((after - before))" "$after"
    fi
    for path in "$sys"/class/thermal/thermal_zone*; do
        read -r kind 2>/dev/null < "$path/type" || continue
        [[ $kind == x86_pkg_temp ]] || continue
        read -r value 2>/dev/null < "$path/temp" || continue
        [[ $value =~ ^[0-9]+$ ]] && printf 'CPU temperature %s C at sample end\n' "$((value / 1000))"
        break
    done
    for path in "$sys"/class/hwmon/hwmon*/fan*_label; do
        read -r kind 2>/dev/null < "$path" || continue
        [[ $kind == "Processor Fan" || $kind == "CPU Fan" ]] || continue
        read -r value 2>/dev/null < "${path%_label}_input" || continue
        [[ $value =~ ^[0-9]+$ ]] && printf 'Fan sensor      %s RPM reported at sample end (onboard only, excludes USB cooling)\n' "$value"
    done
}

main_pid=$(shell_pid || true)
ticks_per_second=$(getconf CLK_TCK 2>/dev/null || echo 100)
collect_session_pids
for session_pid in "${session_pids[@]}"; do
    read_cpu_ticks "$session_pid" 2>/dev/null && session_ticks_before[$session_pid]=$ticks
done
read_forks
forks_before=$forks
declare -A tasks_before=() tasks_after=()
snapshot_tasks tasks_before
sleep "$seconds"
read_forks
new_per_minute=$(( (forks - forks_before) * 60 / seconds ))
snapshot_tasks tasks_after
session_new_tasks=0
for task_key in "${!tasks_after[@]}"; do
    [[ -n ${tasks_before[$task_key]+seen} ]] || ((session_new_tasks += 1))
done
session_tasks_per_minute=$(( session_new_tasks * 60 / seconds ))
read -r load _ 2>/dev/null < "$proc/loadavg" || load="?"
memory="" shell_pss="" shell_anon="" shell_file="" shell_swap="" cpu="" helpers="" session_memory="" session_cpu=""
if [[ -n $main_pid ]]; then
    helpers=0
fi

collect_session_pids
session_count=${#session_pids[@]}
session_memory_kb=0
session_cpu_ticks=0
rss_fallbacks=0
declare -a helper_rows=()
for session_pid in "${session_pids[@]}"; do
    delta=-1
    if [[ -n ${session_ticks_before[$session_pid]:-} ]] && read_cpu_ticks "$session_pid" 2>/dev/null; then
        delta=$((ticks - session_ticks_before[$session_pid]))
        if (( delta >= 0 )); then
            session_cpu_ticks=$((session_cpu_ticks + delta))
            if [[ $session_pid == "$main_pid" ]]; then
                cpu=$(awk -v d="$delta" -v hz="$ticks_per_second" -v s="$seconds" \
                    'BEGIN { printf "%.1f", d * 100 / (hz * s) }')
            fi
        fi
    fi
    read_memory_kb "$session_pid" 2>/dev/null
    if [[ -n $main_pid && ${parent_of[$session_pid]:-} == "$main_pid" ]]; then
        ((helpers += 1))
        if ! $kv; then
            name=unknown
            IFS= read -r name 2>/dev/null < "$proc/$session_pid/comm" || name=unknown
            usage=unknown
            if (( delta >= 0 )); then
                usage=$(awk -v d="$delta" -v hz="$ticks_per_second" -v s="$seconds" \
                    'BEGIN { printf "%.1f%%", d * 100 / (hz * s) }')
            fi
            helper_rows+=("  ${name//[^a-zA-Z0-9_.-]/_}  CPU $usage  PSS ${pss:-?} KiB  swap ${swap_pss:-?} KiB")
        fi
    fi
    if [[ $session_pid == "$main_pid" ]]; then
        [[ -n $rss ]] && memory=$((rss / 1024))
        [[ -n $pss ]] && shell_pss=$((pss / 1024))
        [[ -n $anon_pss ]] && shell_anon=$((anon_pss / 1024))
        [[ -n $file_pss ]] && shell_file=$((file_pss / 1024))
        [[ -n $swap_pss ]] && shell_swap=$((swap_pss / 1024))
    fi
    if [[ -n $pss ]]; then
        session_memory_kb=$((session_memory_kb + pss))
    elif [[ -n $rss ]]; then
        session_memory_kb=$((session_memory_kb + rss))
        ((rss_fallbacks += 1))
    fi
done
if (( session_count > 0 )); then
    session_memory=$((session_memory_kb / 1024))
    session_cpu=$(awk -v d="$session_cpu_ticks" -v hz="$ticks_per_second" -v s="$seconds" \
        'BEGIN { printf "%.1f", d * 100 / (hz * s) }')
fi

if $kv; then
    if [[ -n $main_pid ]]; then echo shell_running=yes; else echo shell_running=no; fi
    printf 'shell_memory_mb=%s\n' "${memory:-}"
    printf 'shell_pss_mb=%s\n' "$shell_pss"
    printf 'shell_anon_pss_mb=%s\n' "$shell_anon"
    printf 'shell_file_pss_mb=%s\n' "$shell_file"
    printf 'shell_swap_pss_mb=%s\n' "$shell_swap"
    printf 'session_rss_fallbacks=%s\n' "$rss_fallbacks"
    printf 'shell_cpu_percent=%s\n' "${cpu:-}"
    printf 'shell_helpers=%s\n' "${helpers:-}"
    printf 'session_memory_mb=%s\n' "${session_memory:-}"
    printf 'session_cpu_percent=%s\n' "${session_cpu:-}"
    printf 'session_processes=%s\n' "$session_count"
    printf 'new_processes_per_minute=%s\n' "$new_per_minute"
    printf 'session_task_starts_per_minute=%s\n' "$session_tasks_per_minute"
    printf 'load=%s\n' "$load"
    exit 0
fi
if [[ -z $main_pid ]]; then
    printf 'shell           not running\n'
else
    printf 'shell memory    %s MiB RSS\n' "${memory:-?}"
    printf 'shell share     %s MiB PSS (%s MiB anonymous, %s MiB file-backed)\n' "${shell_pss:-?}" "${shell_anon:-?}" "${shell_file:-?}"
    printf 'shell swap      %s MiB swap PSS\n' "${shell_swap:-?}"
    printf 'shell CPU       %s%% of one core (over %ss)\n' "${cpu:-?}" "$seconds"
    printf 'shell helpers   %s direct children\n' "${helpers:-?}"
    if (( helpers > 0 )); then printf '%s\n' "${helper_rows[@]}"; fi
fi
print_thermals
if [[ -r $proc/pressure/memory ]]; then
    awk '$1 == "some" {print "memory pressure " $2, $3, $4 " (%)"}' "$proc/pressure/memory"
fi
if [[ $proc == /proc && -r /sys/block/zram0/mm_stat ]]; then
    awk '{printf "zram0           %.1f MiB data in %.1f MiB RAM (system-wide)\n", $1/1048576, $3/1048576}' /sys/block/zram0/mm_stat
fi
printf 'session memory  %s MiB (%s managed processes, PSS with %s RSS fallbacks)\n' "${session_memory:-?}" "$session_count" "$rss_fallbacks"
printf 'session CPU     %s%% of one core (over %ss)\n' "${session_cpu:-?}" "$seconds"
printf 'new tasks       %s per minute (processes and threads, whole host)\n' "$new_per_minute"
printf 'session tasks   %s per minute (new surviving processes owned by %s)\n' "$session_tasks_per_minute" "$uid"
printf 'load            %s\n' "$load"
