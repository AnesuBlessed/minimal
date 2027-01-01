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

# Presentation (wordmark, full-screen view): scripts/installer-ui.sh
# shellcheck source=scripts/installer-ui.sh
source "$ROOT_DIR/scripts/installer-ui.sh"

# Every failed exit from here on reports a login screen that was not
# copied, including a cancelled prompt. The full-screen view replaces this
# trap and prints the notice itself.
# shellcheck disable=SC2034 # read by installer-ui.sh
SDDM_DEPLOYED=0
# The login-screen warning is only meaningful once this run got as far as
# offering to install: a usage error (not Arch, run as root, an unknown option)
# exits before INSTALL_ATTEMPTED is set and must not print it.
# Exported so shellcheck can see it is used: the EXIT trap reads it from a
# single-quoted string shellcheck does not analyse.
export INSTALL_ATTEMPTED=0
trap 'rc=$?; if (( rc != 0 && INSTALL_ATTEMPTED == 1 )); then minimal_sddm_notice >&2; fi' EXIT
[[ "$EUID" -ne 0 ]] || die "Run the installer as your desktop user, not as root."

# Package lists and pure helpers: scripts/installer-packages.sh
# shellcheck source=scripts/installer-packages.sh
source "$ROOT_DIR/scripts/installer-packages.sh"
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
# --dry-run: print the plan for the selected profile and exit before the
# confirmation prompt, sudo, or any preflight work (see
# minimal_print_dry_run in scripts/installer-packages.sh).
dry_run=false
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
# Options, their validation and --help: minimal_parse_install_args() in
# scripts/installer-packages.sh. It sets the flags above and
# MINIMAL_REBOOT_DELAY, and exits before anything changes on a bad option.
install_profile=
minimal_parse_install_args "$@"
profile_file="${XDG_STATE_HOME:-$HOME/.local/state}/minimal/install-profile"
minimal_select_profile "$profile_file"
printf 'Package profile: %s\n' "$install_profile"
if $dry_run; then
    minimal_print_dry_run
    exit 0
fi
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
        && { [[ $install_profile == lean ]] || ! minimal_repo_has mpvpaper || pacman -T -- mpvpaper >/dev/null 2>&1; } \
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
        && ! grep -vqx 'https://github.com' \
            < <(grep -E '^[[:space:]]*source' "$tmp/yay-bin/PKGBUILD" | grep -Eo 'https?://[^/"]+') \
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

    if [[ $install_profile == complete ]]; then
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

# One build recipe for install, update and CI: scripts/build-native.sh.
build_native_say() { log_info "$*"; }
# shellcheck source=scripts/build-native.sh
source "$ROOT_DIR/scripts/build-native.sh"
if [[ $install_profile == lean ]]; then
    # Discard only this build's intermediate files, never a developer's target.
    (
        target=$(mktemp -d "$ROOT_DIR/build/.lean-target.XXXXXXXX") || exit 1
        trap 'rm -rf -- "$target"' EXIT
        build_native "$ROOT_DIR" "$ROOT_DIR/build" "$target"
    ) || die "Building the native components failed (see above)."
else
    build_native "$ROOT_DIR" "$ROOT_DIR/build" || die "Building the native components failed (see above)."
fi
log_ok "Native components ready."

# -----------------------------------------------------------------------------
# 6. User configuration
# -----------------------------------------------------------------------------
install_stage 6
mkdir -p "$CONFIG_HOME/hypr" "$CONFIG_HOME/foot" "$CONFIG_HOME/minimal" \
    "$CACHE_HOME/minimal" "$STATE_HOME/minimal" "$DATA_HOME/minimal"

rm -f -- "$CONFIG_HOME/minimal/root"
printf '%s\n' "$ROOT_DIR" > "$CONFIG_HOME/minimal/root"

cp -Rf --remove-destination "$ROOT_DIR/hypr/." "$CONFIG_HOME/hypr/"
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
if "$ROOT_DIR/build/minimal-native" wallpaper library; then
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
        # shellcheck disable=SC2034 # read by installer-ui.sh
        # shellcheck disable=SC2034 # read by installer-ui.sh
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
        # shellcheck disable=SC2034 # read by installer-ui.sh
FASTFETCH_NOTICE=1
        log_warn "Preserving custom Fastfetch config in $dir; see INSTALL.md to activate Minimal manually."
    fi
}

# shellcheck disable=SC2034 # read by installer-ui.sh
FASTFETCH_NOTICE=0
if [[ -L "$CONFIG_HOME/minimal/fastfetch" ]]; then
    # shellcheck disable=SC2034 # read by installer-ui.sh
FASTFETCH_NOTICE=1
    log_warn "Preserving your Minimal Fastfetch symlink; see INSTALL.md to activate Minimal manually."
else
    mkdir -p "$CONFIG_HOME/minimal/fastfetch"
    minimal_fastfetch_config "$CONFIG_HOME/minimal/fastfetch"
    if [[ -L "$CONFIG_HOME/fastfetch" ]]; then
        # Never repoint a user-owned or dangling symlink.
        if [[ $(readlink -f -- "$CONFIG_HOME/fastfetch") != "$(readlink -f -- "$CONFIG_HOME/minimal/fastfetch")" ]]; then
            # shellcheck disable=SC2034 # read by installer-ui.sh
FASTFETCH_NOTICE=1
            log_warn "Preserving your Fastfetch symlink; Minimal's theme was NOT applied. See INSTALL.md."
        fi
    elif [[ -d "$CONFIG_HOME/fastfetch" ]]; then
        minimal_fastfetch_config "$CONFIG_HOME/fastfetch"
    elif [[ -e "$CONFIG_HOME/fastfetch" ]]; then
        # shellcheck disable=SC2034 # read by installer-ui.sh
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
    # shellcheck disable=SC2034 # read by installer-ui.sh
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
    "reservedSpace": 28,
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

# tty1 safety-net deployment: scripts/installer-tty.sh
bash "$ROOT_DIR/scripts/installer-tty.sh"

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
# Quickshell links Qt at build time. A fresh install may have just upgraded
# Qt, leaving the distribution's quickshell built against the previous one;
# quickshell warns that it may crash. Rebuild before verifying so the first
# login does not start a mismatched shell.
if [[ $(bash "$ROOT_DIR/scripts/quickshellctl.sh" status 2>/dev/null \
        | sed -n 's/^STATE=//p') == mismatch ]]; then
    log_info "Rebuilding quickshell for the installed Qt..."
    bash "$ROOT_DIR/scripts/quickshellctl.sh" rebuild --yes \
        || log_warn "Could not rebuild quickshell; run scripts/quickshellctl.sh rebuild before logging in."
fi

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

# Remember the profile only after successful deployment and verification.
profile_tmp=$(mktemp "$STATE_HOME/minimal/.install-profile.XXXXXXXX")
printf '%s\n' "$install_profile" > "$profile_tmp"
mv -fT -- "$profile_tmp" "$profile_file"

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
    printf "  • Start:      %bSDDM, then Hyprland%b (preselected; the machine reboots in %ss)\n" \
        "$bold$blue" "$reset" "${MINIMAL_REBOOT_DELAY:-10}"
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
    bash "$ROOT_DIR/scripts/reboot-after.sh" install "${MINIMAL_REBOOT_DELAY:-10}" || true
fi
