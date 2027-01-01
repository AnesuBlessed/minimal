#!/usr/bin/env bash
# Installer package/display-manager helpers against mock pacman and a fake
# systemd directory. Only the marked helper block of install.sh is evaluated;
# nothing is installed and no service is touched.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# shellcheck source=tests/lib.sh
source "$ROOT/tests/lib.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The package lists and helpers live in scripts/installer-packages.sh
# (sourced by install.sh); evaluate that file directly.
helpers=$(cat "$ROOT/scripts/installer-packages.sh")
[[ -n $helpers ]] || fail "installer helper file not found"
grep -q 'sudo pacman -Syu --needed' "$ROOT/install.sh" || fail "installer must sync and upgrade before installing"
# The upgrade may only be skipped when nothing has to be installed.
grep -q 'if \$skip_upgrade && minimal_packages_installed' "$ROOT/install.sh" \
    || fail "--skip-upgrade must depend on every package being installed"
! grep -q 'pacman -S --needed --noconfirm --ask 4 "${PACKAGES\[@\]}"' "$ROOT/install.sh" \
    || fail "installer must not auto-remove conflicts without listing them"

section "core command lists do not drift"
# scripts/check.sh decides whether an install counts as successful. Its
# "required" list must stay inside install.sh's CORE_COMMANDS, or the installer
# aborts (and minimal-update reports a failure) over a command it never checked.
python3 - "$ROOT" <<'PY_CHECK'
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
check_text = (root / "scripts" / "check.sh").read_text()
install_text = (root / "scripts" / "installer-packages.sh").read_text()

core_block = re.search(r"^core_commands=\((.*?)\)", check_text, re.S | re.M)
assert core_block, "check.sh has no core_commands list"
core = core_block.group(1).split()

install_block = re.search(r"^CORE_COMMANDS=\((.*?)\n\)", install_text, re.S | re.M)
assert install_block, "install.sh has no CORE_COMMANDS list"
installed = {
    entry.split(":")[0].strip('"') for entry in install_block.group(1).split()
}
missing = [name for name in core if name not in installed]
assert not missing, f"check.sh requires commands install.sh never verifies: {missing}"
print("check.sh core commands are all verified by install.sh")
PY_CHECK

mkdir -p "$tmp/bin" "$tmp/systemd"
# Mock pacman: a tiny repository where `rofi` provides `rofi-wayland`,
# `awww` is missing, and pipewire-pulse conflicts with installed pulseaudio.
cat > "$tmp/bin/pacman" <<'MOCK'
#!/usr/bin/env bash
repo=" hyprland foot rofi pipewire-pulse jq quickshell-git tuned tuned-ppd ${MOCK_REPO_EXTRA:-} "
installed=" pulseaudio jq rofi-wayland-old ${MOCK_INSTALLED_EXTRA:-} "
case "$1" in
  -Sp)
    name=${*: -1}
    [[ $name == rofi-wayland ]] && name=rofi
    [[ $repo == *" $name "* ]] && { echo "$name"; exit 0; }
    echo "error: target not found: $name" >&2; exit 1 ;;
  -Qq)
    [[ $installed == *" ${*: -1} "* ]] ;;
  -Qlq)
    # Only the non-default SessionDir fallback asks for this.
    [[ ${*: -1} == hyprland && -n ${MOCK_HYPR_SESSION:-} ]] \
        && echo "$MOCK_HYPR_SESSION" ;;
  -T)
    # Prints and fails on the first target that is not installed.
    shift; [[ $1 == -- ]] && shift
    for name in "$@"; do
      [[ $name == rofi && $installed == *" rofi-wayland-old "* ]] && continue
      [[ $installed == *" $name "* ]] || { echo "$name"; exit 127; }
    done ;;
  -Si)
    shift; [[ $1 == -- ]] && shift
    for name in "$@"; do
      printf 'Repository      : extra\nName            : %s\n' "$name"
      case $name in
        pipewire-pulse) printf 'Conflicts With  : pulseaudio  pulseaudio-bluetooth\n                  jq>=1.0\n' ;;
        foot) printf 'Conflicts With  : foot-git\n' ;;
        *) printf 'Conflicts With  : None\n' ;;
      esac
      printf 'Replaces        : None\n\n'
    done ;;
  *) exit 2 ;;
