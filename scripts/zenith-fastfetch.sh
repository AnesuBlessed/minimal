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
# at ~/.config/zenith/fastfetch instead of the checkout's data configuration.
here=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && cd -P -- ../fastfetch && pwd -P)
state=${XDG_STATE_HOME:-$HOME/.local/state}/zenith/palette.json
if ! command -v jq >/dev/null 2>&1 || ! command -v fastfetch >/dev/null 2>&1; then
    printf 'Zenith fastfetch requires fastfetch and jq.\n' >&2; exit 1
fi
json=$(fastfetch --config "$here/data.jsonc" --format json 2>/dev/null) || json='[]'
jq -e 'type == "array"' <<< "$json" >/dev/null 2>&1 || json='[]'
# Read each field in one jq process. Anything missing remains visibly unknown.
mapfile -t data < <(jq -r '
  def r($t): (map(select(.type == $t))[0].result // null);
  def text: if . == null or . == "" then "Unavailable" else tostring end;
  # Restrict external data to one-cell printable ASCII; unknown/wide glyphs
  # become question marks instead of breaking frames or executing controls.
  def clean: explode | map(if . >= 32 and . <= 126 then . else 63 end) | implode;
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
    (r("Disk")[0].bytes.total | text)
  ] | .[] | clean' <<< "$json" 2>/dev/null)
# Hex tokens are validated before being embedded in escape sequences.
palette_mode=dark
[[ -f ${XDG_STATE_HOME:-$HOME/.local/state}/zenith/app-theme/disabled ]] && palette_mode=follow
read -r accent muted warning error secondary tertiary < <(jq -r --arg preference "$palette_mode" '
  (if $preference == "follow" then (.mode // "dark") else "dark" end) as $m | (.[if $m == "light" then "light" else "dark" end] // {}) |
  [.primary // "#a899e6", .outline // "#8c8296", .warning // "#e4b35e", .error // "#ff6b81", .secondary // "#9bc4c8", .tertiary // "#e0a9c5"] | @tsv
' "$state" 2>/dev/null || printf '#a899e6\t#8c8296\t#e4b35e\t#ff6b81\t#9bc4c8\t#e0a9c5\n')
color() { local v=$1; [[ $v =~ ^#[[:xdigit:]]{6}$ ]] || v='#a899e6'; printf '\033[38;2;%d;%d;%dm' "$((16#${v:1:2}))" "$((16#${v:3:2}))" "$((16#${v:5:2}))"; }
if [[ -z ${NO_COLOR:-} && ${TERM:-} != dumb ]]; then
    A=$(color "${accent:-}"); M=$(color "${muted:-}"); W=$(color "${warning:-}"); E=$(color "${error:-}"); S=$(color "${secondary:-}"); T=$(color "${tertiary:-}"); R=$'\033[0m'
else A='' M='' W='' E='' S='' T='' R=''; fi
# Keep untrusted machine data inside the frame, without control sequences.
clip() { local v=${1:-Unavailable} n=$2; (( ${#v} > n )) && v="${v:0:n-1}…"; printf '%s' "$v"; }
repeat() { local c=$1 n=$2 s=''; while (( n-- > 0 )); do s+=$c; done; printf '%s' "$s"; }
cols=${COLUMNS:-}
if [[ ! $cols =~ ^[0-9]+$ ]]; then
    cols=$( (stty size < /dev/tty) 2>/dev/null | awk '{print $2}')
    [[ $cols =~ ^[0-9]+$ ]] || cols=$(tput cols 2>/dev/null || printf 80)
fi
[[ $cols =~ ^[0-9]+$ ]] || cols=80
cols=$((10#$cols))
# Very narrow terminals cannot fit the artwork or boxes. Never force overflow.
if (( cols < 30 )); then
    for item in "Zenith" "OS: ${data[0]:-Unavailable}" "CPU: ${data[8]:-Unavailable}"; do
        printf '%s\n' "${item:0:cols}"
    done
    exit 0
fi
# Full-size side-by-side on wide terminals; stack on narrow terminals.
box=43
(( cols >= 76 )) && side=1 || side=0
if (( ! side )); then (( cols < box + 2 )) && box=$((cols - 2)); ((box < 20)) && box=20; fi
inner=$((box-2))
rows=()
add() { rows+=("$1"); }
heading() { local t="─ $1 "; local fill=$((inner-${#t})); ((fill<0)) && fill=0; add "${M}╭${A}${t}${M}$(repeat '─' "$fill")╮${R}"; }
line() {
    local raw=$1 body n
    body=$(clip "$raw" "$((inner-2))"); n=$((inner-2-${#body}));
    add "${M}│${R} ${body}$(repeat ' ' "$n") ${M}│${R}"
}
endbox() { add "${M}╰$(repeat '─' "$inner")╯${R}"; }
barline() {
    local used=${1:-Unavailable} total=${2:-Unavailable} label=$3 pct filled empty col size
    [[ $used =~ ^[0-9]+$ && $total =~ ^[0-9]+$ ]] || { line "$label  Unavailable"; return; }
    if (( total <= 0 )); then line "$label  Unavailable"; return; fi
    pct=$(awk -v u="$used" -v t="$total" 'BEGIN{p=int(u*100/t+0.5); if(p>100)p=100; if(p<0)p=0; print p}')
    size=$(awk -v u="$used" -v t="$total" 'BEGIN{printf "%.1f / %.1f GiB",u/1073741824,t/1073741824}')
    line "$label  $size"
    filled=$(( (pct*20+50)/100 )); empty=$((20-filled)); col=$A
    ((pct >= 80)) && col=$W; ((pct >= 95)) && col=$E
    local raw
    raw="$(repeat '█' "$filled")$(repeat '░' "$empty")  ${pct}%"
    local pad=$((inner-2-${#raw})); ((pad<0)) && pad=0
    if (( ${#raw} > inner-2 )); then line "${pct}% used"; return; fi
    add "${M}│${R} ${col}$(repeat '█' "$filled")${M}$(repeat '░' "$empty")${R}  ${pct}%$(repeat ' ' "$pad") ${M}│${R}"
}
# Nested fastfetch may report the outer fastfetch as its terminal. Walk ancestors
# for known terminal processes instead; never claim the wrapper is the terminal.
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
# TERM_PROGRAM and /proc names bypass the JSON filter; strip controls and wide
# characters before rendering them into a frame.
data[6]=$(LC_ALL=C printf '%s' "${data[6]:-Unavailable}" | LC_ALL=C tr -cd '\040-\176')
[[ -n ${data[6]} ]] || data[6]=Unavailable
userhost="${USER:-$(id -un 2>/dev/null || printf user)}@${HOSTNAME:-$(hostname 2>/dev/null || printf zenith)}"
userhost=$(printf '%s' "$userhost" | LC_ALL=C tr -cd '\040-\176')
add "${A}$(clip "$userhost" "$box")${R}"
add ''
heading '󰌽 System'
line "󰌽  OS       ${data[0]:-Unavailable}"
line "󰒋  Kernel   ${data[1]:-Unavailable}"
line "󰏖  Packages ${data[3]:-Unavailable}"
line "󱎫  Uptime   ${data[2]:-Unavailable}"
endbox
add ''
heading '󱂬 Desktop'
line "󱂬  WM       ${data[4]:-Unavailable}"
line "󰆍  Shell    ${data[5]:-Unavailable}"
line "󰞷  Terminal ${data[6]:-Unavailable}"
line "󰍹  Display  ${data[7]:-Unavailable}"
endbox
add ''
heading '󰻠 Hardware'
line "󰻠  CPU  ${data[8]:-Unavailable}"
line "󰢮  GPU  ${data[9]:-Unavailable}"
barline "${data[10]:-Unavailable}" "${data[11]:-Unavailable}" '󰑭 Memory'
barline "${data[12]:-Unavailable}" "${data[13]:-Unavailable}" '󰋊 Disk /'
endbox
add ''
add "${A}●  ${S}●  ${T}●  ${M}●  ${W}●  ${E}●${R}"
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
image=''
image_rows=0
image_offset=2
terminal_name=${data[6]:-}
if [[ -n $A && ( ${TERM:-} == foot* || ${terminal_name,,} == foot || ${terminal_name,,} == footclient ) && -z ${TMUX:-} && -z ${STY:-} && -z ${SSH_CONNECTION:-} && -z ${SSH_TTY:-} ]] &&
   command -v img2sixel >/dev/null 2>&1 && command -v magick >/dev/null 2>&1 && terminal_output; then
    # Size in physical pixels, respecting the source's 1:1 aspect ratio and
    # keeping it within 30 columns and 23 lines. Reject missing geometry.
    size_json=$(fastfetch --config "$here/terminal-size.jsonc" --format json 2>/dev/null) || size_json='[]'
    read -r tc tr tw th < <(jq -r '.[0].result | [.columns // 0, .rows // 0, .width // 0, .height // 0] | @tsv' <<< "$size_json" 2>/dev/null)
    if [[ ${tc:-} =~ ^[0-9]+$ && ${tr:-} =~ ^[0-9]+$ && ${tw:-} =~ ^[0-9]+$ && ${th:-} =~ ^[0-9]+$ ]] &&
       (( tc >= cols && tr > 0 && tw > tc && th > tr && tc <= 10000 && tr <= 10000 && tw <= 100000 && th <= 100000 )); then
        # Integer geometry is conservative: the image can never cross the box.
        cw=$((tw/tc)); ch=$((th/tr))
        pixels=$((30*cw)); (( pixels > 23*ch )) && pixels=$((23*ch))
        # Only the image must fit in the viewport. The information can scroll
        # normally, even when its 26 rows exceed a 24-line terminal.
        max_image_rows=$((tr-image_offset-2))
        if (( max_image_rows > 0 )); then
            (( pixels > max_image_rows*ch )) && pixels=$((max_image_rows*ch))
        else
            pixels=0
        fi
        image_rows=$(( (pixels*tr+th-1)/th ))
        if (( pixels >= 16 )); then
            # PNG8 retains a transparent background while mapping to SIXEL's
            # limited palette. Only publish a fully successful conversion.
            image=$(set -o pipefail; magick "$here/../assets/hyde/ryuzaki.png" -resize "${pixels}x${pixels}!" -colors 255 PNG8:- 2>/dev/null | img2sixel 2>/dev/null) || image=''
            [[ $image == $'\033Pq'*$'\033\\' ]] && image=$'\033P0;1;0q'${image:3} || image=''
        fi
    fi
fi
if [[ -n $image ]]; then
    # Reserve as much space as the viewport can hold, at least enough for the
    # image. Remaining information rows can scroll normally after it is drawn.
    reserve=$((image_rows+image_offset+1))
    if (( side && ${#rows[@]} > reserve )); then
        reserve=${#rows[@]}
        (( reserve >= tr )) && reserve=$((tr-1))
    fi
    for ((i=0; i<reserve; i++)); do printf '\n'; done
    printf '\033[%sA\r' "$reserve"
    printf '\033[%sB%s\033[1G' "$image_offset" "$image"
    back=$((image_rows-1+image_offset))
    (( back > 0 )) && printf '\033[%sA' "$back"
    if (( side )); then
        # Cursor motion, not spaces: Foot erases image cells when text is
        # written over them, including ordinary blank characters.
        for ((i=0; i<${#rows[@]}; i++)); do printf '\033[32C%s\n' "${rows[i]}"; done
    else
        for ((i=0; i<reserve; i++)); do printf '\n'; done
        for row in "${rows[@]}"; do printf '%s\n' "$row"; done
    fi
    exit 0
fi
# The character is HyDE's Ryuzaki image rendered into normal terminal cells.
# See assets/hyde/README.md for source and license. Keep color sequences in a
# separate, pre-rendered file; NO_COLOR / dumb terminals use Braille instead.
logo=('' '')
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
logo+=("${character[@]}" '' '')
if (( side )); then
    count=${#rows[@]}; (( ${#logo[@]} > count )) && count=${#logo[@]}
    logo_offset=$(( (count - ${#logo[@]}) / 2 ))
    for ((i=0; i<count; i++)); do
        art=''
        (( i >= logo_offset && i - logo_offset < ${#logo[@]} )) && art=${logo[i-logo_offset]}
        if (( logo_color )) && [[ -n $art ]]; then
            # Color rows have exactly 30 visible cells; their escape sequences
            # are stored as backslash escapes and expanded only at output time.
            printf '%b  %s\n' "$art" "${rows[i]:-}"
        else
            pad=$((30-${#art})); ((pad<0)) && pad=0
            printf '%s%s%s%s  %s\n' "$A" "$art" "$R" "$(repeat ' ' "$pad")" "${rows[i]:-}"
        fi
    done
else
    for art in "${logo[@]}"; do
        if (( logo_color )) && [[ -n $art ]]; then printf '%b\n' "$art"
        else printf '%s%s%s\n' "$A" "$art" "$R"; fi
    done
    for row in "${rows[@]}"; do printf '%s\n' "$row"; done
fi
