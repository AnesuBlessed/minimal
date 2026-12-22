# Minimal's connected two-line Fish prompt. Source explicitly or install as
# functions/fish_prompt.fish. This file does not change Fish history or hooks.
function fish_prompt
    set -l last_status $status
    set -l state_home "$HOME/.local/state"
    if set -q XDG_STATE_HOME[1]; and test -n "$XDG_STATE_HOME"
        set state_home "$XDG_STATE_HOME"
    end
    set -l accent a899e6
    set -l palette "$state_home/minimal/palette.json"
    if test -z "$NO_COLOR"; and test "$TERM" != dumb; and test -r "$palette"
        set -l mode dark
        test -f "$state_home/minimal/app-theme/disabled"; and set mode follow
        # path mtime is a Fish builtin. Only spawn jq when the palette changes.
        set -l stamp "$mode:"(path mtime "$palette")
        if not set -q __minimal_stamp; or test "$__minimal_stamp" != "$stamp"
            set -g __minimal_stamp "$stamp"
            set -g __minimal_accent a899e6
            if type -q jq
                set -l token (command jq -r --arg mode "$mode" '(if $mode == "follow" and .mode == "light" then .light else .dark end).primary // empty' "$palette" 2>/dev/null)
                if string match -qr '^#[[:xdigit:]]{6}$' -- "$token"
                    set -g __minimal_accent (string sub -s 2 -- "$token")
                end
            end
        end
        set accent "$__minimal_accent"
    end
    set -l path "$PWD"
    if test -n "$HOME"; and test "$HOME" != /
        if test "$path" = "$HOME"
            set path '~'
        else if test (string sub -l (math (string length -- "$HOME") + 1) -- "$path") = "$HOME/"
            set path "~"(string escape --style=script -- (string sub -s (math (string length -- "$HOME") + 1) -- "$path"))
        else
            set path (string escape --style=script -- "$path")
        end
    else
        set path (string escape --style=script -- "$path")
    end
    set -l color ''
    set -l arrow ''
    set -l reset ''
    if test -z "$NO_COLOR"; and test "$TERM" != dumb
        set color (set_color "$accent")
        set arrow "$color"
        if test "$last_status" -ne 0
            set arrow (set_color red)
        end
        set reset (set_color normal)
    end
    printf '%s╭─ 󰉋  %s\n%s╰─➜ %s' "$color" "$path" "$arrow" "$reset"
end
