use crate::{config::*, palette, transaction::FileTransaction, wallpaper};
use std::path::PathBuf;

/// Palette entry points. All rendering lives in `palette.rs` so every consumer
/// (Quickshell, Hyprland, foot, rofi, the picker) sees one atomically written
/// source of truth.
pub fn refresh() -> Result {
    let current = wallpaper::current();
    if current.is_empty() {
        return Err(error("No wallpaper selected yet"));
    }
    let mut tx = FileTransaction::new(&state())?;
    palette::regenerate_wallpaper(&mut tx, &PathBuf::from(current))?;
    wallpaper::publish_files(&mut tx)?;
    reload_hyprland();
    println!("PALETTE=updated");
    Ok(())
}

pub fn from_color(color: &str) -> Result {
    let scheme = current_scheme();
    let mode = palette::preferred_mode();
    let mut tx = FileTransaction::new(&state())?;
    palette::write_palette(&mut tx, color, &scheme, &mode)?;
    wallpaper::publish_files(&mut tx)?;
    reload_hyprland();
    println!("PALETTE=updated");
    Ok(())
}

pub const DEFAULT_SCHEME: &str = "scheme-content";

pub fn current_scheme() -> String {
    let path = xdg("XDG_CONFIG_HOME", ".config").join("minimal/settings.json");
    std::fs::read_to_string(path)
        .map(|raw| scheme_from_settings(&raw))
        .unwrap_or_else(|_| DEFAULT_SCHEME.into())
}

/// The palette scheme stored in `settings.json`. Accepts both the current
/// section map and the legacy `{ "version", "settings": { ... } }` wrapper
/// (see `core/SettingsStore.qml`). Unknown shapes use the default scheme.
pub fn scheme_from_settings(raw: &str) -> String {
    let value = match serde_json::from_str::<serde_json::Value>(raw) {
        Ok(v) => v,
        _ => {
        return DEFAULT_SCHEME.into();
        }
    };
    let sections = if value["settings"].is_object() {
        &value["settings"]
    } else {
        &value
    };
    sections["wallpaper"]["scheme"]
        .as_str()
        .filter(|name| name.starts_with("scheme-") && name.len() <= 64)
        .unwrap_or(DEFAULT_SCHEME)
        .to_string()
}

pub fn reload_hyprland() {
    if exists("hyprctl") {
        let _ = run("hyprctl", &["reload"]);
    }
}
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scheme_is_read_from_current_and_legacy_settings() {
        assert_eq!(
            scheme_from_settings(r#"{"wallpaper":{"scheme":"scheme-vibrant"}}"#),
            "scheme-vibrant"
        );
        assert_eq!(
            scheme_from_settings(
                r#"{"version":1,"settings":{"wallpaper":{"scheme":"scheme-monochrome"}}}"#
            ),
            "scheme-monochrome"
        );
    }

    #[test]
    fn invalid_settings_use_the_default_scheme() {
        assert_eq!(scheme_from_settings("{ broken"), DEFAULT_SCHEME);
        assert_eq!(scheme_from_settings("{}"), DEFAULT_SCHEME);
        assert_eq!(
            scheme_from_settings(r#"{"wallpaper":{"scheme":42}}"#),
            DEFAULT_SCHEME
        );
        assert_eq!(
            scheme_from_settings(r#"{"wallpaper":{"scheme":"../../etc"}}"#),
            DEFAULT_SCHEME
        );
    }
}
