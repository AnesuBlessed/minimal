#!/usr/bin/env bash
# Compare Hyprland blur settings on this machine's GPU.
#
# For each candidate it applies the blur settings live (hyprctl eval), drags
# a translucent foot window back and forth for SECONDS, and records the
# integrated GPU's busy time (from the i915/xe RC6 residency counter, no root
# needed) and Hyprland's CPU. The settings in effect when it started are put
# back at the end, also on Ctrl+C. Nothing is written to your config.
#
#   tools/blur-bench.sh                  # 2 rounds of 12 s per candidate
#   ROUNDS=3 SECONDS_PER_RUN=15 tools/blur-bench.sh
#
# Leave the pointer and keyboard alone, and close animated terminals first.
set -euo pipefail

ROUNDS=${ROUNDS:-2}
RUN=${SECONDS_PER_RUN:-12}
[[ $ROUNDS =~ ^[1-9]$ ]] || { echo 'blur-bench: ROUNDS must be 1-9' >&2; exit 2; }
[[ $RUN =~ ^[1-9][0-9]?$ ]] || { echo 'blur-bench: SECONDS_PER_RUN must be 1-99' >&2; exit 2; }
for tool in hyprctl jq foot; do
    command -v "$tool" >/dev/null 2>&1 || { echo "blur-bench: $tool not found" >&2; exit 1; }
done

rc6=${BLUR_BENCH_RC6:-}   # overrides are for the test suite
for candidate in /sys/class/drm/card*/gt/gt0/rc6_residency_ms /sys/class/drm/card*/power/rc6_residency_ms; do
    [[ -n $rc6 ]] && break
    if [[ -r $candidate ]]; then rc6=$candidate; break; fi
done
[[ -n $rc6 ]] || { echo 'blur-bench: no RC6 residency counter (Intel GPU needed)' >&2; exit 1; }
hypr_pid=${BLUR_BENCH_PID:-$(pgrep -xo Hyprland || pgrep -o -f '^/usr/bin/Hyprland' || true)}
[[ -n $hypr_pid ]] || { echo 'blur-bench: Hyprland is not running' >&2; exit 1; }

option() {   # not jq -e: it fails on a legitimate `false`
    local value
    value=$(hyprctl -j getoption "decoration:blur:$1" 2>/dev/null \
        | jq -r '.int // .float // (if has("bool") then .bool else empty end)') || return 1
    [[ -n $value ]] && printf '%s\n' "$value"
}
keys=(enabled size passes vibrancy noise)
declare -A original
for key in "${keys[@]}"; do
    original[$key]=$(option "$key") || { echo "blur-bench: cannot read decoration:blur:$key" >&2; exit 1; }
done
# getoption reports booleans as 0/1 for some builds; normalise for Lua.
case ${original[enabled]} in 1|true) original[enabled]=true ;; *) original[enabled]=false ;; esac

apply() {   # enabled size passes vibrancy noise
    local out
    out=$(hyprctl eval "hl.config({ decoration = { blur = { enabled = $1, size = $2, passes = $3, vibrancy = $4, noise = $5 } } })" 2>&1) || true
    [[ $(printf '%s' "$out" | tr -d '\r\n') == ok ]] || { echo "blur-bench: hyprctl eval failed: $out" >&2; return 1; }
}

term_pid=""
restore() {
    [[ -n $term_pid ]] && kill "$term_pid" 2>/dev/null || true
    apply "${original[enabled]}" "${original[size]}" "${original[passes]}" \
        "${original[vibrancy]}" "${original[noise]}" >/dev/null 2>&1 || true
}
trap restore EXIT
trap 'exit 130' INT TERM

# A translucent terminal (foot.ini alpha) that blur has to show through.
foot --app-id=minimal-blur-bench --title='blur bench' sleep 3600 >/dev/null 2>&1 &
term_pid=$!
address=""
for _ in $(seq 50); do
    address=$(hyprctl -j clients 2>/dev/null \
        | jq -r '.[] | select(.class == "minimal-blur-bench") | .address' | head -1)
    [[ -n $address ]] && break
    sleep 0.1
