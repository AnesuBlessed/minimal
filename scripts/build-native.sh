#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — build the native components (the one place that knows how)
# =============================================================================
#   build-native.sh SOURCE OUTPUT [CARGO_TARGET_DIR]
#
# Compiles SOURCE/native into OUTPUT:
#   minimal-native   Rust: wallpaper, theme, notification engine, plus the
#                    C helpers (ctl, usbd, polkit, notifyctl, bench) compiled
#                    into a static library by build.rs and dispatched as
#                    subcommands. One binary replaces five.
#
# The C sources (minimal-ctl.c, minimal-usbd.c, minimal-polkit.c,
# minimal-notifyctl.c, minimal-bench.c) are compiled by the Rust build
# script into a static library linked into minimal-native. No separate
# gcc invocations are needed at install time.
#
# CARGO_TARGET_DIR defaults to SOURCE/native/target, so repeated builds of
# one checkout are incremental. install.sh, minimal-update and the CI smoke
# test all build through here, so the three can never drift apart.
#
# Sourced, it defines build_native with the same arguments; define
# build_native_say first to print the progress lines your own way.

build_native() {
    local source=${1:?source tree} output=${2:?output directory}
    local target=${3:-$source/native/target}
    declare -F build_native_say >/dev/null || build_native_say() { printf '%s\n' "$*"; }

    [[ -f $source/native/Cargo.toml ]] || { echo "build-native: no native/ in $source" >&2; return 1; }
    mkdir -p -- "$output" || return 1

    build_native_say "  • minimal-native (Rust: wallpaper/theme/notify + C helpers)"
    cargo build --release --locked --manifest-path "$source/native/Cargo.toml" --target-dir "$target" || return 1
    cp -f -- "$target/release/minimal-native" "$output/minimal-native" || return 1

    chmod 755 -- "$output/minimal-native"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    set -euo pipefail
    build_native "$@"
fi
