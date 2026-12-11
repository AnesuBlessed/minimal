#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Installer presentation (full-screen view)
# =============================================================================
#  The wordmark, the stage progress view and the completion notice. Sourced
#  by install.sh, which owns the installation logic; this file only draws.
#
#  It defines functions and one array (MINIMAL_UI_STAGES) and performs no
#  changes on its own. install.sh sets MINIMAL_UI_* variables before calling
#  minimal_ui_start() / minimal_ui_finish().
# =============================================================================
# Full-screen mode starts only after confirmation and sudo authentication.
# An original block-letter wordmark in a single light grey: six rows tall
# where the terminal has room (60 columns, 26 rows), the compact five-row one on narrower
# terminals, and plain spaced letters without UTF-8 or room for either.
minimal_ui_brand() {
    local cols=$1 rows=$2 unicode=$3 line
    local grey='\033[1;38;5;250m' reset='\033[0m'
    local -a art large=(
        '█     █  █████  █    █  █████  █     █   ████   █'
        '██   ██    █    ██   █    █    ██   ██  █    █  █'
        '█ █ █ █    █    █ █  █    █    █ █ █ █  █    █  █'
        '█  █  █    █    █  █ █    █    █  █  █  ██████  █'
        '█     █    █    █   ██    █    █     █  █    █  █'
        '█     █  █████  █    █  █████  █     █  █    █  ██████'
    ) compact=(
        '█   █ █████ █   █ █████ █   █  ███  █'
        '██ ██   █   ██  █   █   ██ ██ █   █ █'
        '█ █ █   █   █ █ █   █   █ █ █ █████ █'
        '█   █   █   █  ██   █   █   █ █   █ █'
        '█   █ █████ █   █ █████ █   █ █   █ █████')
    if [[ $unicode == 1 ]] && (( cols >= 60 && rows >= 26 )); then
        art=("${large[@]}")
    elif [[ $unicode == 1 ]] && (( cols >= 44 && rows >= 20 )); then
        art=("${compact[@]}")
    else
        printf '%b\n  M I N I M A L%b\n' "$grey" "$reset"
        return 0
    fi
    printf '\n'
    for line in "${art[@]}"; do
        printf '  %b%s%b\n' "$grey" "$line" "$reset"
    done
}

# A thin grey rule under the wordmark.
minimal_ui_rule() {
    if [[ $1 == 1 ]]; then
        printf '  \033[38;5;240m───────────────────────────────────────────────────────\033[0m\n'
    else
        printf '  \033[2m-------------------------------------------------------\033[0m\n'
    fi
}

# Shown whenever the installer ends before the login screen was copied, so
# a cancelled prompt or an early failure can never pass as a full update.
minimal_sddm_notice() {
    [[ ${SDDM_DEPLOYED:-0} == 1 ]] && return 0
    printf '\n\033[1;33m  ============================================================\033[0m\n'
    printf '\033[1;33m    !!  THE LOGIN SCREEN WAS NOT UPDATED\033[0m\n'
    printf '\033[1;33m  ============================================================\033[0m\n'
    printf '  The installer stopped before it copied the SDDM theme, so the\n'
    printf '  login screen still shows the previous version (or none).\n'
    printf '  Fix the cause above and run \033[1m./install.sh\033[0m again;\n'
    printf '  answer \033[1my\033[0m at the prompts (Enter alone means "no").\n\n'
}

MINIMAL_UI_STAGES=("Backing up your configuration" "Preparing the AUR helper"
    "Installing desktop packages" "Enabling system services"
    "Building native components" "Setting up your desktop" "Verifying installation")

# The installer's own log. Reading its open descriptor rather than the
# log's path keeps the view live even if the file is renamed, rewritten or
# deleted underneath it; the path is the fallback outside Linux.
# A dedicated descriptor (not fd 1, which a command may briefly point at the
# terminal) so reading it can never wait for keyboard input.
minimal_ui_source() {
    local fd=/proc/${MINIMAL_UI_PID:-0}/fd/${MINIMAL_UI_LOG_FD:-none}
    if [[ -n ${MINIMAL_UI_PID:-} && -n ${MINIMAL_UI_LOG_FD:-} && -r $fd ]]; then
        printf '%s' "$fd"
    else
        printf '%s' "$MINIMAL_UI_LOG"
    fi
}

