#!/usr/bin/env bash
# =============================================================================
#  PROJECT MINIMAL — Arch Linux Installer
# =============================================================================
#  Supports: Arch Linux, EndeavourOS, CachyOS, Manjaro, Garuda, ArcoLinux
#  Zero Python: compiled Rust + C, POSIX shell, Quickshell/QML.
# =============================================================================
set -euo pipefail

bold="\033[1m"; dim="\033[2m"; green="\033[32m"; blue="\033[34m"
yellow="\033[33m"; red="\033[31m"; reset="\033[0m"

log_info()  { printf "%b[INFO]%b  %s\n" "$blue" "$reset" "$*"; }
log_ok()    { printf "%b[OK]%b    %s\n" "$green" "$reset" "$*"; }
log_warn()  { printf "%b[WARN]%b  %s\n" "$yellow" "$reset" "$*"; }
log_err()   { printf "%b[ERROR]%b %s\n" "$red" "$reset" "$*" >&2; }
die()       { log_err "$*"; exit 1; }

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

# Sleeping in the middle of a pacman upgrade can leave the system unbootable,
# and an update takes minutes on a slow laptop: idle timers (lock, screen off,
# suspend) and sleep wait until the installer ends. Only when logind grants
# the inhibitor (a local session); elsewhere (containers, CI, SSH) it runs as
# before. MINIMAL_INHIBITED marks the re-run so it happens once.
if [[ -z ${MINIMAL_INHIBITED:-} ]] && command -v systemd-inhibit >/dev/null 2>&1 \
        && systemd-inhibit --what=sleep:idle --who=Minimal --why="Checking" --mode=block \
            true >/dev/null 2>&1; then
    export MINIMAL_INHIBITED=1
    exec systemd-inhibit --what=sleep:idle --who=Minimal \
        --why="Installing or updating Minimal" --mode=block bash "${BASH_SOURCE[0]}" "$@"
fi

# BEGIN INSTALLER PRESENTATION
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
            printf '  Rebooting to the SDDM login screen (Hyprland is preselected).\n' >&"$MINIMAL_UI_TTY"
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
# END INSTALLER PRESENTATION

# Every failed exit from here on reports a login screen that was not
# copied, including a cancelled prompt. The full-screen view replaces this
# trap and prints the notice itself.
SDDM_DEPLOYED=0
# The login-screen warning is only meaningful once this run got as far as
# offering to install: a usage error (not Arch, run as root, an unknown option)
# exits before INSTALL_ATTEMPTED is set and must not print it.
# Exported so shellcheck can see it is used: the EXIT trap reads it from a
# single-quoted string shellcheck does not analyse.
export INSTALL_ATTEMPTED=0
trap 'rc=$?; if (( rc != 0 && INSTALL_ATTEMPTED == 1 )); then minimal_sddm_notice >&2; fi' EXIT
[[ "$EUID" -ne 0 ]] || die "Run the installer as your desktop user, not as root."

# BEGIN INSTALLER PACKAGE HELPERS
# Package lists and pure helpers. tests/installer-tests.sh extracts this block
# and runs it against mock pacman/systemctl; it must not perform changes.
#
# A repository entry may list alternatives separated by `|`; the first name
# the configured repositories can resolve (directly or as a provision) wins.
# Upstream Rofi gained native Wayland support in 2.0, so `rofi-wayland` may
# be provided by `rofi` on current systems.
PACKAGES=(
    # Compositor and Wayland stack
    hyprland hyprlock hypridle
    xorg-xwayland wayland-protocols
    xdg-desktop-portal-hyprland xdg-desktop-portal-gtk gsettings-desktop-schemas

    # Desktop essentials
    foot firefox thunar zenity gvfs gvfs-mtp gvfs-gphoto2 thunar-volman tumbler
    thunar-archive-plugin android-udev
    # Opening things: xdg-open behind every "Open" button, a picture viewer,
    # a video and music player (mpv-mpris puts it in the Island's media
    # controls), a text editor, and the archive tool Thunar's "Extract here"
    # needs (scripts/default-apps.sh makes them the defaults where none is
    # set; scripts and AppImages run through scripts/run-file.sh).
    xdg-utils ristretto mpv mpv-mpris mousepad xarchiver unzip '7zip|p7zip'
    # USB sticks and SD cards mount on plug-in, with a notification
    # (build/minimal-usbd talks to UDisks2; polkit asks through the shell's
    # dialog, build/minimal-polkit).
    udisks2
    # Keeps app logins (VSCodium, Electron apps); SDDM's PAM unlocks it.
    gnome-keyring
    # Everyday care (scripts/system-care.sh): weekly package-cache cleaning
    # and a low-memory guard that closes a tab before the desktop freezes.
    pacman-contrib earlyoom
    # Night light (warmer colours in the evening), and the screen colour
    # picker behind the accent colour "Pick" button in Settings.
    hyprsunset hyprpicker
    # Complete icon set for Thunar when the optional Tela-circle AUR build
    # is unavailable (scripts/app-theme.sh picks whichever is whole).
    papirus-icon-theme

    # Shell, launcher, clipboard, capture
    'rofi-wayland|rofi' cliphist wl-clipboard grim slurp swappy wf-recorder
    # Wallpaper daemon (swww was renamed upstream to awww; identical CLI)
    awww jq imagemagick libnotify fastfetch ffmpeg
    qt6-5compat qt6-svg qt6-multimedia-ffmpeg qt6-imageformats
    qt5ct qt6ct gnome-themes-extra dconf

    # Audio, network, hardware. Sound path: PipeWire (+ pipewire-pulse for
    # PulseAudio apps, pipewire-alsa for ALSA apps) -> WirePlumber -> ALSA
    # (UCM profiles from alsa-ucm-conf; Intel/AMD DSP firmware from
    # sof-firmware, without which many laptops have no sound card at all).
    # rtkit gives PipeWire realtime priority, so sound does not crackle while
    # a slow CPU is busy. pavucontrol is the full mixer (per-app volume).
    pipewire pipewire-pulse pipewire-alsa wireplumber libpulse playerctl
    # The music ring around the media cover (scripts/cava-feed.sh); it runs
    # only while music plays and the ring is on screen.
    cava
    alsa-utils alsa-ucm-conf sof-firmware rtkit pavucontrol
    bluez bluez-utils networkmanager upower power-profiles-daemon
    brightnessctl pciutils wireless_tools curl polkit

    # Build toolchain
    base-devel rust cargo gcc make pkg-config lua git

    # Fonts
    inter-font ttf-jetbrains-mono-nerd ttf-font-awesome noto-fonts noto-fonts-emoji

    # Display manager and OCR
    # qt6-virtualkeyboard is imported at the top of the greeter's MenuArea.qml;
    # without it SDDM fails to build the theme and falls back to the embedded
    # greeter. hunspell is its required runtime dependency.
    # The greeter runs on X11 (DisplayServer=x11 below), so the X server is
    # listed itself: without it SDDM shows a black screen and the machine
    # looks like it booted to a console.
    sddm xorg-server qt6-virtualkeyboard tesseract tesseract-data-eng
)

AUR_PACKAGES=(
    quickshell
    bibata-cursor-theme-bin
)
AUR_OPTIONAL=(
    vscodium-bin
    tela-circle-icon-theme-dracula
)

# Commands verified after installation: command:package-spec:source.
CORE_COMMANDS=(
    "Hyprland:hyprland:repo" "hyprctl:hyprland:repo" "hyprlock:hyprlock:repo"
    "hypridle:hypridle:repo" "foot:foot:repo" "rofi:rofi-wayland|rofi:repo"
    "wl-copy:wl-clipboard:repo" "cliphist:cliphist:repo" "grim:grim:repo"
    "slurp:slurp:repo" "jq:jq:repo" "magick:imagemagick:repo" "awww:awww:repo"
    "fastfetch:fastfetch:repo" "ffmpeg:ffmpeg:repo" "notify-send:libnotify:repo" "zenity:zenity:repo"
    "brightnessctl:brightnessctl:repo" "playerctl:playerctl:repo"
    "wf-recorder:wf-recorder:repo" "quickshell:quickshell:aur"
    "wpctl:wireplumber:repo" "pactl:libpulse:repo"
)

# True when the sync databases can resolve a target (name or provision).
minimal_repo_has() {
    pacman -Sp --print-format '%n' -- "$1" >/dev/null 2>&1
}

# First resolvable alternative of a `a|b` spec; nonzero when none resolves.
minimal_pick_alternative() {
    local spec=$1 alternative
    local -a alternatives
    IFS='|' read -r -a alternatives <<< "$spec"
    for alternative in "${alternatives[@]}"; do
        if minimal_repo_has "$alternative"; then
            printf '%s\n' "$alternative"
            return 0
        fi
    done
    return 1
}

# Split PACKAGES into REPO_TARGETS (resolvable now) and REPO_MISSING (specs
# no repository provides; retried after the database sync, then the AUR).
# Anything already installed is left out: `pacman -Syu` upgrades it anyway,
# and listing it only fills the log with "is up to date -- skipping". That
# includes a name another installed package provides (tuned-ppd provides
# power-profiles-daemon, rustup provides rust): installing the named package
# would ask to remove the one the user chose. For `a|b`, either counts.
minimal_spec_installed() {
    local alternative
    local -a alternatives
    IFS='|' read -r -a alternatives <<< "$1"
    for alternative in "${alternatives[@]}"; do
        pacman -T -- "$alternative" >/dev/null 2>&1 && return 0
    done
    return 1
}

