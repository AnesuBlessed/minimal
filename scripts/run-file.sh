#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — run a file from Thunar (or anything that opens files)
# =============================================================================
# The "Run" app behind double clicks on scripts and AppImages
# (minimal-run.desktop, written by scripts/default-apps.sh):
#
#   shell scripts  run in a terminal window, from their own folder, with
#                  their shebang (bash when they have none); the window
#                  stays open at the end with the exit status, so output and
#                  errors can be read. The script needs no execute bit.
#   AppImages      start directly, without a terminal (made executable for
#                  you first, as every AppImage needs).
#
# To edit a script instead: right click → Open With → Mousepad (or your
# editor).
#
#   run-file.sh FILE
#   run-file.sh --inside FILE   (internal: the part that runs in the terminal)
set -uo pipefail

notify() {
    command -v notify-send >/dev/null 2>&1 \
        && notify-send -a Minimal -i dialog-error "$1" "$2" >/dev/null 2>&1 &
}

# The interpreter line of a script, as words; bash when there is none.
# `#!/usr/bin/env -S cmd args` is env's own syntax and works as it is.
interpreter_for() {
    local first=""
    IFS= read -r first < "$1" 2>/dev/null || true
    first=${first%$'\r'}
    if [[ $first == '#!'* ]]; then
        printf '%s\n' "${first#\#!}"
    else
        printf 'bash\n'
    fi
}

# The terminal part: runs the script and keeps the window open.
inside() {
    local file=$1 status _
    local -a interpreter
    cd -- "$(dirname -- "$file")" || exit 1
    printf '\e]2;%s\a' "$(basename -- "$file")"
    printf '\e[2m▶ %s\e[0m\n\n' "$file"
    read -r -a interpreter <<< "$(interpreter_for "$file")"
    if [[ ${#interpreter[@]} -eq 0 ]]; then
        interpreter=(bash)
    fi
    if [[ -x $file && -f $file ]]; then
        "$file"
    else
        "${interpreter[@]}" "$file"
    fi
    status=$?
    printf '\n'
    if (( status == 0 )); then
        printf '\e[2m── Finished · press Enter to close ──\e[0m'
    else
        printf '\e[31m── Exited with status %d · press Enter to close ──\e[0m' "$status"
    fi
    IFS= read -r _ || true
    exit "$status"
}

# The first terminal that is installed, running `run-file.sh --inside FILE`.
open_terminal() {
    local self=$1 file=$2
    if command -v foot >/dev/null 2>&1; then
        exec foot --app-id=minimal-run --title="$(basename -- "$file")" \
            -- bash "$self" --inside "$file"
    elif command -v kitty >/dev/null 2>&1; then
        exec kitty --class=minimal-run --title="$(basename -- "$file")" \
            -- bash "$self" --inside "$file"
    elif command -v alacritty >/dev/null 2>&1; then
        exec alacritty --class=minimal-run --title="$(basename -- "$file")" \
            -e bash "$self" --inside "$file"
    elif command -v xterm >/dev/null 2>&1; then
        exec xterm -class minimal-run -T "$(basename -- "$file")" \
            -e bash "$self" --inside "$file"
    fi
    notify "Could not run $(basename -- "$file")" "No terminal is installed (Minimal uses foot)."
    exit 1
}

is_appimage() {
    case "${1,,}" in
        *.appimage) return 0 ;;
    esac
    # Type 2 AppImages carry "AI\x02" at offset 8, type 1 "AI\x01".
    local magic
    magic=$(od -An -tx1 -j8 -N3 -- "$1" 2>/dev/null | tr -d ' \n')
    [[ $magic == 414901 || $magic == 414902 ]]
}

if [[ ${1:-} == --inside ]]; then
    inside "${2:?}"
fi

file=${1:-}
# A file:// URI (some apps pass %u even for local files).
if [[ $file == file://* ]]; then
    file=${file#file://}
    file=$(printf '%b' "${file//%/\\x}")
fi
if [[ -z $file || ! -f $file ]]; then
    notify "Nothing to run" "${file:-No file was given.}"
    exit 2
fi
file=$(realpath -- "$file")

if is_appimage "$file"; then
    if [[ ! -x $file ]] && ! chmod u+x -- "$file" 2>/dev/null; then
        notify "Could not run $(basename -- "$file")" "It cannot be made executable here."
        exit 1
    fi
    cd -- "$(dirname -- "$file")" || exit 1
    setsid -f -- "$file" </dev/null >/dev/null 2>&1
    exit 0
fi

open_terminal "$(realpath -- "${BASH_SOURCE[0]}")" "$file"
