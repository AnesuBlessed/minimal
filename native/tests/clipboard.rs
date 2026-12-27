//! Exercise the Rofi script protocol without accessing the user's clipboard.
use std::{
    fs,
    io::Write,
    os::unix::fs::PermissionsExt,
    process::{Command, Stdio},
};

#[test]
fn clipboard_preserves_row_bytes_and_handles_backend_failures() {
    let root = std::env::temp_dir().join(format!("minimal-rofi-test-{}", std::process::id()));
    fs::create_dir(&root).unwrap();
    let mock = |name: &str, body: &str| {
        let file = root.join(name);
        fs::write(&file, format!("#!/bin/sh\n{body}\n")).unwrap();
        fs::set_permissions(file, fs::Permissions::from_mode(0o700)).unwrap();
    };
    mock(
        "cliphist",
        r#"
        case "$1" in
            list) printf '7\tA\037B\n8\tC\n' ;;
            decode) /bin/cat > "$HOME/request"; printf 'payload'; echo x >> "$HOME/decodes" ;;
            delete) /bin/cat > "$HOME/deleted" ;;
            wipe) ;;
            *) exit 3 ;;
        esac
        exit "$STATUS"
    "#,
    );
    mock(
        "wl-copy",
        r#"printf '%s' "$*" > "$HOME/options"; /bin/cat > "$HOME/copied""#,
    );
    mock("notify-send", "exit 0");
    let run = |action: &str, status: &str| {
        Command::new(env!("CARGO_BIN_EXE_minimal-native"))
            .arg("clipboard-mode")
            .env_clear()
            .env("HOME", &root)
            .env("PATH", &root)
            .env("XDG_CACHE_HOME", &root)
            .env("ROFI_RETV", action)
            .env("ROFI_INFO", "3709411f42")
            .env("STATUS", status)
            .output()
            .unwrap()
    };
    let list = run("0", "0");
    assert!(list.status.success());
    assert!(list
        .stdout
        .ends_with(b"A B\0info\x1f3709411f42\nC\0info\x1f380943\n"));
    let panel = Command::new(env!("CARGO_BIN_EXE_minimal-native"))
        .arg("clipboard-mode")
        .env_clear()
        .env("HOME", &root)
        .env("PATH", &root)
        .env("XDG_CACHE_HOME", &root)
        .env("MINIMAL_CLIPBOARD_PANEL", "1")
        .env("STATUS", "0")
        .output()
        .unwrap();
    assert!(panel.status.success());
    let data: serde_json::Value = serde_json::from_slice(&panel.stdout).unwrap();
    assert_eq!(data["rows"][0]["text"], "A B");
    assert_eq!(data["rows"][0]["info"], "3709411f42");
    assert_eq!(data["rows"][1]["info"], "380943");
    let compact = |action: &str, input: &[u8], status: &str| {
        let mut child = Command::new(env!("CARGO_BIN_EXE_minimal-native"))
            .arg("clipboard-mode")
            .env_clear()
            .env("HOME", &root)
            .env("PATH", &root)
            .env("XDG_CACHE_HOME", &root)
            .env("MINIMAL_CLIPBOARD_PANEL", "1")
            .env("MINIMAL_CLIPBOARD_COMPACT", "1")
            .env("ROFI_RETV", action)
            .env("STATUS", status)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        child.stdin.take().unwrap().write_all(input).unwrap();
        child.wait_with_output().unwrap()
    };
    let short = compact("", b"", "0");
    let data: serde_json::Value = serde_json::from_slice(&short.stdout).unwrap();
    assert_eq!(
        data["rows"][0]["info"], "3709411f42",
        "changed previews still need raw bytes"
    );
    assert!(data["rows"][1].get("info").is_none());
    assert!(!compact("10", b"../bad\tC\n", "0").status.success());
    assert!(!root.join("deleted").exists());
    let preview = root.join("minimal/clipboard-thumbs/7.png");
    fs::write(&preview, b"keep").unwrap();
    let failed_list = run("0", "1");
    assert!(String::from_utf8(failed_list.stdout)
        .unwrap()
        .contains("Clipboard history unavailable"));
    assert!(preview.exists());
    assert!(!run("1", "1").status.success());
    assert!(
        !root.join("copied").exists(),
        "a failed decode must never replace the system clipboard"
    );
    assert!(run("1", "0").status.success());
    assert_eq!(fs::read(root.join("request")).unwrap(), b"7\tA\x1fB");
    assert_eq!(fs::read(root.join("copied")).unwrap(), b"payload");
    assert_eq!(
        fs::read(root.join("options")).unwrap(),
        b"--type text/plain;charset=utf-8"
    );
    assert!(compact("1", b"8\tC\n", "0").status.success());
    assert_eq!(fs::read(root.join("request")).unwrap(), b"8\tC");
    // An uncached image must not trigger a second decode for its notification.
    fs::write(root.join("decodes"), b"").unwrap();
    assert!(
        compact("1", b"8\t[[ binary data 449 KiB png 1280x720 ]]\n", "0")
            .status
            .success()
    );
    assert_eq!(fs::read(root.join("decodes")).unwrap(), b"x\n");
    assert!(!compact("10", b"3709411f42\n", "1").status.success());
    assert!(preview.exists());
    assert!(compact("10", b"3709411f42\n", "0").status.success());
    assert_eq!(fs::read(root.join("deleted")).unwrap(), b"7\tA\x1fB");
    assert!(!preview.exists());
    fs::write(&preview, b"keep").unwrap();
    assert!(!run("11", "1").status.success());
    assert!(preview.exists());
    assert!(run("11", "0").status.success());
    assert!(!preview.exists());
    mock(
        "cliphist",
        "echo 'opening db: please store something first' >&2; exit 1",
    );
    let first_use = Command::new(env!("CARGO_BIN_EXE_minimal-native"))
        .arg("clipboard-mode")
        .env_clear()
        .env("HOME", &root)
        .env("PATH", &root)
        .env("MINIMAL_CLIPBOARD_PANEL", "1")
        .output()
        .unwrap();
    assert!(first_use.status.success());
    assert_eq!(first_use.stdout, b"{\"rows\":[]}\n");
    fs::remove_dir_all(root).unwrap();
}

