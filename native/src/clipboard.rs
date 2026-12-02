use crate::config::*;
use image::imageops::FilterType;
use std::collections::HashSet;
use std::env;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

// Square canvas the thumbnail is centred in. Rofi scales the icon down to the
// element-icon size, so a 2x-ish source keeps it crisp on a normal row.
const THUMB_EDGE: u32 = 96;

/// Rofi shows ~10 rows, so generating icons for the entire history is pure
/// latency: the mode cannot return its list until every entry has been
/// decoded, and a 2881×2401 JPEG costs ~150 ms. Cap the work at the newest
/// entries; rows further down simply render without a thumbnail.
const MAX_THUMBS: usize = 24;

fn entry(value: &str, info: &str, icon: Option<&Path>, disabled: bool) {
    let safe: String = value
        .chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect();
    let mut meta = String::new();
    if let Some(path) = icon {
        meta.push_str(&format!("\0icon\x1f{}", path.display()));
    }
    meta.push_str(&format!("\0info\x1f{info}"));
    if disabled {
        meta.push_str("\0nonselectable\x1ftrue\0permanent\x1ftrue");
    }
    out(&format!("{safe}{meta}\n"));
}

fn header(key: &str, value: &str) {
    out(&format!("\0{key}\x1f{value}\n"));
}

/// Rofi owns our stdout pipe and closes it the moment the user picks an entry
/// or hits Escape. A plain `println!` turns that normal hangup into
/// `failed printing to stdout: Broken pipe` plus a panic backtrace on stderr,
/// so writes are routed through here and a closed pipe just ends the process.
fn out(line: &str) {
    use std::io::Write;
    match std::io::stdout().write_all(line.as_bytes()) {
        Ok(()) => {}
        Err(err) if err.kind() == std::io::ErrorKind::BrokenPipe => {
            std::process::exit(0)
        }
        Err(_) => std::process::exit(0),
    }
}

/// `[[ binary data 449 KiB png 1280x720 ]]` -> the parts worth showing.
struct ImageSummary {
    size: String,
    width: u32,
    height: u32,
}

impl ImageSummary {
    fn parse(text: &str) -> Option<Self> {
        let body = text
            .strip_prefix("[[ binary data ")?
            .strip_suffix(" ]]")?;
        let parts: Vec<&str> = body.split_whitespace().collect();
        if parts.len() != 4 {
            return None;
        }
        let dimensions: Vec<&str> = parts[3].split('x').collect();
        if dimensions.len() != 2 {
            return None;
        }
        Some(Self {
            size: format!("{} {}", parts[0], parts[1]),
            width: dimensions[0].parse().ok()?,
            height: dimensions[1].parse().ok()?,
        })
    }

    // Dimensions first: that is what people scan for. Keep the row short so
    // the size is not elided next to the thumbnail and delete button.
    fn label(&self) -> String {
        format!(
            "Image · {}×{} · {}",
            self.width, self.height, self.size
        )
    }
}

fn thumb_dir() -> Option<PathBuf> {
    // Persistent, not $XDG_RUNTIME_DIR: the cache used to live under the
    // runtime dir, so every login threw it away and the first clipboard open
    // after login re-decoded every image entry (a 2881×2401 JPEG costs ~150 ms
    // to decode, and the whole set is decoded before rofi can show the list).
    // The ids are pruned to the live cliphist history on every run, so the
    // directory stays bounded.
    let dir = crate::config::cache().join("clipboard-thumbs");
    std::fs::create_dir_all(&dir).ok()?;
    Some(dir)
}

/// Decode a cliphist image entry once and cache a square, aspect-fitted PNG.
/// Rofi re-runs the mode on every keystroke, so the cache is what makes image
/// rows affordable.
fn ensure_thumbnail(id: &str, dir: &Path) -> Option<PathBuf> {
    let path = dir.join(format!("{id}.png"));
    if path.is_file() {
        return Some(path);
    }
    let decoded = Command::new("cliphist")
        .args(["decode", id])
        .output()
        .ok()?;
    if !decoded.status.success() || decoded.stdout.is_empty() {
        return None;
    }
    let image = image::load_from_memory(&decoded.stdout).ok()?;
    let fitted = image.resize(THUMB_EDGE, THUMB_EDGE, FilterType::Triangle).to_rgba8();
    let mut canvas = image::RgbaImage::new(THUMB_EDGE, THUMB_EDGE);
    let x = (THUMB_EDGE - fitted.width()) / 2;
    let y = (THUMB_EDGE - fitted.height()) / 2;
    image::imageops::overlay(&mut canvas, &fitted, x as i64, y as i64);
    // Write then rename so a concurrent render never reads a partial PNG.
    let tmp = path.with_extension("tmp");
    canvas.save_with_format(&tmp, image::ImageFormat::Png).ok()?;
    std::fs::rename(&tmp, &path).ok()?;
    Some(path)
}

