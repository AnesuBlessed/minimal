use crate::config::*;
use std::collections::HashSet;
use std::env;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

// Square canvas the thumbnail is centred in. Rofi scales the icon down to the
// element-icon size, so a 2x-ish source keeps it crisp on a normal row.
const THUMB_EDGE: u32 = 96;

/// Rofi shows ~10 rows, so generating icons for the entire history is pure
/// latency: the mode cannot return its list until every entry has been
/// decoded, and a 2881×2401 JPEG costs ~150 ms. Cap the work at the newest
/// entries; rows further down simply render without a thumbnail.
const MAX_THUMBS: usize = 24;

/// Rofi's script protocol uses NUL and 0x1f as separators; newlines end a
/// row. Replace every control character so clipboard text cannot inject
/// rows or row options.
fn sanitize(value: &str) -> String {
    value
        .chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect()
}

fn entry(value: &str, info: &str, icon: Option<&Path>, disabled: bool) {
    let safe = sanitize(value);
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
        Err(err) if err.kind() == std::io::ErrorKind::BrokenPipe => std::process::exit(0),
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
        let body = text.strip_prefix("[[ binary data ")?.strip_suffix(" ]]")?;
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
        format!("Image · {}×{} · {}", self.width, self.height, self.size)
    }
}

/// Longest text preview in the "copied" notification.
const PREVIEW_CHARS: usize = 60;

/// The notification body for a copied history row's preview text.
/// Notification cards render plain text, so nothing needs escaping.
fn copy_message(preview: &str) -> String {
    if let Some(summary) = ImageSummary::parse(preview) {
        return format!("Copied {}", summary.label());
    }
    let flat = preview.split_whitespace().collect::<Vec<_>>().join(" ");
    let mut short: String = flat.chars().take(PREVIEW_CHARS).collect();
    if flat.chars().count() > PREVIEW_CHARS {
        short.push('…');
    }
    format!("Copied “{short}”")
}