#[test]
fn panel_defers_image_decoding_and_validates_preview_ids() {
    let root = std::env::temp_dir().join(format!("minimal-preview-test-{}", std::process::id()));
    fs::create_dir(&root).unwrap();
    let mock = root.join("cliphist");
    fs::write(
        &mock,
        r#"#!/bin/sh
case "$1" in
    list) printf '3\t[[ binary data 449 KiB png 1280x720 ]]\n' ;;
    decode) echo "$2" >> "$HOME/request"; exit 1 ;;
esac
"#,
    )
    .unwrap();
    fs::set_permissions(&mock, fs::Permissions::from_mode(0o700)).unwrap();
    let run = |args: &[&str]| {
        Command::new(env!("CARGO_BIN_EXE_minimal-native"))
            .args(args)
            .env_clear()
            .env("HOME", &root)
            .env("PATH", &root)
            .env("XDG_CACHE_HOME", &root)
            .env("MINIMAL_CLIPBOARD_PANEL", "1")
            .output()
            .unwrap()
    };
    let panel = run(&["clipboard-mode"]);
    let data: serde_json::Value = serde_json::from_slice(&panel.stdout).unwrap();
    assert_eq!(data["rows"][0]["previewable"], true);
    assert!(!run(&["clipboard-previews", "../bad"]).status.success());
    assert!(!root.join("request").exists());
    assert!(run(&["clipboard-previews", "3"]).status.success());
    assert_eq!(fs::read(root.join("request")).unwrap(), b"3\n");
    fs::remove_dir_all(root).unwrap();
}
