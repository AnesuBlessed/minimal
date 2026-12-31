#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — Quickshell version and rebuild helper
# =============================================================================
#  Quickshell links Qt at build time. A distribution Qt upgrade without a
#  matching quickshell rebuild makes quickshell warn that it may crash, and
#  the shell can die at random. This helper reports the mismatch and rebuilds
#  the installed quickshell version against the Qt that is actually installed.
#
#    status [--check]   print the installed and build-time versions.
#                       --check exits 1 when a rebuild is needed (for scripts)
#    plan               print the version and local package release a rebuild
#                       would use (no network, no build)
#    rebuild [--yes]    rebuild from the official Arch PKGBUILD and install it
#    verify             run the headless shell suite when its tools are
#                       installed (sway, grim, ImageMagick, dbus-run-session)
#
#  The local package release sorts above the installed distribution release
#  (for example 0.3.2-1.1 -> 0.3.2-2), so a stale distribution build is not
#  put back by the next pacman -Syu. The next real distribution rebuild has a
#  higher version (0.3.3, or a release above 2) and replaces it normally.
# =============================================================================
set -euo pipefail

# shellcheck source=scripts/lib-common.sh
[[ -f "${BASH_SOURCE[0]%/*}/lib-common.sh" ]] \
    && source "${BASH_SOURCE[0]%/*}/lib-common.sh" \
    || source "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/lib-common.sh"

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
PACMAN=${PACMAN:-pacman}
QUICKSHELL_BIN=${QUICKSHELL_BIN:-quickshell}
PKGNAME=quickshell
PKGBUILD_REPO=https://gitlab.archlinux.org/archlinux/packaging/packages/$PKGNAME

say() { printf 'quickshellctl: %s\n' "$*"; }
die() { printf 'quickshellctl: %s\n' "$*" >&2; exit 1; }

installed_version() {
    # A package that is absent exits nonzero; state must still be printable.
    "$PACMAN" -Q "$PKGNAME" 2>/dev/null | awk 'NR == 1 { print $2 }' || true
}

system_qt() {
    "$PACMAN" -Q qt6-base 2>/dev/null | awk 'NR == 1 { print $2 }' | cut -d- -f1 || true
}

# The Qt version linked when the binary was built. Quickshell itself prints
# the mismatch, but only after it starts; the version string is embedded.
build_qt() {
    local binary
    binary=$(command -v "$QUICKSHELL_BIN" 2>/dev/null || true)
    [[ -n $binary && -r $binary ]] || return 0
    command -v strings >/dev/null 2>&1 || return 0
    strings -a "$binary" 2>/dev/null \
        | grep -aoE '6\.[0-9]+(\.[0-9]+)+' | sort -Vu | tail -n 1 || true
}

status_text() {
    local installed build sys
    installed=$(installed_version)
    build=$(build_qt)
    sys=$(system_qt)
    printf 'INSTALLED=%s\n' "${installed:-missing}"
    printf 'BUILD_QT=%s\n' "${build:-unknown}"
    printf 'SYSTEM_QT=%s\n' "${sys:-unknown}"
    if [[ -z $installed ]]; then
        printf 'STATE=missing\n'
        return 1
    fi
    if [[ -z $build || -z $sys ]]; then
        printf 'STATE=unknown\n'
        return 0
    fi
    if [[ $build != "$sys" ]]; then
        printf 'STATE=mismatch\n'
        return 1
    fi
    printf 'STATE=ok\n'
    return 0
}

