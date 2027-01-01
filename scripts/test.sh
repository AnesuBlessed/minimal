#!/usr/bin/env bash
# Run every Minimal test suite with one command; CI runs exactly this.
#
#   ./scripts/test.sh               all suites
#   ./scripts/test.sh --quick       skip the slow display transaction suite (~3 min)
#   ./scripts/test.sh qml installer only the named suites (see --list)
#   ./scripts/test.sh --list        list suite names
#   ./scripts/test.sh smoke         the real shell, headless (quickshell, sway, grim)
#
# Each suite runs even if an earlier one failed; a summary follows. Checks
# that cannot run here (no cargo, Node, PySide6, ...) print SKIP. With
# MINIMAL_TEST_STRICT=1 (set in CI) every skip is a failure instead.
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
cd "$ROOT" || exit 1

# The suites compare UTF-8 glyphs (Lucide codepoints, Pango markup). Bash only
# expands $'\U000F0425' when LC_CTYPE is UTF-8, so a POSIX locale turns those
# comparisons into literal backslashes and fails shell-tests for no real
# reason. CI sets LC_ALL=C.UTF-8; pin the same here so a local run matches CI.
if [[ -z ${MINIMAL_TEST_LOCALE_KEPT:-} ]]; then
    for candidate in C.UTF-8 C.utf8 en_US.UTF-8 en_US.utf8; do
        if [[ $(LC_ALL=$candidate locale charmap 2>/dev/null) == UTF-8 ]]; then
            export LC_ALL=$candidate
            break
        fi
    done
fi

suites=(lint rust native-clients agents qml installer app-theme apps avatar backup bench display
    lock-layout lock-runtime terminal theme-integration update idle power audio away care session wallpaper-library core-profile quickshell shell)
slow=(display)
# Run only when named: the real shell needs quickshell, sway and grim (the
# "Real shell (headless)" CI job runs it on Arch).
on_request=(smoke)

usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; }
quick=false
selected=()
for arg in "$@"; do
    case $arg in
        --quick) quick=true ;;
        --list) printf '%s\n' "${suites[@]}"; exit 0 ;;
        -h|--help) usage; exit 0 ;;
        -*) usage >&2; exit 2 ;;
        *)
            [[ " ${suites[*]} ${on_request[*]} " == *" $arg "* ]] || { printf 'Unknown suite: %s\n' "$arg" >&2; exit 2; }
            selected+=("$arg") ;;
    esac
