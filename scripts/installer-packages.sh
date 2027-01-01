#!/usr/bin/env bash
# shellcheck shell=bash
# shellcheck disable=SC2034 # arrays are used by the sourcing install.sh
# =============================================================================
#  MINIMAL — Installer package lists and helpers
# =============================================================================
#  Package lists (PACKAGES, AUR_PACKAGES, CORE_COMMANDS) and the pure helper
#  functions that resolve, install-check and detect them. Sourced by
#  install.sh; tests/installer-tests.sh extracts this block and runs it
#  against mock pacman/systemctl. It performs no changes on its own.
# =============================================================================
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
    # XDG portal daemon plus Hyprland's screen-capture backend and GTK fallback.
    # D-Bus activates the portal services when an app asks for them.
    xdg-desktop-portal xdg-desktop-portal-hyprland xdg-desktop-portal-gtk gsettings-desktop-schemas

    # Desktop essentials
    foot thunar zenity gvfs gvfs-mtp gvfs-gphoto2 thunar-volman tumbler
    thunar-archive-plugin android-udev
    # Opening things: xdg-open behind every "Open" button, a picture viewer,
    # a video and music player (mpv-mpris puts it in the Island's media
    # controls), a text editor, and the archive tool Thunar's "Extract here"
    # needs (scripts/default-apps.sh makes them the defaults where none is
    # set; scripts and AppImages run through scripts/run-file.sh).
    xdg-utils ristretto mpv mpv-mpris mousepad xarchiver unzip '7zip|p7zip'
    # USB sticks and SD cards mount on plug-in, with a notification
    # (build/minimal-native usbd talks to UDisks2; polkit asks through the
    # shell's dialog, build/minimal-native polkit).
    udisks2 gnome-disk-utility dosfstools exfatprogs
    # Secret Service keyring and libsecret client (Electron/VSCodium tokens);
    # SDDM's PAM unlocks it at login.
    gnome-keyring libsecret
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
    qt6-declarative qt6-svg qt6-multimedia-ffmpeg qt6-imageformats
    qt5ct qt6ct gnome-themes-extra dconf

    # Audio, network, hardware. Sound path: PipeWire (+ pipewire-pulse for
    # PulseAudio apps, pipewire-alsa for ALSA apps) -> WirePlumber -> ALSA
    # (UCM profiles from alsa-ucm-conf; Intel/AMD DSP firmware from
    # sof-firmware, without which many laptops have no sound card at all).
    # rtkit gives PipeWire realtime priority, so sound does not crackle while
    # a slow CPU is busy. pavucontrol is the full mixer (per-app volume).
    pipewire pipewire-pulse pipewire-alsa wireplumber libpulse playerctl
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
    brave-bin
    bibata-cursor-theme-bin
)
AUR_OPTIONAL=(
    vscodium-bin
    tela-circle-icon-theme-dracula
)

# Resolve once, before preflight and conflict detection. Older installs
# without a marker keep the original package set.
minimal_select_profile() {
    local marker=$1 spec
    local -a selected=()
    if [[ -z ${install_profile:-} ]]; then
        install_profile=complete
        if [[ -f $marker && -r $marker && $(<"$marker") == lean ]]; then
            install_profile=lean
        fi
    fi
    [[ $install_profile == lean ]] || return 0
    for spec in "${PACKAGES[@]}"; do
        case $spec in
            gvfs-mtp|gvfs-gphoto2|thunar-volman|tumbler|thunar-archive-plugin|android-udev) continue ;;
            ristretto|mpv|mpv-mpris|mousepad|xarchiver|unzip|'7zip|p7zip') continue ;;
            swappy|tesseract|tesseract-data-eng) continue ;;
        esac
        selected+=("$spec")
    done
    PACKAGES=("${selected[@]}")
    AUR_OPTIONAL=()
}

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
    "gnome-keyring-daemon:gnome-keyring:repo" "secret-tool:libsecret:repo"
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

