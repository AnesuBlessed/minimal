#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Terminal Theme Integration
# =============================================================================
#  Protocol (consumed by services/AppearanceService.qml):
#    terminal-integrations.sh status            -> TERMINAL_THEMING=enabled|disabled
#    terminal-integrations.sh enable|disable
#  Foot is always themed through ~/.config/foot/colors.ini (written by
#  minimal-native). Kitty is themed through a managed include when present.
# =============================================================================
set -euo pipefail

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"

cmd="${1:-}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
PALETTE="$STATE_HOME/minimal/palette.json"
KITTY_DIR="$CONFIG_HOME/kitty"
KITTY_CONF="$KITTY_DIR/kitty.conf"
KITTY_THEME="$KITTY_DIR/minimal-theme.conf"
MARKER="# MINIMAL-MANAGED-TERMINAL"
MARKER_FILE="$STATE_HOME/minimal/terminal-managed"

require_palette() {
    [[ -f "$PALETTE" ]] || { echo "terminal-integrations: palette.json not found" >&2; exit 1; }
    command -v jq >/dev/null 2>&1 || { echo "terminal-integrations: jq is required" >&2; exit 1; }
    mode="$(jq -r '.mode // "dark"' "$PALETTE")"
    [[ "$mode" == "light" && -f "$STATE_HOME/minimal/app-theme/disabled" ]] || mode="dark"
    # shellcheck disable=SC2034 # used by token() in lib-common.sh
group="$(jq -c --arg m "$mode" '.[$m] // .dark // {}' "$PALETTE")"
}


write_kitty() {
    local accent surface text muted container tmp
    accent="$(token primary)"
    surface="$(token surface)"
    text="$(token onSurface)"
    muted="$(token onSurfaceVariant)"
    container="$(token surfaceContainer)"
    mkdir -p "$KITTY_DIR"
    # Kitty reads its config files in place; publish the generated palette
    # through a sibling temporary file so it can never start with half of it.
    tmp=$(mktemp "$KITTY_DIR/.minimal-theme.XXXXXXXX") || return 1
    if ! cat > "$tmp" <<EOF
# Minimal generated terminal palette — do not edit.
background      $surface
foreground      $text
cursor          $accent
selection_background $container
selection_foreground $text
url_color       $accent
active_border_color $accent
inactive_border_color $muted
color0  $surface
color1  $(token error)
color2  $(token success)
color3  $(token warning)
color4  $accent
color5  $(token tertiary)
color6  $(token secondary)
color7  $text
color8  $container
color9  $(token error)
color10 $(token success)
color11 $(token warning)
color12 $accent
color13 $(token tertiary)
color14 $(token secondary)
color15 $text
EOF
    then
        rm -f -- "$tmp"
        return 1
    fi
    chmod 644 "$tmp" 2>/dev/null || true
    mv -f -- "$tmp" "$KITTY_THEME" || { rm -f -- "$tmp"; return 1; }
}

kitty_include_present() { [[ -f "$KITTY_CONF" ]] && grep -qF "$MARKER" "$KITTY_CONF"; }

case "$cmd" in
    status)
        if [[ -f "$MARKER_FILE" ]]; then
            echo "TERMINAL_THEMING=enabled"
        else
            echo "TERMINAL_THEMING=disabled"
        fi
        ;;

    enable)
        require_palette
        mkdir -p "$STATE_HOME/minimal"
        if [[ -d "$KITTY_DIR" ]]; then
            write_kitty
            if [[ -f "$KITTY_CONF" ]] && ! kitty_include_present; then
                printf '\n%s\ninclude %s\n' "$MARKER" "$KITTY_THEME" >> "$KITTY_CONF"
            elif [[ ! -f "$KITTY_CONF" ]]; then
                printf '%s\ninclude %s\n' "$MARKER" "$KITTY_THEME" > "$KITTY_CONF"
            fi
        fi
        : > "$MARKER_FILE"
        echo "TERMINAL_THEMING=enabled"
        ;;

    disable)
        if [[ -f "$KITTY_CONF" ]] && kitty_include_present; then
            # Rewrite through a unique sibling so a concurrent start cannot
            # clash on a fixed .tmp name, and keep the file's mode.
            conf_tmp=$(mktemp "$KITTY_CONF.XXXXXXXX") || { echo "terminal-integrations: cannot rewrite $KITTY_CONF" >&2; exit 1; }
            if awk -v marker="$MARKER" '
                index($0, marker) { skip = 1; next }
                skip { skip = 0; next }
                { print }
            ' "$KITTY_CONF" > "$conf_tmp"; then
                chmod "$(stat -c %a -- "$KITTY_CONF")" "$conf_tmp" 2>/dev/null || true
                mv -f -- "$conf_tmp" "$KITTY_CONF" || { rm -f -- "$conf_tmp"; exit 1; }
            else
                rm -f -- "$conf_tmp"
                echo "terminal-integrations: cannot rewrite $KITTY_CONF" >&2
                exit 1
            fi
        fi
        rm -f "$KITTY_THEME" "$MARKER_FILE"
        echo "TERMINAL_THEMING=disabled"
        ;;

    *)
        echo "Usage: terminal-integrations.sh {status|enable|disable}" >&2
        exit 1
        ;;
esac