# Printable recent output: carriage returns become lines and control
# characters (escape included) are dropped before reaching the terminal.
# Colour and title sequences are removed whole so no "[32m" remnants show.
minimal_ui_tail() {
    { tr '\r' '\n' < "$(minimal_ui_source)"; } 2>/dev/null | tail -n "$1" \
        | LC_ALL=C sed -e 's/\x1b\[[0-9;?]*[A-Za-z]//g' -e 's/\x1b\][^\x07\x1b]*\(\x07\|\x1b\\\)//g' | LC_ALL=C tr -d '\000-\010\013-\037\177' || true
}

# The program doing the work right now: the deepest process under the
# installer, skipping shells and wrappers and this view itself ($2).
minimal_ui_busy() {
    command -v ps >/dev/null 2>&1 || return 0
    ps -e -o pid=,ppid=,comm= 2>/dev/null | awk -v root="$1" -v skip="$2" '
        { kids[$2] = kids[$2] " " $1; name[$1] = $3 }
        function walk(pid, depth,   list, n, i) {
            if (pid == skip) return
            if (depth > 0 && name[pid] !~ /^(bash|sh|sudo|sleep|timeout|env|tee|cat|tail|tr|awk|ps)$/ && depth >= best_depth) {
                best = name[pid]; best_depth = depth
            }
            n = split(kids[pid], list, " ")
            for (i = 1; i <= n; i++) walk(list[i], depth + 1)
        }
        END { best_depth = 0; walk(root, 0); if (best != "") print best }'
}

