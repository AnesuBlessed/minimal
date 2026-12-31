#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Theme Export (palette.json -> portable consumer files)
# =============================================================================
#  Protocol (consumed by services/ThemeExportService.qml):
#    export-theme.sh <palettePath> <dark|light> <exportDir> <hyprlockEnabled>
# =============================================================================
set -euo pipefail

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"

palette="${1:-}"
mode="${2:-dark}"
export_dir="${3:-}"
hyprlock="${4:-false}"

[[ -n "$palette" && -f "$palette" ]] || { echo "export-theme: palette not found: $palette" >&2; exit 1; }
[[ -n "$export_dir" ]] || { echo "export-theme: missing export directory" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "export-theme: jq is required" >&2; exit 1; }
[[ "$mode" == "light" ]] || mode="dark"

mkdir -p "$export_dir"

# Publish through a sibling temporary file and rename it into place: foot,
# Rofi, the lock screen and the Settings page read these files while the
# export runs, and must never see a half-written one. Same rule as the Rust
# writers in native/src (config.rs, transaction.rs).
write_atomic() {
    local target=$1 tmp
    tmp=$(mktemp "$target.XXXXXXXX") || return 1
    if cat > "$tmp"; then
        chmod 644 "$tmp" 2>/dev/null || true
        if mv -f -- "$tmp" "$target"; then return 0; fi
    fi
    rm -f -- "$tmp"
    return 1
}

# shellcheck disable=SC2034 # used by token() in lib-common.sh
group="$(jq -c --arg m "$mode" '.[$m] // .dark // {}' "$palette")"

hex_rgb() {
    local hex="${1#\#}"
    if [[ ${#hex} -ne 6 ]]; then printf 'rgb(168, 153, 230)'; return; fi
    printf 'rgb(%d, %d, %d)' "0x${hex:0:2}" "0x${hex:2:2}" "0x${hex:4:2}"
}

accent="$(token primary)"
surface="$(token surface)"
text="$(token onSurface)"
container="$(token surfaceContainer)"
outline="$(token outline)"

write_atomic "$export_dir/colors.conf" <<EOF
# Minimal theme export (mode: $mode) — generated, do not edit.
\$accent = $(hex_rgb "$accent")
\$base   = $(hex_rgb "$surface")
\$surface = $(hex_rgb "$container")
\$text   = $(hex_rgb "$text")
\$muted  = $(hex_rgb "$outline")
EOF

write_atomic "$export_dir/hyprland-colors.lua" <<EOF
return {
    accent        = "0xff${accent#\#}",
    bg            = "0xff${surface#\#}",
    fg            = "0xff${text#\#}",
    surface       = "0xff${container#\#}",
}
EOF

# jq writes through the same temporary-then-rename path, so a failed export
# cannot leave an empty palette.json behind.
palette_tmp=$(mktemp "$export_dir/.palette.json.XXXXXXXX") || exit 1
if jq -S . "$palette" > "$palette_tmp"; then
    chmod 644 "$palette_tmp" 2>/dev/null || true
    mv -f -- "$palette_tmp" "$export_dir/palette.json" || { rm -f -- "$palette_tmp"; exit 1; }
else
    rm -f -- "$palette_tmp"
    echo "export-theme: could not rewrite palette.json" >&2
    exit 1
fi
printf '%s\n' "$mode" | write_atomic "$export_dir/mode" || exit 1

if [[ "$hyprlock" == "true" ]]; then
    # This script sits in the checkout's scripts/ directory, so the root is
    # known here; do not guess ~/.config/minimal (it ignores XDG_CONFIG_HOME
    # and silently stopped refreshing the lock screen palette).
    "$ROOT_DIR/scripts/manage-theme-integration.sh" hyprlock refresh >/dev/null 2>&1 || true
    # The lock screen's date images need nothing here: minimal-native paints
    # them with the palette itself (native/src/lock_date.rs).
fi

# Re-tint the generated GTK icon theme from the new palette. Best effort:
# icons must never fail a theme export, and startup rebuilds them anyway.
"$ROOT_DIR/scripts/app-theme.sh" icons >/dev/null 2>&1 || true

echo "EXPORTED=$export_dir"