# The version to rebuild and the package release that keeps the result from
# being replaced by the stale distribution build. Pure: no network or build.
plan_text() {
    local installed pkgver rel local_rel
    installed=$(installed_version)
    [[ -n $installed ]] || die "$PKGNAME is not installed; install it first."
    pkgver=${installed%-*}
    rel=${installed##*-}
    # makepkg only allows integer[.integer]. A release of 2 sorts above the
    # distribution's 1.x variants; once installed, later rebuilds reuse it.
    if (( ${rel%%.*} >= 2 )); then
        local_rel=$rel
    else
        local_rel=2
    fi
    printf 'PKGVER=%s\n' "$pkgver"
    printf 'PKGREL=%s\n' "$local_rel"
    printf 'TAG=%s\n' "$pkgver-1"
}

fetch_pkgbuild() {
    local tag=$1 dir=$2 want=$3 url
    url="$PKGBUILD_REPO/-/raw/$tag/PKGBUILD"
    if ! curl -fsSL --max-time 60 "$url" -o "$dir/PKGBUILD"; then
        return 1
    fi
    # Only the official packaging recipe for this exact version.
    grep -qx "pkgname=$PKGNAME" "$dir/PKGBUILD" || return 1
    grep -qx "pkgver=$want" "$dir/PKGBUILD" || return 1
}

run_install() {
    local package=$1
    if [[ -n ${SUDO_ASKPASS:-} ]]; then
        sudo -A pacman -U --noconfirm "$package"
    else
        sudo pacman -U --noconfirm "$package"
    fi
}

rebuild() {
    local assume_yes=$1 installed pkgver local_rel tag builddir log package build_lock
    installed=$(installed_version)
    [[ -n $installed ]] || die "$PKGNAME is not installed; install it first."
    # The installer, updater and a cautious user can all call this freely; a
    # matching build already works, and another 20-minute build helps nobody.
    if [[ $(status_text 2>/dev/null | sed -n 's/^STATE=//p') == ok ]]; then
        say "$PKGNAME $installed already matches Qt $(system_qt); nothing to do"
        return 0
    fi
    pkgver=${installed%-*}
    local_rel=$(plan_text | sed -n 's/^PKGREL=//p')
    tag=$(plan_text | sed -n 's/^TAG=//p')
    builddir="$(cache_home)/minimal/quickshell-build"
    log="$(state_home)/minimal/quickshell-rebuild.log"
    say "rebuilding $PKGNAME $pkgver-$local_rel for Qt $(system_qt)"
    say "build log: $log"
    if [[ $assume_yes != true ]]; then
        printf 'Build and install %s %s-%s now? [Y/n] ' "$PKGNAME" "$pkgver" "$local_rel"
        local answer=""
        IFS= read -r answer || answer=""
        case $answer in
            [nN]*) say "cancelled"; return 0 ;;
        esac
    fi

    # A simultaneous update must not clear another build's work directory.
    mkdir -p -- "$(dirname -- "$log")" "$(dirname -- "$builddir")"
    exec {build_lock}>"$builddir.lock"
    flock -n "$build_lock" || die "another Quickshell rebuild is running"
    rm -rf -- "$builddir"
    mkdir -p -- "$builddir"
    if ! fetch_pkgbuild "$tag" "$builddir" "$pkgver"; then
        die "could not download the official PKGBUILD for $pkgver from $PKGBUILD_REPO (tag $tag); check the network, then rerun."
    fi
    sed -i "s/^pkgrel=.*/pkgrel=$local_rel/" "$builddir/PKGBUILD"
    # The recipe pins a hash of the tarball generated by the upstream git
    # host. Generated archives are not byte-stable, so that pin breaks
    # whenever the host regenerates them — and makepkg then refuses to
    # build at all. Fetch the tagged commit with git instead: checkout
    # integrity comes from the commit graph, not from tarball bytes.
    # Later assignments override the recipe's own, leaving its build
    # steps untouched.
    cat >> "$builddir/PKGBUILD" <<'EOF'

makedepends+=(git)
source=("git+https://git.outfoxxed.me/quickshell/quickshell.git#tag=v$pkgver")
sha256sums=('SKIP')
EOF

    # --cleanbuild starts fresh. --clean releases the multi-GiB compiler
    # intermediates on success, keeping the archive needed by pacman.
    if ! (cd "$builddir" && CMAKE_BUILD_PARALLEL_LEVEL="${QUICKSHELL_BUILD_JOBS:-2}" \
            makepkg -s --noconfirm --cleanbuild --clean --force) >>"$log" 2>&1; then
        tail -n 20 -- "$log" >&2
        die "build failed; the full log is in $log"
    fi
    package=$(find "$builddir" -maxdepth 1 -name "$PKGNAME-$pkgver-$local_rel-*.pkg.tar.*" -print -quit)
    [[ -n $package ]] || die "the build finished but no package was produced; see $log"
    if ! run_install "$package"; then
        die "pacman could not install $package"
    fi
    say "installed $PKGNAME $(installed_version); build-time Qt is now $(build_qt)"
    status_text || true
}

verify() {
    local missing=()
    local tool
    for tool in quickshell sway grim magick dbus-run-session; do
        command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
    done
    if (( ${#missing[@]} > 0 )); then
        say "installed $(installed_version); skipping the headless shell suite (missing: ${missing[*]})"
        say "the shell itself starts at the next login; CI runs the same suite on Arch"
        return 0
    fi
    say "running the real shell, headless..."
    bash "$ROOT/tests/smoke/run.sh"
}

case "${1:-}" in
    status)
        case "${2:-}" in
            "") status_text ;;
            --check) status_text >/dev/null ;;
            *) die "usage: $0 status [--check]" ;;
        esac
        ;;
    plan)
        status_text >/dev/null || true
        plan_text
        ;;
    rebuild)
        case "${2:-}" in
            "") rebuild false ;;
            --yes) rebuild true ;;
            *) die "usage: $0 rebuild [--yes]" ;;
        esac
        ;;
    verify)
        verify
        ;;
    -h|--help|help|"")
        sed -n '5,21p' "$0" | sed 's/^#  \?//'
        ;;
    *)
        die "unknown command '$1'; see $0 --help"
        ;;
esac
