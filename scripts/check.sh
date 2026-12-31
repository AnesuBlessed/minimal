#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Environment & Subsystem Verification Script
# =============================================================================
#  ./scripts/check.sh            full check of an installed desktop
#  ./scripts/check.sh --source   repository-only checks (CI, any Linux host):
#                                no runtime commands, system files or builds
# =============================================================================
set -euo pipefail

mode=full
case "${1:-}" in
    "") ;;
    --source) mode=source ;;
    -h|--help) sed -n '5,7p' "$0" | sed 's/^#  //'; exit 0 ;;
    *) printf 'Usage: %s [--source]\n' "$0" >&2; exit 2 ;;
esac

bold="\033[1m"
green="\033[32m"
blue="\033[34m"
yellow="\033[33m"
red="\033[31m"
reset="\033[0m"

log_info() { printf "%b[INFO]%b  %s\n" "$blue" "$reset" "$*"; }
log_ok()   { printf "%b[PASS]%b  %s\n" "$green" "$reset" "$*"; }
log_warn() { printf "%b[WARN]%b  %s\n" "$yellow" "$reset" "$*"; }
log_fail() { printf "%b[FAIL]%b  %s\n" "$red" "$reset" "$*" >&2; exit 1; }

MINIMAL_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"

log_info "Running Minimal System Verification in: $MINIMAL_ROOT"

# 1. Zero-Python Policy
log_info "Verifying strict Zero-Python standard..."
# tools/ is a developer-only area (QML and installer test harnesses), so the
# runtime itself stays Python-free.
py_count=$(find "$MINIMAL_ROOT" -path "$MINIMAL_ROOT/.git" -prune -o \
    -path "$MINIMAL_ROOT/tools" -prune -o -type f -name "*.py" -print \
    | wc -l | tr -d ' ')
if [[ "$py_count" -gt 0 ]]; then
    log_fail "Found $py_count Python files in Minimal! Zero-Python standard violated."
fi
log_ok "Zero Python files detected in runtime components."

# 2. Key Directories
log_info "Verifying directory structure..."
for d in hypr native rofi island services components foot wallpapers scripts picker; do
    [[ -d "$MINIMAL_ROOT/$d" ]] || log_fail "Missing core directory: $d"
done
log_ok "All core directories verified."

# 3. Modular Lua Syntax
log_info "Validating Hyprland Lua modules..."
lua_bin=""
for candidate in lua lua5.4 lua5.3 luajit; do
    if command -v "$candidate" >/dev/null 2>&1; then lua_bin=$candidate; break; fi
done
if [[ -n $lua_bin ]]; then
    for f in "$MINIMAL_ROOT/hypr/"*.lua; do
        # Pass the path as an argument: no quoting issues with odd names.
        "$lua_bin" - "$f" <<< 'assert(loadfile(arg[1]))' || log_fail "Syntax error in $f"
    done
    log_ok "All Hyprland Lua modules passed syntax check."
elif [[ ${MINIMAL_REQUIRE_LUA:-0} == 1 ]]; then
    log_fail "Lua is required for the syntax check (MINIMAL_REQUIRE_LUA=1)."
else
    log_warn "Lua binary not installed on host; skipping syntax parse."
fi