# The command line install.sh accepts: minimal_parse_install_args() below.
MINIMAL_INSTALL_USAGE="Usage: ./install.sh [--lean|--complete] [--yes] [--plain] [--replace-display-manager] [--skip-upgrade] [--dry-run] [--reboot-delay N]"

# A whole number of seconds the post-install reboot countdown may last.
minimal_valid_reboot_delay() {
    [[ $1 =~ ^[0-9]{1,4}$ ]] && (( 10#$1 <= 3600 ))
}

# Parse install.sh's options into the caller's assume_yes, skip_upgrade, plain,
# replace_dm and dry_run variables and MINIMAL_REBOOT_DELAY. -h/--help prints the
# usage line and exits 0. An invalid or unknown option calls the caller's
# die() so nothing is installed or changed on a typo. Kept here, not inline in
# install.sh, so tests/installer-tests.sh can run the real parser.
minimal_parse_install_args() {
    local value has_delay
    while (($#)); do
        has_delay=false
        case "$1" in
            --lean) install_profile=lean ;;
            --complete) install_profile=complete ;;
            --yes) assume_yes=true ;;
            --dry-run) dry_run=true ;;
            --skip-upgrade) skip_upgrade=true ;;
            --plain) plain=true ;;
            --replace-display-manager) replace_dm=true ;;
            --reboot-delay)
                (($# >= 2)) || die "$MINIMAL_INSTALL_USAGE"
                value=$2
                has_delay=true
                shift ;;
            --reboot-delay=*) value=${1#--reboot-delay=}; has_delay=true ;;
            # Accepted and ignored: an older minimal-update still passes it
            # while it deploys the new copy (see install.sh).
            --no-reboot) shift; continue ;;
            -h|--help) printf '%s\n' "$MINIMAL_INSTALL_USAGE"; exit 0 ;;
            *) die "$MINIMAL_INSTALL_USAGE" ;;
        esac
        if [[ $has_delay == true ]]; then
            minimal_valid_reboot_delay "$value" \
                || die "--reboot-delay takes a whole number of seconds, 0 to 3600."
            MINIMAL_REBOOT_DELAY=$value
        fi
        shift
    done
}

# Preview for --dry-run: what a real run would do, from the package lists
# as selected for this invocation. Pure output — no sudo, no pacman, no
# writes — so it is safe to run anywhere and to assert on in tests. The
# power-management packages are chosen during preflight and are therefore
# not listed here; alternatives (a|b) resolve against the repositories
# then, and already-installed packages are skipped.
minimal_print_dry_run() {
    local config_home=${XDG_CONFIG_HOME:-$HOME/.config}
    printf '%s\n' "Dry run: nothing will be installed, enabled, replaced or rebooted."
    # No profile line here: install.sh already printed it once for every
    # run (real and dry alike) before calling this preview.
    printf 'Repository packages: %s\n' "${PACKAGES[*]}"
    printf 'AUR packages: %s\n' "${AUR_PACKAGES[*]:-(none)}"
    printf 'Optional AUR packages: %s\n' "${AUR_OPTIONAL[*]:-(none)}"
    printf '%s\n' "Would run, in order:"
    printf '  1. Ask for the administrator password (sudo -v) and run preflight checks.\n'
    if [[ ${skip_upgrade:-false} == true ]]; then
        printf '  2. Install any missing packages (full sync-upgrade only if something is missing).\n'
    else
        printf '  2. Upgrade the system (pacman -Syu), then install missing packages.\n'
    fi
    printf '  3. Back up existing configuration, then replace the desktop configuration under %s (hypr, foot, minimal, fastfetch).\n' "$config_home"
    printf '  4. Build minimal-native, enable the session services and SDDM, and set the graphical target.\n'
    printf '  5. Reboot when finished%s.\n' "${MINIMAL_REBOOT_DELAY:+ after a ${MINIMAL_REBOOT_DELAY}s countdown}"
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

