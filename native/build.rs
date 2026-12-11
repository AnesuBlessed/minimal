// Build script: compiles the C helper binaries into a static library that
// is linked into the `minimal-native` Rust binary. Each C file's `main()`
// was renamed (ctl_main, usbd_main, polkit_main, notifyctl_main, bench_main)
// so they can all live in one binary and be dispatched by subcommand.
//
// This collapses five separate binaries into one, eliminating fork+exec on
// the hot path and giving a single argument parser for the polkit/usbd
// socket surfaces.

use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::Command;

fn main() {
    println!("cargo:rerun-if-changed=minimal-ctl.c");
    println!("cargo:rerun-if-changed=minimal-usbd.c");
    println!("cargo:rerun-if-changed=minimal-polkit.c");
    println!("cargo:rerun-if-changed=minimal-notifyctl.c");
    println!("cargo:rerun-if-changed=minimal-bench.c");

    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());
    let out_dir = PathBuf::from(env::var("OUT_DIR").unwrap());
    let lib_path = out_dir.join("libminimal_c.a");

    // Compile all C sources into object files, then archive them.
    let sources = [
        "minimal-ctl.c",
        "minimal-usbd.c",
        "minimal-polkit.c",
        "minimal-notifyctl.c",
        "minimal-bench.c",
    ];

    let mut objects = Vec::new();
    for src in &sources {
        let obj = out_dir.join(src.replace(".c", ".o"));
        let mut cmd = Command::new("cc");
        cmd.arg("-O2")
            .arg("-Wall")
            .arg("-Wextra")
            .arg("-fPIC")
            .arg(manifest_dir.join(src))
            .arg("-c")
            .arg("-o")
            .arg(&obj);

        // usbd and polkit include libsystemd headers at compile time and are
        // linked against libsystemd at link time via the
        // cargo:rustc-link-lib directive below; -lsystemd is a linker flag and
        // must not be passed to `cc -c` here.

        if !cmd.status().unwrap().success() {
            panic!("Failed to compile {src}");
        }
        objects.push(obj);
    }

    // Archive into a static library.
    let mut ar_cmd = Command::new("ar");
    ar_cmd.arg("rcs")
        .arg(&lib_path)
        .args(&objects);
    if !ar_cmd.status().unwrap().success() {
        panic!("Failed to archive C objects into {lib_path:?}");
    }

    println!("cargo:rustc-link-search=native={}", out_dir.display());
    println!("cargo:rustc-link-lib=static=minimal_c");
    // usbd and polkit need libsystemd at link time.
    if sources.iter().any(|s| *s == "minimal-usbd.c" || *s == "minimal-polkit.c") {
        println!("cargo:rustc-link-lib=systemd");
    }
}
