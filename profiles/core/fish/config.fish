# Minimal core — fish. No plugin framework, no background jobs; the prompt
# is one builtin-only line so shell start forks nothing.
set -g fish_greeting

# Point these at your editor of choice (left unset on purpose here).
# set -gx EDITOR nvim

abbr -a ll 'ls -l'
abbr -a gs 'git status'
abbr -a .. 'cd ..'

function fish_prompt
    printf '%s %s> ' (prompt_pwd) (set_color normal)
end
