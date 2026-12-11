//! Blur saver: turn Hyprland's blur off on battery and back on with AC power.
//!
//! Replaces scripts/blur-saver.sh. Calls hyprctl to toggle blur at runtime
//! (config files are never touched) and uses a marker file tied to the
//! current Hyprland instance signature to remember that the blur being off
//! was our doing — blur that was already off is never switched back on.

use std::fs;
use std::path::Path;
use std::process::Command;

const MARKER_NAME: &str = "minimal-blur-saver";

/// Run a hyprctl command, returning the trimmed stdout.
fn hyprctl(args: &[&str]) -> Option<String> {
    let output = Command::new("hyprctl").args(args).output().ok()?;
    if !output.status.success() {
        return None;
    }
    Some(String::from_utf8_lossy(&output.stdout).trim().to_string())
}

/// Set Hyprland's blur enabled state via `hyprctl eval`, and toggle the
/// `minimal_unblurred_opaque` window rule so translucent windows don't
/// show text from behind them while blur is off.
fn set_blur(enabled: bool) -> bool {
    let blur_val = if enabled { "true" } else { "false" };
    let eval = format!(
        "hl.config({{ decoration = {{ blur = {{ enabled = {blur_val} }} }} }})"
    );
    match hyprctl(&["eval", &eval]) {
        Some(out) if out == "ok" => {}
        _ => return false,
    }
    let opaque = if enabled { "false" } else { "true" };
    let rule = format!(
        "hl.window_rule({{ name = \"minimal_unblurred_opaque\", enabled = {opaque} }})"
    );
    // The rule toggle is best-effort: a failure here doesn't undo the blur change.
    let _ = hyprctl(&["eval", &rule]);
    true
}

/// Check whether blur is currently enabled.
fn blur_enabled() -> Option<bool> {
    let raw = hyprctl(&["-j", "getoption", "decoration:blur:enabled"])?;
    // hyprctl returns {"int": 1} or {"bool": true} depending on version.
    if let Ok(parsed) = serde_json::from_str::<serde_json::Value>(&raw) {
        if let Some(v) = parsed.get("int").and_then(|v| v.as_i64()) {
            return Some(v != 0);
        }
        if let Some(v) = parsed.get("bool").and_then(|v| v.as_bool()) {
            return Some(v);
        }
    }
    None
}

fn marker_path() -> Option<std::path::PathBuf> {
    let runtime = std::env::var("XDG_RUNTIME_DIR").ok()?;
    if !Path::new(&runtime).is_dir() {
        return None;
    }
    Some(Path::new(&runtime).join(MARKER_NAME))
}

/// `minimal-native blur on|off|status`
pub fn blur(mode: &str) -> Result<(), String> {
    match mode {
        "on" | "off" | "status" => {}
        _ => return Err("usage: minimal-native blur on|off|status".into()),
    }

    if mode == "status" {
        // Print "1" when blur is on, "0" when off, nothing on failure.
        match blur_enabled() {
            Some(true) => println!("1"),
            Some(false) => println!("0"),
            None => {}
        }
        return Ok(());
    }

    let signature = std::env::var("HYPRLAND_INSTANCE_SIGNATURE").unwrap_or_default();
    if signature.is_empty() {
        return Ok(());
    }
    let marker = match marker_path() {
        Some(m) => m,
        None => return Ok(()),
    };

    if mode == "off" {
        // Only turn blur off if it is currently on.
        match blur_enabled() {
            Some(true) => {}
            // Already off — not our doing unless the marker exists.
            _ => return Ok(()),
        }
        if set_blur(false) {
            let _ = fs::write(&marker, format!("{signature}\n"));
        }
    } else {
        // Only restore blur if we turned it off in this Hyprland instance.
        match fs::read_to_string(&marker) {
            Ok(existing) if existing.trim() == signature => {}
            Ok(_) | Err(_) => {
                // Stale marker (different instance) or missing — nothing to restore.
                let _ = fs::remove_file(&marker);
                return Ok(());
            }
        }
        if set_blur(true) {
            let _ = fs::remove_file(&marker);
        }
    }
    Ok(())
}
