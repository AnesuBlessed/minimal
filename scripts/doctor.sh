#!/usr/bin/env bash

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"
# =============================================================================
#  MINIMAL — minimal-doctor: one report with everything needed to debug
# =============================================================================
# Collects, into one text file you can share:
#   - versions: Minimal (commit), Quickshell, Hyprland, kernel, distribution;
#   - passive session checks without launching panels or recording the screen;
#   - the session helpers' state and their journal warnings since boot;
#   - the shell's own errors (quickshell log) and its restart log;
#   - Hyprland's config errors.
# It never collects passwords, tokens, environment dumps or file contents
# outside Minimal; home paths are shortened to ~.
#
#   minimal-doctor            write ~/minimal-report-<date>.txt and say where
#   minimal-doctor --stdout   print the report instead
set -uo pipefail

ROOT=$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/.." && pwd -P)
STATE=$(state_home)/minimal

section() { printf '\n===== %s =====\n' "$1"; }
# Run with a time limit, so one stuck tool cannot hang the report.
run() { if have timeout; then timeout 20 "$@" 2>&1; else "$@" 2>&1; fi; }

report() {
    printf 'Minimal report, %s\n' "$(date '+%F %T %Z')"

    section "Versions"
    printf 'minimal     %s\n' "$(git -C "$ROOT" log -1 --format='%h %cs %s' 2>/dev/null || echo unknown)"
    if [[ -n $(git -C "$ROOT" status --porcelain 2>/dev/null) ]]; then
        printf 'minimal     local changes present\n'
    fi
    have quickshell && printf 'quickshell  %s\n' "$(run quickshell --version | head -n 1)"
    if have quickshell && have pacman; then
        qs_status=$(run bash "$ROOT/scripts/quickshellctl.sh" status 2>/dev/null || true)
        printf 'quickshell  Qt built %s, system %s\n' \
            "$(sed -n 's/^BUILD_QT=//p' <<< "$qs_status")" \
            "$(sed -n 's/^SYSTEM_QT=//p' <<< "$qs_status")"
    fi
    have hyprctl && printf 'hyprland    %s\n' "$(run hyprctl version | head -n 1)"
    printf 'rollback    %s\n' "$(bash "$ROOT/scripts/rollback.sh" status 2>/dev/null || echo unknown)"
    printf 'kernel      %s\n' "$(uname -r)"
    [[ -r /etc/os-release ]] && printf 'system      %s\n' "$(. /etc/os-release; echo "${PRETTY_NAME:-$NAME}")"
    printf 'memory      %s\n' "$(free -h 2>/dev/null | awk '/^Mem:/ { print $2 " total, " $7 " available" }')"

    section "Self-check"
    run bash "$ROOT/scripts/self-check.sh" --passive | sed 's/\x1b\[[0-9;]*m//g' \
        || printf 'FAIL Self-check failed or timed out. Review the output above.\n'

    section "Session helpers"
    run bash "$ROOT/scripts/session-services.sh" status
    if have systemctl; then
        run systemctl --user --no-pager --lines=0 status minimal-session.target \
            minimal-polkit.service minimal-usbd.service minimal-clipboard-text.service \
            minimal-clipboard-image.service minimal-hypridle.service \
            | grep -E '^[●○×]|Active:|Main PID' || true
    fi
    if have journalctl; then
        section "Helper warnings since boot"
        run journalctl --user -b --no-pager -o short-monotonic -p warning -n 80 \
            -u 'minimal-*' | tail -n 80
    fi

    section "Shell errors (quickshell log)"
    if have quickshell; then
        run quickshell log -p "$ROOT" -t 400 --no-color \
            | grep -E -i 'error|warn|unavailable|failed|cannot|illegal' | tail -n 60
    fi

    section "Minimal cache (preview only)"
    run bash "$ROOT/scripts/cache-care.sh" --report

    section "Performance (5 s sample)"
    run bash "$ROOT/scripts/perf-snapshot.sh" 5

    section "Lid and sleep history"
    if [[ -r /sys/power/mem_sleep ]]; then
        printf 'Sleep modes (active in brackets)  %s\n' "$(< /sys/power/mem_sleep)"
    fi
    if have journalctl; then
        for boot in -1 0; do
            printf 'Boot %s\n' "$boot"
            run journalctl --no-pager -o short-iso -b "$boot" -n 12 \
                -g 'Lid (closed|opened)|PM: suspend (entry|exit)|Reached target System Shutdown|Linux version '
        done
    fi

    section "Shell restarts"
    tail -n 20 "$STATE/shell-restarts.log" 2>/dev/null || echo "none"

    section "Hyprland config errors"
    have hyprctl && run hyprctl configerrors | head -n 30
}

if [[ ${1:-} == --stdout ]]; then
    report | sed "s#$HOME#~#g"
    exit 0
fi
out=$HOME/minimal-report-$(date +%Y%m%d-%H%M).txt
report | sed "s#$HOME#~#g" > "$out"
printf 'Report written to %s\n' "${out/#$HOME/\~}"
# The failed checks, so the answer is on screen at once.
problems=$(grep -E '^  FAIL  |^FAIL ' "$out" | sed -E 's/^ *FAIL +//' | head -n 10)
if [[ -n $problems ]]; then
    printf 'Failed checks:\n'
    printf '  - %s\n' "${problems//$'\n'/$'\n'  - }"
else
    printf 'No failed checks.\n'
fi
