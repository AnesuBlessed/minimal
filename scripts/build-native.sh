#!/usr/bin/env bash
# =============================================================================
#  MINIMAL — build the native components (the one place that knows how)
# =============================================================================
#   build-native.sh SOURCE OUTPUT [CARGO_TARGET_DIR]
#
# Compiles SOURCE/native into OUTPUT:
#   minimal-ctl        C: keybind toggle dispatcher
#   minimal-notifyctl  C: notification bridge client
#   minimal-usbd       C: USB drives (D-Bus through libsystemd)
#   minimal-polkit     C: polkit agent (D-Bus through libsystemd)
#   minimal-native     Rust: wallpaper, theme and notification engine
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
    local -a sdbus
    declare -F build_native_say >/dev/null || build_native_say() { printf '%s\n' "$*"; }

    [[ -f $source/native/Cargo.toml ]] || { echo "build-native: no native/ in $source" >&2; return 1; }
    mkdir -p -- "$output" || return 1

    build_native_say "  • minimal-ctl (C toggle dispatcher)"
    gcc -O3 -Wall -Wextra "$source/native/minimal-ctl.c" -o "$output/minimal-ctl" || return 1
    build_native_say "  • minimal-notifyctl (C notification bridge client)"
    gcc -O3 -Wall -Wextra "$source/native/minimal-notifyctl.c" -o "$output/minimal-notifyctl" || return 1

    # The session agents speak D-Bus through libsystemd (systemd-libs ships
    # the headers and pkg-config file).
    read -r -a sdbus <<< "$(pkg-config --cflags --libs libsystemd 2>/dev/null || echo -lsystemd)"
    build_native_say "  • minimal-usbd (C: USB drives mount on plug-in, Open/Eject card)"
    gcc -O2 -Wall -Wextra "$source/native/minimal-usbd.c" -o "$output/minimal-usbd" "${sdbus[@]}" || return 1
    build_native_say "  • minimal-polkit (C polkit agent; the shell shows the password dialog)"
    gcc -O2 -Wall -Wextra "$source/native/minimal-polkit.c" -o "$output/minimal-polkit" "${sdbus[@]}" || return 1

    build_native_say "  • minimal-native (Rust wallpaper/theme/notification engine)"
    cargo build --release --locked --manifest-path "$source/native/Cargo.toml" --target-dir "$target" || return 1
    cp -f -- "$target/release/minimal-native" "$output/minimal-native" || return 1

    chmod 755 -- "$output/minimal-ctl" "$output/minimal-notifyctl" "$output/minimal-usbd" \
        "$output/minimal-polkit" "$output/minimal-native"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    set -euo pipefail
    build_native "$@"
fi
