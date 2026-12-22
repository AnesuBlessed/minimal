#!/usr/bin/env bash
# Minimal two-line Bash prompt. Source from an interactive ~/.bashrc. Existing
# PROMPT_COMMAND hooks are preserved; this script never edits shell history.
[[ $- == *i* ]] || return 0
_MINIMAL_REFRESH_AT=0

_minimal_prompt() {
    local last_status=$? color reset path state file_hex
    state=${XDG_STATE_HOME:-$HOME/.local/state}/minimal/palette.json
    color='\033[38;2;168;153;230m'
    # Reuse the validated colour across commands. Only refresh once every
    # five seconds, even when a prompt hook redraws several times per command.
    if [[ -z ${NO_COLOR:-} && ${TERM:-} != dumb && -r $state ]]; then
        if (( SECONDS >= ${_MINIMAL_REFRESH_AT:-0} )); then
            _MINIMAL_REFRESH_AT=$((SECONDS+5))
            local group=dark
            [[ -f ${XDG_STATE_HOME:-$HOME/.local/state}/minimal/app-theme/disabled ]] && group=follow
            file_hex=$(jq -r --arg mode "$group" '(if $mode == "follow" and .mode == "light" then .light else .dark end).primary // empty' "$state" 2>/dev/null)
            if [[ $file_hex =~ ^#[[:xdigit:]]{6}$ ]]; then
                printf -v color '\033[38;2;%d;%d;%dm' "$((16#${file_hex:1:2}))" "$((16#${file_hex:3:2}))" "$((16#${file_hex:5:2}))"
            fi
            _MINIMAL_PROMPT_COLOR=$color
        fi
        color=${_MINIMAL_PROMPT_COLOR:-$color}
    fi
    # A non-recursively expanded PS1 variable prevents directory names containing
    # shell substitutions from being executed. %q also escapes control bytes.
    path=$PWD
    if [[ -n ${HOME:-} && ( $path == "$HOME" || $path == "$HOME/"* ) ]]; then
        path=${path#"$HOME"}
        if [[ -n $path ]]; then
            printf -v _MINIMAL_PROMPT_PATH '%q' "$path"
            _MINIMAL_PROMPT_PATH="~${_MINIMAL_PROMPT_PATH}"
        else
            _MINIMAL_PROMPT_PATH='~'
        fi
    else
        printf -v _MINIMAL_PROMPT_PATH '%q' "$path"
    fi
    reset='\033[0m'
    local arrowcolor=$color
    ((last_status != 0)) && arrowcolor='\033[31m'
    if [[ -n ${NO_COLOR:-} || ${TERM:-} == dumb ]]; then color=; arrowcolor=; reset=; fi
    # Convert the literal escape codes into Bash's non-printing PS1 regions.
    printf -v PS1 '\\[%b\\]╭─ 󰉋  ${_MINIMAL_PROMPT_PATH}\n\\[%b\\]╰─➜ \\[%b\\]' "$color" "$arrowcolor" "$reset"
    # Keep the previous status observable to hooks installed after ours.
    return "$last_status"
}

if [[ ${_MINIMAL_PROMPT_INSTALLED:-} != 1 ]]; then
    _MINIMAL_PROMPT_INSTALLED=1
    if declare -p PROMPT_COMMAND 2>/dev/null | grep -q '^declare -a'; then
        PROMPT_COMMAND=(_minimal_prompt "${PROMPT_COMMAND[@]}")
    elif [[ -n ${PROMPT_COMMAND:-} ]]; then
        PROMPT_COMMAND="_minimal_prompt; $PROMPT_COMMAND"
    else
        PROMPT_COMMAND=_minimal_prompt
    fi
fi