esac
MOCK
chmod +x "$tmp/bin/pacman"
export PATH="$tmp/bin:$PATH" MINIMAL_SYSTEMD_DIR="$tmp/systemd"

eval "$helpers"

section "package profiles preserve core commands and update choices"
(
    marker=$tmp/profile
    minimal_select_profile "$marker"
    [[ $install_profile == complete && ${#AUR_OPTIONAL[@]} -gt 0 ]]
    printf 'lean\n' > "$marker"
    install_profile=
    minimal_parse_install_args --complete
    minimal_select_profile "$marker"
    [[ $install_profile == complete ]]
    install_profile=
    minimal_select_profile "$marker"
    [[ $install_profile == lean && ${#AUR_OPTIONAL[@]} == 0 ]]
    for entry in "${CORE_COMMANDS[@]}"; do
        spec=${entry#*:}
        [[ " ${PACKAGES[*]} ${AUR_PACKAGES[*]} " == *" ${spec%:*} "* ]] || fail "missing $entry"
    done
)
(
    minimal_parse_install_args --lean --yes
    minimal_select_profile "$tmp/absent"
    [[ $install_profile == lean ]]
    for extra in tesseract mpv mousepad gvfs-mtp swappy; do
        [[ " ${PACKAGES[*]} " != *" $extra "* ]] || fail "lean includes $extra"
    done
    for app in thunar wf-recorder sddm; do
        [[ " ${PACKAGES[*]} " == *" $app "* ]] || fail "lean omits $app"
    done
)

section "install finishes in SDDM with Hyprland preselected"
expected_state=$'[Last]\nSession=/usr/share/wayland-sessions/hyprland.desktop\nUser=anesu'
[[ $(minimal_sddm_state /usr/share/wayland-sessions/hyprland.desktop anesu) == "$expected_state" ]] \
    || fail "SDDM state renderer changed its keys"
# The state file lives in the sddm user's home (SDDM's documented location).
getent() { printf 'sddm:x:958:958::%s:/usr/bin/nologin\n' "$tmp/sddm-home"; }
export -f getent
[[ $(minimal_sddm_state_path) == "$tmp/sddm-home/state.conf" ]] \
    || fail "state.conf must be written to the sddm home: $(minimal_sddm_state_path)"
unset -f getent
# Session discovery follows SDDM's Wayland SessionDir order.
mkdir -p "$tmp/sessions"
: > "$tmp/sessions/hyprland.desktop"
[[ $(MINIMAL_WAYLAND_SESSION_DIRS="$tmp/sessions" minimal_hyprland_session) == "$tmp/sessions/hyprland.desktop" ]] \
    || fail "hyprland.desktop in SessionDir must be found"
# A non-default SessionDir still resolves through the package file list.
mkdir -p "$tmp/custom/wayland-sessions"
: > "$tmp/custom/wayland-sessions/hyprland.desktop"
[[ $(MOCK_HYPR_SESSION="$tmp/custom/wayland-sessions/hyprland.desktop" \
    MINIMAL_WAYLAND_SESSION_DIRS="$tmp/empty" minimal_hyprland_session) == "$tmp/custom/wayland-sessions/hyprland.desktop" ]] \
    || fail "pacman -Qlq fallback must find a custom SessionDir"
! MINIMAL_WAYLAND_SESSION_DIRS="$tmp/empty" minimal_hyprland_session >/dev/null \
    || fail "missing Hyprland session must be reported"
# The installer acts on that choice and reboots.
grep -q 'preselect_sddm_session' "$ROOT/install.sh" \
    || fail "installer must preselect the Hyprland session"
grep -q 'systemctl reboot' "$ROOT/scripts/reboot-after.sh" \
    || fail "installer must reboot when it finishes"
# Fresh installs always reboot; updates require consent and support an
# explicit no-prompt/no-reboot path. tests/update-tests.sh exercises each path.
grep -q 'scripts/reboot-after.sh" install' "$ROOT/install.sh" \
    || fail "installer must reboot through reboot-after.sh"
if grep -q -- '--no-reboot) reboot_now=false' "$ROOT/install.sh"; then
    fail "install.sh must not offer a way to skip the fresh-install reboot"
fi
grep -q 'reboot_mode=ask' "$ROOT/scripts/minimal-update.sh" \
    || fail "updates must default to asking before rebooting"
grep -q -- '--reboot) reboot_mode=now' "$ROOT/scripts/minimal-update.sh" \
    || fail "--reboot must opt into the update countdown"
grep -q -- '--no-reboot) reboot_mode=never' "$ROOT/scripts/minimal-update.sh" \
    || fail "--no-reboot must suppress the prompt and reboot"
grep -q 'exec bash "$root/scripts/reboot-after.sh" update' "$ROOT/scripts/minimal-update.sh" \
    || fail "minimal-update must keep the explicit update reboot path"
grep -q "trap '' INT QUIT TSTP" "$ROOT/scripts/reboot-after.sh" \
    || fail "Ctrl+C must not cancel the reboot after an install"
# The reboot delay is configurable: --reboot-delay N on install.sh, the
# second argument to reboot-after.sh, and MINIMAL_REBOOT_DELAY as fallback.
grep -q 'minimal_parse_install_args "\$@"' "$ROOT/install.sh" \
    || fail "install.sh must parse its options with minimal_parse_install_args"
grep -q 'reboot-after.sh" install "${MINIMAL_REBOOT_DELAY:-10}"' "$ROOT/install.sh" \
    || fail "install.sh must pass the delay to reboot-after.sh"
grep -q 'reboot-after.sh" update "${MINIMAL_REBOOT_DELAY:-10}"' "$ROOT/scripts/minimal-update.sh" \
    || fail "minimal-update must pass the delay to reboot-after.sh"
grep -q 'delay=${2:-' "$ROOT/scripts/reboot-after.sh" \
    || fail "reboot-after.sh must accept a delay argument"
grep -q '^sync 2>/dev/null || true$' "$ROOT/scripts/reboot-after.sh" \
    || fail "reboot-after.sh must flush filesystem writes before rebooting"

section "install.sh command line"
# Run the real parser (scripts/installer-packages.sh) as install.sh does: the
# flags it sets are printed so every form can be checked.
parse_install() {
    (
        die() { printf 'die: %s\n' "$*" >&2; exit 1; }
        assume_yes=false plain=false replace_dm=false skip_upgrade=false dry_run=false
        MINIMAL_REBOOT_DELAY=
        minimal_parse_install_args "$@"
        printf 'yes=%s plain=%s replace-dm=%s skip-upgrade=%s dry-run=%s delay=%s\n' \
            "$assume_yes" "$plain" "$replace_dm" "$skip_upgrade" "$dry_run" "$MINIMAL_REBOOT_DELAY"
    )
}
[[ $(parse_install) == 'yes=false plain=false replace-dm=false skip-upgrade=false dry-run=false delay=' ]] \
    || fail "defaults: $(parse_install)"
[[ $(parse_install --yes --plain --replace-display-manager --skip-upgrade) \
    == 'yes=true plain=true replace-dm=true skip-upgrade=true dry-run=false delay=' ]] \
    || fail "boolean options: $(parse_install --yes --plain --replace-display-manager --skip-upgrade)"
# Both spellings of --reboot-delay, in any position, with the other options
# after it: the old for-loop dropped everything that followed the space form.
[[ $(parse_install --reboot-delay 30 --yes) == 'yes=true plain=false replace-dm=false skip-upgrade=false dry-run=false delay=30' ]] \
    || fail "space form: $(parse_install --reboot-delay 30 --yes)"
[[ $(parse_install --yes --reboot-delay=45) == 'yes=true plain=false replace-dm=false skip-upgrade=false dry-run=false delay=45' ]] \
    || fail "equals form: $(parse_install --yes --reboot-delay=45)"
[[ $(parse_install --reboot-delay=0) == 'yes=false plain=false replace-dm=false skip-upgrade=false dry-run=false delay=0' ]] \
    || fail "a zero delay must be accepted"
[[ $(parse_install --dry-run) == 'yes=false plain=false replace-dm=false skip-upgrade=false dry-run=true delay=' ]] \
    || fail "--dry-run must set dry_run: $(parse_install --dry-run)"
[[ $(parse_install --yes --dry-run --lean) == 'yes=true plain=false replace-dm=false skip-upgrade=false dry-run=true delay=' ]] \
    || fail "--dry-run must combine with other options: $(parse_install --yes --dry-run --lean)"
# --no-reboot stays accepted and ignored for older minimal-update copies.
[[ $(parse_install --no-reboot --yes) == 'yes=true plain=false replace-dm=false skip-upgrade=false dry-run=false delay=' ]] \
    || fail "--no-reboot must be ignored"
[[ $(parse_install --yes) == "$(parse_install --no-reboot --yes)" ]] \
    || fail "--no-reboot must change nothing"
# Bad values and unknown options fail before any installation work.
for bad in '--reboot-delay' '--reboot-delay abc' '--reboot-delay=abc' '--reboot-delay=-5' \
        '--reboot-delay 3601' '--reboot-delay=4000' '--reboot-delay 1.5' '--unknown' '--reboot-delay 10 --nope'; do
    # shellcheck disable=SC2086 # the cases are word lists on purpose
    if parse_install $bad >/dev/null 2>&1; then
        fail "parser accepted: $bad"
    fi
done
# --help prints the options and succeeds without touching anything.
help_out=$(parse_install --help) || fail "--help must exit 0"
[[ $help_out == Usage:*'--reboot-delay N'* && $help_out == *--yes* && $help_out == *--plain* && $help_out == *--dry-run* ]] \
    || fail "--help output: $help_out"
# The dry-run preview lists the selected profile's packages and the system
# actions a real run would take, and mentions the skip-upgrade variant.
dry_out=$( (install_profile=lean skip_upgrade=true minimal_print_dry_run) 2>/dev/null ) \
    || fail "minimal_print_dry_run failed"
[[ $dry_out == 'Dry run:'* ]] || fail "dry-run preview header: $dry_out"
[[ $dry_out == *hyprland* && $dry_out == *quickshell* ]] \
    || fail "dry-run preview must list the profile packages: $dry_out"
# install.sh prints the profile line once for every run; the preview must
# not repeat it (seen doubled in a real --dry-run).
[[ $dry_out != *'Package profile:'* ]] \
    || fail "dry-run preview must not repeat the profile line: $dry_out"
[[ $dry_out == *'missing packages'* && $dry_out == *sudo* && $dry_out == *Reboot* ]] \
    || fail "dry-run preview must describe the actions: $dry_out"
full_out=$( (install_profile=complete skip_upgrade=false minimal_print_dry_run) 2>/dev/null )
[[ $full_out == *'pacman -Syu'* ]] || fail "dry-run preview without --skip-upgrade must mention the upgrade: $full_out"
parse_install -h >/dev/null || fail "-h must exit 0"
# The delay limit the parser enforces matches what install.sh documents.
[[ $(parse_install --reboot-delay 3600) == *'delay=3600' ]] || fail "3600 must be the maximum delay"

section "alternatives and missing packages"
[[ $(minimal_pick_alternative 'rofi-wayland|rofi') == rofi-wayland ]] || fail "provision should resolve the first alternative"
[[ $(minimal_pick_alternative 'nope|foot') == foot ]] || fail "second alternative not used"
! minimal_pick_alternative 'nope|missing' >/dev/null || fail "unresolvable spec reported as available"
# shellcheck disable=SC2034 # read by minimal_resolve_repo_packages
PACKAGES=(hyprland 'rofi-wayland|rofi' awww foot)
minimal_resolve_repo_packages
[[ "${REPO_TARGETS[*]}" == "hyprland foot" ]] || fail "unexpected targets: ${REPO_TARGETS[*]}"
[[ "${REPO_MISSING[*]}" == "awww" ]] || fail "unexpected missing: ${REPO_MISSING[*]}"
PACKAGES=(hyprland 'nope|foot')
minimal_resolve_repo_packages
[[ "${REPO_TARGETS[*]}" == "hyprland foot" ]] || fail "an uninstalled alternative spec must resolve: ${REPO_TARGETS[*]}"
# Installed packages are not listed again (pacman -Syu upgrades them; listing
# them only logs "is up to date -- skipping" for each).
PACKAGES=(jq hyprland)
minimal_resolve_repo_packages
[[ "${REPO_TARGETS[*]}" == "hyprland" ]] || fail "an installed package must not be a target: ${REPO_TARGETS[*]}"
# An installed package that provides a name (rofi-wayland-old provides rofi;
# tuned-ppd provides power-profiles-daemon) keeps it: no conflict prompt.
PACKAGES=(rofi hyprland)
minimal_resolve_repo_packages
[[ "${REPO_TARGETS[*]}" == "hyprland" ]] || fail "a provided package must not be installed again: ${REPO_TARGETS[*]}"

section "intel video driver"
host=$'00:00.0 Host bridge [0600]: Intel Corporation Haswell-ULT DRAM Controller [8086:0a04] (rev 0b)'
haswell=$'00:02.0 VGA compatible controller [0300]: Intel Corporation Haswell-ULT Integrated Graphics Controller [8086:0a16] (rev 0b)'
ivy=$'00:02.0 VGA compatible controller [0300]: Intel Corporation 3rd Gen Core processor Graphics Controller [8086:0166] (rev 09)'
broadwell=$'00:02.0 VGA compatible controller [0300]: Intel Corporation HD Graphics 5500 [8086:1616] (rev 09)'
glk=$'00:02.0 VGA compatible controller [0300]: Intel Corporation GeminiLake [UHD Graphics 600] [8086:3185] (rev 06)'
amd=$'05:00.0 VGA compatible controller [0300]: Advanced Micro Devices, Inc. [AMD/ATI] Picasso [1002:15d8] (rev c2)'
nvidia=$'01:00.0 3D controller [0302]: NVIDIA Corporation GK208M [GeForce GT 730M] [10de:1290] (rev a1)'
[[ $(minimal_intel_video_driver "$host"$'\n'"$haswell") == libva-intel-driver ]] \
    || fail "Haswell (Latitude E7440) needs libva-intel-driver; iHD starts at Broadwell"
[[ $(minimal_intel_video_driver "$ivy") == libva-intel-driver ]] || fail "Ivy Bridge needs libva-intel-driver"
[[ $(minimal_intel_video_driver "$broadwell") == intel-media-driver ]] || fail "Broadwell uses intel-media-driver"
[[ $(minimal_intel_video_driver "$glk") == intel-media-driver ]] || fail "Gemini Lake uses intel-media-driver"
[[ -z $(minimal_intel_video_driver "$amd") ]] || fail "no Intel driver without an Intel GPU"
[[ -z $(minimal_intel_video_driver "$host") ]] || fail "an Intel host bridge is not a GPU"
[[ $(minimal_intel_video_driver "$host"$'\n'"$haswell"$'\n'"$nvidia") == libva-intel-driver ]] \
    || fail "a hybrid laptop still gets the Intel driver"

section "power mode service choice"
ppd_two=$'service=yes\nbackend=power-profiles-daemon\nprofiles=power-saver,balanced\ndriver=placeholder'
ppd_three=$'service=yes\nbackend=power-profiles-daemon\nprofiles=power-saver,balanced,performance\ndriver=intel_pstate'
power_choice() { minimal_power_packages "$@" | tr '\n' ' '; }
# No Performance from ppd, and the CPU has the performance governor: tuned.
[[ $(power_choice "$ppd_two" 'conservative ondemand userspace powersave performance schedutil') == 'tuned tuned-ppd ' ]] \
    || fail "a ppd without Performance must switch to tuned-ppd"
[[ $(power_choice "$ppd_three" 'powersave performance') == 'power-profiles-daemon ' ]] \
    || fail "a ppd with Performance must stay"
[[ $(power_choice "$ppd_two" 'powersave schedutil') == 'power-profiles-daemon ' ]] \
    || fail "no performance governor: tuned cannot help, keep ppd"
[[ $(power_choice $'service=no\nbackend=none\nprofiles=' 'performance') == 'power-profiles-daemon ' ]] \
    || fail "no service yet (fresh install): ppd"
[[ $(MOCK_INSTALLED_EXTRA=tuned-ppd power_choice "$ppd_three" '') == 'tuned tuned-ppd ' ]] \
    || fail "an installed tuned-ppd must be kept"
[[ $(power_choice $'service=yes\nbackend=tuned-ppd\nprofiles=power-saver,balanced' 'performance') == 'power-profiles-daemon ' ]] \
    || fail "only a power-profiles-daemon without Performance is replaced"
# TLP with tlp-pd wherever the repositories have it: all three modes on any
# CPU and the battery charge limit, replacing ppd and tuned-ppd.
[[ $(MOCK_REPO_EXTRA='tlp tlp-pd' power_choice "$ppd_three" 'powersave performance') == 'tlp tlp-pd ' ]] \
    || fail "TLP + tlp-pd must be the default"
[[ $(MOCK_REPO_EXTRA='tlp tlp-pd' MOCK_INSTALLED_EXTRA=tuned-ppd power_choice "$ppd_three" '') == 'tlp tlp-pd ' ]] \
    || fail "tuned-ppd must move to TLP"
[[ $(MOCK_INSTALLED_EXTRA=tlp-pd power_choice $'service=no' '') == 'tlp tlp-pd ' ]] \
    || fail "an installed tlp-pd must be kept"
[[ $(MOCK_REPO_EXTRA='tlp' power_choice "$ppd_three" '') == 'power-profiles-daemon ' ]] \
    || fail "TLP without tlp-pd cannot serve the power modes"
# The charge limit helper and TLP's CPU settings go in before TLP starts.
care_line=$(grep -n 'scripts/battery-care.sh" install' "$ROOT/install.sh" | cut -d: -f1)
enable_line=$(grep -n 'scripts/power-profiles.sh" enable' "$ROOT/install.sh" | cut -d: -f1)
[[ -n $care_line && -n $enable_line ]] && (( care_line < enable_line )) \
    || fail "battery-care.sh install must run before the power mode service starts"
grep -q 'power-profiles-daemon tuned tuned-ppd tlp tlp-pd; do' "$ROOT/install.sh" \
    || fail "the backup must record the TLP services"

section "installed packages (minimal-update skips the upgrade)"
# shellcheck disable=SC2034 # read by minimal_packages_installed
PACKAGES=(jq 'nope|rofi')
# shellcheck disable=SC2034
AUR_PACKAGES=(pulseaudio)
minimal_packages_installed || fail "installed names and provisions must count"
PACKAGES=(jq 'nope|missing')
! minimal_packages_installed || fail "a spec with no installed alternative must count as missing"
PACKAGES=(jq hyprland)
! minimal_packages_installed || fail "a missing package must count as missing"
# shellcheck disable=SC2034
AUR_PACKAGES=(quickshell-git)
# shellcheck disable=SC2034
PACKAGES=(jq)
! minimal_packages_installed || fail "a missing AUR package must count as missing"

section "conflict detection"
mapfile -t found < <(minimal_detect_conflicts pipewire-pulse foot jq)
# pulseaudio is installed; pulseaudio-bluetooth/foot-git are not; jq is a target.
[[ "${found[*]}" == "pulseaudio" ]] || fail "unexpected conflicts: ${found[*]}"
[[ -z $(minimal_detect_conflicts) ]] || fail "no targets should mean no conflicts"
[[ -z $(minimal_detect_conflicts hyprland) ]] || fail "None is not a conflict"

section "display manager detection"
[[ -z $(minimal_other_display_manager) ]] || fail "no alias means no other display manager"
ln -s /usr/lib/systemd/system/sddm.service "$tmp/systemd/display-manager.service"
[[ -z $(minimal_other_display_manager) ]] || fail "sddm must not be reported as another manager"
ln -sfn /usr/lib/systemd/system/gdm.service "$tmp/systemd/display-manager.service"
[[ $(minimal_other_display_manager) == gdm ]] || fail "gdm not detected"

section "network manager detection"
cat > "$tmp/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
# MOCK_ENABLED / MOCK_ACTIVE list the units that report enabled / active.
[[ $1 == is-enabled || $1 == is-active ]] || exit 2
list=$MOCK_ENABLED; [[ $1 == is-active ]] && list=$MOCK_ACTIVE
unit=${!#}
[[ " $list " == *" $unit "* ]]
MOCK
chmod +x "$tmp/bin/systemctl"
[[ -z $(MOCK_ENABLED='' MOCK_ACTIVE='' minimal_other_network_manager) ]] || fail "fresh system has no other network manager"
[[ $(MOCK_ENABLED='systemd-networkd.service' MOCK_ACTIVE='' minimal_other_network_manager) == systemd-networkd ]] || fail "networkd not detected"
[[ $(MOCK_ENABLED='' MOCK_ACTIVE='iwd.service' minimal_other_network_manager) == iwd ]] || fail "active iwd not detected"
[[ -z $(MOCK_ENABLED='NetworkManager.service iwd.service' MOCK_ACTIVE='iwd.service' minimal_other_network_manager) ]] \
    || fail "iwd as NetworkManager's backend is not a conflict"

section "repair metadata"
for entry in "${CORE_COMMANDS[@]}"; do
    IFS=: read -r cmd spec source <<< "$entry"
    [[ -n $cmd && -n $spec && ( $source == repo || $source == aur ) ]] || fail "bad CORE_COMMANDS entry: $entry"
done
grep -q '"quickshell:quickshell:aur"' <<< "$helpers" || fail "quickshell must be repaired from the AUR"

section "read-only installed deployment audit"
config="$tmp/deployed"; mkdir -p "$config/minimal" "$config/hypr" "$config/foot" "$config/fastfetch"
printf '%s\n' "$ROOT" > "$config/minimal/root"
ln -s "$ROOT/scripts" "$config/minimal/scripts"
cp "$ROOT/hypr/"{hyprland.lua,keybinds.lua,autostart.lua,hypridle.conf,hyprlock.conf} "$config/hypr/"
cp "$ROOT/foot/foot.ini" "$config/foot/"
cp "$ROOT/fastfetch/config.jsonc" "$config/fastfetch/"
XDG_CONFIG_HOME="$config" bash "$ROOT/scripts/check-deployment.sh" > "$tmp/audit"
grep -q 'Installed checkout matches' "$tmp/audit"
grep -q 'hypr/keybinds.lua matches' "$tmp/audit"
grep -q 'Installed lock layout has the Minimal V2 marker' "$tmp/audit"
grep -q 'Default Fastfetch config file matches' "$tmp/audit"
printf 'old config\n' > "$config/hypr/keybinds.lua"
printf 'custom fastfetch\n' > "$config/fastfetch/config.jsonc"
rm "$config/minimal/scripts"
XDG_CONFIG_HOME="$config" bash "$ROOT/scripts/check-deployment.sh" > "$tmp/audit-old"
grep -q 'keybinds.lua is missing or differs' "$tmp/audit-old"
grep -q 'Fastfetch config is missing, customized' "$tmp/audit-old"
grep -q 'Installed scripts do not point' "$tmp/audit-old"
grep -qx 'custom fastfetch' "$config/fastfetch/config.jsonc" || fail 'audit must not change config'

# A fresh install must reach the desktop without anyone typing
# start-hyprland: SDDM on X11 with its X server, and a tty1 login as the
# safety net (scripts/tty-session.sh hooked into the login shell).
grep -qE '^    sddm xorg-server ' "$ROOT/scripts/installer-packages.sh" || fail "the X11 greeter needs xorg-server"
grep -qx 'DisplayServer=x11' "$ROOT/install.sh" || fail "SDDM must run its greeter on X11"
grep -q '"reservedSpace": 28,' "$ROOT/install.sh" \
    || fail "fresh settings must match the resting Island clearance default"
grep -q 'log_ok "Login screen ready' "$ROOT/install.sh" || fail "the installer must verify the login path"
[[ -f "$ROOT/scripts/installer-tty.sh" ]] || fail "installer-tty.sh missing"
run_tty_block() {
    HOME=$1 CONFIG_HOME=$1/.config ROOT_DIR=/opt/my\ minimal MINIMAL_LOGIN_SHELL=$2 \
        bash "$ROOT/scripts/installer-tty.sh"
}
mkdir -p "$tmp/tty-fish" "$tmp/tty-bash" "$tmp/tty-profile" "$tmp/tty-zsh"
run_tty_block "$tmp/tty-fish" /usr/bin/fish
grep -qF 'if status is-login; and bash /opt/my\ minimal/scripts/tty-session.sh check' \
    "$tmp/tty-fish/.config/fish/conf.d/minimal-tty-session.fish" || fail "fish hook"
printf '[[ -f ~/.bashrc ]] && . ~/.bashrc\nexport EDITOR=nano\n' > "$tmp/tty-bash/.bash_profile"
run_tty_block "$tmp/tty-bash" /bin/bash
run_tty_block "$tmp/tty-bash" /bin/bash
[[ $(grep -c '>>> minimal tty session >>>' "$tmp/tty-bash/.bash_profile") == 1 ]] || fail "bash hook must not repeat"
grep -qx 'export EDITOR=nano' "$tmp/tty-bash/.bash_profile" || fail "bash profile content lost"
grep -qF 'if bash /opt/my\ minimal/scripts/tty-session.sh check; then exec bash /opt/my\ minimal/scripts/tty-session.sh start; fi' \
    "$tmp/tty-bash/.bash_profile" || fail "bash hook: $(cat "$tmp/tty-bash/.bash_profile")"
# An existing ~/.profile is extended, never hidden by a new ~/.bash_profile.
printf 'export PATH=$HOME/bin:$PATH\n' > "$tmp/tty-profile/.profile"
run_tty_block "$tmp/tty-profile" /bin/bash
[[ ! -e $tmp/tty-profile/.bash_profile ]] && grep -q 'minimal tty session' "$tmp/tty-profile/.profile" \
    || fail "an existing .profile must be extended"
run_tty_block "$tmp/tty-zsh" /usr/bin/zsh
grep -q 'tty-session.sh start' "$tmp/tty-zsh/.zprofile" || fail "zsh hook"
# tty-session.sh: only a console login on tty1, outside any graphical
# session, without a running Hyprland, once per login, unless opted out.
mkdir -p "$tmp/ttybin" "$tmp/ttyhome"
printf '#!/bin/sh\nexit 1\n' > "$tmp/ttybin/pgrep"
printf '#!/bin/sh\necho "hyprland started" >> "$TTY_LOG"\nexit 0\n' > "$tmp/ttybin/start-hyprland"
chmod +x "$tmp/ttybin/"*
tty_check() {
    env -u WAYLAND_DISPLAY -u DISPLAY -u MINIMAL_TTY_SESSION HOME="$tmp/ttyhome" XDG_CONFIG_HOME="$tmp/ttyhome/.config" \
        PATH="$tmp/ttybin:$PATH" "$@" bash "$ROOT/scripts/tty-session.sh" check
}
tty_check MINIMAL_TTY=/dev/tty1 || fail "tty1 login must start Hyprland"
! tty_check MINIMAL_TTY=/dev/tty2 || fail "only tty1 starts Hyprland"
! tty_check MINIMAL_TTY=/dev/tty1 WAYLAND_DISPLAY=wayland-1 || fail "never inside a graphical session"
! tty_check MINIMAL_TTY=/dev/tty1 MINIMAL_TTY_SESSION=1 || fail "never twice in one login"
printf '#!/bin/sh\nexit 0\n' > "$tmp/ttybin/pgrep"
! tty_check MINIMAL_TTY=/dev/tty1 || fail "never while Hyprland runs"
printf '#!/bin/sh\nexit 1\n' > "$tmp/ttybin/pgrep"
mkdir -p "$tmp/ttyhome/.config/minimal"; : > "$tmp/ttyhome/.config/minimal/no-tty-autostart"
! tty_check MINIMAL_TTY=/dev/tty1 || fail "the opt-out file must be honoured"
TTY_LOG=$tmp/tty-log PATH="$tmp/ttybin:$PATH" bash "$ROOT/scripts/tty-session.sh" start \
    && [[ $(cat "$tmp/tty-log") == 'hyprland started' ]] || fail "start must run start-hyprland and end the login"

echo "Installer helper tests passed."