done
[[ -n $address ]] || { echo 'blur-bench: the test window did not appear' >&2; exit 1; }
window="address:$address"
hyprctl dispatch "hl.dsp.window.float({ action = \"enable\", window = \"$window\" })" >/dev/null
hyprctl dispatch "hl.dsp.window.center({ window = \"$window\" })" >/dev/null 2>&1 || true
sleep 0.5

cpu_ticks() { awk '{print $14 + $15}' "/proc/$hypr_pid/stat"; }
hz=$(getconf CLK_TCK)

measure() {   # prints "gpu_busy_percent hyprland_cpu_percent"
    local rc_a rc_b t_a t_b c_a c_b step=40 end
    rc_a=$(cat "$rc6"); c_a=$(cpu_ticks); t_a=$(date +%s%3N)
    end=$(( t_a + RUN * 1000 ))
    while (( $(date +%s%3N) < end )); do
        hyprctl dispatch "hl.dsp.window.move({ x = $step, y = 0, relative = true, window = \"$window\" })" >/dev/null
        step=$(( -step ))
        sleep 0.03
    done
    rc_b=$(cat "$rc6"); c_b=$(cpu_ticks); t_b=$(date +%s%3N)
    awk -v r=$(( rc_b - rc_a )) -v t=$(( t_b - t_a )) -v c=$(( c_b - c_a )) -v hz="$hz" \
        'BEGIN { g = 100 * (1 - r / t); if (g < 0) g = 0; printf "%.1f %.1f\n", g, 100 * c / hz / (t / 1000) }'
}

# name | enabled size passes vibrancy noise
candidates=(
    "current (${original[passes]} passes, size ${original[size]})|true ${original[size]} ${original[passes]} ${original[vibrancy]} ${original[noise]}"
    "current, no vibrancy/noise|true ${original[size]} ${original[passes]} 0 0"
    "2 passes, size 10|true 10 2 ${original[vibrancy]} ${original[noise]}"
    "2 passes, size 8|true 8 2 ${original[vibrancy]} ${original[noise]}"
    "1 pass, size 10|true 10 1 ${original[vibrancy]} ${original[noise]}"
    "blur off|false ${original[size]} ${original[passes]} ${original[vibrancy]} ${original[noise]}"
)

declare -A gpu_sum cpu_sum
if [[ ${original[enabled]} == false ]]; then
    echo 'note: blur is off right now (on battery with "Turn off blur on battery"?); each candidate turns it on, and it is turned off again at the end'
fi
mains=0 online=0
for supply in /sys/class/power_supply/*; do
    [[ $(cat "$supply/type" 2>/dev/null) == Mains ]] || continue
    mains=1
    [[ $(cat "$supply/online" 2>/dev/null) == 1 ]] && online=1
done
if (( mains && !online )); then
    echo 'note: running on battery; plug in for steadier GPU numbers'
fi
printf 'GPU counter %s; Hyprland pid %s; %s round(s) x %s s\n' "$rc6" "$hypr_pid" "$ROUNDS" "$RUN"
for ((round = 1; round <= ROUNDS; round++)); do
    for entry in "${candidates[@]}"; do
        name=${entry%%|*}
        read -r -a values <<< "${entry#*|}"
        apply "${values[@]}"
        sleep 1
        read -r gpu cpu < <(measure)
        printf '  round %s  %-32s gpu %5s %%  hyprland %5s %%\n' "$round" "$name" "$gpu" "$cpu"
        gpu_sum[$name]=$(awk -v a="${gpu_sum[$name]:-0}" -v b="$gpu" 'BEGIN { print a + b }')
        cpu_sum[$name]=$(awk -v a="${cpu_sum[$name]:-0}" -v b="$cpu" 'BEGIN { print a + b }')
    done
done

printf '\n%-34s %10s %14s\n' setting 'gpu busy' 'hyprland cpu'
for entry in "${candidates[@]}"; do
    name=${entry%%|*}
    awk -v n="$name" -v g="${gpu_sum[$name]}" -v c="${cpu_sum[$name]}" -v r="$ROUNDS" \
        'BEGIN { printf "%-34s %8.1f %% %12.1f %%\n", n, g / r, c / r }'
done
printf '\nYour original blur settings have been restored.\n'