done
if (( ${#selected[@]} == 0 )); then
    selected=("${suites[@]}")
    if $quick; then
        for s in "${slow[@]}"; do selected=("${selected[@]/$s}"); done
    fi
fi

if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
    green=$'\033[32m' red=$'\033[31m' yellow=$'\033[33m' bold=$'\033[1m' reset=$'\033[0m'
else
    green='' red='' yellow='' bold='' reset=''
fi

strict=${MINIMAL_TEST_STRICT:-0}
export MINIMAL_TEST_STRICT=$strict
# install.sh and minimal-update always reboot when they finish; the suites
# run them against mocks and must never take the machine (or CI) down.
export MINIMAL_NO_REBOOT=1
passed=() failed=() skipped=()

# Suites run in a pipeline subshell; the runner collects SKIP lines from
# their output.
skip_suite() {
    printf 'SKIP: %s\n' "$1"
    [[ $strict != 1 ]]
}

# --- Suites -------------------------------------------------------------------

suite_lint() {
    local files status=0
    mapfile -t files < <(git ls-files 'install.sh' 'scripts/*.sh' 'tests/*.sh' 'tools/*.sh')
    for f in "${files[@]}"; do bash -n "$f" || status=1; done
    if command -v shellcheck >/dev/null 2>&1; then
        shellcheck -S warning "${files[@]}" || status=1
    else
        skip_suite "shellcheck not installed (pip install shellcheck-py)" || status=1
    fi
    # tools/ is developer-only Python; the runtime stays Python-free.
    if command -v ruff >/dev/null 2>&1; then
        ruff check tools/ || status=1
    elif [[ -x .venv/bin/ruff ]]; then
        .venv/bin/ruff check tools/ || status=1
    else
        skip_suite "ruff not installed (pip install -r tools/requirements-dev.txt)" || status=1
    fi
    bash scripts/check.sh --source >/dev/null || { bash scripts/check.sh --source; status=1; }
    return $status
}

suite_rust() {
    if ! command -v cargo >/dev/null 2>&1; then
        skip_suite "cargo not installed: Rust tests and the native daemon test"
        return
    fi
    cargo test --locked --manifest-path native/Cargo.toml
}

suite_native-clients() { bash tests/native-client-tests.sh; }
# The C session agents (USB drives, polkit) against fake UDisks2, notification
# server and polkitd on a private bus. Needs libsystemd headers
# (libsystemd-dev / systemd-libs), dbus-daemon and dbus-next.
suite_agents() {
    local flags out
    if ! flags=$(pkg-config --cflags --libs libsystemd 2>/dev/null) && [[ -z ${MINIMAL_SDBUS_FLAGS:-} ]]; then
        skip_suite "libsystemd headers not installed (libsystemd-dev): session agent tests"
        return
    fi
    flags=${MINIMAL_SDBUS_FLAGS:-$flags}
    if ! command -v dbus-daemon >/dev/null 2>&1 || ! python3 -c 'import dbus_next' 2>/dev/null; then
        skip_suite "dbus-daemon or dbus-next missing: session agent tests"
        return
    fi
    out=$(mktemp -d) || return 1
    local agent entry source status=0
    for agent in minimal-usbd minimal-polkit; do
        case $agent in
            minimal-usbd) entry=usbd_main; source=native/minimal-usbd.c ;;
            minimal-polkit) entry=polkit_main; source=native/minimal-polkit.c ;;
        esac
        # The helpers are subcommands in minimal-native; restore a standalone
        # entry point so the D-Bus tests can launch each one independently.
        cat > "$out/wrapper.c" <<EOF
extern int $entry(int argc, char **argv);
int main(int argc, char **argv) { return $entry(argc, argv); }
EOF
        # shellcheck disable=SC2086 # pkg-config output is a word list
        gcc -O2 -Wall -Wextra "$source" "$out/wrapper.c" -o "$out/$agent" $flags || status=1
    done
    (( status == 0 )) && { python3 tools/session-agents-tests.py "$out" || status=1; }
    rm -rf -- "$out"
    return $status
}
suite_qml() { bash tests/qml-tests.sh; }
suite_quickshell() { bash tests/quickshell-tests.sh; }
suite_smoke() {
    local tool
    for tool in quickshell sway grim magick dbus-run-session; do
        command -v "$tool" >/dev/null 2>&1 || { skip_suite "$tool not installed: real shell smoke test"; return; }
    done
    bash tests/smoke/run.sh
}
suite_installer() {
    bash tests/installer-tests.sh && python3 tools/installer-ui-tests.py
}
suite_app-theme() { bash tests/app-theme-tests.sh; }
suite_apps() { bash tests/app-reaper-tests.sh; }
suite_avatar() { bash tests/avatar-tests.sh; }
suite_backup() { bash tests/backup-tests.sh; }
suite_bench() { bash tests/bench-tests.sh && bash tests/perf-snapshot-tests.sh; }
suite_display() { bash tests/display-tests.sh; }
suite_lock-layout() { bash tests/lock-layout-tests.sh; }
suite_lock-runtime() { bash tests/lock-runtime-tests.sh; }
suite_terminal() {
    bash tests/terminal-tests.sh && python3 tools/terminal-prompt-tests.py && python3 tools/fish-prompt-tests.py
}
suite_theme-integration() {
    local native_bin="${CARGO_TARGET_DIR:-$ROOT/native/target}/debug/minimal-native"
    if command -v cargo >/dev/null 2>&1; then
        cargo build --locked --manifest-path "$ROOT/native/Cargo.toml" --bin minimal-native || return 1
    fi
    if [[ -x $native_bin ]]; then
        MINIMAL_TEST_NATIVE_BIN="$native_bin" bash tests/theme-integration-tests.sh
    else
        bash tests/theme-integration-tests.sh
    fi
}
suite_update() { bash tests/update-tests.sh; }
suite_idle() { bash tests/idle-tests.sh; }
suite_power() { bash tests/power-tests.sh; }
suite_audio() { bash tests/audio-tests.sh; }
suite_away() { bash tests/away-tests.sh; }
suite_care() { bash tests/care-tests.sh && bash tests/cache-care-tests.sh; }
suite_session() { bash tests/session-tests.sh; }
suite_core-profile() { bash tests/core-profile-tests.sh; }
suite_wallpaper-library() { bash tests/wallpaper-library-tests.sh && bash tests/login-video-tests.sh; }
suite_shell() {
    # The real notification daemon test needs the binary `cargo test` built.
    local binary="${CARGO_TARGET_DIR:-$ROOT/native/target}/debug/minimal-native"
    if [[ -z ${MINIMAL_NOTIFY_TEST_BIN:-} && -x $binary ]]; then
        export MINIMAL_NOTIFY_TEST_BIN=$binary
    fi
    bash tests/shell-tests.sh
}

# --- Runner -------------------------------------------------------------------

for current in "${selected[@]}"; do
    [[ -n $current ]] || continue
    printf '\n%s== %s ==%s\n' "$bold" "$current" "$reset"
    started=$SECONDS
    log=$(mktemp)
    # Capture SKIP lines from the suite while still streaming its output.
    "suite_$current" 2>&1 | tee "$log"
    status=${PIPESTATUS[0]}
    while IFS= read -r line; do
        skipped+=("$current: ${line#SKIP: }")
    done < <(grep '^SKIP: ' "$log" | sort -u)
    if (( status == 0 )); then
        passed+=("$current")
        printf '%s-- %s passed (%ss)%s\n' "$green" "$current" "$((SECONDS - started))" "$reset"
    else
        failed+=("$current")
        printf '%s-- %s FAILED (exit %s, %ss)%s\n' "$red" "$current" "$status" "$((SECONDS - started))" "$reset"
        # On GitHub Actions, surface the end of the output as an annotation.
        if [[ ${GITHUB_ACTIONS:-} == true ]]; then
            # The error itself can scroll out of the tail behind a long
            # failing command, so lead with the lines that name it.
            tail_text=$({
                grep -E -m 12 'Traceback|Error|assert|panicked|^FAIL' "$log" || true
                printf -- '----\n'
                tail -n 40 "$log"
            } | sed 's/\x1b\[[0-9;]*m//g')
            tail_text=${tail_text//'%'/'%25'}
            tail_text=${tail_text//$'\r'/'%0D'}
            tail_text=${tail_text//$'\n'/'%0A'}
            printf '::error title=Test suite %s failed::%s\n' "$current" "$tail_text"
        fi
    fi
    rm -f "$log"
done

printf '\n%sSummary%s: %d passed, %d failed, %d skipped check(s)\n' \
    "$bold" "$reset" "${#passed[@]}" "${#failed[@]}" "${#skipped[@]}"
for s in "${skipped[@]}"; do printf '  %sskipped%s %s\n' "$yellow" "$reset" "$s"; done
for s in "${failed[@]}"; do printf '  %sfailed%s  %s\n' "$red" "$reset" "$s"; done
(( ${#failed[@]} == 0 ))
