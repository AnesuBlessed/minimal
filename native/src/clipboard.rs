use crate::config::*;
use std::borrow::Cow;
use std::collections::HashSet;
use std::env;
use std::io::{self, BufWriter, Write};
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
fn sanitize(value: &str) -> Cow<'_, str> {
    if value.chars().any(char::is_control) {
        Cow::Owned(value.replace(char::is_control, " "))
    } else {
        Cow::Borrowed(value)
    }
}

fn entry(
    out: &mut impl Write,
    value: &str,
    info: &str,
    icon: Option<&Path>,
    disabled: bool,
) -> io::Result<()> {
    out.write_all(sanitize(value).as_bytes())?;
    if let Some(path) = icon {
        write!(out, "\0icon\x1f{}", path.display())?;
    }
    write!(out, "\0info\x1f{info}")?;
    if disabled {
        out.write_all(b"\0nonselectable\x1ftrue\0permanent\x1ftrue")?;
    }
    out.write_all(b"\n")
}

fn header(key: &str, value: &str) -> io::Result<()> {
    writeln!(io::stdout().lock(), "\0{key}\x1f{value}")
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

// wl-copy otherwise invokes an external MIME detector for every selection.
// Inspect decoded bytes, never the untrusted (and truncated) history label.
fn clipboard_mime(data: &[u8]) -> Option<&'static str> {
    match image::guess_format(data) {
        Ok(image::ImageFormat::Png) => return Some("image/png"),
        Ok(image::ImageFormat::Jpeg) => return Some("image/jpeg"),
        Ok(image::ImageFormat::WebP) => return Some("image/webp"),
        Ok(image::ImageFormat::Gif) => return Some("image/gif"),
        Ok(_) => return None,
        Err(_) => {}
    }
    let text = std::str::from_utf8(data).ok()?.trim_start();
    // Keep the system detector for file lists, markup and binary payloads.
    if text.starts_with(['<', '{'])
        || text.starts_with("file:")
        || text.starts_with("copy\nfile:")
        || text.starts_with("cut\nfile:")
        || data
            .iter()
            .any(|b| b.is_ascii_control() && !b.is_ascii_whitespace())
    {
        return None;
    }
    Some("text/plain;charset=utf-8")
}

fn control_clean(value: &str) -> String {
    // The shell control protocol is one line. Clipboard previews are already
    // flattened, but never let a control byte inject another command.
    value
        .chars()
        .map(|ch| if ch.is_control() { ' ' } else { ch })
        .collect()
}

/// Sends a shell-generated clipboard card over the already running shell's
/// control socket. This avoids forking notify-send (and locking libnotify's
/// shared library in) for every copy action. Returns false when the shell is
/// absent, stale, or not ours, so the caller can fall back to notify-send.
fn send_shell_notice_to(path: &Path, icon: &str, message: &str) -> bool {
    use std::os::unix::{
        fs::{FileTypeExt, MetadataExt},
        net::UnixStream,
    };
    let metadata = match std::fs::symlink_metadata(path) {
        Ok(metadata) => metadata,
        Err(_) => return false,
    };
    extern "C" {
        fn geteuid() -> u32;
    }
    // Never hand a clipboard preview to another user or a non-socket path.
    if !metadata.file_type().is_socket() || metadata.uid() != unsafe { geteuid() } {
        return false;
    }
    let mut stream = match UnixStream::connect(path) {
        Ok(stream) => stream,
        Err(_) => return false,
    };
    if stream
        .set_write_timeout(Some(Duration::from_millis(50)))
        .is_err()
    {
        return false;
    }
    let line = format!(
        "notify clipboard\t{}\t{}\n",
        control_clean(icon),
        control_clean(message)
    );
    stream.write_all(line.as_bytes()).is_ok()
}

fn shell_control_socket() -> Option<PathBuf> {
    let runtime = env::var_os("XDG_RUNTIME_DIR").filter(|value| !value.is_empty())?;
    Some(PathBuf::from(runtime).join("minimal-shell.sock"))
}

