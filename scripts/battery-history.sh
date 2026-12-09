#!/usr/bin/env bash
# Charge history for the Battery page, oldest first, one reading per line:
#   <unix time><TAB><percent><TAB><state>
# in UPower's own log format. Lines with the state "unknown" are the markers
# upowerd writes when it starts (each boot); they carry no reading.
#
# UPower notes a reading whenever the charge changes, but saves its log
# (/var/lib/upower/history-charge-*.dat) only every ten minutes and at
# shutdown. So the readings since the last save live only in the daemon:
# ask it for them (GetHistory), and add the saved log for what came before.
#
#   battery-history.sh [native-path]   native-path: UPower's NativePath of
#                                      the battery (BAT0); found when omitted.
set -uo pipefail

native=${1:-}
# How far back to ask the daemon; the page draws the last three hours, and
# one older reading is needed to draw a steady charge across all of them.
span=${MINIMAL_BATTERY_HISTORY_SPAN:-172800}
dir=${MINIMAL_UPOWER_HISTORY_DIR:-/var/lib/upower}

daemon_paths() {
    # upowerd's object path for a battery: battery_<basename of NativePath>
    # with - and @ as _, . as x and : as o (up_device_compute_object_path).
    if [[ -n $native ]]; then
        local id=${native##*/}
        id=${id//-/_}; id=${id//@/_}; id=${id//./x}; id=${id//:/o}
        printf '/org/freedesktop/UPower/devices/battery_%s\n' "$id"
    fi
    busctl --system --json=short call org.freedesktop.UPower /org/freedesktop/UPower \
        org.freedesktop.UPower EnumerateDevices 2>/dev/null \
        | jq -r '.data[0][]' 2>/dev/null | grep '/battery_'
}

from_daemon() {
    command -v busctl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 || return 0
    local path reply
    while IFS= read -r path; do
        [[ -n $path ]] || continue
        # resolution 100000: above any count, so upowerd returns every
        # reading instead of averaging them into buckets.
        reply=$(busctl --system --json=short call org.freedesktop.UPower "$path" \
            org.freedesktop.UPower.Device GetHistory suu charge "$span" 100000 2>/dev/null) || continue
        jq -r '
            ["unknown", "charging", "discharging", "empty", "fully-charged",
             "pending-charge", "pending-discharge"] as $states
            | .data[0][] | "\(.[0])\t\(.[1])\t\($states[.[2]] // "unknown")"' <<< "$reply" 2>/dev/null
        return 0
    done < <(daemon_paths | awk '!seen[$0]++')
}

from_file() {
    local file
    # Newest log: the battery in use (an old battery's log stops changing).
    file=$(find "$dir" -maxdepth 1 -name 'history-charge-*.dat' -printf '%T@ %p\n' 2>/dev/null \
        | sort -rn | head -n 1 | cut -d' ' -f2-)
    [[ -n $file && -r $file ]] && tail -n 800 -- "$file"
}

# Both sources overlap; keep one line per timestamp, the daemon's first.
{ from_daemon; from_file; } | awk -F'\t' 'NF >= 3 && !seen[$1]++' | sort -n -k1,1
exit 0