minimal_resolve_repo_packages() {
    local spec chosen
    REPO_TARGETS=()
    REPO_MISSING=()
    for spec in "${PACKAGES[@]}"; do
        minimal_spec_installed "$spec" && continue
        if chosen=$(minimal_pick_alternative "$spec"); then
            REPO_TARGETS+=("$chosen")
        else
            REPO_MISSING+=("$spec")
        fi
    done
}

# True when every package Minimal needs is already installed (a name or a
# provision; for `a|b` specs, either alternative). Read from the local
# database only: no sync, no network.
minimal_packages_installed() {
    local spec alternative found
    local -a names=() alternatives
    for spec in "${PACKAGES[@]}" "${AUR_PACKAGES[@]}"; do
        if [[ $spec == *'|'* ]]; then
            IFS='|' read -r -a alternatives <<< "$spec"
            found=false
            for alternative in "${alternatives[@]}"; do
                if pacman -T -- "$alternative" >/dev/null 2>&1; then
                    found=true
                    break
                fi
            done
            $found || return 1
        else
            names+=("$spec")
        fi
    done
    (( ${#names[@]} == 0 )) || pacman -T -- "${names[@]}" >/dev/null 2>&1
}

# Installed packages that pacman would have to remove to install the given
# targets. Only exact package names are detected; an undetected (virtual)
# conflict makes pacman stop rather than remove anything, because conflict
# removal is only auto-accepted after this list has been approved.
minimal_detect_conflicts() {
    (( $# > 0 )) || return 0
    local name
    local -A wanted=() reported=()
    for name in "$@"; do wanted[$name]=1; done
    while IFS= read -r name; do
        [[ -n $name && $name != None ]] || continue
        name=${name%%[<>=]*}
        [[ -z ${wanted[$name]:-} && -z ${reported[$name]:-} ]] || continue
        if pacman -Qq -- "$name" >/dev/null 2>&1; then
            reported[$name]=1
            printf '%s\n' "$name"
        fi
    done < <(LC_ALL=C pacman -Si -- "$@" 2>/dev/null | awk '
        /^Conflicts With/ { field = 1; sub(/^[^:]*:/, ""); print; next }
        /^[^ \t]/ { field = 0 }
        field { print }' | tr -s ' \t' '\n\n')
}

# The VA-API driver for the Intel GPU in `lspci -nn` output ($1), or nothing
# without one. intel-media-driver (iHD) supports Broadwell (5th gen) and newer
# only; Sandy Bridge, Ivy Bridge, Haswell, Bay Trail and older (device IDs
# below 0x1000, or 0x2axx-0x2exx for GM45/G45) need libva-intel-driver (i965).
minimal_intel_video_driver() {
    local id
    id=$(grep -Ei '(VGA|3D|Display)[^:]*:.*\[8086:[0-9a-f]{4}\]' <<< "$1" | head -n 1 \
        | grep -Eio '\[8086:[0-9a-f]{4}\]' | tail -n 1 | cut -c7-10) || true
    [[ $id =~ ^[0-9a-fA-F]{4}$ ]] || return 0
    if (( 16#$id < 16#1000 || (16#$id >= 16#2a00 && 16#$id <= 16#2eff) )); then
        printf 'libva-intel-driver\n'
    else
        printf 'intel-media-driver\n'
    fi
}

# The power mode service to install, as package names. TLP with tlp-pd is
# the default: tlp-pd serves the same D-Bus API as power-profiles-daemon with
# all three modes on any CPU (scripts/battery-care.sh gives CPUs without an
# energy setting a performance governor for Performance), and TLP also keeps
# the battery charge limit in Settings across boots and suspends. tlp-pd
# conflicts with power-profiles-daemon and tuned-ppd (and tlp with tuned), so
# pacman lists them for removal and the installer asks first.
# Without tlp-pd in the repositories (TLP older than 1.9), the old choice:
# power-profiles-daemon offers Performance only through a CPU energy setting
# (Intel HWP/EPP or EPB, AMD P-State) or firmware profiles, so keep tuned-ppd
# where it is installed and switch to it when power-profiles-daemon reports
# no Performance mode, the CPU offers the performance governor and the
# repositories have tuned-ppd; otherwise power-profiles-daemon.
# $1: `scripts/power-profiles.sh status` output, $2: the CPU's governors.
minimal_power_packages() {
    local status=$1 governors=$2 backend profiles
    if pacman -Qq -- tlp-pd >/dev/null 2>&1 \
            || { minimal_repo_has tlp && minimal_repo_has tlp-pd; }; then
        printf 'tlp\ntlp-pd\n'
        return 0
    fi
    if pacman -Qq -- tuned-ppd >/dev/null 2>&1; then
        printf 'tuned\ntuned-ppd\n'
        return 0
    fi
    backend=$(sed -n 's/^backend=//p' <<< "$status")
    profiles=$(sed -n 's/^profiles=//p' <<< "$status")
    if [[ $backend == power-profiles-daemon && -n $profiles && ,$profiles, != *,performance,* \
            && " $governors " == *" performance "* ]] \
            && minimal_repo_has tuned && minimal_repo_has tuned-ppd; then
        printf 'tuned\ntuned-ppd\n'
        return 0
    fi
    printf 'power-profiles-daemon\n'
}

# The enabled display manager when it is not SDDM (for example gdm or
# lightdm). `systemctl enable sddm` fails while another one owns the
# display-manager.service alias.
# Print the network manager that already owns the machine, if it is not
# NetworkManager: enabling NetworkManager beside systemd-networkd or a
# standalone iwd makes them fight over the same interfaces.
minimal_other_network_manager() {
    local unit
    systemctl is-enabled --quiet NetworkManager.service 2>/dev/null && return 0
    for unit in systemd-networkd iwd; do
        if systemctl is-enabled --quiet "$unit.service" 2>/dev/null \
            || systemctl is-active --quiet "$unit.service" 2>/dev/null; then
            printf '%s\n' "$unit"
            return 0
        fi
    done
}

minimal_other_display_manager() {
    local alias target name
    alias="${MINIMAL_SYSTEMD_DIR:-/etc/systemd/system}/display-manager.service"
    [[ -L $alias ]] || return 0
    target=$(readlink -- "$alias") || return 0
    name=${target##*/}
    name=${name%.service}
    [[ -n $name && $name != sddm ]] || return 0
    printf '%s\n' "$name"
}

# SDDM preselects the session and user recorded in its state file. Render the
# first-install state deterministically so the greeter opens on Minimal's
# session instead of whichever entry happens to be listed first.
minimal_sddm_state() {
    printf '[Last]\nSession=%s\nUser=%s\n' "$1" "$2"
}

# SDDM reads state.conf from the sddm user's home directory.
minimal_sddm_state_path() {
    local home
    home=$(getent passwd sddm 2>/dev/null | cut -d: -f6) || true
    printf '%s/state.conf' "${home:-/var/lib/sddm}"
}

# Match SDDM's own order: the first Wayland session directory that contains
# the entry wins. The pacman fallback covers a non-default SessionDir.
minimal_hyprland_session() {
    local dir path
    local -a dirs
    read -r -a dirs <<< "${MINIMAL_WAYLAND_SESSION_DIRS:-/usr/local/share/wayland-sessions /usr/share/wayland-sessions}" || true
    for dir in "${dirs[@]}"; do
        path=$dir/hyprland.desktop
        if [[ -f $path ]]; then
            printf '%s\n' "$path"
            return 0
        fi
    done
    path=$(pacman -Qlq hyprland 2>/dev/null \
        | awk '/\/wayland-sessions\/hyprland\.desktop$/ { print; exit }' || true)
    if [[ -n $path && -f $path ]]; then
        printf '%s\n' "$path"
        return 0
    fi
    return 1
}
# END INSTALLER PACKAGE HELPERS
brand_cols=0
if [[ -t 0 && -t 1 ]]; then
    read -r _ brand_cols < <(stty size 2>/dev/null || printf '0 0\n')
fi
brand_unicode=0
brand_locale=${LC_ALL:-${LC_CTYPE:-${LANG:-C}}}
[[ ${brand_locale,,} == *utf-8* || ${brand_locale,,} == *utf8* ]] && brand_unicode=1
minimal_ui_brand "${brand_cols:-0}" 30 "$brand_unicode"
printf "%b\n" "$dim  The Zero-Bloat, Event-Driven Desktop for Hyprland$reset\n"

# -----------------------------------------------------------------------------
# 1. Host verification
# -----------------------------------------------------------------------------
[[ -r /etc/os-release ]] || die "/etc/os-release missing; cannot verify distribution."
# shellcheck disable=SC1091
source /etc/os-release
if [[ "${ID:-}" != "arch" && ! "${ID_LIKE:-}" =~ arch ]]; then
    die "Minimal requires Arch Linux or an Arch derivative (detected ID=${ID:-unknown})."
fi
log_ok "Host: ${NAME:-Arch Linux}"

# Installing changes system services, SDDM and existing desktop configuration.
# Require a conscious choice before the first package or configuration change.
assume_yes=false
plain=false
replace_dm=false
# --skip-upgrade (minimal-update passes it): when every package is already
# installed, leave the system upgrade to the user's own `sudo pacman -Syu`
# and skip the package stage. Anything missing still gets the full
# sync-upgrade-install, because Arch does not support partial upgrades.
skip_upgrade=false
# Every successful install reboots, so the machine comes up on exactly what
# was installed (packages, drivers, services, keybinds, the shell). There is
# no opt-out. minimal-update reboots by itself after its summary and tells
# the installer so through MINIMAL_REBOOT_BY_CALLER=1. --no-reboot is still
# accepted, and ignored, because minimal-update from before this rule (the
# copy already running during an update) passes it.
reboot_now=true
[[ ${MINIMAL_REBOOT_BY_CALLER:-0} == 1 ]] && reboot_now=false
usage="Usage: ./install.sh [--yes] [--plain] [--replace-display-manager] [--skip-upgrade]"
for arg in "$@"; do
    case "$arg" in
        --yes) assume_yes=true ;;
        --skip-upgrade) skip_upgrade=true ;;
        --plain) plain=true ;;
        --replace-display-manager) replace_dm=true ;;
        --no-reboot) ;;
        -h|--help) printf '%s\n' "$usage"; exit 0 ;;
        *) die "$usage" ;;
    esac
done
# From here on a cancelled or failed run really did stop an installation, so
# the exit notice must say the login screen was not updated.
INSTALL_ATTEMPTED=1
if ! $assume_yes; then
    if $skip_upgrade; then
        printf '%s\n' "This will install any missing packages, enable services/SDDM, and replace desktop configuration."
    else
        printf '%s\n' "This will upgrade the system (pacman -Syu), install packages, enable services/SDDM, and replace desktop configuration."
    fi
    [[ -t 0 ]] || die "Confirmation required; run interactively or pass --yes."
    read -r -p "Back up existing configuration and continue? [y/N] " answer
    [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]] || die "Installation cancelled."
fi
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
# Top-level symlinks could make deployment modify files outside the backup.
for name in hypr foot minimal fastfetch; do
    if [[ -L "$CONFIG_HOME/$name" && "$name" != fastfetch ]]; then
        die "$CONFIG_HOME/$name is a symlink; back it up and replace it with a directory before installing."
    fi
done
sudo -v || die "Administrator authentication is required to back up system configuration."
log_info "Checking system safety, repository packages and conflicts; this can take a while..."
if sudo test -L /var/lib/minimal; then
    die "/var/lib/minimal is a symlink; replace it with a directory before installing."
fi

# -----------------------------------------------------------------------------
# Preflight: every question is asked here, before the full-screen view starts
# and before anything is changed.
# -----------------------------------------------------------------------------
command -v pacman >/dev/null 2>&1 || die "pacman is required."
# Optional extras the package stage installs on its own count too, so an
# update that adds one (the Intel video driver, say) still installs it.
intel_video_driver=""
if command -v lspci >/dev/null 2>&1; then
    intel_video_driver=$(minimal_intel_video_driver "$(lspci -nn 2>/dev/null)")
fi
# Choose the power mode service (see minimal_power_packages).
mapfile -t power_packages < <(minimal_power_packages \
    "$(bash "$ROOT_DIR/scripts/power-profiles.sh" status 2>/dev/null)" \
    "$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_available_governors 2>/dev/null)")
if [[ ${power_packages[*]} == "tlp tlp-pd" ]] && ! pacman -Qq -- tlp-pd >/dev/null 2>&1; then
    log_info "Power management moves to TLP: tlp-pd serves the power modes (all three on any CPU) and TLP keeps the battery charge limit."
elif [[ ${power_packages[*]} == "tuned tuned-ppd" ]] && ! pacman -Qq -- tuned-ppd >/dev/null 2>&1; then
    log_info "power-profiles-daemon has no Performance mode on this CPU; switching to tuned + tuned-ppd, which has all three."
fi
for index in "${!PACKAGES[@]}"; do
    [[ ${PACKAGES[index]} == power-profiles-daemon ]] && unset 'PACKAGES[index]'
done
PACKAGES+=("${power_packages[@]}")
packages_ready=false
if $skip_upgrade && minimal_packages_installed \
        && { ! minimal_repo_has mpvpaper || pacman -T -- mpvpaper >/dev/null 2>&1; } \
        && { [[ -z $intel_video_driver ]] || ! minimal_repo_has "$intel_video_driver" \
            || pacman -T -- "$intel_video_driver" >/dev/null 2>&1; }; then
    packages_ready=true
fi
REPO_TARGETS=()
REPO_MISSING=()
conflicts=()
if ! $packages_ready; then
    minimal_resolve_repo_packages
    if (( ${#REPO_MISSING[@]} > 0 )); then
        log_warn "Not found in the configured repositories (retried after sync, then the AUR): ${REPO_MISSING[*]}"
    fi
    mapfile -t conflicts < <(minimal_detect_conflicts "${REPO_TARGETS[@]}")
fi
PACMAN_CONFLICT_ARGS=()
if (( ${#conflicts[@]} > 0 )); then
    log_warn "These installed packages conflict with Minimal's packages and would be removed: ${conflicts[*]}"
    if ! $assume_yes; then
        [[ -t 0 ]] || die "Conflicting packages need confirmation; run interactively or pass --yes."
        read -r -p "Allow pacman to replace them? [y/N] " answer
        [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]] \
            || die "Installation cancelled; replace or remove those packages manually first."
    fi
    # ALPM_QUESTION_CONFLICT_PKG: accept removal of the conflicts listed above.
    PACMAN_CONFLICT_ARGS=(--ask 4)
fi
switch_dm=false
other_dm=$(minimal_other_display_manager)
if [[ -n $other_dm ]]; then
    if $replace_dm; then
        switch_dm=true
    elif ! $assume_yes && [[ -t 0 ]]; then
        read -r -p "$other_dm is your login screen. Replace it with Minimal's SDDM greeter? [y/N] " answer
        [[ "$answer" == [yY] || "$answer" == [yY][eE][sS] ]] && switch_dm=true
    fi
    $switch_dm || log_warn "Keeping $other_dm as the login screen; SDDM will be installed but not enabled."
fi

# The full-screen view is optional and starts only after explicit consent and
# authentication. Headless/--yes/--plain installs keep the original output and
# terminal behavior. The UI never owns installation logic or the exit status.
if ! $plain && ! $assume_yes && [[ -t 0 && -t 1 && ${TERM:-dumb} != dumb ]]; then
    if sudo -n -v >/dev/null 2>&1; then
        if minimal_ui_start; then
            trap 'minimal_ui_finish "$?"' EXIT
            trap 'exit 130' INT
            trap 'exit 143' TERM
        else
            unset MINIMAL_UI_STATE
            log_warn "Full-screen installer unavailable; continuing in plain mode."
        fi
    else
        log_warn "Administrator credentials cannot be cached; continuing in plain mode so prompts stay visible."
    fi
fi
# Each phase checks cached credentials before noninteractive sudo can be used.
install_stage() {
    local stage=$1
    if [[ -n ${MINIMAL_UI_STATE:-} ]]; then
        minimal_ui_stage "$stage" || die "Unable to update installer display state."
        sudo -v || die "Administrator authorization expired; rerun with --plain to authenticate."
    fi
}
install_stage 1
mkdir -p "$STATE_HOME/minimal-backups"
backup=$(mktemp -d "$STATE_HOME/minimal-backups/install-$(date +%Y%m%d-%H%M%S)-XXXXXX")
mkdir -p "$backup/config" "$backup/home" "$backup/system"
# `zenith` is the project's old name; its folders are migrated below.
for name in hypr foot minimal zenith fastfetch; do
    if [[ -e "$CONFIG_HOME/$name" || -L "$CONFIG_HOME/$name" ]]; then
        cp -a -- "$CONFIG_HOME/$name" "$backup/config/$name"
    fi
done
for name in .bashrc .face.icon; do
    if [[ -e "$HOME/$name" || -L "$HOME/$name" ]]; then
        cp -a -- "$HOME/$name" "$backup/home/$name"
    fi
done
for path in /etc/sddm.conf.d/minimal-theme.conf /usr/share/sddm/themes/minimal /usr/share/sddm/themes/silent /var/lib/minimal \
        /etc/sddm.conf.d/zenith-theme.conf /usr/share/sddm/themes/zenith /var/lib/zenith; do
    if [[ -n ${MINIMAL_UI_STATE:-} ]]; then
        sudo -v || die "Administrator authorization expired during backup; rerun with --plain."
    fi
    if sudo test -e "$path"; then
        sudo cp -a -- "$path" "$backup/system/$(basename "$path")$( [[ "$path" == /var/lib/* ]] && printf '%s' '-assets' || true )"
    elif [[ -n ${MINIMAL_UI_STATE:-} ]]; then
        sudo -v || die "Administrator authorization expired during backup; rerun with --plain."
    fi
done
systemctl get-default > "$backup/system/default-target.txt" 2>/dev/null || true
for service in sddm NetworkManager bluetooth power-profiles-daemon tuned tuned-ppd tlp tlp-pd; do
    systemctl is-enabled "$service.service" > "$backup/system/$service-enabled.txt" 2>/dev/null || true
    systemctl is-active "$service.service" > "$backup/system/$service-active.txt" 2>/dev/null || true
done
log_ok "Existing configuration backed up to $backup"

# The project was renamed from Zenith. Move an existing install's folders
# (settings, wallpapers, layouts, palette, backups) to the new names now that
# the backup holds the originals.
legacy_install=false
[[ -d "$CONFIG_HOME/zenith" && ! -L "$CONFIG_HOME/zenith" ]] && legacy_install=true
bash "$ROOT_DIR/scripts/migrate-legacy.sh" \
    || log_warn "Some Zenith folders could not be moved; the install backup has the originals."

# -----------------------------------------------------------------------------
# 2. AUR helper
# -----------------------------------------------------------------------------
install_stage 2
AUR_HELPER=""
if command -v paru >/dev/null 2>&1; then AUR_HELPER="paru"
elif command -v yay >/dev/null 2>&1; then AUR_HELPER="yay"
fi

install_yay() {
    # Distributions such as CachyOS and EndeavourOS package a helper; a signed
    # repository package beats building one from the AUR.
    local helper
    for helper in paru yay; do
        if minimal_repo_has "$helper"; then
            log_info "Installing $helper from the repositories..."
            sudo pacman -S --needed --noconfirm "$helper"
            AUR_HELPER=$helper
            return
        fi
    done
    log_info "Bootstrapping yay from the AUR..."
    sudo pacman -S --needed --noconfirm base-devel git
    local tmp commit
    tmp="$(mktemp -d)"
    git clone --quiet --depth 1 https://aur.archlinux.org/yay-bin.git "$tmp/yay-bin"
    # MINIMAL_YAY_COMMIT pins a reviewed revision of the AUR package.
    if [[ -n ${MINIMAL_YAY_COMMIT:-} ]]; then
        git -C "$tmp/yay-bin" fetch --quiet --depth 1 origin "$MINIMAL_YAY_COMMIT"
        git -C "$tmp/yay-bin" checkout --quiet FETCH_HEAD
    fi
    commit=$(git -C "$tmp/yay-bin" rev-parse HEAD)
    # Refuse a PKGBUILD that downloads from anywhere but the upstream project.
    grep -Eq '^[[:space:]]*source(_[a-z0-9_]+)?=.*https://github\.com/Jguer/yay/' "$tmp/yay-bin/PKGBUILD" \
        && ! grep -E '^[[:space:]]*source' "$tmp/yay-bin/PKGBUILD" | grep -Eo 'https?://[^/"]+' | grep -vqx 'https://github.com' \
        || { rm -rf "$tmp"; die "yay-bin PKGBUILD ($commit) has unexpected sources; install an AUR helper manually and rerun."; }
    log_info "Building yay-bin at AUR commit $commit"
    (cd "$tmp/yay-bin" && makepkg -si --noconfirm) || { rm -rf "$tmp"; die "Building yay failed; install paru or yay manually and rerun."; }
    rm -rf "$tmp"
    AUR_HELPER="yay"
}
[[ -n "$AUR_HELPER" ]] || install_yay
log_ok "AUR helper: $AUR_HELPER"
# --noconfirm alone still stops at yay's diff/clean menus and paru's review.
case $AUR_HELPER in
    yay)  AUR_FLAGS=(--needed --noconfirm --answerdiff None --answerclean None --answeredit None) ;;
    paru) AUR_FLAGS=(--needed --noconfirm --skipreview) ;;
esac

# -----------------------------------------------------------------------------
# 3. Packages
# -----------------------------------------------------------------------------
install_stage 3
if $packages_ready; then
    # Everything is installed already: no database sync, no upgrade and no
    # AUR round trips, which made every update take minutes.
    log_ok "Every package is installed; skipping the system upgrade (run sudo pacman -Syu for that)."
else
    # Arch does not support partial upgrades: sync, upgrade and install together.
    log_info "Upgrading the system and installing repository packages..."
    if ! sudo pacman -Syu --needed --noconfirm "${PACMAN_CONFLICT_ARGS[@]}" "${REPO_TARGETS[@]}"; then
        # One bad package should not cost the whole desktop: upgrade on its own,
        # then install one package at a time. The repair pass and verification
        # below report anything that is still missing.
        log_warn "The batch install failed; upgrading first, then installing packages individually."
        sudo pacman -Syu --noconfirm || die "System upgrade failed; fix pacman (see the log above) and rerun the installer."
        failed_packages=()
        for pkg in "${REPO_TARGETS[@]}"; do
            sudo pacman -S --needed --noconfirm "${PACMAN_CONFLICT_ARGS[@]}" "$pkg" || failed_packages+=("$pkg")
        done
        (( ${#failed_packages[@]} == 0 )) || log_warn "Could not install: ${failed_packages[*]}"
    fi

    # Packages the stale database could not resolve: retry against the freshly
    # synced repositories, then fall back to the AUR.
    aur_fallback=()
    for spec in "${REPO_MISSING[@]}"; do
        if pkg=$(minimal_pick_alternative "$spec"); then
            sudo pacman -S --needed --noconfirm "${PACMAN_CONFLICT_ARGS[@]}" "$pkg" \
                || log_warn "$pkg could not be installed."
        else
            aur_fallback+=("${spec%%|*}")
        fi
    done

    log_info "Installing AUR packages..."
    "$AUR_HELPER" -S "${AUR_FLAGS[@]}" "${AUR_PACKAGES[@]}" "${aur_fallback[@]}"

    log_info "Installing optional desktop extras..."
    for pkg in "${AUR_OPTIONAL[@]}"; do
        "$AUR_HELPER" -S "${AUR_FLAGS[@]}" "$pkg" \
            || log_warn "$pkg unavailable; its integration stays optional."
    done

    log_info "Installing optional video-wallpaper backend (mpvpaper)..."
    # mpvpaper ships in the CachyOS repos; elsewhere it is optional.
    if minimal_repo_has mpvpaper; then
        sudo pacman -S --needed --noconfirm "${PACMAN_CONFLICT_ARGS[@]}" mpvpaper \
            || log_warn "mpvpaper could not be installed; animated video wallpapers stay disabled."
    else
        log_warn "mpvpaper unavailable; animated video wallpapers stay disabled."
    fi

    # The login screen plays a video through Qt Multimedia, which decodes on the
    # GPU when a VA-API driver is present and otherwise on the CPU (the stutter
    # on a dual-core Celeron). Mesa covers AMD; Intel needs its media driver,
    # which depends on the GPU generation (see minimal_intel_video_driver).
    if [[ -n $intel_video_driver ]]; then
        log_info "Installing hardware video decoding for Intel graphics ($intel_video_driver, smooth login video)..."
        if minimal_repo_has "$intel_video_driver"; then
            sudo pacman -S --needed --noconfirm "${PACMAN_CONFLICT_ARGS[@]}" "$intel_video_driver" \
                || log_warn "$intel_video_driver could not be installed; the login video is decoded on the CPU."
        else
            log_warn "$intel_video_driver unavailable; the login video is decoded on the CPU."
        fi
    fi
fi

# -----------------------------------------------------------------------------
# 4. Services
# -----------------------------------------------------------------------------
install_stage 4
log_info "Enabling system services..."
other_network=$(minimal_other_network_manager)
if [[ -n $other_network ]]; then
    log_warn "$other_network manages networking; NetworkManager was installed but not enabled, so the Wi-Fi panel stays inactive."
    log_warn "To switch: sudo systemctl disable --now $other_network.service && sudo systemctl enable --now NetworkManager.service"
else
    sudo systemctl enable --now NetworkManager.service \
        || log_warn "NetworkManager could not be enabled; the Wi-Fi panel stays inactive."
fi
sudo systemctl enable --now bluetooth.service \
    || log_warn "bluetooth could not be enabled (no adapter?); the Bluetooth panel stays inactive."
# Power modes (Power saver / Balanced / Performance) need a profile service:
# tlp-pd (with TLP), or power-profiles-daemon / tuned + tuned-ppd where TLP
# is not available. Without one every mode is greyed out. With TLP, first
# install the battery charge limit helper (and its polkit rule) and TLP's
# CPU settings for the modes, so TLP starts with them.
if command -v tlp >/dev/null 2>&1; then
    if care_output=$(bash "$ROOT_DIR/scripts/battery-care.sh" install 2>&1); then
        while IFS= read -r care_line; do
            [[ -z $care_line ]] || log_info "TLP: $care_line"
        done <<< "$care_output"
    else
        log_warn "The battery charge limit could not be set up: ${care_output##*$'\n'}"
    fi
fi
# Start whichever is installed (unmasking power-profiles-daemon unless TLP
# owns power management without tlp-pd).
if bash "$ROOT_DIR/scripts/power-profiles.sh" enable; then
    profile_reason=$(bash "$ROOT_DIR/scripts/power-profiles.sh" status | sed -n 's/^reason=//p')
    [[ -z $profile_reason ]] || log_warn "Power modes: $profile_reason"
else
    log_warn "Power modes stay unavailable: $(bash "$ROOT_DIR/scripts/power-profiles.sh" status | sed -n 's/^reason=//p')"
fi
# Everyday care: weekly package-cache cleaning, network time sync and a
# low-memory guard (see scripts/system-care.sh; it leaves an existing
# chronyd/ntpd, systemd-oomd or nohang setup alone).
while IFS= read -r care_line; do
    case $care_line in
        OK\ *) log_info "${care_line#OK }" ;;
        *) log_warn "${care_line#* }" ;;
    esac
done < <(bash "$ROOT_DIR/scripts/system-care.sh" apply 2>/dev/null)
# Record Hyprland as SDDM's preselected session before the first reboot.
# A console install always points the greeter at Minimal; an install run from
# inside a desktop session keeps an existing valid choice (updates must not
# undo a deliberate switch to another session).
preselect_sddm_session() {
    local state session current user tmp
    state=$(minimal_sddm_state_path)
    session=$(minimal_hyprland_session) || {
        log_warn "Hyprland's SDDM session file was not found; the greeter may not list Minimal."
        return 0
    }
    current=""
    user=""
    if sudo test -f "$state" 2>/dev/null; then
        current=$(sudo awk -F= '
            /^\[Last\]/ { last = 1; next }
            /^\[/       { last = 0 }
            last && $1 == "Session" { sub(/^Session=/, ""); print; exit }
        ' "$state" 2>/dev/null || true)
        user=$(sudo awk -F= '
            /^\[Last\]/ { last = 1; next }
            /^\[/       { last = 0 }
            last && $1 == "User" { sub(/^User=/, ""); print; exit }
        ' "$state" 2>/dev/null || true)
    fi
    if [[ -n ${WAYLAND_DISPLAY:-} && -n $current ]] \
            && sudo test -f "$current" 2>/dev/null; then
        log_info "SDDM preselects ${current##*/}."
        return 0
    fi
    [[ -n $user ]] || user=$(id -un)
    tmp=$(mktemp)
    minimal_sddm_state "$session" "$user" > "$tmp"
    if sudo install -d -o sddm -g sddm -m 0750 "$(dirname -- "$state")" \
            && sudo install -o sddm -g sddm -m 0640 "$tmp" "$state"; then
        log_info "SDDM will preselect Hyprland for $user on the next boot."
    else
        log_warn "Could not preselect Hyprland in $state."
    fi
    rm -f -- "$tmp"
}

# SDDM must be enabled on BIOS/MBR systems too, otherwise the machine boots
# straight to a black console with no greeter. Another enabled display
# manager owns display-manager.service; replace it only with consent.
if systemctl list-unit-files sddm.service >/dev/null 2>&1; then
    other_dm=$(minimal_other_display_manager)
    if [[ -n $other_dm ]] && $switch_dm; then
        log_info "Replacing $other_dm with SDDM..."
        sudo systemctl disable "$other_dm.service"
        other_dm=""
    fi
    if [[ -z $other_dm ]]; then
        sudo systemctl enable sddm.service
        sudo systemctl set-default graphical.target
        preselect_sddm_session
    else
        log_warn "SDDM not enabled because $other_dm is active. To switch later: sudo systemctl disable $other_dm.service && sudo systemctl enable sddm.service"
    fi
fi

# -----------------------------------------------------------------------------
# 5. Native builds
# -----------------------------------------------------------------------------
install_stage 5
log_info "Building native components..."
mkdir -p "$ROOT_DIR/build"

log_info "  • minimal-ctl (C toggle dispatcher)"
gcc -O3 -Wall -Wextra "$ROOT_DIR/native/minimal-ctl.c" -o "$ROOT_DIR/build/minimal-ctl"
chmod +x "$ROOT_DIR/build/minimal-ctl"

log_info "  • minimal-notifyctl (C notification bridge client)"
gcc -O3 -Wall -Wextra "$ROOT_DIR/native/minimal-notifyctl.c" -o "$ROOT_DIR/build/minimal-notifyctl"
chmod +x "$ROOT_DIR/build/minimal-notifyctl"

# The session agents speak D-Bus through libsystemd (systemd-libs ships the
# headers and pkg-config file).
read -r -a sdbus <<< "$(pkg-config --cflags --libs libsystemd 2>/dev/null || echo -lsystemd)"
log_info "  • minimal-usbd (C: USB drives mount on plug-in, Open/Eject card)"
gcc -O2 -Wall -Wextra "$ROOT_DIR/native/minimal-usbd.c" -o "$ROOT_DIR/build/minimal-usbd" "${sdbus[@]}"
chmod +x "$ROOT_DIR/build/minimal-usbd"

log_info "  • minimal-polkit (C polkit agent; the shell shows the password dialog)"
gcc -O2 -Wall -Wextra "$ROOT_DIR/native/minimal-polkit.c" -o "$ROOT_DIR/build/minimal-polkit" "${sdbus[@]}"
chmod +x "$ROOT_DIR/build/minimal-polkit"

log_info "  • minimal-native (Rust wallpaper/theme/notification engine)"
(cd "$ROOT_DIR/native" && cargo build --release --locked)
cp -f "$ROOT_DIR/native/target/release/minimal-native" "$ROOT_DIR/build/minimal-native"
chmod +x "$ROOT_DIR/build/minimal-native"
log_ok "Native components ready."

# -----------------------------------------------------------------------------
# 6. User configuration
# -----------------------------------------------------------------------------
install_stage 6
mkdir -p "$CONFIG_HOME/hypr" "$CONFIG_HOME/foot" "$CONFIG_HOME/minimal" \
    "$CACHE_HOME/minimal" "$STATE_HOME/minimal" "$DATA_HOME/minimal"

rm -f -- "$CONFIG_HOME/minimal/root"
printf '%s\n' "$ROOT_DIR" > "$CONFIG_HOME/minimal/root"

cp -rf --remove-destination "$ROOT_DIR/hypr/." "$CONFIG_HOME/hypr/"
# Migrate a previously generated resident launcher binding back to Rofi
# without changing other managed bindings or disabled preferences.
bash "$ROOT_DIR/scripts/shortcutctl.sh" migrate \
    || log_warn "Could not migrate the managed launcher shortcut; regenerate it in Settings."
# Hyprlock does not consistently expand $HOME inside path/cmd values, so they
# are written out. Escape sed's replacement syntax first: a home directory
# containing &, | or a backslash must not corrupt the configuration.
home_replacement=${HOME//\\/\\\\}
home_replacement=${home_replacement//&/\\&}
home_replacement=${home_replacement//|/\\|}
sed -i "s|\$HOME|$home_replacement|g" "$CONFIG_HOME/hypr/hyprlock.conf"
sed -i "s|\$HOME|$home_replacement|g" "$CONFIG_HOME/hypr/hypridle.conf"
if [[ ! -f "$CONFIG_HOME/minimal/settings.json" ]]; then
    bash "$ROOT_DIR/scripts/shortcutctl.sh" apply >/dev/null 2>&1 \
        || log_warn "Managed shortcuts were not generated; Super + W still opens the picker."
fi
log_ok "Hyprland Lua modules deployed."

# Scripts and assets are referenced by absolute path from Hyprland/QML, so
# both are symlinks into the checkout. A real directory a user created here is
# moved aside and reported instead of being deleted; the install backup also
# holds a copy of anything under ~/.config/minimal.
for name in scripts assets; do
    link="$CONFIG_HOME/minimal/$name"
    if [[ -e $link && ! -L $link ]]; then
        keep="$link.before-minimal"
        suffix=1
        while [[ -e $keep || -L $keep ]]; do
            keep="$link.before-minimal.$suffix"
            suffix=$((suffix + 1))
        done
        if mv -- "$link" "$keep"; then
            log_warn "Kept your $link as $keep; Minimal links its own copy there."
        else
            die "Could not move $link aside; move it yourself and rerun the installer."
        fi
    else
        rm -f -- "$link"
    fi
    ln -s "$ROOT_DIR/$name" "$link"
done
chmod +x "$ROOT_DIR/scripts/"*.sh

# User commands. A file the user put there under the same name is kept.
mkdir -p "$HOME/.local/bin"
for user_cmd in minimal-update:minimal-update.sh minimal-login-preview:login-preview.sh \
        minimal-fetch:minimal-fetch.sh minimal-doctor:doctor.sh; do
    cmd_path="$HOME/.local/bin/${user_cmd%%:*}"
    if [[ -L $cmd_path || ! -e $cmd_path ]]; then
        ln -sfn "$ROOT_DIR/scripts/${user_cmd#*:}" "$cmd_path"
    else
        log_warn "Keeping your own $cmd_path; run scripts/${user_cmd#*:} instead."
    fi
done
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    # Hyprland puts ~/.local/bin on PATH for the session (hypr/hardware.lua),
    # so the commands work in any shell after the next Hyprland login.
    *) log_info "minimal-update, minimal-doctor, minimal-login-preview and minimal-fetch work in new terminals after you log back in to Hyprland." ;;
esac

# Session helpers (polkit agent, USB drives, clipboard history) as systemd
# user services: restarted within seconds if they crash, logged to the
# journal. Hyprland's autostart starts them at each login.
case $(bash "$ROOT_DIR/scripts/session-services.sh" install 2>&1) in
    *UNITS=written*) log_info "Session helpers set up as systemd user services (they start at the next login)." ;;
    *UNITS=current*) ;;
    *) log_warn "Could not write the session helpers' systemd units; they start without supervision." ;;
esac

# Hyprlock reads fonts through fontconfig, not the shell's FontLoaders, so
# give it the poster typefaces and the Lucide icon font as user fonts.
mkdir -p "$DATA_HOME/fonts/minimal"
cp -f "$ROOT_DIR/assets/fonts/display/"*.ttf "$ROOT_DIR/assets/fonts/lucide.ttf" \
    "$DATA_HOME/fonts/minimal/"
if command -v fc-cache >/dev/null 2>&1; then
    # The whole folder, so fonts moved from fonts/zenith leave no stale entries.
    fc-cache -f "$DATA_HOME/fonts" >/dev/null 2>&1 \
        || log_warn "Could not refresh the font cache; the lock screen may use fallback fonts until next login."
fi
# Paint the lock screen's date images (every day and weekday in the current
# palette) ahead of the first lock.
"$ROOT_DIR/scripts/lock-day.sh" >/dev/null 2>&1 || true

# Create a discoverable personal wallpaper library without replacing anything.
if bash "$ROOT_DIR/scripts/wallpaper-library.sh"; then
    log_info "Personal wallpapers: $HOME/Pictures/Wallpapers"
else
    log_warn "Could not create ~/Pictures/Wallpapers; create it when convenient."
fi

if bash "$ROOT_DIR/scripts/login-videoctl.sh" library; then
    log_info "Login videos: $HOME/Videos/Minimal Login"
else
    log_warn "Could not create ~/Videos/Minimal Login; create it when convenient."
fi

# Sound: Minimal's PipeWire tuning and the PipeWire user services (see
# scripts/audio-setup.sh). PipeWire restarts only when something changed.
audio_result=$(bash "$ROOT_DIR/scripts/audio-setup.sh" apply 2>&1)
case $audio_result in
    *CONFIG=failed*) log_warn "Could not write the PipeWire tuning to $CONFIG_HOME/pipewire." ;;
esac
case $audio_result in
    *SERVICES=missing*) log_warn "PipeWire's user services are missing; sound may not work until pipewire and wireplumber are installed." ;;
    *SERVICES=failed*) log_warn "Could not enable PipeWire's user services; run: systemctl --user enable --now pipewire.socket pipewire-pulse.socket wireplumber.service" ;;
    *SERVICES=no-user-session*) log_info "Sound settings are in place; they take effect at the next login." ;;
esac
case $audio_result in
    *RESTARTED=true*) log_info "Sound system restarted with the new settings." ;;
    *RESTARTED=failed*) log_warn "PipeWire did not restart; log out and in to apply the sound settings." ;;
esac

# Terminal, prompt and fastfetch
[[ -f "$ROOT_DIR/foot/foot.ini" ]] && cp -f --remove-destination "$ROOT_DIR/foot/foot.ini" "$CONFIG_HOME/foot/foot.ini"
# foot.ini includes colors.ini unconditionally; seed a neutral default so foot
# never starts with an include error. The wallpaper transaction overwrites it.
if [[ ! -f "$CONFIG_HOME/foot/colors.ini" ]]; then
    [[ ! -L "$CONFIG_HOME/foot/colors.ini" ]] || rm -f -- "$CONFIG_HOME/foot/colors.ini"
    printf '[colors-dark]\nbackground=121217\nforeground=e6e1e9\n' \
        > "$CONFIG_HOME/foot/colors.ini"
fi
# BEGIN FASTFETCH DEPLOYMENT
# Only byte-for-byte upstream configs can be recognized as unmodified. The
# initial installer backup contains both directories before any replacements.
minimal_fastfetch_config() {
    local dir=$1 file="$1/config.jsonc" legacy
    if [[ -L $file || ( -e $file && ! -f $file ) || -e $dir/config.json || -L $dir/config.json ]]; then
        FASTFETCH_NOTICE=1
        log_warn "Preserving Fastfetch config or symlink in $dir; see INSTALL.md to activate Minimal manually."
    elif [[ ! -e $file ]]; then
        cp -- "$ROOT_DIR/fastfetch/config.jsonc" "$file"
    elif cmp -s -- "$file" "$ROOT_DIR/fastfetch/config.jsonc"; then
        : # Already current; do not change metadata unnecessarily.
    else
        for legacy in "$ROOT_DIR"/fastfetch/legacy/*.jsonc; do
            if [[ -f $legacy ]] && cmp -s -- "$file" "$legacy"; then
                cp --remove-destination -- "$ROOT_DIR/fastfetch/config.jsonc" "$file"
                log_info "Updated the unmodified Minimal Fastfetch config in $dir (original in install backup)."
                return
            fi
        done
        FASTFETCH_NOTICE=1
        log_warn "Preserving custom Fastfetch config in $dir; see INSTALL.md to activate Minimal manually."
    fi
}

FASTFETCH_NOTICE=0
if [[ -L "$CONFIG_HOME/minimal/fastfetch" ]]; then
    FASTFETCH_NOTICE=1
    log_warn "Preserving your Minimal Fastfetch symlink; see INSTALL.md to activate Minimal manually."
else
    mkdir -p "$CONFIG_HOME/minimal/fastfetch"
    minimal_fastfetch_config "$CONFIG_HOME/minimal/fastfetch"
    if [[ -L "$CONFIG_HOME/fastfetch" ]]; then
        # Never repoint a user-owned or dangling symlink.
        if [[ $(readlink -f -- "$CONFIG_HOME/fastfetch") != "$(readlink -f -- "$CONFIG_HOME/minimal/fastfetch")" ]]; then
            FASTFETCH_NOTICE=1
            log_warn "Preserving your Fastfetch symlink; Minimal's theme was NOT applied. See INSTALL.md."
        fi
    elif [[ -d "$CONFIG_HOME/fastfetch" ]]; then
        minimal_fastfetch_config "$CONFIG_HOME/fastfetch"
    elif [[ -e "$CONFIG_HOME/fastfetch" ]]; then
        FASTFETCH_NOTICE=1
        log_warn "Preserving your Fastfetch path; Minimal's theme was NOT applied. See INSTALL.md."
    else
        ln -s "$CONFIG_HOME/minimal/fastfetch" "$CONFIG_HOME/fastfetch"
    fi
fi
# END FASTFETCH DEPLOYMENT

# SDDM greeter theme (login screen mirrors the lock screen)
if [[ -d "$ROOT_DIR/sddm/silent" ]]; then
    grep -q '^\[SddmGreeterTheme\]' "$ROOT_DIR/sddm/silent/metadata.desktop" \
        || die "SDDM theme metadata is missing the [SddmGreeterTheme] group"
    grep -q '^QtVersion=6' "$ROOT_DIR/sddm/silent/metadata.desktop" \
        || die "SDDM theme must declare QtVersion=6 on Arch"

    # Greeter assets from before the rename (avatar, login video, lock
    # background) move to the new folder instead of being re-seeded.
    if sudo test -d /var/lib/zenith && ! sudo test -L /var/lib/zenith \
            && ! sudo test -e /var/lib/minimal; then
        sudo mv /var/lib/zenith /var/lib/minimal && log_ok "Moved /var/lib/zenith to /var/lib/minimal"
    fi
    sudo mkdir -p /usr/share/sddm/themes /etc/sddm.conf.d /var/lib/minimal
    # The repository directory is named after its upstream engine (`silent`),
    # but the theme's Theme-Id — and therefore `Current=` below — is `minimal`.
    # Copy the *contents* into a directory with the matching name; a plain
    # `cp -r sddm/silent /usr/share/sddm/themes/` would create `silent/` and
    # SDDM would silently fall back to the embedded greeter.
    sudo rm -rf /usr/share/sddm/themes/minimal
    sudo mkdir -p /usr/share/sddm/themes/minimal
    sudo cp -r "$ROOT_DIR/sddm/silent/." /usr/share/sddm/themes/minimal/
    # The greeter loads Minimal's poster typefaces and Lucide from inside the
    # theme (FontLoader, fonts/minimal/); the repo keeps one copy in assets/.
    sudo mkdir -p /usr/share/sddm/themes/minimal/fonts/minimal
    sudo cp -f "$ROOT_DIR/assets/fonts/display/"*.ttf "$ROOT_DIR/assets/fonts/lucide.ttf" \
        "$ROOT_DIR/assets/fonts/display/"OFL-*.txt "$ROOT_DIR/assets/fonts/LICENSE-lucide.txt" \
        /usr/share/sddm/themes/minimal/fonts/minimal/
    sudo chmod -R a+rX /usr/share/sddm/themes/minimal

    theme_id=$(sed -n 's/^Theme-Id=//p' "$ROOT_DIR/sddm/silent/metadata.desktop" | head -n1)
    [[ "$theme_id" == "minimal" ]] \
        || die "SDDM metadata Theme-Id '$theme_id' does not match the installed 'minimal' directory"
    [[ -f /usr/share/sddm/themes/minimal/Main.qml ]] \
        || die "SDDM theme copy is incomplete (Main.qml missing)"
    # The theme itself is in place; later steps only refresh its data.
    SDDM_DEPLOYED=1

    # Older Minimal installers copied the engine to `silent/` (the repo folder
    # name). Remove that stale copy, but only if it is ours — never an
    # upstream theme that happens to share the name.
    if [[ -f /usr/share/sddm/themes/silent/metadata.desktop ]] \
        && grep -Eq '^Theme-Id=(minimal|zenith)$' /usr/share/sddm/themes/silent/metadata.desktop; then
        sudo rm -rf /usr/share/sddm/themes/silent
        log_ok "Removed the stale /usr/share/sddm/themes/silent copy"
    fi
    # The theme was called `zenith` before the rename. Its sddm.conf.d entry
    # sorts after ours and would keep selecting the old theme, so both go.
    if [[ -f /usr/share/sddm/themes/zenith/metadata.desktop ]] \
        && grep -q '^Theme-Id=zenith$' /usr/share/sddm/themes/zenith/metadata.desktop; then
        sudo rm -rf /usr/share/sddm/themes/zenith
        log_ok "Removed the old Zenith login theme"
    fi
    if sudo test -f /etc/sddm.conf.d/zenith-theme.conf; then
        sudo rm -f /etc/sddm.conf.d/zenith-theme.conf
    fi

    # MenuArea.qml imports QtQuick.VirtualKeyboard.Settings unconditionally,
    # so the greeter needs the QML module even on machines with a keyboard.
    if [[ ! -d /usr/lib/qt6/qml/QtQuick/VirtualKeyboard ]]; then
        log_warn "QtQuick.VirtualKeyboard missing; install qt6-virtualkeyboard"
        log_warn "or SDDM will fall back to the embedded greeter."
    fi
    sudo tee /etc/sddm.conf.d/minimal-theme.conf >/dev/null <<'CONF'
[General]
# The greeter runs on X11 (xorg-server is installed with it). Some distro
# defaults pick a Wayland greeter that needs KWin or Weston, which a Minimal
# machine does not have; the login screen then never appeared.
DisplayServer=x11
# The SilentSDDM engine loads its keyboard style from components/ and needs
# the Qt virtual-keyboard input module; both are resolved through the greeter
# environment, not the desktop session. QML_XHR_ALLOW_FILE_READ lets Minimal's
# greeter read /var/lib/minimal/palette.qml and lock-status.qml as plain text.
InputMethod=qtvirtualkeyboard
GreeterEnvironment=QML2_IMPORT_PATH=/usr/share/sddm/themes/minimal/components/,QT_IM_MODULE=qtvirtualkeyboard,QML_XHR_ALLOW_FILE_READ=1

[Theme]
Current=minimal
CONF

    # Greeter runs as the sddm user and cannot read $HOME. Seed everything it
    # needs before first login; the native engine keeps it in sync later.
    sddm_owner="${USER:-$(id -un)}"
    sudo chown "$sddm_owner:$sddm_owner" /var/lib/minimal
    chmod 755 /var/lib/minimal
    # Preserve a previously selected login video on reinstall.
    bash "$ROOT_DIR/scripts/login-videoctl.sh" seed \
        || log_warn "Could not seed the login video; SDDM will show its fallback image."
    # Sized for this screen and cheap to decode; a no-op once it is.
    bash "$ROOT_DIR/scripts/login-videoctl.sh" fit \
        || log_warn "Could not fit the login video to this screen; the previous one was kept."

    if [[ -f "$CACHE_HOME/minimal/wall.lock.png" ]]; then
        sudo cp -f "$CACHE_HOME/minimal/wall.lock.png" /var/lib/minimal/lock-bg.png
    else
        # Fresh install: derive a tinted background from a shipped wallpaper so
        # the greeter is never a black rectangle on first boot.
        fallback_wallpaper=$(find "$ROOT_DIR/wallpapers" -type f \
            \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \) 2>/dev/null \
            | sort | head -n1 || true)
        if [[ -n "$fallback_wallpaper" ]] && command -v magick >/dev/null 2>&1; then
            sudo magick "$fallback_wallpaper" -auto-orient \
                -resize 1920x1080^ -gravity center -extent 1920x1080 \
                -blur 0x14 -fill '#0a0c12' -colorize 38% \
                /var/lib/minimal/lock-bg.png >/dev/null 2>&1 || true
        fi
    fi
    if [[ -f /var/lib/minimal/lock-bg.png ]]; then
        sudo chmod 644 /var/lib/minimal/lock-bg.png
    fi

    # Shared palette QML consumed by Main.qml's Loader.
    palette_source="$STATE_HOME/minimal/palette.json"
    [[ -f "$palette_source" ]] || palette_source="$ROOT_DIR/generated/palette.json"
    if [[ -f "$palette_source" ]] && command -v jq >/dev/null 2>&1; then
        palette_mode=$(jq -r '.mode // "dark"' "$palette_source")
        if [[ "$palette_mode" == "light" ]]; then palette_group="light"; else palette_group="dark"; fi
        sudo tee /var/lib/minimal/palette.qml >/dev/null <<QML
import QtQml

QtObject {
    readonly property color accent: "$(jq -r --arg g "$palette_group" '.[$g].primary // "#c7c3ff"' "$palette_source")"
    readonly property color surface: "$(jq -r --arg g "$palette_group" '.[$g].surfaceContainerHigh // "#2a2931"' "$palette_source")"
    readonly property color onSurface: "$(jq -r --arg g "$palette_group" '.[$g].onSurface // "#e6e1e9"' "$palette_source")"
    readonly property color onSurfaceVariant: "$(jq -r --arg g "$palette_group" '.[$g].onSurfaceVariant // "#c9c5cf"' "$palette_source")"
    readonly property color error: "$(jq -r --arg g "$palette_group" '.[$g].error // "#ffb4ab"' "$palette_source")"
    readonly property color outlineVariant: "$(jq -r --arg g "$palette_group" '.[$g].outlineVariant // "#48464f"' "$palette_source")"
}
QML
        sudo chown "$sddm_owner:$sddm_owner" /var/lib/minimal/palette.qml
        sudo chmod 644 /var/lib/minimal/palette.qml
    fi

    # Avatar: the user override wins, otherwise a centre crop of the
    # wallpaper. Both are shared by hyprlock and the greeter.
    avatar_source=""
    if [[ -f "$CONFIG_HOME/minimal/avatar.png" ]]; then
        avatar_source="$CONFIG_HOME/minimal/avatar.png"
    elif [[ -f "$CACHE_HOME/minimal/wall.lock.png" ]]; then
        avatar_source="$CACHE_HOME/minimal/wall.lock.png"
    else
        avatar_source=$(find "$ROOT_DIR/wallpapers" -type f \
            \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \) 2>/dev/null \
            | sort | head -n1 || true)
    fi
    if [[ -n "$avatar_source" ]] && command -v magick >/dev/null 2>&1; then
        mkdir -p "$CACHE_HOME/minimal"
        avatar_tmp="$CACHE_HOME/minimal/avatar-install.png"
        if magick "$avatar_source" -auto-orient \
                -resize 256x256^ -gravity center -extent 256x256 \
                "$avatar_tmp" >/dev/null 2>&1; then
            mv -f "$avatar_tmp" "$CACHE_HOME/minimal/avatar.png"
            sudo cp -f "$CACHE_HOME/minimal/avatar.png" /var/lib/minimal/avatar.png
            sudo chmod 644 /var/lib/minimal/avatar.png
            # The greeter reads the user's face icon from ~/.face.icon
            cp -f --remove-destination "$CACHE_HOME/minimal/avatar.png" "$HOME/.face.icon"
            chmod 644 "$HOME/.face.icon" >/dev/null 2>&1 || true
        else
            rm -f "$avatar_tmp" 2>/dev/null || true
        fi
    fi
    sh "$ROOT_DIR/scripts/lock-status.sh" snapshot >/dev/null 2>&1 || true

    sudo fc-cache -f >/dev/null 2>&1 || true
    log_ok "SDDM greeter deployed (login screen matches the lock screen)."
else
    log_warn "sddm/silent is missing from this checkout; the login screen was not updated."
fi

# -----------------------------------------------------------------------------
# 7. Defaults: palette, settings, theme consumers
# -----------------------------------------------------------------------------
if [[ -f "$ROOT_DIR/generated/palette.json" && ! -e "$STATE_HOME/minimal/palette.json" ]]; then
    cp -f "$ROOT_DIR/generated/palette.json" "$STATE_HOME/minimal/palette.json"
fi
# Consumers (rofi/hyprland/foot) are refreshed natively on first launch.

if [[ ! -f "$CONFIG_HOME/minimal/settings.json" ]]; then
    cat > "$CONFIG_HOME/minimal/settings.json" <<'JSON'
{
  "appearance": {
    "mode": "dark",
    "material": "solid",
    "surfaceOpacity": 0.96,
    "islandStyle": "floating",
    "wallpaperPaletteEnabled": true,
    "themeSourceMode": "wallpaper"
  },
  "island": {
    "topMargin": 5,
    "reservedSpace": 30,
    "dormantWidth": 214,
    "autoHide": false,
    "showRevealLip": true,
    "borderEnabled": true
  },
  "displays": {
    "islandPolicy": "all",
    "primaryMonitor": "auto"
  },
  "shortcuts": {
    "managed": true
  }
}
JSON
fi

touch "$CACHE_HOME/minimal/theme-override.rasi"

# Every everyday file type gets an app to open with where the user has not
# chosen one (a choice already made is never changed); scripts run.
bash "$ROOT_DIR/scripts/default-apps.sh" apply \
    || log_warn "Could not set the default apps for opening files."

if [[ -n "${WAYLAND_DISPLAY:-}" && -x "$ROOT_DIR/build/minimal-native" ]]; then
    log_info "Applying the initial wallpaper and palette..."
    if ! "$ROOT_DIR/build/minimal-native" wallpaper ensure >/dev/null; then
        log_warn "Wallpaper bootstrap failed — run 'build/minimal-native wallpaper ensure' to see why."
    fi
fi

# -----------------------------------------------------------------------------
# 7b. Auto-repair: verify every core command resolves; anything missing gets a
# targeted second pass (with the password prompt) instead of a warning.
# -----------------------------------------------------------------------------
log_info "Verifying core commands..."
missing_repo=()
missing_aur=()
for entry in "${CORE_COMMANDS[@]}"; do
    IFS=: read -r cmd spec source <<< "$entry"
    command -v "$cmd" >/dev/null 2>&1 && continue
    if [[ $source == aur ]]; then
        missing_aur+=("$spec")
    elif pkg=$(minimal_pick_alternative "$spec"); then
        missing_repo+=("$pkg")
    else
        missing_aur+=("${spec%%|*}")
    fi
done
# One package per transaction, so a single unavailable name cannot block the
# rest of the repair.
for pkg in "${missing_repo[@]}"; do
    log_warn "Missing command from $pkg; installing it..."
    sudo pacman -S --needed --noconfirm "${PACMAN_CONFLICT_ARGS[@]}" "$pkg" \
        || log_warn "Could not install $pkg; install it manually."
done
for pkg in "${missing_aur[@]}"; do
    log_warn "Missing command from AUR package $pkg; installing it..."
    "$AUR_HELPER" -S "${AUR_FLAGS[@]}" "$pkg" \
        || log_warn "Could not install $pkg from the AUR; install it manually."
done
log_ok "Core commands verified."

# Bluetooth radios shipped soft-blocked leave the shell reporting "Radio
# blocked"; lift it once at install time (the polkit path in the shell
# handles later blocks at runtime).
if command -v rfkill >/dev/null 2>&1; then
    rfkill unblock bluetooth 2>/dev/null || sudo rfkill unblock bluetooth 2>/dev/null \
        || true
fi

# -----------------------------------------------------------------------------
# 8. Shell prompt
# -----------------------------------------------------------------------------
if [[ -f "$HOME/.bashrc" && ! -L "$HOME/.bashrc" ]] && ! grep -qF "$ROOT_DIR/scripts/prompt.sh" "$HOME/.bashrc"; then
    printf '\n# Project Minimal prompt\n[ -f "%s/scripts/prompt.sh" ] && source "%s/scripts/prompt.sh"\n' \
        "$ROOT_DIR" "$ROOT_DIR" >> "$HOME/.bashrc"
fi

# BEGIN FISH PROMPT DEPLOYMENT
# Fish may define its prompt in config.fish or a startup plugin, not just in
# functions/fish_prompt.fish. Never replace or silently override such setups.
fish_dir="$CONFIG_HOME/fish"
fish_prompt="$fish_dir/functions/fish_prompt.fish"
if [[ -L $fish_prompt && $(readlink -- "$fish_prompt") == "$ROOT_DIR/scripts/prompt.fish" ]]; then
    : # Already installed; preserve the link and any later user configuration.
elif [[ -L $fish_dir || -L $fish_dir/functions || -e $fish_dir/config.fish || -L $fish_dir/config.fish || \
        -e $fish_dir/conf.d || -L $fish_dir/conf.d || -e $fish_prompt || -L $fish_prompt || \
        ( -e $fish_dir && ! -d $fish_dir ) || ( -e $fish_dir/functions && ! -d $fish_dir/functions ) ]]; then
    # Expected on every update for anyone with their own Fish setup, so it is
    # information, not a warning that needs reviewing each time.
    log_info "Preserving existing Fish configuration (the Minimal prompt is optional; see INSTALL.md)."
else
    mkdir -p -- "$fish_dir/functions"
    ln -s -- "$ROOT_DIR/scripts/prompt.fish" "$fish_prompt"
    log_info "Installed the Minimal Fish prompt for new Fish sessions."
fi
# END FISH PROMPT DEPLOYMENT

# BEGIN TTY SESSION DEPLOYMENT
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
# END TTY SESSION DEPLOYMENT

# A running hypridle still holds the lock command under the old Zenith path,
# which the migration moved; restart it on the new config so idle locking
# keeps working before the next login.
if $legacy_install && pgrep -x hypridle >/dev/null 2>&1; then
    pkill -x hypridle >/dev/null 2>&1 || true
    setsid -f hypridle >/dev/null 2>&1 || log_warn "Could not restart hypridle; idle locking resumes after you log back in."
fi

# -----------------------------------------------------------------------------
# 9. Verification
# -----------------------------------------------------------------------------
install_stage 7
log_info "Verifying installation..."
# The way into the desktop after the reboot: SDDM enabled, the graphical
# boot target, Hyprland's session entry, the X server the greeter runs on
# and Minimal's login theme. Repair what can be repaired; anything left is
# named (the tty1 safety net still starts Hyprland after a console login).
if [[ -z ${other_dm:-} ]] && systemctl list-unit-files sddm.service >/dev/null 2>&1; then
    systemctl is-enabled --quiet sddm.service 2>/dev/null \
        || sudo systemctl enable sddm.service >/dev/null 2>&1 || true
    [[ $(systemctl get-default 2>/dev/null) == graphical.target ]] \
        || sudo systemctl set-default graphical.target >/dev/null 2>&1 || true
    login_problems=()
    systemctl is-enabled --quiet sddm.service 2>/dev/null || login_problems+=("SDDM is not enabled")
    [[ $(systemctl get-default 2>/dev/null) == graphical.target ]] \
        || login_problems+=("the machine does not boot to the graphical target")
    minimal_hyprland_session >/dev/null || login_problems+=("Hyprland's session entry is missing")
    command -v Xorg >/dev/null 2>&1 || [[ -x /usr/lib/Xorg ]] \
        || login_problems+=("the X server the login screen runs on is missing (xorg-server)")
    [[ -f /usr/share/sddm/themes/minimal/Main.qml ]] || login_problems+=("the Minimal login theme is missing")
    if (( ${#login_problems[@]} )); then
        for problem in "${login_problems[@]}"; do log_warn "Login screen: $problem."; done
        log_warn "After the reboot, log in on the console (tty1): Hyprland starts by itself."
    else
        log_ok "Login screen ready: SDDM opens after the reboot with Hyprland and your user preselected."
    fi
fi
bash "$ROOT_DIR/scripts/check.sh" || die "Verification failed; see the errors above and rerun ./scripts/check.sh after fixing them."

# In full-screen mode stdout points at the installer log. Close the view here
# and restore the terminal, so the reboot notice below is visible instead of
# being written to the log and flushed only when the EXIT trap runs.
if [[ -n ${MINIMAL_UI_RENDER_PID:-} ]]; then
    minimal_ui_finish 0
    trap - EXIT
    exec <&"$MINIMAL_UI_TTY" >&"$MINIMAL_UI_TTY" 2>&1
else
    minimal_ui_brand "${brand_cols:-0}" 30 "$brand_unicode"
    minimal_ui_rule "$brand_unicode"
    printf "%b  Minimal is installed.%b\n\n" "$bold$green" "$reset"
    printf "  • Start:      %bSDDM, then Hyprland%b (preselected; the machine reboots)\n" "$bold$blue" "$reset"
    printf "  • Launcher:   %bSUPER + A%b\n" "$bold$green" "$reset"
    printf "  • Clipboard:  %bSUPER + V%b\n" "$bold$green" "$reset"
    printf "  • Wallpapers: %bSUPER + W%b\n" "$bold$green" "$reset"
    printf "  • Settings:   %bSUPER + ,%b\n" "$bold$green" "$reset"
    printf "  • Power menu: %bSUPER + Esc%b\n" "$bold$green" "$reset"
    printf "  • Login preview: %bminimal-login-preview%b\n\n" "$bold$green" "$reset"
    printf "  Your previous configuration was saved to:\n    %s\n" "$backup"
    printf "  Put back an item (e.g. your old Hyprland config):\n"
    printf "    ./scripts/backup.sh restore %s config/hypr --replace\n\n" "${backup##*/}"
fi

# Every successful install ends with a reboot (scripts/reboot-after.sh; no
# opt-out). minimal-update sets MINIMAL_REBOOT_BY_CALLER and reboots itself
# once it has printed its summary.
if $reboot_now; then
    bash "$ROOT_DIR/scripts/reboot-after.sh" install || true
fi