/// Confirms a copy from the clipboard history with a desktop notification,
/// so it shows as an Island card and stays in the notification history.
/// `row` is the raw cliphist row (`id<TAB>preview`). Images carry their
/// thumbnail as the notification icon.
fn notify_copied(row: &[u8]) {
    let row = String::from_utf8_lossy(row).into_owned();
    let (id, preview) = row.split_once('\t').unwrap_or(("", row.as_str()));
    let (id, preview) = (id.trim(), preview.trim());
    let mut command = Command::new("notify-send");
    // A copy is something you just did: the card confirms it silently.
    command.args([
        "-a",
        "Minimal",
        "-t",
        "2500",
        "-h",
        "boolean:suppress-sound:true",
    ]);
    if ImageSummary::parse(preview).is_some() && id.chars().all(|c| c.is_ascii_digit()) {
        if let Some(icon) = thumb_dir().and_then(|dir| ensure_thumbnail(id, &dir, Instant::now())) {
            command.arg("-i").arg(icon);
        }
    }
    command.arg("Clipboard").arg(copy_message(preview));
    let _ = command
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn();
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
fn ensure_thumbnail(id: &str, dir: &Path, started: Instant) -> Option<PathBuf> {
    let path = dir.join(format!("{id}.png"));
    if path.is_file() {
        return Some(path);
    }
    // Keep cache hits available throughout the list. A slow decode may
    // finish past the budget, but defer further misses until the next open.
    if started.elapsed() >= Duration::from_millis(45) {
        return None;
    }
    let decoded = Command::new("cliphist")
        .args(["decode", id])
        .output()
        .ok()?;
    if !decoded.status.success() || decoded.stdout.is_empty() {
        return None;
    }
    let image = image::load_from_memory(&decoded.stdout).ok()?;
    let fitted = image.thumbnail(THUMB_EDGE, THUMB_EDGE).to_rgba8();
    let mut canvas = image::RgbaImage::new(THUMB_EDGE, THUMB_EDGE);
    let x = (THUMB_EDGE - fitted.width()) / 2;
    let y = (THUMB_EDGE - fitted.height()) / 2;
    image::imageops::overlay(&mut canvas, &fitted, x as i64, y as i64);
    // Write then rename so a concurrent render never reads a partial PNG.
    let tmp = path.with_extension("tmp");
    canvas
        .save_with_format(&tmp, image::ImageFormat::Png)
        .ok()?;
    std::fs::rename(&tmp, &path).ok()?;
    Some(path)
}

/// Drop thumbnails whose entries are no longer in the history, plus any
/// temporary file left behind by an interrupted render.
fn prune_thumbnails(dir: &Path, keep: &HashSet<String>) {
    let entries = match std::fs::read_dir(dir) {
        Ok(v) => v,
        _ => return,
    };
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        let stale = match name.strip_suffix(".png") {
            Some(id) => !keep.contains(id),
            None => name.ends_with(".tmp"),
        };
        if stale {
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

    // Action 11: Ctrl+Shift+Delete (or the broom button) -> wipe immediately.
    // cliphist may reuse entry ids after a wipe, so drop every cached
    // thumbnail too; otherwise a new image could show an old picture.
    if action == "11" {
        let _ = Command::new("cliphist").arg("wipe").status();
        if let Some(dir) = thumb_dir() {
            prune_thumbnails(&dir, &HashSet::new());
        }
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
                if wl.wait().is_ok_and(|status| status.success()) {
                    notify_copied(&raw);
                }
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
            let started = Instant::now();
            for row in o.stdout.split(|c| *c == b'\n').filter(|r| !r.is_empty()) {
                if let Some(tab) = row.iter().position(|c| *c == b'\t') {
                    let id = String::from_utf8_lossy(&row[..tab]).trim().to_string();
                    let display_text = String::from_utf8_lossy(&row[tab + 1..]).trim().to_string();
                    let raw_hex = hex::encode(row);

                    let mut label = display_text.clone();
                    let mut icon = None;
                    if let Some(summary) = ImageSummary::parse(&display_text) {
                        label = summary.label();
                        if id.chars().all(|c| c.is_ascii_digit()) && keep.len() < MAX_THUMBS {
                            keep.insert(id.clone());
                            icon = thumb_dir
                                .as_deref()
                                .and_then(|dir| ensure_thumbnail(&id, dir, started));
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
        data.iter().map(|b| format!("{b:02x}")).collect()
    }

    /// Decode lowercase or uppercase hex. Works on bytes, so non-ASCII input
    /// is rejected instead of panicking on a character boundary.
    pub fn decode(s: &str) -> Result<Vec<u8>, ()> {
        fn nibble(byte: u8) -> Result<u8, ()> {
            match byte {
                b'0'..=b'9' => Ok(byte - b'0'),
                b'a'..=b'f' => Ok(byte - b'a' + 10),
                b'A'..=b'F' => Ok(byte - b'A' + 10),
                _ => Err(()),
            }
        }
        let bytes = s.as_bytes();
        let (pairs, rest) = bytes.as_chunks::<2>();
        if !rest.is_empty() {
            return Err(());
        }
        pairs
            .iter()
            .map(|pair| Ok((nibble(pair[0])? << 4) | nibble(pair[1])?))
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hex_round_trips_and_rejects_bad_input() {
        let data = b"12\tHello \xc3\xa9 \x00\xff";
        assert_eq!(hex::decode(&hex::encode(data)).unwrap(), data.to_vec());
        assert_eq!(hex::decode("ABcd").unwrap(), vec![0xab, 0xcd]);
        assert!(hex::decode("abc").is_err());
        assert!(hex::decode("zz").is_err());
        // Multi-byte characters must not panic on a char boundary.
        assert!(hex::decode("é0").is_err());
        assert!(hex::decode("0é").is_err());
        assert_eq!(hex::decode("").unwrap(), Vec::<u8>::new());
    }

    #[test]
    fn image_summary_parses_cliphist_preview() {
        let summary = ImageSummary::parse("[[ binary data 449 KiB png 1280x720 ]]").unwrap();
        assert_eq!((summary.width, summary.height), (1280, 720));
        assert_eq!(summary.label(), "Image · 1280×720 · 449 KiB");
        assert!(ImageSummary::parse("plain text").is_none());
        assert!(ImageSummary::parse("[[ binary data 449 KiB png ]]").is_none());
        assert!(ImageSummary::parse("[[ binary data 449 KiB png 1280 ]]").is_none());
        assert!(ImageSummary::parse("[[ binary data 449 KiB png axb ]]").is_none());
    }

    #[test]
    fn copy_message_previews_text_and_images() {
        assert_eq!(copy_message("hello\n  world"), "Copied “hello world”");
        let long = "x".repeat(PREVIEW_CHARS + 5);
        let expected = format!("Copied “{}…”", "x".repeat(PREVIEW_CHARS));
        assert_eq!(copy_message(&long), expected);
        assert_eq!(
            copy_message("[[ binary data 449 KiB png 1280x720 ]]"),
            "Copied Image · 1280×720 · 449 KiB"
        );
    }

    #[test]
    fn row_text_replaces_control_characters() {
        assert_eq!(sanitize("a\0b\x1fc\nd"), "a b c d");
        assert_eq!(sanitize("plain é"), "plain é");
    }

    #[test]
    fn expired_budget_still_returns_cached_icons() {
        let dir = std::env::temp_dir().join(format!("minimal-budget-{}", std::process::id()));
        std::fs::create_dir(&dir).unwrap();
        let cached = dir.join("1.png");
        std::fs::write(&cached, []).unwrap();
        let started = Instant::now() - Duration::from_secs(1);
        assert_eq!(ensure_thumbnail("2", &dir, started), None);
        assert_eq!(ensure_thumbnail("1", &dir, started), Some(cached));
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn prune_keeps_only_live_thumbnails() {
        let dir = std::env::temp_dir().join(format!("minimal-clip-prune-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        for name in ["1.png", "2.png", "3.tmp", "notes.txt"] {
            std::fs::write(dir.join(name), b"x").unwrap();
        }
        let keep: HashSet<String> = ["2".to_string()].into_iter().collect();
        prune_thumbnails(&dir, &keep);
        let mut left: Vec<String> = std::fs::read_dir(&dir)
            .unwrap()
            .flatten()
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        left.sort();
        assert_eq!(left, vec!["2.png", "notes.txt"]);
        std::fs::remove_dir_all(dir).unwrap();
    }
}