# 4. Native Sources
log_info "Verifying native build sources..."
[[ -f "$MINIMAL_ROOT/native/minimal-ctl.c" ]] || log_fail "Missing native/minimal-ctl.c"
[[ -f "$MINIMAL_ROOT/native/minimal-notifyctl.c" ]] || log_fail "Missing native/minimal-notifyctl.c"
[[ -f "$MINIMAL_ROOT/native/minimal-bench.c" ]] || log_fail "Missing native/minimal-bench.c"
[[ -f "$MINIMAL_ROOT/native/minimal-usbd.c" ]] || log_fail "Missing native/minimal-usbd.c"
[[ -f "$MINIMAL_ROOT/native/minimal-polkit.c" ]] || log_fail "Missing native/minimal-polkit.c"
[[ -f "$MINIMAL_ROOT/native/minimal-audio.c" ]] || log_fail "Missing native/minimal-audio.c"
[[ -f "$MINIMAL_ROOT/native/pidfd.c" ]] || log_fail "Missing native/pidfd.c"
for asset in native/audio-routes.h native/minimal-quick.cpp native/Images.qml native/Listener.qml native/quick/qmldir picker/images/ManagedImages.qml picker/images/qmldir; do
    [[ -f "$MINIMAL_ROOT/$asset" ]] || log_fail "Missing $asset"
done
[[ -f "$MINIMAL_ROOT/native/Cargo.toml" ]]   || log_fail "Missing native/Cargo.toml"
[[ -f "$MINIMAL_ROOT/native/src/main.rs" ]]  || log_fail "Missing native/src/main.rs"
[[ -f "$MINIMAL_ROOT/native/src/notify.rs" ]] || log_fail "Missing native/src/notify.rs"
[[ -f "$MINIMAL_ROOT/picker/shell.qml" ]]    || log_fail "Missing picker/shell.qml"
[[ -s "$MINIMAL_ROOT/picker/layouts/card.frag.qsb" ]] || log_fail "Missing wallpaper card shader"
[[ -s "$MINIMAL_ROOT/assets/empty-icon.svg" ]] || log_fail "Missing launcher icon fallback"
log_ok "All native source targets are present."

# 5. Runtime Commands (installed desktop only)
required_failures=0
if [[ $mode == full ]]; then
log_info "Checking runtime commands..."
# Commands without which the installed desktop cannot start or be configured.
# Keep this list in step with CORE_COMMANDS in install.sh;
# tests/installer-tests.sh fails if one lists a core command the other does not.
core_commands=(Hyprland quickshell jq rofi foot wl-copy cliphist)
# Everything else Minimal uses. A missing optional program is a warning: people
# remove Firefox, Thunar or a screenshot tool on purpose, and that must not be
# reported as a failed installation.
optional_commands=(hyprctl thunar firefox zenity awww grim slurp wf-recorder
    magick hyprlock hypridle brightnessctl playerctl notify-send sddm wpctl pactl
    pavucontrol)
missing_core=0
missing=0
for cmd in "${core_commands[@]}"; do
    if command -v "$cmd" >/dev/null 2>&1; then
        log_ok "Found: $cmd"
    else
        log_warn "Required command '$cmd' is not installed"
        missing_core=$((missing_core + 1))
    fi
done
for cmd in "${optional_commands[@]}"; do
    if command -v "$cmd" >/dev/null 2>&1; then
        log_ok "Found: $cmd"
    else
        log_warn "Optional command '$cmd' not installed; install.sh adds it on the next run"
        missing=$((missing + 1))
    fi
done
[[ "$missing" -eq 0 ]] || log_warn "$missing optional runtime command(s) missing; the desktop still works without them."
required_failures=$missing_core

# Quickshell links Qt at build time. A distro Qt upgrade without a matching
# quickshell rebuild can crash the shell; quickshell says so at startup.
# quickshellctl compares the embedded Qt with the installed package and is the
# single implementation the installer and updater also use.
if command -v quickshell >/dev/null 2>&1; then
    qs_status=$(bash "$MINIMAL_ROOT/scripts/quickshellctl.sh" status 2>/dev/null || true)
    if [[ $qs_status == *STATE=mismatch* ]]; then
        qs_build=$(sed -n 's/^BUILD_QT=//p' <<< "$qs_status")
        qs_system=$(sed -n 's/^SYSTEM_QT=//p' <<< "$qs_status")
        log_warn "quickshell was built against Qt $qs_build but Qt $qs_system is installed; rebuild it with scripts/quickshellctl.sh rebuild or the shell may crash"
    fi
