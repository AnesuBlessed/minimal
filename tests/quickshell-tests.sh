#!/usr/bin/env bash
# Isolated tests for quickshellctl.sh: no Qt build, pacman or network.
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/lib.sh"
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/cache" "$tmp/state"
export HOME="$tmp/home" XDG_CACHE_HOME="$tmp/cache" XDG_STATE_HOME="$tmp/state"
export PATH="$tmp/bin:$PATH"
unset SUDO_ASKPASS
mkdir -p "$HOME"

cat > "$tmp/bin/pacman" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  '-Q qt6-base') printf 'qt6-base 6.12.1-1.1\n' ;;
  '-Q quickshell') printf 'quickshell %s\n' "${MOCK_QUICKSHELL_VERSION:-0.3.2-1.1}" ;;
esac
MOCK
chmod +x "$tmp/bin/pacman"

make_quickshell() {
    cat > "$tmp/bin/quickshell" <<MOCK
#!/usr/bin/env bash
# built against Qt $1
exit 0
MOCK
    chmod +x "$tmp/bin/quickshell"
}

section "status: a Qt mismatch is reported"
make_quickshell 6.12.0
status_rc=0
out=$(bash "$ROOT/scripts/quickshellctl.sh" status) || status_rc=$?
[[ $status_rc == 1 ]] || fail "status must exit 1 on a mismatch, got $status_rc"
grep -qx 'INSTALLED=0.3.2-1.1' <<< "$out" || fail "installed version: $out"
grep -qx 'BUILD_QT=6.12.0' <<< "$out" || fail "build Qt: $out"
grep -qx 'SYSTEM_QT=6.12.1' <<< "$out" || fail "system Qt: $out"
grep -qx 'STATE=mismatch' <<< "$out" || fail "mismatch not reported: $out"
if bash "$ROOT/scripts/quickshellctl.sh" status --check >/dev/null 2>&1; then
    fail "status --check accepted a mismatch"
fi

section "status: matching versions pass"
make_quickshell 6.12.1
out=$(bash "$ROOT/scripts/quickshellctl.sh" status)
grep -qx 'STATE=ok' <<< "$out" || fail "matching Qt not accepted: $out"
bash "$ROOT/scripts/quickshellctl.sh" status --check >/dev/null \
    || fail "status --check rejected matching versions"

section "status: a missing package is a clean report, not a crash"
rc=0
out=$(PACMAN=false bash "$ROOT/scripts/quickshellctl.sh" status) || rc=$?
[[ $rc == 1 ]] || fail "missing package must exit 1, got $rc"
grep -qx 'INSTALLED=missing' <<< "$out" || fail "missing package not reported: $out"
grep -qx 'STATE=missing' <<< "$out" || fail "missing state not reported: $out"

section "plan: local release sorts above the distributor's"
out=$(bash "$ROOT/scripts/quickshellctl.sh" plan)
grep -qx 'PKGVER=0.3.2' <<< "$out" || fail "pkgver: $out"
grep -qx 'PKGREL=2' <<< "$out" || fail "pkgrel must sort above 0.3.2-1.1: $out"
grep -qx 'TAG=0.3.2-1' <<< "$out" || fail "tag: $out"
out=$(MOCK_QUICKSHELL_VERSION=0.3.2-2 bash "$ROOT/scripts/quickshellctl.sh" plan)
grep -qx 'PKGREL=2' <<< "$out" || fail "an installed local release must be reused: $out"

section "rebuild: matching versions are left alone"
make_quickshell 6.12.1
: > "$tmp/sudo.log"
bash "$ROOT/scripts/quickshellctl.sh" rebuild --yes > "$tmp/nobuild.out" 2>&1 \
    || { cat "$tmp/nobuild.out" >&2; fail "rebuild failed on a matching build"; }
grep -q 'nothing to do' "$tmp/nobuild.out" \
    || fail "a matching build was rebuilt anyway: $(cat "$tmp/nobuild.out")"
[[ ! -s "$tmp/sudo.log" ]] || fail "a matching build tried to install something"

section "rebuild: downloads the official recipe, bumps pkgrel, installs"
cat > "$tmp/bin/curl" <<'MOCK'
#!/usr/bin/env bash
out=""
while (( $# )); do
    case $1 in
        -o) out=$2; shift 2 ;;
        *) shift ;;
    esac
done
cat > "$out" <<'PKGBUILD'
pkgname=quickshell
pkgver=0.3.2
pkgrel=1
PKGBUILD
MOCK
cat > "$tmp/bin/makepkg" <<'MOCK'
#!/usr/bin/env bash
grep -qx 'pkgrel=2' PKGBUILD || exit 1
[[ " $* " == *" --clean "* && " $* " == *" --cleanbuild "* ]] || exit 1
printf 'package' > quickshell-0.3.2-2-x86_64.pkg.tar.zst
MOCK
cat > "$tmp/bin/sudo" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SUDO_LOG"
MOCK
chmod +x "$tmp/bin/curl" "$tmp/bin/makepkg" "$tmp/bin/sudo"
export SUDO_LOG="$tmp/sudo.log"
: > "$SUDO_LOG"
make_quickshell 6.12.0
bash "$ROOT/scripts/quickshellctl.sh" rebuild --yes > "$tmp/rebuild.out" 2>&1 \
    || { cat "$tmp/rebuild.out" >&2; fail "rebuild failed"; }
grep -q 'pacman -U --noconfirm .*quickshell-0.3.2-2-x86_64.pkg.tar.zst' "$SUDO_LOG" \
    || fail "the built package was not installed: $(cat "$SUDO_LOG")"
grep -qx 'pkgrel=2' "$XDG_CACHE_HOME/minimal/quickshell-build/PKGBUILD" \
    || fail "pkgrel was not raised"
grep -qF 'git+https://git.outfoxxed.me/quickshell/quickshell.git#tag=v$pkgver' "$XDG_CACHE_HOME/minimal/quickshell-build/PKGBUILD" \
    || fail "the tagged git source was not selected"
grep -qF "sha256sums=('SKIP')" "$XDG_CACHE_HOME/minimal/quickshell-build/PKGBUILD" \
    || fail "the generated-tarball pin was not dropped"

section "rebuild: cancellation and overlapping rebuilds leave the previous work alone"
cache="$XDG_CACHE_HOME/minimal/quickshell-build"
touch "$cache/marker"
bash "$ROOT/scripts/quickshellctl.sh" rebuild <<< n > "$tmp/cancel.log"
[[ -f $cache/marker ]] || fail "cancelled rebuild cleared the cache"
(
    flock -n 9
    if bash "$ROOT/scripts/quickshellctl.sh" rebuild --yes > "$tmp/busy.log" 2>&1; then
        fail "a concurrent build replaced the working directory"
    fi
    grep -q 'another Quickshell rebuild' "$tmp/busy.log"
    [[ -f $cache/marker ]] || fail "running build was disturbed"
) 9>"$cache.lock"

section "rebuild: a recipe for another version is refused"
make_quickshell 6.12.0
cat > "$tmp/bin/curl" <<'MOCK'
#!/usr/bin/env bash
out=""
while (( $# )); do
    case $1 in
        -o) out=$2; shift 2 ;;
        *) shift ;;
    esac
done
printf 'pkgname=quickshell\npkgver=9.9.9\npkgrel=1\n' > "$out"
MOCK
chmod +x "$tmp/bin/curl"
if bash "$ROOT/scripts/quickshellctl.sh" rebuild --yes >/dev/null 2>&1; then
    fail "a PKGBUILD for a different version was accepted"
fi

echo "Quickshell version and rebuild tests passed."
