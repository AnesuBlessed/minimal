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

helpers=$(sed -n '/^# BEGIN INSTALLER PACKAGE HELPERS$/,/^# END INSTALLER PACKAGE HELPERS$/p' "$ROOT/install.sh")
[[ -n $helpers ]] || fail "installer helper block not found"
grep -q 'sudo pacman -Syu --needed' "$ROOT/install.sh" || fail "installer must sync and upgrade before installing"
! grep -q 'pacman -S --needed --noconfirm --ask 4 "${PACKAGES\[@\]}"' "$ROOT/install.sh" \
    || fail "installer must not auto-remove conflicts without listing them"

mkdir -p "$tmp/bin" "$tmp/systemd"
# Mock pacman: a tiny repository where `rofi` provides `rofi-wayland`,
# `awww` is missing, and pipewire-pulse conflicts with installed pulseaudio.
cat > "$tmp/bin/pacman" <<'MOCK'
#!/usr/bin/env bash
repo=" hyprland foot rofi pipewire-pulse jq quickshell-git "
installed=" pulseaudio jq rofi-wayland-old "
case "$1" in
  -Sp)
    name=${*: -1}
    [[ $name == rofi-wayland ]] && name=rofi
    [[ $repo == *" $name "* ]] && { echo "$name"; exit 0; }
    echo "error: target not found: $name" >&2; exit 1 ;;
  -Qq)
    [[ $installed == *" ${*: -1} "* ]] ;;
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
export PATH="$tmp/bin:$PATH" ZENITH_SYSTEMD_DIR="$tmp/systemd"

eval "$helpers"

section "alternatives and missing packages"
[[ $(zenith_pick_alternative 'rofi-wayland|rofi') == rofi-wayland ]] || fail "provision should resolve the first alternative"
[[ $(zenith_pick_alternative 'nope|foot') == foot ]] || fail "second alternative not used"
! zenith_pick_alternative 'nope|missing' >/dev/null || fail "unresolvable spec reported as available"
# shellcheck disable=SC2034 # read by zenith_resolve_repo_packages
PACKAGES=(hyprland 'rofi-wayland|rofi' awww foot)
zenith_resolve_repo_packages
[[ "${REPO_TARGETS[*]}" == "hyprland rofi-wayland foot" ]] || fail "unexpected targets: ${REPO_TARGETS[*]}"
[[ "${REPO_MISSING[*]}" == "awww" ]] || fail "unexpected missing: ${REPO_MISSING[*]}"

section "conflict detection"
mapfile -t found < <(zenith_detect_conflicts pipewire-pulse foot jq)
# pulseaudio is installed; pulseaudio-bluetooth/foot-git are not; jq is a target.
[[ "${found[*]}" == "pulseaudio" ]] || fail "unexpected conflicts: ${found[*]}"
[[ -z $(zenith_detect_conflicts) ]] || fail "no targets should mean no conflicts"
[[ -z $(zenith_detect_conflicts hyprland) ]] || fail "None is not a conflict"

section "display manager detection"
[[ -z $(zenith_other_display_manager) ]] || fail "no alias means no other display manager"
ln -s /usr/lib/systemd/system/sddm.service "$tmp/systemd/display-manager.service"
[[ -z $(zenith_other_display_manager) ]] || fail "sddm must not be reported as another manager"
ln -sfn /usr/lib/systemd/system/gdm.service "$tmp/systemd/display-manager.service"
[[ $(zenith_other_display_manager) == gdm ]] || fail "gdm not detected"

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
[[ -z $(MOCK_ENABLED='' MOCK_ACTIVE='' zenith_other_network_manager) ]] || fail "fresh system has no other network manager"
[[ $(MOCK_ENABLED='systemd-networkd.service' MOCK_ACTIVE='' zenith_other_network_manager) == systemd-networkd ]] || fail "networkd not detected"
[[ $(MOCK_ENABLED='' MOCK_ACTIVE='iwd.service' zenith_other_network_manager) == iwd ]] || fail "active iwd not detected"
[[ -z $(MOCK_ENABLED='NetworkManager.service iwd.service' MOCK_ACTIVE='iwd.service' zenith_other_network_manager) ]] \
    || fail "iwd as NetworkManager's backend is not a conflict"

section "repair metadata"
for entry in "${CORE_COMMANDS[@]}"; do
    IFS=: read -r cmd spec source <<< "$entry"
    [[ -n $cmd && -n $spec && ( $source == repo || $source == aur ) ]] || fail "bad CORE_COMMANDS entry: $entry"
done
grep -q '"quickshell:quickshell:aur"' <<< "$helpers" || fail "quickshell must be repaired from the AUR"

echo "Installer helper tests passed."
