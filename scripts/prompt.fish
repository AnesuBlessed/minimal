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
    if type -q jq; and test -r "$palette"
        set -l group dark
        if test -f "$state_home/minimal/app-theme/disabled"
            set group (command jq -r 'if .mode == "light" then "light" else "dark" end' "$palette" 2>/dev/null)
        end
        set -l token (command jq -r --arg group "$group" '.[$group].primary // empty' "$palette" 2>/dev/null)
        if string match -qr '^#[[:xdigit:]]{6}$' -- "$token"
            set accent (string sub -s 2 -- "$token")
        end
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
