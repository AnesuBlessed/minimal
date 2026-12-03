#!/usr/bin/env bash
# Shared helpers for the shell test suites. Source right after `set -euo pipefail`.
#
# Without this, a failing `grep -q` under `set -e` ends a suite with exit 1
# and no hint of where. The ERR trap reports file, line, failing command and
# the current section. It deliberately does not use errtrace, so expected
# failures inside `$(...) || ...` constructs never print false alarms.

ZENITH_TEST_SECTION=""

# Name the current group of assertions; shown with any failure.
section() {
    ZENITH_TEST_SECTION=$*
    if [[ -n ${ZENITH_TEST_VERBOSE:-} ]]; then
        printf '  - %s\n' "$*"
    fi
}

fail() {
    printf 'FAIL: %s%s\n' "$*" "${ZENITH_TEST_SECTION:+ [section: $ZENITH_TEST_SECTION]}" >&2
    exit 1
}

# Report a skipped check loudly, so a local pass is not mistaken for full
# coverage. CI sets ZENITH_TEST_STRICT=1: there every check must really run.
skip() {
    if [[ ${ZENITH_TEST_STRICT:-0} == 1 ]]; then
        fail "required check skipped: $*"
    fi
    printf 'SKIP: %s\n' "$*"
}

zenith_test_on_error() {
    local status=$?
    printf 'FAIL: %s:%s exited %s%s\n  command: %s\n' \
        "${BASH_SOURCE[1]:-?}" "${BASH_LINENO[0]:-?}" "$status" \
        "${ZENITH_TEST_SECTION:+ [section: $ZENITH_TEST_SECTION]}" \
        "$BASH_COMMAND" >&2
}
trap zenith_test_on_error ERR
