# Opt-in interactive integration. Keep Fish in charge of the session and
# run only explicitly submitted, identifiable snippets in child interpreters.
set -l minimal_scripts (path dirname (path resolve (status current-filename)))
source "$minimal_scripts/prompt.fish"

function __minimal_interpreter --argument-names code
    if string match -q '#!*' -- "$code"
        # A whole pasted script. Do not interpret a path, options or a custom
        # command from the header as shell code. A lone comment stays in Fish.
        set -l parts (string split -m1 \n -- "$code")
        test (count $parts) -eq 2; and test -n "$parts[2]"; or return 1
        set -l lang (string match -rg '^#![ \t]*(?:(?:/usr)?/bin/|/usr/local/bin/)(?:env[ \t]+)?(bash|sh|fish|python3?|node|ruby|perl)[ \t]*$' -- "$parts[1]")
        test -n "$lang"; or return 2
        printf '%s\n' "$lang"
        return
    end
    # Only look at command starts. An ordinary quoted argument mentioning
    # Bash syntax must never send a Fish command to another interpreter.
    if string match -rq '^[ \t]*(?:echo\s+\$\(\(|\[\[\s|\(\(|[A-Za-z_]\w*=\(|(?:declare|shopt|mapfile|readarray)\s|(?:if|while|until|for)\s[^\n]*?(?:;|\n)\s*(?:then|do)\b|[A-Za-z_]\w*\s*\(\)\s*\{|[A-Za-z_]\w*=[^\s;]+(?:;|\n|$))' -- "$code"
        command bash --noprofile --norc -n -c "$code" 2>/dev/null; or return 1
        printf 'bash\n'
        return
    end
    return 1
end

function __minimal_submit
    set -l code (commandline -b | string collect)
    if test -n "$code"; and not commandline --paging-mode
        set -l lang (__minimal_interpreter "$code")
        if test $status -eq 2
            printf '\nUnsupported script header. Edit the header or run the interpreter explicitly.\n' >&2
            commandline -f repaint
            return
        end
        if test -n "$lang"
            set -l flag -c
            switch "$lang"
                case node perl ruby
                    set flag -e
            end
            # Escape the entire buffer as one literal argument. Never eval,
            # retry a failed command, or execute anything during a paste.
            commandline -r -- " command $lang $flag "(string escape -- "$code")
        end
    end
    commandline -f execute
end

if status is-interactive
    # The greeting runs fastfetch (including a package scan) and jq. Show it
    # once per login — the runtime directory is cleared at logout — so later
    # terminals reach the prompt immediately. MINIMAL_GREETING=0 disables it.
    function fish_greeting --inherit-variable minimal_scripts
        if isatty stdout
            set -l show 1
            test "$MINIMAL_GREETING" = 0; and set show 0
            set -l marker ""
            test -n "$XDG_RUNTIME_DIR"; and set marker "$XDG_RUNTIME_DIR/minimal-greeting-shown"
            if test -n "$marker"; and test -e "$marker"
                set show 0
            end
            if test $show -eq 1
                test -n "$marker"; and touch "$marker" 2>/dev/null
                MINIMAL_GREETING_SHELL=fish "$minimal_scripts/minimal-fastfetch.sh"
            end
        end
    end
    # Match Bash's compact directory view. Keep the separate ll/la/lt tools.
    function ls --wraps ls
        command ls --color=auto $argv
    end
    if not set -q MINIMAL_NATIVE_FISH
        bind \r __minimal_submit
    end
end
