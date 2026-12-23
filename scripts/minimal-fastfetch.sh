#!/usr/bin/env bash
# The default fastfetch config invokes this renderer; a separate config gathers
# data as JSON so it cannot recursively invoke itself. No Python at runtime.
set -u
# Bash counts UTF-8 characters (not bytes) when sizing frames. On systems
# configured for a non-UTF-8 locale, use an installed C.UTF-8 locale if present.
if [[ ${LC_ALL:-${LC_CTYPE:-${LANG:-}}} != *[Uu][Tt][Ff]*8* ]] && locale -a 2>/dev/null | grep -qi '^c\.utf-\?8$'; then
    export LC_ALL=C.UTF-8
fi
# The installed scripts directory is normally a symlink into the checkout.
# Resolve it physically before going up, otherwise Bash's logical `..` points
# at ~/.config/minimal/fastfetch instead of the checkout's data configuration.
script_dir=${BASH_SOURCE[0]%/*}
[[ $script_dir != "${BASH_SOURCE[0]}" ]] || script_dir=.
here=$(cd -P -- "$script_dir" && cd -P -- ../fastfetch && pwd -P)
state=${XDG_STATE_HOME:-$HOME/.local/state}/minimal/palette.json
if ! command -v jq >/dev/null 2>&1 || ! command -v fastfetch >/dev/null 2>&1; then
    printf 'Minimal fastfetch requires fastfetch and jq.\n' >&2; exit 1
fi
palette_mode=dark
[[ -f ${XDG_STATE_HOME:-$HOME/.local/state}/minimal/app-theme/disabled ]] && palette_mode=follow
[[ -f $state && -r $state ]] || state=/dev/null
collect() {
    # Start the parser with Fastfetch. One pass supplies the measurements,
    # terminal geometry and palette without a second jq or stty on startup.
    mapfile -t data < <(fastfetch --config "$here/data.jsonc" --format json 2>/dev/null |
      jq -r --rawfile palette "$state" --arg preference "$palette_mode" '
      def colors:
        (try ($palette | fromjson | objects) catch {}) // {} |
        (if $preference == "follow" and .mode == "light" then .light else .dark end) |
        (objects // {}) |
        [.primary // "#a899e6", .outline // "#8c8296", .warning // "#e4b35e",
         .error // "#ff6b81", .secondary // "#9bc4c8", .tertiary // "#e0a9c5"] | @tsv;
      def r($t): (map(select(.type == $t))[0].result // null);
      def text: if . == null or . == "" then "Unavailable" else tostring end;
      # Restrict external data to one-cell printable ASCII; unknown/wide glyphs
      # become question marks instead of breaking frames or executing controls.
      def clean: explode | map(if . >= 32 and . <= 126 then . else 63 end) | implode;
      if type != "array" then [] else . end |
      [ (r("OS").prettyName | text),
        ((r("Kernel") | if . then ((.name // "Linux") + " " + (.release // "")) else null end) | text),
        (r("Uptime").uptime | if type == "number" then (((. / 3600000 | floor) | tostring) + "h " + (((. / 60000 | floor) % 60) | tostring) + "m") else "Unavailable" end),
        (r("Packages").all | text),
        (r("WM").prettyName // r("WM").processName | text),
        (r("Shell").prettyName // r("Shell").processName | text),
        (r("Terminal").prettyName // r("Terminal").processName | text),
        (r("Display") | if type == "array" and length > 0 then .[0] |
          if (.output.width // 0) > 0 and (.output.height // 0) > 0 then ((.output.width|tostring) + " x " + (.output.height|tostring))
          elif (.width // 0) > 0 and (.height // 0) > 0 then ((.width|tostring) + " x " + (.height|tostring))
          else "Unavailable" end else "Unavailable" end),
        (r("CPU").cpu // r("CPU").name | text),
        (r("GPU") | if type == "array" and length > 0 then (.[0].name // "Unavailable") else "Unavailable" end),
        (r("Memory").used | text), (r("Memory").total | text),
        # Fastfetch versions may report used bytes directly or only total/free.
        (r("Disk")[0].bytes | if (.used | type) == "number" then .used
          elif (.total | type) == "number" and (.free | type) == "number"
            and .free >= 0 and .free <= .total then .total - .free
          else null end | text),
        (r("Disk")[0].bytes.total | text),
        (r("TerminalSize") | [.columns, .rows, .width, .height] | map(. // 0) | join(" "))
      ] | (.[] | clean), colors' 2>/dev/null)
}
collect
# Hex tokens are validated before being embedded in escape sequences.
read -r accent muted warning error secondary tertiary <<< "${data[15]:-}"
color() { local v=$2; [[ $v =~ ^#[[:xdigit:]]{6}$ ]] || v='#a899e6'; printf -v "$1" '\033[38;2;%d;%d;%dm' "$((16#${v:1:2}))" "$((16#${v:3:2}))" "$((16#${v:5:2}))"; }
if [[ -z ${NO_COLOR:-} && ${TERM:-} != dumb ]]; then
    color A "${accent:-}"; color M "${muted:-}"; color W "${warning:-}"; color E "${error:-}"; color S "${secondary:-}"; color T "${tertiary:-}"; R=$'\033[0m'
else A='' M='' W='' E='' S='' T='' R=''; fi
# Keep untrusted machine data inside the frame, without control sequences.
clip() { local v=${1:-Unavailable} n=$2; (( ${#v} > n )) && v="${v:0:n-1}…"; REPLY=$v; }
repeat() { local c=$1 n=$2 s=''; while (( n-- > 0 )); do s+=$c; done; REPLY=$s; }
cols=${COLUMNS:-}
# Reuse Fastfetch's terminal snapshot when available instead of starting stty.
read -r tc tr tw th <<< "${data[14]:-}"
if [[ -t 0 && ${tc:-} =~ ^[1-9][0-9]{0,3}$ && ${tr:-} =~ ^[1-9][0-9]{0,3}$ ]]; then
    cols=$tc
    tty_rows=$tr
elif [[ -t 0 ]]; then
    read -r tty_rows tty_cols < <(stty size 2>/dev/null) || :
    [[ ${tty_cols:-} =~ ^[1-9][0-9]*$ ]] && cols=$tty_cols
fi
if [[ ! $cols =~ ^[0-9]+$ ]]; then
    cols=$( (stty size < /dev/tty) 2>/dev/null | awk '{print $2}')
    [[ $cols =~ ^[0-9]+$ ]] || cols=$(tput cols 2>/dev/null || printf 80)
fi
[[ $cols =~ ^[0-9]+$ ]] || cols=80
cols=$((10#$cols))
# Very narrow terminals cannot fit the artwork or boxes. Never force overflow.
live=0
[[ ${1:-} == --live && -t 0 && -t 1 ]] && live=1
if (( cols < 30 )); then
    tiny() {
        local item erase=''
        (( live )) && erase=$'\033[K'
        for item in "Minimal" "OS: ${data[0]:-Unavailable}" "Up: ${data[2]:-Unavailable}"; do
            printf '%s%s\n' "${item:0:cols}" "$erase"
        done
    }
    tiny
    if (( live )); then
        while ! IFS= read -r -s -n 1 -t 2 _; do collect; printf '\033[3A\r'; tiny; done
    fi
    exit 0
fi
# Information is one quiet column, no boxes: a section kicker, aligned rows
# and slim usage bars. It is as tall as the artwork so the two read as one.
box=44
(( cols < box )) && box=$cols
rows=()
add() { rows+=("$1"); }
# "SYSTEM ─────": a kicker in the accent, a hairline to the column edge.
heading() {
    local t="$1" fill
    fill=$((box-${#t}-1)); ((fill<0)) && fill=0
    repeat '─' "$fill"
    add "${A}${t}${R} ${M}${REPLY}${R}"
}
line() {
    clip "$1" "$((box-2))"
    add "  $REPLY"
}
# Whether "  label  <bar>  NNN%  size" fits the column; no subshells.
bar_fits() {
    local n=$((2 + ${#label} + 2 + $1 + 6))
    [[ -n $2 ]] && n=$((n + 2 + ${#2}))
    (( n <= box ))
}
# "  Memory    ▰▰▰▰▰▱▱▱▱▱▱▱▱▱   35%  5.1/16G": one row per reading. The bar
# is a row of small segments with gaps (filled used, outlined free), not
# full-cell blocks, which fuse into a solid slab and merge with the row above
# in most terminal fonts. Both glyphs are single-width. A narrow column
# shortens the bar, then drops the size, never overflows.
barline() {
    local used=${1:-Unavailable} total=${2:-Unavailable} label=$3 pct filled empty col size width
    [[ $used =~ ^[0-9]+$ && $total =~ ^[0-9]+$ ]] || { line "$label  Unavailable"; return; }
    if (( total <= 0 )); then line "$label  Unavailable"; return; fi
    pct=$(( (used*100 + total/2) / total )); ((pct>100)) && pct=100
    local tenths=$(( (used * 10 + 536870912) / 1073741824 ))
    printf -v size '%d.%d/%dG' "$((tenths / 10))" "$((tenths % 10))" "$(((total + 536870912) / 1073741824))"
    width=14
    while (( width > 8 )) && ! bar_fits "$width" "$size"; do width=$((width-2)); done
    bar_fits "$width" "$size" || size=''
    while (( width > 4 )) && ! bar_fits "$width" ""; do width=$((width-2)); done
    bar_fits "$width" "$size" || { line "$label  ${pct}%"; return; }
    filled=$(( (pct*width+50)/100 )); empty=$((width-filled)); col=$A
    ((pct >= 80)) && col=$W; ((pct >= 95)) && col=$E
    local blocks aligned
    repeat '▰' "$filled"; blocks=$REPLY
    repeat '▱' "$empty"
    printf -v aligned '%3d' "$pct"
    add "  ${label}  ${col}${blocks}${M}${REPLY}${R}  ${aligned}%${size:+  ${M}${size}${R}}"
}
build_rows() {
    rows=()
    clip "$userhost" "$box"
    add "${A}${REPLY}${R}"
    heading 'SYSTEM'
    line "OS        ${data[0]:-Unavailable}"
    line "Kernel    ${data[1]:-Unavailable}"
    line "Packages  ${data[3]:-Unavailable}"
    line "Uptime    ${data[2]:-Unavailable}"
    heading 'DESKTOP'
    line "WM        ${data[4]:-Unavailable}"
    line "Shell     ${data[5]:-Unavailable}"
    line "Terminal  ${data[6]:-Unavailable}"
    line "Display   ${data[7]:-Unavailable}"
    heading 'HARDWARE'
    line "CPU       ${data[8]:-Unavailable}"
    line "GPU       ${data[9]:-Unavailable}"
    barline "${data[10]:-Unavailable}" "${data[11]:-Unavailable}" 'Memory  '
    barline "${data[12]:-Unavailable}" "${data[13]:-Unavailable}" 'Disk /  '
    add ''
    add "${A}●  ${S}●  ${T}●  ${M}●  ${W}●  ${E}●${R}"
}
# Nested fastfetch may report the outer fastfetch as its terminal. Walk ancestors
# for known terminal processes instead; never claim the wrapper is the terminal.
fix_terminal() {
    local parent depth procname procstat
    if [[ ${data[6]:-} == fastfetch || ${data[6]:-} == bash || ${data[6]:-} == sh ]]; then
        parent=$PPID
        for ((depth=0; depth<16 && parent>1; depth++)); do
            [[ -r /proc/$parent/stat && -r /proc/$parent/comm ]] || break
            IFS= read -r procname < "/proc/$parent/comm" || break
            case $procname in foot|footclient|kitty|alacritty|wezterm*|gnome-terminal*|konsole|xterm|ghostty) data[6]=$procname; break ;; esac
            IFS= read -r procstat < "/proc/$parent/stat" || break
            procstat=${procstat##*) }; read -r _ parent _ <<< "$procstat"
            [[ $parent =~ ^[0-9]+$ ]] || break
        done
        [[ ${data[6]:-} == fastfetch || ${data[6]:-} == bash || ${data[6]:-} == sh ]] && data[6]=${TERM_PROGRAM:-Unavailable}
    fi
    # TERM_PROGRAM and /proc names bypass the JSON filter; strip controls and
    # wide characters before rendering them.
    local LC_ALL=C
    data[6]=${data[6]:-Unavailable}
    data[6]=${data[6]//[![:print:]]/}
    [[ ${MINIMAL_GREETING_SHELL:-} == fish ]] && data[5]=fish
    [[ -n ${data[6]} ]] || data[6]=Unavailable
}
fix_terminal
userhost="${USER:-$(id -un 2>/dev/null || printf user)}@${HOSTNAME:-$(hostname 2>/dev/null || printf minimal)}"
clean_host() { local LC_ALL=C; userhost=${userhost//[![:print:]]/}; }
clean_host
build_rows
info_rows=${#rows[@]}

# `minimal-fetch --live` keeps the readings current: every two seconds the
# information column is rewritten in place until a key is pressed. The
# artwork is drawn once. Plain `fastfetch` (the shell greeting) stays a
# single snapshot so it never holds up the prompt.
# Rewrites the rows that were just printed. $1 is the column the
# information starts at (0 when stacked); cursor motion, not spaces, so
# Foot keeps the image cells to the left.
live_loop() {
    local offset=$1 i
    (( live )) || return 0
    printf '\033[?25l'
    trap 'printf "\033[?25h"' EXIT
    trap 'exit 0' INT TERM
    while ! IFS= read -r -s -n 1 -t 2 _; do
        collect; fix_terminal; build_rows
        printf '\033[%sA\r' "${#rows[@]}"
        for ((i=0; i<${#rows[@]}; i++)); do
            (( offset > 0 )) && printf '\033[%sC' "$offset"
            printf '%s\033[K\n' "${rows[i]}"
        done
    done
}

# Foot supports SIXEL. Only draw graphics into an actual local terminal: the
# Fastfetch command module captures our stdout, so check the outer fastfetch's
# stdout as well. Never send graphics through pipes, SSH or multiplexers.
terminal_output() {
    [[ -t 0 ]] || return 1
    [[ -t 1 ]] && return 0
    local p=$PPID name stat fd
    for ((depth=0; depth<16 && p>1; depth++)); do
        [[ -r /proc/$p/comm && -r /proc/$p/stat ]] || break
        IFS= read -r name < "/proc/$p/comm" || break
        if [[ $name == fastfetch ]]; then
            { exec {fd}<"/proc/$p/fd/1"; } 2>/dev/null || return 1
            if [[ -t $fd ]]; then exec {fd}<&-; return 0; fi
            exec {fd}<&-
            return 1
        fi
        IFS= read -r stat < "/proc/$p/stat" || break
        stat=${stat##*) }; read -r _ p _ <<< "$stat"
        [[ $p =~ ^[0-9]+$ ]] || break
    done
    return 1
}
# Keep just four private, size-keyed slots. Publish complete frames atomically.
# Only printable SIXEL data may appear between the two control sequences.
portrait() {
    local LC_ALL=C source="$here/../assets/hyde/ryuzaki.png"
    local cache="${XDG_CACHE_HOME:-$HOME/.cache}/minimal/foot" slot tmp key
    slot="$cache/portrait-$(((pixels / 8) % 4))"
    if [[ -f $slot && -O $slot && ! -L $slot && $slot -nt $source ]]; then
        # Read the cached frame in bulk and split off its size header.
        image=$(< "$slot")
        key=${image%%$'\n'*}
        image=${image#*$'\n'}
        if [[ ${key:-} == "$pixels" && $image == $'\033P'*q*$'\033\\' && ${image:2:-2} != *[![:print:]]* ]]; then
            return
        fi
        image=''
    fi
    image=$(magick "$source" -filter Triangle -resize "${pixels}x${pixels}!" +dither -colors 128 sixel:- 2>/dev/null) || image=''
    [[ $image == $'\033P'*q*$'\033\\' ]] || { image=''; return; }
    [[ -d $cache ]] || (umask 077; mkdir -p -- "$cache") 2>/dev/null || return
    [[ -O $cache && ! -L $cache ]] || return
    tmp=$(mktemp "$cache/.portrait.XXXXXX" 2>/dev/null) || return
    if ! printf '%s\n%s' "$pixels" "$image" > "$tmp" || ! mv -fT -- "$tmp" "$slot"; then rm -f -- "$tmp"; fi
}

image=''
image_rows=0
image_cols=0
image_offset=1
side=0
terminal_name=${data[6]:-}
if [[ -n $A && ( ${TERM:-} == foot* || ${terminal_name,,} == foot || ${terminal_name,,} == footclient ) && -z ${TMUX:-} && -z ${STY:-} && -z ${SSH_CONNECTION:-} && -z ${SSH_TTY:-} ]] &&
   command -v magick >/dev/null 2>&1 && terminal_output; then
    if [[ ${tc:-} =~ ^[0-9]+$ && ${tr:-} =~ ^[0-9]+$ && ${tw:-} =~ ^[0-9]+$ && ${th:-} =~ ^[0-9]+$ ]] &&
       (( tc >= cols && tr > 0 && tw > tc && th > tr && tc <= 10000 && tr <= 10000 && tw <= 100000 && th <= 100000 )); then
        # Integer geometry is conservative: the image never crosses the text.
        cw=$((tw/tc)); ch=$((th/tr))
        # Keep the entire portrait and both prompt lines in the viewport.
        # In short tiles omit lower-priority rows instead of scrolling the top.
        room=$((cols-box-3))
        (( room >= 24 )) && side=1
        if (( !side && tr < 32 && cols >= 54 )); then
            side=1
            box=$((cols-23))
            room=20
            build_rows
        fi
        budget=$((tr-2))
        (( side )) || budget=$((budget-7))
        if (( budget < info_rows && !live )); then
            full=("${rows[@]}")
            rows=()
            if (( budget >= 16 )); then indexes=({0..15})
            elif (( budget >= 13 )); then indexes=(0 1 2 3 4 5 8 9 11 12 13 14 15)
            elif (( budget >= 10 )); then indexes=(0 2 3 5 8 9 12 13 14 15)
            else indexes=(0 2 5 12 14 15 8 9)
            fi
            (( budget > 0 )) || budget=1
            for i in "${indexes[@]}"; do
                (( ${#rows[@]} < budget )) || break
                rows+=("${full[i]}")
            done
            info_rows=${#rows[@]}
        fi
        max_image_rows=$((tr-image_offset-2))
        if (( !side )); then
            max_image_rows=$((max_image_rows-info_rows))
            room=$((cols-2))
        fi
        pixels=$((18*ch))
        (( pixels > room*cw )) && pixels=$((room*cw))
        (( pixels > max_image_rows*ch )) && pixels=$((max_image_rows*ch))
        (( pixels < 16 || tr < 6 )) && pixels=0
        (( pixels > 512 )) && pixels=512
        image_rows=$(( (pixels+ch-1)/ch ))
        image_cols=$(( (pixels+cw-1)/cw ))
        if (( pixels >= 16 )); then
            portrait
        fi
    fi
fi
if [[ -n $image ]]; then
    offset=$((image_cols+3))
    if (( side )); then
        # Reserve the taller of the two blocks, capped at the viewport.
        reserve=$((image_rows+image_offset))
        (( info_rows > reserve )) && reserve=$info_rows
        (( reserve >= tr )) && reserve=$((tr-1))
        for ((i=0; i<reserve; i++)); do printf '\n'; done
        printf '\033[%sA\r' "$reserve"
        printf '\033[%sB%s\033[1G' "$image_offset" "$image"
        back=$((image_rows-1+image_offset))
        (( back > 0 )) && printf '\033[%sA' "$back"
        # Cursor motion, not spaces: Foot erases image cells when text is
        # written over them, including ordinary blank characters.
        for ((i=0; i<info_rows; i++)); do printf '\033[%sC%s\n' "$offset" "${rows[i]}"; done
        if (( !live )); then
            for ((i=info_rows; i<reserve; i++)); do printf '\n'; done
        fi
        live_loop "$offset"
    else
        # The portrait first, then the information below it.
        reserve=$((image_rows+image_offset))
        for ((i=0; i<reserve; i++)); do printf '\n'; done
        printf '\033[%sA\r' "$reserve"
        printf '\033[%sB%s\033[1G' "$image_offset" "$image"
        back=$((image_rows-1+image_offset))
        (( back > 0 )) && printf '\033[%sA' "$back"
        for ((i=0; i<reserve; i++)); do printf '\n'; done
        for row in "${rows[@]}"; do printf '%s\n' "$row"; done
        live_loop 0
    fi
    exit 0
fi
# The character is HyDE's Ryuzaki image rendered into normal terminal cells.
# See assets/hyde/README.md for source and license. Keep color sequences in a
# separate, pre-rendered file; NO_COLOR / dumb terminals use Braille instead.
if [[ -n $A && -r $here/ryuzaki-ansi.txt ]]; then
    mapfile -t character < "$here/ryuzaki-ansi.txt"
    logo_color=1
elif [[ -r $here/ryuzaki-mono.txt ]]; then
    mapfile -t character < "$here/ryuzaki-mono.txt"
    logo_color=0
else
    character=()
    logo_color=0
fi
side=0
(( cols >= 30 + 2 + box )) && side=1
if (( ${tty_rows:-0} > 0 && tty_rows < ${#character[@]} + 2 + (1-side)*info_rows )); then
    character=()
    side=0
fi
if (( side )); then
    count=$info_rows; (( ${#character[@]} > count )) && count=${#character[@]}
    logo_offset=$(( (count - ${#character[@]}) / 2 ))
    info_offset=$(( (count - info_rows) / 2 ))
    for ((i=0; i<count; i++)); do
        art=''
        (( i >= logo_offset && i - logo_offset < ${#character[@]} )) && art=${character[i-logo_offset]}
        row=''
        (( i >= info_offset && i - info_offset < info_rows )) && row=${rows[i-info_offset]}
        if (( logo_color )) && [[ -n $art ]]; then
            # Color rows have exactly 30 visible cells; their escape sequences
            # are stored as backslash escapes and expanded only at output time.
            printf '%b  %s\n' "$art" "$row"
        else
            pad=$((30-${#art})); ((pad<0)) && pad=0
            printf '%s%s%s%*s  %s\n' "$A" "$art" "$R" "$pad" "" "$row"
        fi
    done
    # Live refresh rewrites only the information rows.
    if (( live )); then
        (( count > info_offset + info_rows )) && printf '\033[%sA' "$((count - info_offset - info_rows))"
        live_loop 32
    fi
else
    for art in "${character[@]}"; do
        if (( logo_color )) && [[ -n $art ]]; then printf '%b\n' "$art"
        else printf '%s%s%s\n' "$A" "$art" "$R"; fi
    done
    printf '\n'
    for row in "${rows[@]}"; do printf '%s\n' "$row"; done
    live_loop 0
fi
