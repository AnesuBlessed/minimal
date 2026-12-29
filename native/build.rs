// Build script: compiles the C helper binaries into a static library that
// is linked into the `minimal-native` Rust binary. Each helper has its own
// entry point and can be dispatched as a subcommand without another exec.

use std::env;
use std::path::PathBuf;
use std::process::Command;

fn main() {
    println!("cargo:rerun-if-changed=audio-routes.h");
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
        "minimal-audio.c",
        "pidfd.c",
    ];

    let mut objects = Vec::new();
    for src in &sources {
        println!("cargo:rerun-if-changed={src}");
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
    ar_cmd.arg("rcs").arg(&lib_path).args(&objects);
    if !ar_cmd.status().unwrap().success() {
        panic!("Failed to archive C objects into {lib_path:?}");
    }

    println!("cargo:rustc-link-search=native={}", out_dir.display());
    println!("cargo:rustc-link-lib=static=minimal_c");
    // Only audio-watch loads libpulse. Other short-lived helpers do not
    // pay for the audio stack at startup.
    println!("cargo:rustc-link-lib=dl");
    // usbd and polkit need libsystemd at link time.
    if sources
        .iter()
        .any(|s| *s == "minimal-usbd.c" || *s == "minimal-polkit.c")
    {
        println!("cargo:rustc-link-lib=systemd");
    }
}
