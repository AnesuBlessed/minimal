#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — build the native components (the one place that knows how)
# =============================================================================
#   build-native.sh SOURCE OUTPUT [CARGO_TARGET_DIR]
#
# Compiles SOURCE/native into OUTPUT:
#   minimal-native   Rust: wallpaper, theme, notification engine, plus the
#                    C helpers (ctl, usbd, polkit, notifyctl, bench, audio-watch) compiled
#                    into a static library by build.rs and dispatched as
#                    subcommands.
#
#   libminimalquick.so   Qt Quick cache reader and device subscriptions
#
# CARGO_TARGET_DIR defaults to SOURCE/native/target, so repeated builds of
# one checkout are incremental. install.sh, minimal-update and the CI smoke
# test all build through here, so the three can never drift apart.
#
# Sourced, it defines build_native with the same arguments; define
# build_native_say first to print the progress lines your own way.

# Keep generated Qt sources out of the checkout and replace the plugin
# atomically, including when a running shell has the old file mapped.
build_quick_plugin() (
    local source=$1 output=$2 stage libexec flags libs
    local -a qt_cflags qt_libs packages=(Qt6Quick) features=()
    stage=$(mktemp -d -- "$output/.quick.XXXXXXXX") || exit 1
    trap 'rm -rf -- "$stage"' EXIT
    libexec=$(pkg-config --variable=libexecdir Qt6Core) || exit 1
    # The image provider also works on systems with no libudev headers.
    if pkg-config --exists libudev; then
        packages+=(libudev)
        features+=(-DMINIMAL_HAVE_UDEV)
    fi
    flags=$(pkg-config --cflags "${packages[@]}") || exit 1
    libs=$(pkg-config --libs "${packages[@]}") || exit 1
    read -r -a qt_cflags <<< "$flags"
    read -r -a qt_libs <<< "$libs"
    qt_cflags+=("${features[@]}")
    "$libexec/moc" "${qt_cflags[@]}" "$source/native/minimal-quick.cpp" \
        -o "$stage/minimal-quick.moc" || exit 1
    c++ -std=c++17 -O2 -Wall -Wextra -fPIC -fvisibility=hidden -shared \
        "${qt_cflags[@]}" -iquote "$stage" "$source/native/minimal-quick.cpp" \
        "${qt_libs[@]}" -o "$stage/libminimalquick.so" || exit 1
    mv -fT -- "$stage/libminimalquick.so" "$output/libminimalquick.so"
)

build_native() {
    local source=${1:?source tree} output=${2:?output directory}
    local target=${3:-$source/native/target}
    declare -F build_native_say >/dev/null || build_native_say() { printf '%s\n' "$*"; }

    [[ -f $source/native/Cargo.toml ]] || { echo "build-native: no native/ in $source" >&2; return 1; }
    mkdir -p -- "$output" || return 1

    build_native_say "  • minimal-native (Rust: wallpaper/theme/notify + C helpers)"
    cargo build --release --locked --manifest-path "$source/native/Cargo.toml" --target-dir "$target" || return 1
    build_native_say "  • libminimalquick.so (Qt Quick cache reader and device events)"
    build_quick_plugin "$source" "$output" || return 1
    local stage
    stage=$(mktemp -- "$output/.minimal-native.XXXXXXXX") || return 1
    if ! install -m 755 -- "$target/release/minimal-native" "$stage" \
            || ! mv -fT -- "$stage" "$output/minimal-native"; then
        rm -f -- "$stage"
        return 1
    fi
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    set -euo pipefail
    build_native "$@"
fi
