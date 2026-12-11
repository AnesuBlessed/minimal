#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — External Theme Integration (hyprlock palette ownership)
# =============================================================================
#  Protocol (consumed by services/AppearanceService.qml):
#    manage-theme-integration.sh hyprlock enable|disable|refresh
# =============================================================================
set -euo pipefail

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"

target="${1:-}"
action="${2:-}"
CONFIG_HOME="$(config_home)"
STATE_HOME="$(state_home)"
HYPRLOCK="$CONFIG_HOME/hypr/hyprlock.conf"
BACKUP="$STATE_HOME/minimal/hyprlock.backup"
PALETTE="$STATE_HOME/minimal/palette.json"
BEGIN="# >>> MINIMAL PALETTE"
END="# <<< MINIMAL PALETTE"
MARKER="$STATE_HOME/minimal/hyprlock-managed"
ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"

[[ "$target" == "hyprlock" ]] || { echo "manage-theme-integration: unsupported target '$target'" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "manage-theme-integration: jq is required" >&2; exit 1; }

palette_block() {
    local mode group
    mode="$(jq -r '.mode // "dark"' "$PALETTE")"
    [[ "$mode" == "light" ]] || mode="dark"
    group="$(jq -c --arg m "$mode" '.[$m] // .dark // {}' "$PALETTE")"
    rgb() {
        local hex="${1#\#}"
        if [[ ${#hex} -ne 6 ]]; then printf 'rgb(168, 153, 230)'; return; fi
        printf 'rgb(%d, %d, %d)' "0x${hex:0:2}" "0x${hex:2:2}" "0x${hex:4:2}"
    }
    rgba() {
        local hex="${1#\#}" alpha="$2"
        if [[ ${#hex} -ne 6 ]]; then printf 'rgba(168, 153, 230, %s)' "$alpha"; return; fi
        printf 'rgba(%d, %d, %d, %s)' \
            "0x${hex:0:2}" "0x${hex:2:2}" "0x${hex:4:2}" "$alpha"
    }
    local accent surface text muted warning
    accent="$(token primary)"
    surface="$(token surface)"
    text="$(token onSurface)"
    muted="$(token onSurfaceVariant)"
    warning="$(token error)"
    printf '%s\n' "$BEGIN"
    printf '$accent   = %s\n' "$(rgb "$accent")"
    printf '$base     = %s\n' "$(rgb "$surface")"
    printf '$surface  = %s\n' "$(rgba "$(token surfaceContainer)" 0.75)"
    printf '$border   = %s\n' "$(rgba "$(token outlineVariant)" 0.35)"
    printf '$text     = %s\n' "$(rgb "$text")"
    printf '$muted    = %s\n' "$(rgb "$muted")"
    printf '$critical = %s\n' "$(rgb "$warning")"
    printf '$popup    = %s\n' "$(rgba "$(token surfaceContainerHigh)" 0.92)"
    printf '%s\n' "$END"
}

replace_block() {
    local source="$1"
    awk -v begin="$BEGIN" -v end="$END" -v blockfile="$source" '
        BEGIN { inside = 0 }
        index($0, begin) { while ((getline line < blockfile) > 0) print line; inside = 1; next }
        index($0, end) { inside = 0; next }
        inside { next }
        { print }
    ' "$HYPRLOCK" > "$HYPRLOCK.tmp" && mv "$HYPRLOCK.tmp" "$HYPRLOCK"
}

# The lock screen's weekday is painted in Hyprlock's text colour, which is
# the palette's onSurface only while Minimal manages Hyprlock's colours.
repaint_lock_date() {
    local native="$ROOT_DIR/build/minimal-native"
    [[ -x "$native" ]] || return 0
    "$native" lock-date >/dev/null 2>&1 </dev/null &
}

case "$action" in
    enable)
        [[ -f "$HYPRLOCK" ]] || { echo "manage-theme-integration: hyprlock.conf not found" >&2; exit 1; }
        [[ -f "$PALETTE" ]] || { echo "manage-theme-integration: palette.json not found" >&2; exit 1; }
        mkdir -p "$STATE_HOME/minimal"
        if [[ ! -f "$BACKUP" ]]; then cp -f "$HYPRLOCK" "$BACKUP"; fi
        palette_block > "$STATE_HOME/minimal/hyprlock-palette.conf"
        replace_block "$STATE_HOME/minimal/hyprlock-palette.conf"
        : > "$MARKER"
        repaint_lock_date
        echo "MANAGED=true"
        ;;

    refresh)
        if [[ -f "$MARKER" && -f "$PALETTE" && -f "$HYPRLOCK" ]]; then
            palette_block > "$STATE_HOME/minimal/hyprlock-palette.conf"
            replace_block "$STATE_HOME/minimal/hyprlock-palette.conf"
        fi
        echo "MANAGED=true"
        ;;

    disable)
        if [[ -f "$BACKUP" ]]; then
            cp -f "$BACKUP" "$HYPRLOCK"
            rm -f "$BACKUP"
        fi
        rm -f "$MARKER" "$STATE_HOME/minimal/hyprlock-palette.conf"
        repaint_lock_date
        echo "MANAGED=false"
        ;;

    *)
        echo "Usage: manage-theme-integration.sh hyprlock {enable|disable|refresh}" >&2
        exit 1
        ;;
esac