fi
fi

# 6. SDDM greeter theme
log_info "Validating SDDM greeter theme..."
sddm_theme="$MINIMAL_ROOT/sddm/silent"
metadata="$sddm_theme/metadata.desktop"
[[ -f "$metadata" ]] || log_fail "Missing sddm/silent/metadata.desktop"
grep -q '^\[SddmGreeterTheme\]' "$metadata" \
    || log_fail "SDDM metadata must use the [SddmGreeterTheme] group"
grep -q '^MainScript=Main.qml' "$metadata" \
    || log_fail "SDDM metadata is missing MainScript=Main.qml"
grep -q '^QtVersion=6' "$metadata" \
    || log_fail "SDDM metadata must declare QtVersion=6"
[[ -f "$sddm_theme/Main.qml" ]] || log_fail "Missing sddm/silent/Main.qml"
grep -q 'Theme-Id=minimal' "$metadata" \
    || log_fail "SDDM metadata must declare Theme-Id=minimal"
[[ -f "$sddm_theme/components/Config.qml" ]] \
    || log_fail "Missing SilentSDDM engine (components/Config.qml)"
[[ -f "$sddm_theme/components/LoginScreen.qml" ]] \
    || log_fail "Missing SilentSDDM LoginScreen component"

# Our theme is wired through metadata.desktop -> configs/minimal.conf and
# uses Jost (the shell's soft poster face) everywhere the rei preset set
# RedHatDisplay; Minimal's own greeter screen lives in components/Minimal*.qml.
grep -q '^ConfigFile=configs/minimal.conf' "$metadata" \
    || log_fail "SDDM metadata must point ConfigFile at configs/minimal.conf"
[[ -f "$sddm_theme/configs/minimal.conf" ]] \
    || log_fail "Missing sddm/silent/configs/minimal.conf"
grep -q 'font-family = "Jost"' "$sddm_theme/configs/minimal.conf" \
    || log_fail "Minimal greeter config does not use Jost"
for part in Minimal MinimalPoster MinimalField MinimalPower; do
    [[ -f "$sddm_theme/components/$part.qml" ]] \
        || log_fail "Missing Minimal greeter component components/$part.qml"
done
grep -q '^singleton Minimal ' "$sddm_theme/components/qmldir" \
    || log_fail "components/qmldir does not register the Minimal singleton"
# install.sh copies these into the theme's fonts/minimal/ for the greeter.
for font in display/BebasNeue-Regular.ttf display/Montserrat-Bold.ttf \
        display/Montserrat-SemiBold.ttf display/Jost-Regular.ttf \
        display/Jost-Medium.ttf lucide.ttf; do
    [[ -f "$MINIMAL_ROOT/assets/fonts/$font" ]] \
        || log_fail "Missing greeter font assets/fonts/$font"
done
# The shell's own icon font: a subset built by scripts/subset-icons.sh.
[[ -f "$MINIMAL_ROOT/assets/fonts/lucide-shell.ttf" ]] \
    || log_fail "Missing shell icon font assets/fonts/lucide-shell.ttf"
[[ -f "$sddm_theme/backgrounds/rei.mp4" ]] \
    || log_fail "Missing SilentSDDM Rei background video"
[[ -f "$sddm_theme/backgrounds/rei.png" ]] \
    || log_fail "Missing Rei poster fallback"
grep -q 'import QtMultimedia' "$sddm_theme/Main.qml" \
    || log_fail "SDDM greeter has no QtMultimedia video support"
if grep -q 'lock-power' "$MINIMAL_ROOT/hypr/hyprlock.conf"; then
    log_fail "hyprlock still contains the removed power popup"
fi
grep -q 'fade_on_empty = false' "$MINIMAL_ROOT/hypr/hyprlock.conf" \
    || log_fail "hyprlock password field is not always visible"
log_ok "SDDM theme source is structurally valid."