/// Confirms a copy from the clipboard history with a desktop notification,
/// so it shows as an Island card and stays in the notification history.
/// `row` is the raw cliphist row (`id<TAB>preview`). Use an image thumbnail
/// as the notification icon when it is already cached.
fn notify_copied(row: &[u8]) {
    let row = String::from_utf8_lossy(row).into_owned();
    let (id, preview) = row.split_once('\t').unwrap_or(("", row.as_str()));
    let (id, preview) = (id.trim(), preview.trim());
    let icon = if ImageSummary::parse(preview).is_some() && id.chars().all(|c| c.is_ascii_digit()) {
        // Never decode the original a second time just to decorate a toast.
        let path = cache().join("clipboard-thumbs").join(format!("{id}.png"));
        path.is_file().then_some(path)
    } else {
        None
    };
    let message = copy_message(preview);
    if let Some(socket) = shell_control_socket() {
        if send_shell_notice_to(
            &socket,
            icon.as_ref().map_or("", |path| path.to_str().unwrap_or("")),
            &message,
        ) {
            return;
        }
    }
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
    if let Some(icon) = icon {
        command.arg("-i").arg(icon);
    }
    command.arg("Clipboard").arg(message);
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
    use std::os::unix::fs::DirBuilderExt;
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&dir)
        .ok()?;
    if dir.is_symlink() {
        return None;
    }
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
    // An optional preview should not expand a compressed image into a
    // desktop-sized allocation. Copying the original still works unchanged.
    let mut reader = image::ImageReader::new(io::Cursor::new(&decoded.stdout))
        .with_guessed_format()
        .ok()?;
    let mut limits = image::Limits::default();
    limits.max_alloc = Some(64 * 1024 * 1024);
    reader.limits(limits);
    let image = reader.decode().ok()?;
    drop(decoded);
    let fitted = image.thumbnail(THUMB_EDGE, THUMB_EDGE).to_rgba8();
    let mut canvas = image::RgbaImage::new(THUMB_EDGE, THUMB_EDGE);
    let x = (THUMB_EDGE - fitted.width()) / 2;
    let y = (THUMB_EDGE - fitted.height()) / 2;
    image::imageops::overlay(&mut canvas, &fitted, x as i64, y as i64);
    // Unique temporary files let simultaneous Rofi views finish independently.
    let mut png = io::Cursor::new(Vec::new());
    canvas.write_to(&mut png, image::ImageFormat::Png).ok()?;
    atomic_runtime(&path, png.into_inner()).ok()?;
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
        let numeric = |id: &str| !id.is_empty() && id.bytes().all(|b| b.is_ascii_digit());
        let stale = match name.strip_suffix(".png") {
            Some(id) => numeric(id) && !keep.contains(id),
            None => name.strip_suffix(".tmp").is_some_and(numeric),
        };
        if stale {
            let _ = std::fs::remove_file(entry.path());
        }
    }
}

pub fn clipboard_mode() -> Result {
    // Escape closes Rofi's pipe before the helper can finish its reply.
    match run_mode() {
        Err(e)
            if e.downcast_ref::<io::Error>()
                .is_some_and(|e| e.kind() == io::ErrorKind::BrokenPipe) =>
        {
            Ok(())
        }
        other => other,
    }
}