minimal_ui_render() {
    # Best effort: a command that fails to start (pacman replacing glibc)
    # skips one refresh instead of ending the view.
    set +e +o pipefail
    local current=1 show_log=0 tick=0 key size rows cols line mark color i completed
    local done_mark pending_mark bar_width filled elapsed started=$SECONDS
    local now_line='' busy='' log_size=-1 size_now quiet changed=$SECONDS hint
    local quiet_after=${MINIMAL_UI_QUIET_AFTER:-20}
    local -a spin=('|' '/' '-' '\')
    if [[ $MINIMAL_UI_UNICODE == 1 ]]; then spin=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏'); fi
    while :; do
        IFS= read -r current < "$MINIMAL_UI_STATE" || current=1
        [[ $current =~ ^[1-7]$ ]] || current=1
        size=$(stty size <&"$MINIMAL_UI_TTY" 2>/dev/null) || size='24 80'
        read -r rows cols <<< "$size"
        [[ $cols =~ ^[0-9]+$ ]] && (( cols > 0 )) || cols=80
        [[ $rows =~ ^[0-9]+$ ]] && (( rows > 0 )) || rows=24
        printf '\033[H\033[2J' >&"$MINIMAL_UI_TTY"
        minimal_ui_brand "$cols" "$rows" "$MINIMAL_UI_UNICODE" >&"$MINIMAL_UI_TTY"
        minimal_ui_rule "$MINIMAL_UI_UNICODE" >&"$MINIMAL_UI_TTY"
        elapsed=$((SECONDS - started))
        printf '  \033[3;38;5;189mYour desktop, taking shape.\033[0m   \033[2m%d:%02d\033[0m\n\n' \
            $((elapsed / 60)) $((elapsed % 60)) >&"$MINIMAL_UI_TTY"
        completed=$((current - 1))
        done_mark='='; pending_mark='-'
        if [[ $MINIMAL_UI_UNICODE == 1 ]]; then done_mark='━'; pending_mark='─'; fi
        # A 28-cell bar; the filled part fades from lilac to periwinkle.
        bar_width=28
        filled=$((completed * bar_width / 7))
        printf '  ' >&"$MINIMAL_UI_TTY"
        for (( i=0; i<bar_width; i++ )); do
            if (( i < filled )); then
                printf '\033[38;5;%sm%s' $(( i < bar_width / 2 ? 183 : 147 )) "$done_mark" >&"$MINIMAL_UI_TTY"
            else
                printf '\033[38;5;238m%s' "$pending_mark" >&"$MINIMAL_UI_TTY"
            fi
        done
        printf '\033[0m  \033[1m%s\033[0m\033[2m / 7\033[0m\n\n' "$completed" >&"$MINIMAL_UI_TTY"
        for i in "${!MINIMAL_UI_STAGES[@]}"; do
            # A short console shows only the active row, without overflowing.
            if (( rows < 20 && i + 1 != current )); then continue; fi
            if (( i + 1 < current )); then
                mark='+'; [[ $MINIMAL_UI_UNICODE == 1 ]] && mark='✓'
                color='\033[38;5;151m'
            elif (( i + 1 == current )); then
                mark=${spin[tick % ${#spin[@]}]}; color='\033[1;38;5;225m'
            else
                mark='.'; [[ $MINIMAL_UI_UNICODE == 1 ]] && mark='·'
                color='\033[38;5;241m'
            fi
            printf '  %b%s  %s\033[0m\n' "$color" "$mark" "${MINIMAL_UI_STAGES[i]:0:$((cols > 6 ? cols - 6 : 1))}" >&"$MINIMAL_UI_TTY"
        done
        # Twice a second: has the log grown? New output updates the "Now"
        # line; a long quiet spell names the program that is still busy
        # (found at once, then rechecked every two seconds), so a slow upgrade or build never looks
        # like a frozen installer.
        if (( tick % 3 == 0 )); then
            size_now=$(stat -L -c %s "$(minimal_ui_source)" 2>/dev/null) || size_now=0
            if [[ $size_now != "$log_size" ]]; then
                log_size=$size_now changed=$SECONDS busy=''
                now_line=$(minimal_ui_tail 12 | sed '/^[[:space:]]*$/d' | tail -n 1) || now_line=''
                now_line=${now_line#"${now_line%%[![:space:]]*}"}
            elif (( SECONDS - changed >= quiet_after )) && [[ -z $busy ]] || (( tick % 12 == 0 && SECONDS - changed >= quiet_after )); then
                busy=$(minimal_ui_busy "$MINIMAL_UI_PID" "$BASHPID") || busy=''
            fi
        fi
        quiet=$((SECONDS - changed))
        case $current in
            3) hint='Upgrades and downloads can take a while.' ;;
            5) hint='Compiling can take several minutes.' ;;
            *) hint='Progress counts stages, not time.' ;;
        esac
        printf '\n' >&"$MINIMAL_UI_TTY"
        if [[ -n $now_line ]]; then
            printf '  \033[38;5;189mNow:\033[0m \033[2m%s\033[0m\n' "${now_line:0:$((cols > 10 ? cols - 10 : 1))}" >&"$MINIMAL_UI_TTY"
        fi
        if (( quiet >= quiet_after )); then
            line="Still working${busy:+ ($busy)}; no new output for $((quiet / 60)):$(printf '%02d' $((quiet % 60))). Please wait."
            printf '  \033[38;5;222m%s\033[0m\n' "${line:0:$((cols > 4 ? cols - 4 : 1))}" >&"$MINIMAL_UI_TTY"
        elif (( cols < 70 )); then
            printf '  \033[2mPlease keep this window open.\033[0m\n' >&"$MINIMAL_UI_TTY"
        else
            line="$hint Please keep this window open."
            printf '  \033[2m%s\033[0m\n' "${line:0:$((cols - 4))}" >&"$MINIMAL_UI_TTY"
        fi
        if (( show_log )) && (( rows >= 32 )); then
            printf '\n  Recent output (full log is saved):\n' >&"$MINIMAL_UI_TTY"
            # Untrusted command output: control characters are already
            # stripped; each line is limited to the terminal width.
            while IFS= read -r line; do
                printf '  \033[2m%s\033[0m\n' "${line:0:$((cols > 4 ? cols - 4 : 1))}" >&"$MINIMAL_UI_TTY"
            done < <(minimal_ui_tail 4)
        elif (( show_log )); then
            printf '  Enlarge the terminal to see recent output.\n' >&"$MINIMAL_UI_TTY"
        fi
        printf '\n  \033[2m[L] %s log   ·   Ctrl+C to interrupt\033[0m\n' "$([[ $show_log == 1 ]] && printf 'Hide' || printf 'Show')" >&"$MINIMAL_UI_TTY"
        tick=$((tick + 1))
        if (( tick % 120 == 0 )); then
            "$MINIMAL_REAL_SUDO" -n -v </dev/null >/dev/null 2>&1 || true
        fi
        key=''
        if IFS= read -r -s -n 1 -t 0.16 -u "$MINIMAL_UI_TTY" key; then
            if [[ $key == [lL] ]]; then show_log=$((1 - show_log)); fi
        fi
    done
}

minimal_ui_start() {
    local state_home=${XDG_STATE_HOME:-$HOME/.local/state} locale_value
    [[ -t 0 && -t 1 && ${TERM:-dumb} != dumb ]] || return 1
    command -v stty >/dev/null 2>&1 || return 1
    MINIMAL_REAL_SUDO=$(command -v sudo) || return 1
    [[ $MINIMAL_REAL_SUDO == /* ]] || return 1
    MINIMAL_UI_SAVED_TTY=$(stty -g </dev/tty 2>/dev/null) || return 1
    (umask 077; mkdir -p "$state_home/minimal/install-logs") || return 1
    MINIMAL_UI_LOG=$(umask 077; mktemp "$state_home/minimal/install-logs/install-XXXXXXXX.log") || return 1
    MINIMAL_UI_TMP=$(mktemp -d) || return 1
    MINIMAL_UI_STATE="$MINIMAL_UI_TMP/stage"
    if ! printf '1\n' > "$MINIMAL_UI_STATE"; then
        rm -rf -- "$MINIMAL_UI_TMP"
        return 1
    fi
    # Prevent the installer and nested AUR tools from competing with the UI
    # for terminal input. If authentication expires, sudo fails clearly instead
    # of waiting for a password behind the full-screen display.
    if ! mkdir -p "$MINIMAL_UI_TMP/bin"; then
        rm -rf -- "$MINIMAL_UI_TMP"
        return 1
    fi
    if ! cat > "$MINIMAL_UI_TMP/bin/sudo" <<'SHIM'
#!/usr/bin/env bash
exec "$MINIMAL_REAL_SUDO" -n "$@"
SHIM
    then
        rm -rf -- "$MINIMAL_UI_TMP"
        return 1
    fi
    if ! chmod 700 "$MINIMAL_UI_TMP/bin/sudo" || ! exec {MINIMAL_UI_TTY}<>/dev/tty; then
        rm -rf -- "$MINIMAL_UI_TMP"
        return 1
    fi
    export MINIMAL_REAL_SUDO
    MINIMAL_UI_PID=$$
    PATH="$MINIMAL_UI_TMP/bin:$PATH"
    export PATH
    locale_value=${LC_ALL:-${LC_CTYPE:-${LANG:-C}}}
    MINIMAL_UI_UNICODE=0
    [[ ${locale_value,,} == *utf-8* || ${locale_value,,} == *utf8* ]] && MINIMAL_UI_UNICODE=1
    # The alternate screen preserves the user's earlier confirmation and prompt.
    printf '\033[?1049h\033[?25l' >&"$MINIMAL_UI_TTY"
    exec > "$MINIMAL_UI_LOG" 2>&1 < /dev/null
    exec {MINIMAL_UI_LOG_FD}>&1
    printf 'Minimal installation log\n'
    # The view never writes into the log: during a glibc upgrade even sed or
    # tail can fail to start for a moment, and that must stay invisible.
    minimal_ui_render 2>/dev/null &
    MINIMAL_UI_RENDER_PID=$!
    return 0
}

minimal_ui_stage() {
    local stage=$1
    if [[ -n ${MINIMAL_UI_STATE:-} ]]; then
        printf '%s\n' "$stage" > "$MINIMAL_UI_STATE"
    fi
}

minimal_ui_finish() {
    local rc=$1 warning_count=0 failed_stage=1
    trap - INT TERM
    if [[ -n ${MINIMAL_UI_RENDER_PID:-} ]]; then
        kill "$MINIMAL_UI_RENDER_PID" 2>/dev/null || true
        wait "$MINIMAL_UI_RENDER_PID" 2>/dev/null || true
    fi
    stty "$MINIMAL_UI_SAVED_TTY" <&"$MINIMAL_UI_TTY" 2>/dev/null || true
    printf '\033[?25h\033[?1049l' >&"$MINIMAL_UI_TTY"
    # If something replaced the log file during the run, the installer kept
    # writing to the original: save that, so "Full log" holds everything.
    local log_source
    log_source=$(minimal_ui_source)
    if [[ $log_source != "$MINIMAL_UI_LOG" && ! $log_source -ef $MINIMAL_UI_LOG ]]; then
        (umask 077; cat "$log_source" > "$MINIMAL_UI_LOG.saved" && mv -f -- "$MINIMAL_UI_LOG.saved" "$MINIMAL_UI_LOG") 2>/dev/null || true
    fi
    warning_count=$(grep -c '\[WARN\]' "$(minimal_ui_source)" 2>/dev/null) || true
    printf '\n' >&"$MINIMAL_UI_TTY"
    if (( rc == 0 )); then
        minimal_ui_brand 80 30 "$MINIMAL_UI_UNICODE" >&"$MINIMAL_UI_TTY"
        minimal_ui_rule "$MINIMAL_UI_UNICODE" >&"$MINIMAL_UI_TTY"
        printf '\033[1;38;5;151m  Minimal is installed.\033[0m\n' >&"$MINIMAL_UI_TTY"
        if ${reboot_now:-true}; then
            printf '  Rebooting in %ss to the SDDM login screen (Hyprland is preselected).\n' \
                "${MINIMAL_REBOOT_DELAY:-10}" >&"$MINIMAL_UI_TTY"
        else
            printf '  The machine reboots once the update has finished.\n' >&"$MINIMAL_UI_TTY"
        fi
        printf '  Launcher: Super+A   Clipboard: Super+V   Wallpapers: Super+W\n' >&"$MINIMAL_UI_TTY"
        printf '  Settings: Super+,   Power: Super+Esc\n' >&"$MINIMAL_UI_TTY"
        printf '  Preview the login screen: minimal-login-preview\n' >&"$MINIMAL_UI_TTY"
        if (( warning_count > 0 )); then
            printf '  %s warning(s); review the install log.\n' "$warning_count" >&"$MINIMAL_UI_TTY"
        fi
        if [[ ${FASTFETCH_NOTICE:-0} == 1 ]]; then
            printf '  Fastfetch configuration was preserved; see the log and INSTALL.md.\n' >&"$MINIMAL_UI_TTY"
        fi
    else
        IFS= read -r failed_stage < "$MINIMAL_UI_STATE" || failed_stage=1
        [[ $failed_stage =~ ^[1-7]$ ]] || failed_stage=1
        printf '\033[1;31m  Installation stopped (exit %s).\033[0m\n' "$rc" >&"$MINIMAL_UI_TTY"
        printf '  Stage: %s\n' "${MINIMAL_UI_STAGES[failed_stage - 1]}" >&"$MINIMAL_UI_TTY"
        printf '  Review the log and resolve the cause before retrying.\n' >&"$MINIMAL_UI_TTY"
        printf '  If administrator authentication expired, rerun with --plain.\n' >&"$MINIMAL_UI_TTY"
        printf '\n  Recent output:\n' >&"$MINIMAL_UI_TTY"
        minimal_ui_tail 8 >&"$MINIMAL_UI_TTY" || true
    fi
    if [[ -n ${backup:-} ]]; then
        printf '\n  Backup: %s\n' "$(printf '%s' "$backup" | LC_ALL=C tr -d '\000-\037\177')" >&"$MINIMAL_UI_TTY"
    fi
    printf '  Full log: %s\n\n' "$(printf '%s' "$MINIMAL_UI_LOG" | LC_ALL=C tr -d '\000-\037\177')" >&"$MINIMAL_UI_TTY"
    minimal_sddm_notice >&"$MINIMAL_UI_TTY"
    rm -rf -- "$MINIMAL_UI_TMP"
}