/// Drop thumbnails whose entries are no longer in the history.
fn prune_thumbnails(dir: &Path, keep: &HashSet<String>) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        let Some(id) = name.strip_suffix(".png") else {
            continue;
        };
        if !keep.contains(id) {
            let _ = std::fs::remove_file(entry.path());
        }
    }
}

pub fn clipboard_mode() -> Result {
    let get = |name| env::var(name).unwrap_or_default();
    let action = get("ROFI_RETV");
    let info = get("ROFI_INFO");

    header("no-custom", "true");
    header("use-hot-keys", "true");
    header("keep-selection", "true");

    // Action 11: Ctrl+Shift+Delete (or the broom button) -> wipe immediately
    if action == "11" {
        let _ = Command::new("cliphist").arg("wipe").status();
        std::process::exit(0);
    }

    // Action 1: user selected an item -> decode and copy to the clipboard
    if action == "1" && !info.is_empty() {
        if let Ok(raw) = hex::decode(&info) {
            let mut child = Command::new("cliphist")
                .arg("decode")
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .spawn()?;
            if let Some(mut stdin) = child.stdin.take() {
                stdin.write_all(&raw)?;
            }
            if let Ok(output) = child.wait_with_output() {
                let mut wl = Command::new("wl-copy").stdin(Stdio::piped()).spawn()?;
                if let Some(mut stdin) = wl.stdin.take() {
                    stdin.write_all(&output.stdout)?;
                }
                let _ = wl.wait();
            }
        }
        std::process::exit(0);
    }

    // Action 10: Shift+Delete -> delete a single entry
    if action == "10" && !info.is_empty() {
        if let Ok(raw) = hex::decode(&info) {
            let mut child = Command::new("cliphist")
                .arg("delete")
                .stdin(Stdio::piped())
                .spawn()?;
            if let Some(mut stdin) = child.stdin.take() {
                stdin.write_all(&raw)?;
            }
            let _ = child.wait();
        }
    }

    // Render clipboard history
    header("prompt", "Clipboard");
    header("data", "history");

    let thumb_dir = thumb_dir();
    let mut keep: HashSet<String> = HashSet::new();

    if let Ok(o) = Command::new("cliphist").arg("list").output() {
        if o.stdout.is_empty() {
            entry("Clipboard is empty", "", None, true);
        } else {
            for row in o.stdout.split(|c| *c == b'\n').filter(|r| !r.is_empty()) {
                if let Some(tab) = row.iter().position(|c| *c == b'\t') {
                    let id = String::from_utf8_lossy(&row[..tab]).trim().to_string();
                    let display_text = String::from_utf8_lossy(&row[tab + 1..]).trim().to_string();
                    let raw_hex = hex::encode(row);

                    let mut label = display_text.clone();
                    let mut icon = None;
                    if let Some(summary) = ImageSummary::parse(&display_text) {
                        label = summary.label();
                        if id.chars().all(|c| c.is_ascii_digit())
                            && keep.len() < MAX_THUMBS {
                            keep.insert(id.clone());
                            icon = thumb_dir
                                .as_deref()
                                .and_then(|dir| ensure_thumbnail(&id, dir));
                        }
                    }
                    entry(&label, &raw_hex, icon.as_deref(), false);
                }
            }
        }
    }

    if let Some(dir) = thumb_dir.as_deref() {
        prune_thumbnails(dir, &keep);
    }

    Ok(())
}

// Simple hex encoder/decoder avoiding heavy base64 dependency
mod hex {
    pub fn encode(data: &[u8]) -> String {
        data.iter().map(|b| format!("{:02x}", b)).collect()
    }

    pub fn decode(s: &str) -> Result<Vec<u8>, ()> {
        if s.len() % 2 != 0 {
            return Err(());
        }
        (0..s.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&s[i..i + 2], 16).map_err(|_| ()))
            .collect()
    }
}