if [[ $mode == source ]]; then
    printf "\n%bMinimal source verification PASSED.%b\n" "$bold$green" "$reset"
    exit 0
fi

if [[ -d /usr/share/sddm/themes/minimal ]]; then
    log_ok "SDDM theme installed at /usr/share/sddm/themes/minimal"
else
    log_warn "SDDM theme not installed yet; run ./install.sh"
fi
if [[ -f /etc/sddm.conf.d/minimal-theme.conf ]] \
        && grep -q '^Current=minimal' /etc/sddm.conf.d/minimal-theme.conf; then
    log_ok "SDDM is configured to use the Minimal theme"
    # `Current=minimal` is a promise. Verify the bits that make it true, so a
    # theme that silently fell back to the embedded greeter cannot pass.
    [[ -f /usr/share/sddm/themes/minimal/Main.qml ]] \
        || log_fail "SDDM points at 'minimal' but /usr/share/sddm/themes/minimal is missing; run ./install.sh"
    installed_id=$(sed -n 's/^Theme-Id=//p' \
        /usr/share/sddm/themes/minimal/metadata.desktop 2>/dev/null | head -n1)
    [[ "$installed_id" == "minimal" ]] \
        || log_fail "Installed SDDM theme id '$installed_id' does not match its 'minimal' directory"
    [[ -d /usr/lib/qt6/qml/QtQuick/VirtualKeyboard ]] \
        || log_fail "QtQuick.VirtualKeyboard missing; install qt6-virtualkeyboard or the greeter falls back to the embedded theme"
    if grep -q 'QML2_IMPORT_PATH=/usr/share/sddm/themes/minimal/components/' \
            /etc/sddm.conf.d/minimal-theme.conf; then
        log_ok "SDDM greeter exposes the theme's QML components"
    else
        log_warn "SDDM GreeterEnvironment lacks QML2_IMPORT_PATH; the virtual keyboard will use the default style"
    fi
else
    log_warn "Minimal is not the active SDDM theme; run ./install.sh"
fi
if command -v systemctl >/dev/null 2>&1 \
        && systemctl is-enabled sddm.service >/dev/null 2>&1; then
    log_ok "sddm.service is enabled"
else
    log_warn "sddm.service is not enabled; run ./install.sh"
fi
for artifact in lock-bg.png palette.qml avatar.png lock-status.qml; do
    if [[ -f "/var/lib/minimal/$artifact" ]]; then
        log_ok "SDDM shared asset present: $artifact"
    else
        log_warn "SDDM shared asset missing: /var/lib/minimal/$artifact"
    fi
done
if command -v fc-match >/dev/null 2>&1 \
        && grep -qi "Noto Sans" < <(fc-match "Noto Sans"); then
    log_ok "Noto Sans font resolves"
else
    log_warn "Noto Sans font is not installed or not resolvable"
fi

# 7. Build Artefacts
log_info "Checking compiled artefacts..."
# All C helpers are linked into the one native executable.
if [[ -f "$MINIMAL_ROOT/build/minimal-native" && -x "$MINIMAL_ROOT/build/minimal-native" ]]; then log_ok "build/minimal-native present"
else log_warn "build/minimal-native missing; run ./install.sh"; required_failures=$((required_failures + 1)); fi
if [[ ! -s "$MINIMAL_ROOT/build/libminimalquick.so" ]]; then
    log_warn "Qt extension missing. Using file URLs and udevadm until the next native rebuild."
fi

# A source/build check alone cannot prove which files the desktop uses. This
# audit is informational: customized configs are valid and never overwritten.
bash "$MINIMAL_ROOT/scripts/check-deployment.sh"

[[ "$required_failures" -eq 0 ]] || log_fail "$required_failures required command(s) or build artefact(s) missing."
printf "\n%bMinimal verification completed. Review any warnings above.%b\n" "$bold$green" "$reset"