// Publish searchable rows before doing any optional image decoding.
// Only cache hits are returned here. The panel requests misses as they scroll into view.
fn panel_rows(compact: bool) -> Result {
    let output = Command::new("cliphist").arg("list").output()?;
    if !output.status.success() {
        // cliphist has no database before the first copy on a fresh login.
        // Preserve actual errors (permissions, corruption, locks).
        if output.stdout.is_empty()
            && output.stderr.trim_ascii() == b"opening db: please store something first"
        {
            writeln!(io::stdout().lock(), "{{\"rows\":[]}}")?;
            return Ok(());
        }
        return Err(error("Clipboard history unavailable"));
    }
    // Build one response directly. Text rows can be reconstructed from
    // id + tab + text, so don't ship a second, hex-encoded copy of each.
    let mut rows = Vec::new();
    let mut images = Vec::new();
    let mut info = String::new();
    for row in output.stdout.split(|&c| c == b'\n') {
        let Some(tab) = row.iter().position(|&c| c == b'\t') else {
            continue;
        };
        let id = std::str::from_utf8(&row[..tab])?;
        if id.is_empty() || !id.bytes().all(|c| c.is_ascii_digit()) {
            continue;
        }
        let preview = String::from_utf8_lossy(&row[tab + 1..]);
        let text = preview.trim();
        let image = ImageSummary::parse(text);
        let previewable = image.is_some() && images.len() < MAX_THUMBS;
        if previewable {
            images.push(id);
        }
        let label = image
            .as_ref()
            .map_or_else(|| sanitize(text), |i| Cow::Owned(i.label()));
        let mut item = serde_json::json!({
            "id": id, "image": image.is_some(), "previewable": previewable, "text": label
        });
        if !compact || label.as_bytes() != &row[tab + 1..] {
            hex::encode_into(row, &mut info);
            item["info"] = serde_json::json!(info);
        }
        rows.push(item);
    }
    let mut out = BufWriter::new(io::stdout().lock());
    out.write_all(br#"{"rows":"#)?;
    serde_json::to_writer(&mut out, &rows)?;
    out.write_all(b"}\n")?;
    out.flush()?;
    if let Some(dir) = thumb_dir() {
        let mut icons = serde_json::Map::new();
        for id in &images {
            let path = dir.join(format!("{id}.png"));
            if path.is_file() {
                icons.insert(id.to_string(), serde_json::json!(path));
            }
        }
        prune_thumbnails(&dir, &images.into_iter().map(str::to_owned).collect());
        if !icons.is_empty() {
            writeln!(out, "{}", serde_json::json!({"icons": icons}))?;
        }
    }
    out.flush()?;
    Ok(())
}

// Bound each request to one viewport. A slow decode defers the remaining
// entries to a later batch rather than blocking copy or filter operations.
pub fn previews(ids: &[String]) -> Result {
    if ids.len() > 8
        || ids
            .iter()
            .any(|id| id.is_empty() || id.len() > 20 || !id.bytes().all(|b| b.is_ascii_digit()))
    {
        return Err(error("Invalid clipboard preview request"));
    }
    let mut icons = serde_json::Map::new();
    if let Some(dir) = thumb_dir() {
        let started = Instant::now();
        for id in ids {
            if started.elapsed() >= Duration::from_millis(45) {
                break;
            }
            let value = ensure_thumbnail(id, &dir, started);
            icons.insert(id.clone(), serde_json::json!(value));
        }
    }
    writeln!(
        io::stdout().lock(),
        "{}",
        serde_json::json!({"icons": icons})
    )?;
    Ok(())
}

// Rofi always sends hex. The panel can also return a plain row over
// stdin when the displayed text exactly matches the cliphist preview.
fn selected_row(panel: bool) -> Result<(String, Vec<u8>)> {
    let mut info = String::new();
    if panel {
        io::stdin().read_line(&mut info)?;
    } else {
        info = env::var("ROFI_INFO").unwrap_or_default();
    }
    let info = info.trim_end_matches(['\r', '\n']);
    let raw = if panel && info.contains('\t') {
        info.as_bytes().to_vec()
    } else {
        hex::decode(info).map_err(|_| error("Invalid clipboard selection"))?
    };
    let tab = raw
        .iter()
        .position(|&b| b == b'\t')
        .ok_or_else(|| error("Missing clipboard id"))?;
    if tab == 0 || !raw[..tab].iter().all(u8::is_ascii_digit) {
        return Err(error("Invalid clipboard id"));
    }
    Ok((std::str::from_utf8(&raw[..tab])?.to_owned(), raw))
}

fn run_mode() -> Result {
    let get = |name| env::var(name).unwrap_or_default();
    let action = get("ROFI_RETV");
    let panel = get("MINIMAL_CLIPBOARD_PANEL") == "1";
    if panel && action.is_empty() {
        return panel_rows(get("MINIMAL_CLIPBOARD_COMPACT") == "1");
    }

    if !panel {
        header("no-custom", "true")?;
        header("use-hot-keys", "true")?;
        header("keep-selection", "true")?;
    }

    // Action 11: Ctrl+Shift+Delete (or the broom button) -> wipe immediately.
    // cliphist may reuse entry ids after a wipe, so drop every cached
    // thumbnail too; otherwise a new image could show an old picture.
    if action == "11" {
        if !Command::new("cliphist").arg("wipe").status()?.success() {
            return Err(error("Could not clear clipboard history"));
        }
        if let Some(dir) = thumb_dir() {
            prune_thumbnails(&dir, &HashSet::new());
        }
        return Ok(());
    }

    if matches!(action.as_str(), "1" | "10") {
        let (id, raw) = selected_row(panel)?;
        if action == "1" {
            let mut child = Command::new("cliphist")
                .arg("decode")
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .spawn()?;
            if let Some(mut stdin) = child.stdin.take() {
                stdin.write_all(&raw)?;
            }
            let output = child.wait_with_output()?;
            if !output.status.success() || output.stdout.is_empty() {
                return Err(error("Clipboard entry is no longer available"));
            }
            let mut copy = Command::new("wl-copy");
            if let Some(mime) = clipboard_mime(&output.stdout) {
                copy.args(["--type", mime]);
            }
            let mut wl = copy.stdin(Stdio::piped()).spawn()?;
            if let Some(mut stdin) = wl.stdin.take() {
                stdin.write_all(&output.stdout)?;
            }
            if !wl.wait()?.success() {
                return Err(error("Could not copy clipboard entry"));
            }
            notify_copied(&raw);
            return Ok(());
        } else {
            let mut child = Command::new("cliphist")
                .arg("delete")
                .stdin(Stdio::piped())
                .spawn()?;
            if let Some(mut stdin) = child.stdin.take() {
                stdin.write_all(&raw)?;
            }
            if !child.wait()?.success() {
                return Err(error("Could not delete clipboard entry"));
            }
            if let Some(dir) = thumb_dir() {
                let _ = std::fs::remove_file(dir.join(format!("{id}.png")));
            }
        }
    }

    if panel {
        return Ok(());
    }
    header("prompt", "Clipboard")?;
    header("data", "history")?;
    let mut out = BufWriter::new(io::stdout().lock());
    let output = match Command::new("cliphist").arg("list").output() {
        Ok(output) if output.status.success() => output,
        _ => {
            // A failed or partial list cannot tell us which icons are stale.
            entry(&mut out, "Clipboard history unavailable", "", None, true)?;
            out.flush()?;
            return Ok(());
        }
    };
    let dir = thumb_dir();
    let mut keep = HashSet::new();
    let started = Instant::now();
    let mut info = String::new();
    let mut empty = true;
    for row in output.stdout.split(|&c| c == b'\n') {
        let Some(tab) = row.iter().position(|&c| c == b'\t') else {
            continue;
        };
        let preview = String::from_utf8_lossy(&row[tab + 1..]);
        let text = preview.trim();
        // Keep the raw bytes in Rofi's info field, even for invalid UTF-8.
        hex::encode_into(row, &mut info);
        if let Some(summary) = ImageSummary::parse(text) {
            let id = row[..tab].trim_ascii();
            let icon =
                if keep.len() < MAX_THUMBS && !id.is_empty() && id.iter().all(u8::is_ascii_digit) {
                    let id = std::str::from_utf8(id)?;
                    keep.insert(id.to_string());
                    dir.as_deref()
                        .and_then(|dir| ensure_thumbnail(id, dir, started))
                } else {
                    None
                };
            entry(&mut out, &summary.label(), &info, icon.as_deref(), false)?;
        } else {
            entry(&mut out, text, &info, None, false)?;
        }
        empty = false;
    }
    if empty {
        entry(&mut out, "Clipboard is empty", "", None, true)?;
    }
    out.flush()?;
    if let Some(dir) = dir.as_deref() {
        prune_thumbnails(dir, &keep);
    }

    Ok(())
}

// Simple hex encoder/decoder avoiding heavy base64 dependency
mod hex {
    // Reuse one allocation per list instead of formatting a String per byte.
    pub fn encode_into(data: &[u8], out: &mut String) {
        const HEX: &[u8; 16] = b"0123456789abcdef";
        out.clear();
        out.reserve(data.len() * 2);
        for &byte in data {
            out.push(HEX[(byte >> 4) as usize] as char);
            out.push(HEX[(byte & 15) as usize] as char);
        }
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
        let mut encoded = String::new();
        hex::encode_into(data, &mut encoded);
        assert_eq!(hex::decode(&encoded).unwrap(), data.to_vec());
        hex::encode_into(&[0, 0xab, 0xff], &mut encoded);
        assert_eq!(encoded, "00abff");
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
    fn fast_mime_uses_bytes_and_defers_ambiguous_formats() {
        assert_eq!(
            clipboard_mime("héllo\nworld".as_bytes()),
            Some("text/plain;charset=utf-8")
        );
        assert_eq!(clipboard_mime(b"\x89PNG\r\n\x1a\n"), Some("image/png"));
        assert_eq!(clipboard_mime(b"\xff\xd8\xff\xe0"), Some("image/jpeg"));
        for data in [
            b"hello\0".as_slice(),
            b"\xff",
            b"<svg/>",
            b"file:///tmp/item",
            b"copy\nfile:///tmp/item",
        ] {
            assert_eq!(clipboard_mime(data), None);
        }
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
    fn shell_notice_uses_control_socket_and_sanitizes_lines() {
        use std::io::Read;
        use std::os::unix::net::UnixListener;
        let dir = std::env::temp_dir().join(format!("minimal-notice-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir(&dir).unwrap();
        let socket = dir.join("minimal-shell.sock");
        let listener = UnixListener::bind(&socket).unwrap();
        let server = std::thread::spawn(move || {
            let (mut conn, _) = listener.accept().unwrap();
            let mut body = String::new();
            conn.read_to_string(&mut body).unwrap();
            body
        });
        assert!(send_shell_notice_to(
            &socket,
            "/tmp/icon.png",
            "Copied\n“text”"
        ));
        let received = server.join().unwrap();
        assert_eq!(received, "notify clipboard\t/tmp/icon.png\tCopied “text”\n");
        assert!(!send_shell_notice_to(&dir.join("missing.sock"), "", "x"));
        std::fs::remove_dir_all(&dir).unwrap();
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
        for name in ["1.png", "2.png", "3.tmp", "notes.txt", "other.png"] {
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
        assert_eq!(left, vec!["2.png", "notes.txt", "other.png"]);
        std::fs::remove_dir_all(dir).unwrap();
    }
}
