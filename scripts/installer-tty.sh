#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — tty1 safety-net deployment
# =============================================================================
#  Hooks a login on tty1 so Hyprland starts even when the SDDM greeter
#  fails (scripts/tty-session.sh). Called by install.sh; performs no other
#  changes.
#
#  Runs as its own process, so it reads what it needs from the environment
#  (ROOT_DIR, CONFIG_HOME, MINIMAL_LOGIN_SHELL) and defines its own log_info.
# =============================================================================
set -euo pipefail

ROOT_DIR=${ROOT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)}
CONFIG_HOME=${CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}}
log_info() { printf '[INFO]  %s\n' "$*"; }

# Safety net behind the SDDM login screen: a login on tty1 starts Hyprland
# (scripts/tty-session.sh), so a machine whose greeter fails still ends in
# the desktop without anyone typing start-hyprland. Hooked into the login
# shell only; Minimal owns the fish drop-in and a marked block elsewhere.
login_shell=${MINIMAL_LOGIN_SHELL:-$(getent passwd "${USER:-$(id -un)}" 2>/dev/null | cut -d: -f7)}
tty_hook_begin='# >>> minimal tty session >>>'
tty_hook_end='# <<< minimal tty session <<<'
tty_session_q=$(printf '%q' "$ROOT_DIR/scripts/tty-session.sh")
# Replace (or append) Minimal's marked block in a POSIX/bash/zsh profile.
minimal_profile_hook() {
    local file=$1 tmp
    tmp=$(mktemp) || return 1
    if [[ -f $file ]]; then
        awk -v b="$tty_hook_begin" -v e="$tty_hook_end" '
            $0 == b { skip = 1; next }
            $0 == e { skip = 0; next }
            !skip' "$file" > "$tmp"
    fi
    {
        printf '%s\n' "$tty_hook_begin"
        printf '# Start Hyprland after a login on tty1 (Minimal; the login screen is the normal way in).\n'
        printf 'if bash %s check; then exec bash %s start; fi\n' "$tty_session_q" "$tty_session_q"
        printf '%s\n' "$tty_hook_end"
    } >> "$tmp"
    if ! cmp -s "$tmp" "$file" 2>/dev/null; then
        cat -- "$tmp" > "$file"
    fi
    rm -f -- "$tmp"
}
case ${login_shell##*/} in
    fish)
        mkdir -p -- "$CONFIG_HOME/fish/conf.d"
        {
            printf '# Written by Minimal'"'"'s installer (rewritten on every install).\n'
            printf '# Start Hyprland after a login on tty1; the login screen is the normal way in.\n'
            printf 'if status is-login; and bash %s check\n' "$tty_session_q"
            printf '    exec bash %s start\n' "$tty_session_q"
            printf 'end\n'
        } > "$CONFIG_HOME/fish/conf.d/minimal-tty-session.fish"
        tty_hook="$CONFIG_HOME/fish/conf.d/minimal-tty-session.fish"
        ;;
    bash)
        # bash reads only the first of these; a new ~/.bash_profile would
        # hide an existing ~/.profile, so extend whichever is in use.
        if [[ -f $HOME/.bash_profile ]]; then tty_hook=$HOME/.bash_profile
        elif [[ -f $HOME/.bash_login ]]; then tty_hook=$HOME/.bash_login
        elif [[ -f $HOME/.profile ]]; then tty_hook=$HOME/.profile
        else
            tty_hook=$HOME/.bash_profile
            printf '[[ -f ~/.bashrc ]] && . ~/.bashrc\n' > "$tty_hook"
        fi
        minimal_profile_hook "$tty_hook"
        ;;
    zsh)
        tty_hook=$HOME/.zprofile
        minimal_profile_hook "$tty_hook"
        ;;
    *)
        tty_hook=""
        ;;
esac
if [[ -n $tty_hook ]]; then
    log_info "A login on tty1 starts Hyprland too (safety net behind SDDM): $tty_hook"
else
    log_info "Login shell ${login_shell:-unknown}: no tty1 autostart; SDDM is the way in."
fi
