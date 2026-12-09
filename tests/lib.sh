#!/usr/bin/env bash
# Shared helpers for the shell test suites. Source right after `set -euo pipefail`.
#
# Without this, a failing `grep -q` under `set -e` ends a suite with exit 1
# and no hint of where. The ERR trap reports file, line, failing command and
# the current section. It deliberately does not use errtrace, so expected
# failures inside `$(...) || ...` constructs never print false alarms.

# Same locale rule as scripts/test.sh: compare UTF-8 glyphs correctly even when
# a suite is run directly (`bash tests/shell-tests.sh`) from a POSIX locale.
if [[ -z ${MINIMAL_TEST_LOCALE_KEPT:-} ]]; then
    for minimal_test_locale in C.UTF-8 C.utf8 en_US.UTF-8 en_US.utf8; do
        if [[ $(LC_ALL=$minimal_test_locale locale charmap 2>/dev/null) == UTF-8 ]]; then
            export LC_ALL=$minimal_test_locale
            break
        fi
    done
    unset minimal_test_locale
fi

MINIMAL_TEST_SECTION=""

# Name the current group of assertions; shown with any failure.
section() {
    MINIMAL_TEST_SECTION=$*
    if [[ -n ${MINIMAL_TEST_VERBOSE:-} ]]; then
        printf '  - %s\n' "$*"
    fi
}

fail() {
    printf 'FAIL: %s%s\n' "$*" "${MINIMAL_TEST_SECTION:+ [section: $MINIMAL_TEST_SECTION]}" >&2
    exit 1
}

# Report a skipped check loudly, so a local pass is not mistaken for full
# coverage. CI sets MINIMAL_TEST_STRICT=1: there every check must really run.
skip() {
    if [[ ${MINIMAL_TEST_STRICT:-0} == 1 ]]; then
        fail "required check skipped: $*"
    fi
    printf 'SKIP: %s\n' "$*"
}

minimal_test_on_error() {
    local status=$?
    printf 'FAIL: %s:%s exited %s%s\n  command: %s\n' \
        "${BASH_SOURCE[1]:-?}" "${BASH_LINENO[0]:-?}" "$status" \
        "${MINIMAL_TEST_SECTION:+ [section: $MINIMAL_TEST_SECTION]}" \
        "$BASH_COMMAND" >&2
}
trap minimal_test_on_error ERR
