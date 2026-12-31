use crate::{
    config::*,
    palette, thumbs,
    transaction::{self, FileTransaction},
    wallpaper_align::{self, Alignment, MonitorGeometry},
};
use std::{
    collections::HashSet,
    io::{self, Write},
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    thread,
    time::Duration,
};

/// Names of the outputs Hyprland currently has enabled. A newly connected
/// monitor is unknown to the wallpaper daemon until it is named explicitly:
/// an unqualified `img` only reaches outputs the daemon knew at startup, so a
/// hotplugged screen would stay black. Returns an empty list outside a
/// Hyprland session (or when hyprctl is unavailable), leaving the old
/// unqualified behaviour as fallback.
fn connected_outputs() -> (Vec<String>, Option<MonitorGeometry>) {
    match run("hyprctl", &["monitors", "-j"]) {
        Ok(output) if output.status.success() => parse_outputs(&output.stdout),
        _ => (Vec::new(), None),
    }
}

fn parse_outputs(raw: &[u8]) -> (Vec<String>, Option<MonitorGeometry>) {
    let Ok(monitors) = serde_json::from_slice::<serde_json::Value>(raw) else {
        return (Vec::new(), None);
    };
    let Some(list) = monitors.as_array().filter(|list| !list.is_empty()) else {
        return (Vec::new(), None);
    };
    let names = list
        .iter()
        .filter(|monitor| monitor.get("disabled").and_then(|value| value.as_bool()) != Some(true))
        .filter_map(|monitor| monitor.get("name").and_then(|value| value.as_str()))
        .filter(|name| !name.is_empty())
        .map(str::to_string)
        .collect();
    (names, Some(wallpaper_align::monitor_geometry(&monitors)))
}

#[derive(Clone, Debug)]
pub struct WallpaperItem {
    pub path: PathBuf,
    pub category: String,
    pub stem: String,
}

/// The one wallpaper folder: ~/Pictures/Wallpapers, which the installer
/// creates and seeds with the bundled wallpapers (scripts/wallpaper-library.sh).
/// Nothing outside it reaches the picker: not ~/Pictures as a whole (camera
/// photos, screenshots), not the checkout, not other folders.
pub fn roots() -> Vec<PathBuf> {
    vec![home().join("Pictures/Wallpapers")]
}

/// `minimal-native wallpaper library`
///
/// Creates the wallpaper folder and, once, copies Minimal's bundled wallpapers
/// into it so a fresh install has something to pick. Existing files are never
/// replaced, and a marker records the copy so a wallpaper the user deletes
/// afterwards stays deleted. Replaces scripts/wallpaper-library.sh.
pub fn library() -> Result {
    let dir = home().join("Pictures/Wallpapers");
    if !std::fs::create_dir_all(&dir).is_ok() {
        return Err("Wallpaper library: could not create the wallpaper folder".into());
    }

    let marker = state().join("wallpapers-seeded");
    if marker.exists() {
        return Ok(());
    }

    // Repo root: $MINIMAL_ROOT (installer and tests), else the native binary
    // lives at <root>/build/minimal-native.
    let root = std::env::var_os("MINIMAL_ROOT")
        .map(PathBuf::from)
        .or_else(|| {
            std::env::current_exe()
                .ok()
                .and_then(|p| p.parent().and_then(|b| b.parent()).map(|d| d.to_path_buf()))
        })
        .unwrap_or_default();

    // Copy from the bundled wallpapers and the old private folder, never
    // overwriting anything already there. Keep the bundle's subfolders so the
    // picker shows the same categories the checkout ships.
    let sources = [
        root.join("wallpapers"),
        xdg("XDG_DATA_HOME", ".local/share").join("minimal/wallpapers"),
    ];
    for source in sources {
        if !source.is_dir() {
            continue;
        }
        for from in walk(&source) {
            let relative = match from.strip_prefix(&source) {
                Ok(v) => v,
                Err(_) => continue,
            };
            let to = dir.join(relative);
            // No-overwrite copy: only write if the destination doesn't exist.
            if to.exists() {
                continue;
            }
            if let Some(parent) = to.parent() {
                if std::fs::create_dir_all(parent).is_err() {
                    return Err(format!(
                        "Wallpaper library: could not create {}",
                        parent.display()
                    )
                    .into());
                }
            }
            if std::fs::copy(&from, &to).is_err() {
                return Err(format!("Wallpaper library: could not copy {}", from.display()).into());
            }
        }
    }

    if let Some(parent) = marker.parent() {
        std::fs::create_dir_all(parent).ok();
    }
    std::fs::write(&marker, "").ok();
    Ok(())
}

pub fn discover() -> Vec<WallpaperItem> {
    let videos_supported = exists("mpvpaper");
    let mut seen = HashSet::new();
    let mut items = Vec::new();
    for root_dir in roots() {
        if !root_dir.is_dir() {
            continue;
        }
        for path in walk(&root_dir) {
            // The watcher uses the same file types to ignore unrelated changes.
            if !(is_picture(&path) || (videos_supported && is_video(&path))) {
                continue;
            }
            if let Ok(canonical) = path.canonicalize() {
                if !seen.insert(canonical.clone()) {
                    continue;
                }
                let relative = path.strip_prefix(&root_dir).unwrap_or(&path);
                let category = if relative.components().count() > 1 {
                    relative
                        .components()
                        .next()
                        .unwrap()
                        .as_os_str()
                        .to_string_lossy()
                        .into_owned()
                } else {
                    "General".into()
                };
                let stem = path
                    .file_stem()
                    .map(|s| s.to_string_lossy().into_owned())
                    .unwrap_or_else(|| "wallpaper".into());
                items.push(WallpaperItem {
                    path: canonical,
                    category,
                    stem,
                });
            }
        }
    }
    items.sort_by(|a, b| a.path.cmp(&b.path));
    items
}

pub fn is_picture(path: &Path) -> bool {
    path.extension().is_some_and(|ext| {
        ["png", "jpg", "jpeg", "webp"]
            .iter()
            .any(|kind| ext.eq_ignore_ascii_case(kind))
    })
}

pub fn is_video(path: &Path) -> bool {
    matches!(
        path.extension()
            .map(|e| e.to_string_lossy().to_lowercase())
            .unwrap_or_default()
            .as_str(),
        "mp4"
            | "webm"
            | "mov"
            | "mkv"
            | "avi"
            | "m4v"
            | "gif"
            | "flv"
            | "wmv"
            | "mpeg"
            | "mpg"
            | "3gp"
    )
}

/// Accepts plain paths and file:// URLs (QML models hand both around).
fn url_to_path(path: &Path) -> PathBuf {
    use std::os::unix::ffi::{OsStrExt, OsStringExt};
    let raw = path.as_os_str().as_bytes();
    let rest = match raw.strip_prefix(b"file://") {
        Some(v) => v,
        None => return path.to_path_buf(),
    };
    let encoded = rest.split(|b| *b == b'?').next().unwrap_or(rest);
    let mut out = Vec::with_capacity(encoded.len());
    let mut i = 0;
    while i < encoded.len() {
        if encoded[i] == b'%' && i + 2 < encoded.len() {
            let hex = |b: u8| (b as char).to_digit(16).map(|n| n as u8);
            if let (Some(a), Some(b)) = (hex(encoded[i + 1]), hex(encoded[i + 2])) {
                out.push(a * 16 + b);
                i += 3;
                continue;
            }
        }
        out.push(encoded[i]);
        i += 1;
    }
    PathBuf::from(std::ffi::OsString::from_vec(out))
}

/// The wallpaper daemon. Upstream renamed swww to awww (identical CLI);
/// resolve whichever binary this system actually ships.
fn wallpaper_daemon() -> (&'static str, &'static str) {
    if exists("awww") {
        ("awww", "awww-daemon")
    } else if exists("swww") {
        ("swww", "swww-daemon")
    } else {
        ("awww", "awww-daemon")
    }
}

/// The daemon's process name, for the watcher (`daemon_watch.rs`).
pub fn daemon_name() -> &'static str {
    wallpaper_daemon().1
}

/// `awww query` talks to the daemon over its own socket. A daemon that is
/// alive but wedged (awww aborts are logged and restarted here) can leave it
/// blocked in read() forever. Every wallpaper operation and the crash watcher
/// call this, so bound it with the existing helper in config.rs.
const DAEMON_QUERY_TIMEOUT: Duration = Duration::from_secs(2);
const DAEMON_START_TIMEOUT: Duration = Duration::from_secs(5);

/// Asks the daemon over its socket whether it is up. `cli` is the client
/// binary: a name looked up on `PATH`, or a path (the tests use stubs).
fn query_daemon(cli: &str, timeout: Duration) -> bool {
    let Ok(child) = Command::new(cli)
        .arg("query")
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    else {
        return false;
    };
    wait_with_timeout(child, timeout)
}

pub fn ensure_daemon() -> Result {
    let (cli, daemon) = wallpaper_daemon();
    if !exists(cli) {
        return Err(error(format!(
            "{} is not installed (pacman -S awww) — it replaced swww upstream",
            cli
        )));
    }
    start_daemon(
        cli,
        daemon,
        &state().join("wallpaper-start.lock"),
        crate::daemon_watch::daemon_stderr,
    )
}

/// Starts the daemon unless one is running or already on its way up.
///
/// At login the shell's `wallpaper probe` and Hyprland's `wallpaper ensure`
/// both get here while no daemon answers yet (the crash watcher can too).
/// Each used to start one; the second found the socket taken, panicked with
/// "There is an awww-daemon instance already running on this socket!" and
/// dumped core. Now only the holder of `lock` starts a daemon, and whoever
/// waited for it finds that daemon running or still starting.
///
/// The daemon runs with `--quiet` (errors only): its info and warning lines
/// (buffer pool sizes, "failed to find wayland buffer") are routine here, so
/// only real errors and panics reach the log. A daemon that does not know the
/// flag exits at once and is started again without it.
fn start_daemon(cli: &str, daemon: &str, lock: &Path, stderr: fn() -> Stdio) -> Result {
    // Best effort: without the lock this is no worse than before.
    let _start = crate::daemon_watch::lock_exclusive(lock).ok();
    if query_daemon(cli, DAEMON_QUERY_TIMEOUT) {
        return Ok(());
    }
    let name = Path::new(daemon)
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or(daemon);
    // A daemon that is still coming up has a process but no socket yet.
    let mut child = None;
    if crate::daemon_watch::daemon_pid(name).is_none() && exists(daemon) {
        child = spawn_daemon(daemon, true, stderr);
    }
    let mut quiet = child.is_some();
    let deadline = std::time::Instant::now() + DAEMON_START_TIMEOUT;
    let mut retry = Duration::from_millis(100);
    loop {
        let remaining = deadline.saturating_duration_since(std::time::Instant::now());
        if remaining.is_zero() {
            break;
        }
        thread::sleep(retry.min(remaining));
        let remaining = deadline.saturating_duration_since(std::time::Instant::now());
        if remaining.is_zero() {
            break;
        }
        if query_daemon(cli, remaining.min(DAEMON_QUERY_TIMEOUT)) {
            return Ok(());
        }
        retry = (retry * 2).min(Duration::from_millis(800));
        if let Some(Ok(Some(status))) = child.as_mut().map(|child| child.try_wait()) {
            if quiet && !status.success() {
                quiet = false;
                child = spawn_daemon(daemon, false, stderr);
            } else {
                break;
            }
        }
    }
    Err(error(format!("{name} did not become ready")))
}

fn spawn_daemon(daemon: &str, quiet: bool, stderr: fn() -> Stdio) -> Option<Child> {
    let mut command = Command::new(daemon);
    if quiet {
        command.arg("--quiet");
    }
    // stderr is logged: awww reports its errors and panics there.
    command
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(stderr())
        .spawn()
        .ok()
}

/// One curated transition: the daemon's type plus the parameters that give
/// it a character of its own. Without explicit curves and origins most of
/// the daemon's types read as the same centred circle.
struct Transition {
    kind: &'static str,
    angle: Option<&'static str>,
    pos: Option<&'static str>,
    wave: Option<&'static str>,
    bezier: &'static str,
    /// Relative length: sweeps read best a little quicker than blooms.
    pace: f64,
}

/// The order "Varied" cycles through, so consecutive changes always differ.
const VARIED: [&str; 7] = [
    "fade",
    "wave",
    "expand",
    "slide",
    "contract",
    "wipe",
    "spotlight",
];

fn transition_for(kind: &str) -> Transition {
    match kind {
        // A slow dissolve that eases in and settles gently.
        "fade" => Transition {
            kind: "fade",
            angle: None,
            pos: None,
            wave: None,
            bezier: "0.45,0,0.2,1",
            pace: 1.1,
        },
        // A soft sheet drawn down the screen.
        "slide" => Transition {
            kind: "wipe",
            angle: Some("270"),
            pos: None,
            wave: None,
            bezier: "0.65,0,0.35,1",
            pace: 1.0,
        },
        // A diagonal sweep, quick through the middle.
        "wipe" => Transition {
            kind: "wipe",
            angle: Some("30"),
            pos: None,
            wave: None,
            bezier: "0.76,0,0.24,1",
            pace: 0.95,
        },
        // A gentle ripple travelling across at a slight tilt.
        "wave" => Transition {
            kind: "wave",
            angle: Some("20"),
            pos: None,
            wave: Some("34,12"),
            bezier: "0.33,0,0.2,1",
            pace: 1.15,
        },
        // Blooms from the centre fast, then slows as it reaches the edges.
        "expand" => Transition {
            kind: "grow",
            angle: None,
            pos: Some("center"),
            wave: None,
            bezier: "0.16,1,0.3,1",
            pace: 1.2,
        },
        // An iris closing in from the edges.
        "contract" => Transition {
            kind: "outer",
            angle: None,
            pos: Some("center"),
            wave: None,
            bezier: "0.5,0,0.2,1",
            pace: 1.1,
        },
        // Light spilling in from the upper right, like a window at dawn.
        "spotlight" => Transition {
            kind: "grow",
            angle: None,
            pos: Some("0.86,0.82"),
            wave: None,
            bezier: "0.22,1,0.36,1",
            pace: 1.3,
        },
        _ => transition_for("fade"),
    }
}

/// Where "Varied" remembers the entry it used last.
fn varied_index_file() -> PathBuf {
    state().join("wallpaper-transition-index")
}

/// The entry of VARIED after the one used last. Reading never advances the
/// rotation: `remember_varied` does, once the new wallpaper is showing, so a
/// failed change does not skip a transition.
fn next_varied_index() -> usize {
    let last: usize = std::fs::read_to_string(varied_index_file())
        .ok()
        .and_then(|text| text.trim().parse().ok())
        .unwrap_or(VARIED.len() - 1);
    (last + 1) % VARIED.len()
}

fn remember_varied(index: usize) {
    let _ = std::fs::write(varied_index_file(), format!("{index}\n"));
}

fn transition_flags(kind: &str, duration: &str, reduced: bool) -> Vec<String> {
    let mut flags: Vec<String> = Vec::new();
    if reduced {
        flags.push("--transition-type".into());
        flags.push("none".into());
        return flags;
    }
    let name = match kind {
        "random" => VARIED[next_varied_index()],
        other => other,
    };
    flags.extend(curated_flags(&transition_for(name), duration));
    flags
}

fn curated_flags(transition: &Transition, duration: &str) -> Vec<String> {
    let mut flags: Vec<String> = vec!["--transition-type".into(), transition.kind.into()];
    if let Some(angle) = transition.angle {
        flags.push("--transition-angle".into());
        flags.push(angle.into());
    }
    if let Some(pos) = transition.pos {
        flags.push("--transition-pos".into());
        flags.push(pos.into());
    }
    if let Some(wave) = transition.wave {
        flags.push("--transition-wave".into());
        flags.push(wave.into());
    }
    flags.push("--transition-bezier".into());
    flags.push(transition.bezier.into());
    let base: f64 = duration.parse().unwrap_or(0.9);
    let seconds = (base * transition.pace).clamp(0.3, 3.0);
    flags.push("--transition-duration".into());
    flags.push(format!("{seconds:.2}"));
    flags.push("--transition-fps".into());
    // Frame rate is the main transition cost on weak GPUs. Long transitions
    // are imperceptibly smoother at 60fps, so drop to 30 for them to halve
    // the redraw load.
    let fps = if seconds >= 1.6 { "30" } else { "60" };
    flags.push(fps.into());
    flags
}

fn start_video(path: &Path, monitor: &str) -> Result {
    if !exists("mpvpaper") {
        return Err(error(
            "mpvpaper is required for video wallpapers (AUR: mpvpaper)",
        ));
    }
    let _ = run("pkill", &["-x", "mpvpaper"]);
    // -p pauses the video whenever the wallpaper is not being drawn (lock
    // screen, a fullscreen app, the screen off), so it costs nothing then.
    // hwdec: decode on the GPU (VA-API) instead of the CPU when it can.
    // load-scripts=no: mpv's system scripts (mpv-mpris) would make the
    // wallpaper a media player, shown in the Island and paused on lock.
    let mut child = Command::new("mpvpaper")
        .arg("-p")
        .arg("-o")
        .arg("no-audio loop hwdec=auto-safe load-scripts=no")
        .arg(monitor)
        .arg(path)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()?;
    thread::sleep(Duration::from_millis(250));
    if let Some(status) = child.try_wait()? {
        return Err(error(format!("mpvpaper exited during startup: {status}")));
    }
    Ok(())
}

/// Static frame used by hyprlock and the launcher crops. Videos cannot be
/// decoded by the image crate, so ffmpeg writes one still into the state dir.
fn still_for(path: &Path, still: &Path) -> Option<PathBuf> {
    if !is_video(path) {
        return Some(path.to_path_buf());
    }
    if ffmpeg_frame(path, still, "1", &[]) {
        Some(still.to_path_buf())
    } else {
        None
    }
}

/// Apply the renderer first. When all outputs are requested, keep the
/// focused geometry from that same query for the subsequent image work.
fn apply_renderer(
    wall: &Path,
    transition: &str,
    duration: &str,
    monitor: &str,
    reduced: bool,
) -> Result<Option<MonitorGeometry>> {
    if is_video(wall) {
        start_video(
            wall,
            if monitor.is_empty() || monitor == "all" {
                "ALL"
            } else {
                monitor
            },
        )?;
        return Ok(None);
    }
    ensure_daemon()?;
    let _ = run("pkill", &["-x", "mpvpaper"]);
    let mut args: Vec<String> = vec![
        "img".into(),
        wall.to_string_lossy().into_owned(),
        "--resize".into(),
        "crop".into(),
    ];
    args.extend(transition_flags(transition, duration, reduced));
    let mut geometry = None;
    if !monitor.is_empty() && monitor != "all" {
        args.push("--outputs".into());
        args.push(monitor.to_string());
    } else {
        // Name every current output so hotplugged screens receive the image
        // too; the daemon's implicit output set can be stale after a hotplug.
        let (outputs, focused) = connected_outputs();
        geometry = focused;
        if !outputs.is_empty() {
            args.push("--outputs".into());
            args.push(outputs.join(","));
        }
    }
    let borrowed: Vec<&str> = args.iter().map(String::as_str).collect();
    let (cli, _) = wallpaper_daemon();
    let output = run(cli, &borrowed)?;
    if !output.status.success() {
        return Err(error(format!(
            "{} rejected the wallpaper: {}",
            cli,
            String::from_utf8_lossy(&output.stderr).trim()
        )));
    }
    Ok(geometry)
}

/// Use a daemon's reported image on first use only when every affected output
/// agrees. A running video renderer obscures the daemon's actual display, so
/// its (possibly stale) static image must not be treated as a recovery point.
fn query_previous_image(monitor: &str) -> Option<String> {
    let video_probe = run("pgrep", &["-x", "mpvpaper"]).ok()?;
    // pgrep uses 1 for no match; execution errors are not evidence of absence.
    if video_probe.status.code() != Some(1) {
        return None;
    }
    let (cli, _) = wallpaper_daemon();
    let output = run(cli, &["query"]).ok()?;
    if !output.status.success() {
        return None;
    }
    parse_previous_image(&String::from_utf8_lossy(&output.stdout), monitor)
}

fn parse_previous_image(query: &str, monitor: &str) -> Option<String> {
    let mut result: Option<String> = None;
    let mut matches = 0;
    for line in query.lines().filter(|line| !line.trim().is_empty()) {
        let (output, display) = line.split_once(", currently displaying: ")?;
        // Newer daemons prefix the output with a namespace. Older ones don't.
        let name = output.split_once(", scale: ")?.0.rsplit(": ").nth(1)?;
        if !monitor.is_empty() && monitor != "all" && name != monitor {
            continue;
        }
        let path = display.strip_prefix("image: ")?;
        if !Path::new(path).is_absolute() || !Path::new(path).is_file() {
            return None;
        }
        if result.as_deref().is_some_and(|previous| previous != path) {
            return None;
        }
        result = Some(path.to_string());
        matches += 1;
    }
    if matches > 0 {
        result
    } else {
        None
    }
}

/// Called under MutationLock before every mutation. An interrupted publish is
/// undone before any subsequent update can start. Recovery remains on disk if
/// the previous renderer cannot be restored, so a later retry can finish it.
pub fn recover_pending() -> Result {
    if let Some(renderer) = transaction::recover(&state())? {
        if let Some((previous, monitor)) = renderer {
            if !previous.is_empty() {
                let previous_path = Path::new(&previous);
                if !previous_path.is_file() {
                    return Err(error(format!(
                        "Previous wallpaper missing during recovery: {previous}"
                    )));
                }
                apply_renderer(previous_path, "fade", "0", &monitor, true)
                    .map_err(|err| error(format!("Could not restore the previous wallpaper: {err}. Retry when the compositor is available.")))?;
            } else {
                let _ = writeln!(io::stderr().lock(), "minimal-native: recovered files; no previous wallpaper was recorded, so the display could not be restored automatically");
            }
        }
        transaction::finish_recovery(&state())?;
    }
    Ok(())
}

/// Commit already staged files, rolling them back on any publication failure.
pub fn publish_files(tx: &mut FileTransaction) -> Result {
    tx.prepare(None)?;
    if let Err(err) = tx.commit() {
        return match recover_pending() {
            Ok(()) => Err(error(format!(
                "File publication failed and was rolled back: {err}"
            ))),
            Err(recovery) => Err(error(format!(
                "File publication failed: {err}; recovery is pending: {recovery}"
            ))),
        };
    }
    Ok(())
}

/// Show the new wallpaper first, then build its derivatives (launcher and lock
/// crops, palette, consumers) and publish them with a durable undo journal.
///
/// The renderer used to wait for every derivative: a full-size decode, two
/// Gaussian blurs, several PNG encodes and the palette, which on a 2-core
/// laptop kept the old picture on screen for a second or more after a click.
/// Now the daemon's transition starts at once and the rest runs at a lower CPU
/// priority while it plays. If building or publishing fails, the previous
/// wallpaper is put back on screen and its files stay (or are restored).
pub fn set(
    path: &Path,
    transition: &str,
    duration: &str,
    monitor: &str,
    reduced: bool,
    preview: bool,
) -> Result {
    let _lock = MutationLock::acquire()?;
    recover_pending()?;
    set_locked(path, transition, duration, monitor, reduced, preview)
}

/// Performs a selection while the caller holds MutationLock and has recovered
/// any pending transaction. Keeping this separate lets startup `ensure` take
/// its snapshot and apply it under one lock, so it cannot replay a stale path
/// over a wallpaper the user selected at the same time.
fn set_locked(
    path: &Path,
    transition: &str,
    duration: &str,
    monitor: &str,
    reduced: bool,
    preview: bool,
) -> Result {
    let wall = url_to_path(path).canonicalize()?;
    if !wall.is_file() {
        return Err(error(format!("Wallpaper not found: {}", path.display())));
    }
    let wall_str = wall.to_string_lossy().to_string();
    let previous = current();
    let previous = if previous.is_empty() {
        query_previous_image(monitor).unwrap_or_default()
    } else {
        previous
    };
    // Resolve "Varied" here so the rotation advances only on success.
    let varied = (transition == "random" && !reduced).then(next_varied_index);
    let shown = varied.map_or(transition, |index| VARIED[index]);
    let geometry = match apply_renderer(&wall, shown, duration, monitor, reduced) {
        Ok(geometry) => geometry,
        Err(err) => {
            // The daemon may have started drawing the new picture.
            restore_previous_screen(&previous, monitor);
            return Err(err);
        }
    };
    // The transition is drawn by the daemon; let it have the CPU first.
    lower_priority();

    // Hyprland needs a reload to pick up the regenerated palette, but a reload
    // re-applies monitor and workspace rules and discards any `hyprctl keyword`
    // state the user set at runtime. Keep the previous palette so the reload
    // only happens when the colours actually change.
    let palette_path = state().join("palette.json");
    let palette_before = std::fs::read(&palette_path).ok();
    let result = stage_derivatives(&wall, &wall_str, &previous, monitor, geometry, preview);
    if let Err(err) = result {
        // Not published: the journal (if prepared) restores files and screen.
        return match recover_pending() {
            Ok(()) => {
                restore_previous_screen(&previous, monitor);
                Err(error(format!(
                    "Wallpaper update failed; the previous wallpaper was restored: {err}"
                )))
            }
            Err(recovery) => Err(error(format!(
                "Wallpaper update failed: {err}; recovery is pending: {recovery}"
            ))),
        };
    }
    if let Some(index) = varied {
        remember_varied(index);
    }

    if std::fs::read(&palette_path).ok() != palette_before {
        crate::theme::report_reload(crate::theme::reload_hyprland());
    }

    // The change is already committed. A closed status pipe must not
    // report a failed transaction or trigger a retry.
    let _ = writeln!(
        io::stdout().lock(),
        "STATE=ready\nCOMMITTED=true\nPALETTE=updated\nWALLPAPER={wall_str}"
    );
    Ok(())
}

/// Builds and publishes everything derived from `wall`. The undo journal
/// records `previous`, so an interrupted commit is rolled back (files and
/// screen) by `recover_pending`.
fn stage_derivatives(
    wall: &Path,
    wall_str: &str,
    previous: &str,
    monitor: &str,
    geometry: Option<MonitorGeometry>,
    preview: bool,
) -> Result {
    let mut tx = FileTransaction::new(&state())?;
    let scratch_still = tx.scratch("video-still.png");
    let visual = still_for(wall, &scratch_still)
        .ok_or_else(|| error("Could not extract a still image from the video wallpaper"))?;
    let published_visual = if is_video(wall) {
        let target = state().join("video_still.png");
        let staged = tx.stage_path(&target)?;
        std::fs::copy(&visual, staged)?;
        target
    } else {
        visual.clone()
    };
    // At login the renderer still needs a request and the palette must
    // follow current preferences. Reuse only the finished image files.
    let cached = palette::ImageSeed::lookup(wall);
    let mut alignment = Alignment::new(wall, geometry);
    let (image_seed, decoded) = match cached.get(wall) {
        Some(seed) if alignment.current() => (seed, None),
        _ => {
            let img = image::open(&visual)?;
            let seed = cached
                .get(wall)
                .unwrap_or_else(|| palette::seed_from_image(&img));
            (seed, Some(img))
        }
    };
    let palette = palette::from_seed(image_seed.clone())?;
    if preview {
        // Only the requesting shell sees this provisional palette. A closed
        // reader must not abort the update after the renderer has changed.
        let _ = writeln!(std::io::stdout().lock(), "PREVIEW={palette}");
    }
    let rebuilt = decoded.is_some();
    if let Some(img) = decoded {
        alignment.stage(&mut tx, img)?;
    }
    tx.stage(
        &state().join("current_wallpaper_image"),
        format!("{}\n", published_visual.display()),
    )?;
    palette::stage_palette(&mut tx, &palette)?;
    tx.stage(&state().join("current_wallpaper"), format!("{wall_str}\n"))?;
    let picker_current = thumbs::link_for(wall)
        .or_else(|| {
            // The library watcher maintains the normal index. Reconcile here
            // only when the selection has no indexed entry yet.
            let _ = thumbs::refresh_index();
            thumbs::link_for(wall)
        })
        .unwrap_or_else(|| wall.to_path_buf());
    tx.stage(
        &cache().join("picker/.current"),
        format!("{}\n", picker_current.display()),
    )?;
    let seed = palette["seed"].as_str().unwrap_or("#a899e6");
    tx.stage(&cache().join("current_seed"), format!("{seed}\n"))?;
    tx.prepare(Some((previous, monitor)))?;
    tx.commit()?;
    if rebuilt {
        alignment.remember();
    }
    cached.remember(wall, &image_seed);
    Ok(())
}

/// Puts the previous wallpaper back after a failed update. Best effort: the
/// files are already consistent, only the screen is behind.
fn restore_previous_screen(previous: &str, monitor: &str) {
    let previous = Path::new(previous);
    if previous.as_os_str().is_empty() || !previous.is_file() {
        return;
    }
    if let Err(err) = apply_renderer(previous, "fade", "0", monitor, true) {
        let _ = writeln!(
            io::stderr().lock(),
            "minimal-native: could not put the previous wallpaper back: {err}"
        );
    }
}

/// Drops this process to nice 10, so the wallpaper daemon's transition and
/// the desktop stay smooth while the derivatives are built.
fn lower_priority() {
    extern "C" {
        fn nice(increment: std::os::raw::c_int) -> std::os::raw::c_int;
    }
    // SAFETY: nice(2) only changes this process's scheduling priority.
    unsafe { nice(10) };
}

fn random_wallpaper_path() -> Result<PathBuf> {
    let all = discover();
    if all.is_empty() {
        return Err(error("No wallpapers found in ~/Pictures/Wallpapers"));
    }
    // A fresh install may not have mpvpaper; never pick a video that cannot
    // be shown in that case.
    let items: Vec<WallpaperItem> = if exists("mpvpaper") {
        all
    } else {
        all.into_iter()
            .filter(|item| !is_video(&item.path))
            .collect()
    };
    if items.is_empty() {
        return Err(error(
            "No image wallpapers found (install mpvpaper for video support)",
        ));
    }
    let seed = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0) as usize;
    Ok(items[seed % items.len()].path.clone())
}

fn apply_random_locked() -> Result {
    let path = random_wallpaper_path()?;
    set_locked(&path, "random", "1.0", "", false, false)
}

pub fn apply_random() -> Result {
    let _lock = MutationLock::acquire()?;
    recover_pending()?;
    apply_random_locked()
}

/// Health probe used by the shell at boot and by the retry button.
pub fn probe() -> Result {
    let (cli, _) = wallpaper_daemon();
    let mut out = io::stdout().lock();
    if !exists(cli) {
        writeln!(out, "STATE=missing")?;
        return Ok(());
    }
    let status = if ensure_daemon().is_ok() {
        "ready"
    } else {
        "starting"
    };
    writeln!(out, "STATE={status}")?;
    let current = current();
    if !current.is_empty() {
        writeln!(out, "CURRENT={current}")?;
    }
    Ok(())
}

/// Re-applies the last wallpaper (or picks one on first boot) so every
/// derived artefact exists after login.
pub fn ensure() -> Result {
    let lock = MutationLock::acquire()?;
    recover_pending()?;
    let current = current();
    let applied = if !current.is_empty() && Path::new(&current).is_file() {
        set_locked(Path::new(&current), "fade", "1.0", "", false, false)
    } else {
        apply_random_locked()
    };
    drop(lock);
    // Warm the picker cache (flat symlink index + thumbnails) during login so
    // the standalone picker has content the first time it opens.
    let _ = crate::thumbs::generate(false);
    applied
}

/// Re-display the current wallpaper after a monitor change. Read the saved
/// path only after taking the mutation lock: otherwise a repaint that starts
/// during a wallpaper transaction can wait for its lock and then reapply the
/// now-stale, previous path over the successfully committed selection.
fn repaint_locked(refresh_alignment: bool, preserve_running_video: bool) -> Result {
    recover_pending()?;
    let current = current();
    if current.is_empty() {
        return Ok(());
    }
    let wall = Path::new(&current);
    if !wall.is_file() {
        return Ok(());
    }
    if preserve_running_video
        && is_video(wall)
        && run("pgrep", &["-x", "mpvpaper"]).is_ok_and(|output| output.status.success())
    {
        // The video is above the wallpaper daemon's surface. Repainting it
        // after an unrelated awww restart would make it jump back to frame 1.
        return Ok(());
    }

    let geometry = apply_renderer(wall, "none", "0", "", false)?;
    if refresh_alignment {
        let visual = text(&state().join("current_wallpaper_image"));
        let source = if !visual.is_empty() && Path::new(&visual).is_file() {
            PathBuf::from(visual)
        } else if is_video(wall) {
            // A video still is optional for display; do not turn a successful
            // video repaint into a failure just because its derived still is
            // missing.
            return Ok(());
        } else {
            wall.to_path_buf()
        };
        let alignment = Alignment::new(&source, geometry);
        if !alignment.current() {
            alignment.rebuild()?;
        }
    }
    Ok(())
}

/// Repaint after a display topology change, refreshing images for the
/// newly focused output geometry as needed.
pub fn repaint() -> Result {
    let _lock = MutationLock::acquire()?;
    repaint_locked(true, false)
}

/// Restore the latest committed wallpaper after the awww daemon restarts.
/// `repaint_locked` reads current state while holding the mutation lock, so a
/// daemon crash during a selection cannot queue an old wallpaper for replay.
pub fn repaint_after_daemon_restart() -> Result {
    let _lock = MutationLock::acquire()?;
    repaint_locked(false, true)
}

pub fn current() -> String {
    text(&state().join("current_wallpaper"))
}

/// Regenerates thumbnails consumed by the picker (`thumbs.rs`).
pub fn thumbnails(force: bool) -> Result {
    crate::thumbs::generate(force)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn first_use_query_only_accepts_unambiguous_existing_images() {
        let file = std::env::temp_dir().join(format!("minimal-query-{}", std::process::id()));
        std::fs::write(&file, b"image").unwrap();
        let p = file.to_str().unwrap();
        let query = format!("default: HDMI-A-1: 1920x1080, scale: 1, currently displaying: image: {p}\ndefault: DP-1: 1920x1080, scale: 1, currently displaying: color: 000000\n");
        assert_eq!(
            parse_previous_image(&query, "HDMI-A-1"),
            Some(p.to_string())
        );
        assert_eq!(parse_previous_image(&query, "all"), None);
        assert_eq!(parse_previous_image(&query, "missing"), None);
        let uniform = format!("HDMI-A-1: 1920x1080, scale: 1, currently displaying: image: {p}\nDP-1: 1920x1080, scale: 1, currently displaying: image: {p}\n");
        assert_eq!(parse_previous_image(&uniform, "all"), Some(p.to_string()));
        std::fs::remove_file(file).unwrap();
        assert_eq!(parse_previous_image(&uniform, "all"), None);
    }

    #[test]
    fn connected_outputs_parse_only_enabled_monitors() {
        let raw = br#"[
            {"name":"eDP-1","disabled":false},
            {"name":"HDMI-A-1","focused":true,"width":2560,"height":1440,"scale":1.25,"transform":1},
            {"name":"DP-2","disabled":true},
            {"name":""},
            {"disabled":false}
        ]"#;
        let (names, focused) = parse_outputs(raw);
        assert_eq!(names, vec!["eDP-1", "HDMI-A-1"]);
        assert_eq!(
            focused,
            Some(MonitorGeometry {
                width: 1440,
                height: 2560,
                scale: 1.25
            })
        );
        for invalid in [b"not json".as_slice(), b"{}", b"[]"] {
            assert_eq!(parse_outputs(invalid), (Vec::new(), None));
        }
    }

    #[test]
    fn every_transition_has_its_own_character() {
        let mut seen = HashSet::new();
        for name in VARIED {
            let flags = curated_flags(&transition_for(name), "1");
            assert!(
                flags.windows(2).any(|w| w[0] == "--transition-bezier"),
                "{name}"
            );
            // No two named transitions may produce the same animation.
            let signature: Vec<String> = flags
                .iter()
                .filter(|flag| !flag.starts_with("--"))
                .cloned()
                .collect();
            assert!(
                seen.insert(signature),
                "{name} duplicates another transition"
            );
        }
        let reduced = transition_flags("expand", "1", true);
        assert_eq!(reduced, vec!["--transition-type", "none"]);
        let long = curated_flags(&transition_for("spotlight"), "2.5");
        assert!(long.ends_with(&["--transition-fps".to_string(), "30".to_string()]));
        let unknown = curated_flags(&transition_for("bogus"), "1");
        assert_eq!(unknown, curated_flags(&transition_for("fade"), "1"));
    }

    #[test]
    fn file_urls_decode_utf8_and_percent_encoded_bytes() {
        assert_eq!(
            url_to_path(Path::new("file:///tmp/caf%C3%A9%20%E6%97%A5.png")),
            PathBuf::from("/tmp/café 日.png")
        );
        assert_eq!(
            url_to_path(Path::new("file:///tmp/café.png")),
            PathBuf::from("/tmp/café.png")
        );
        assert_eq!(
            url_to_path(Path::new("/tmp/café.png")),
            PathBuf::from("/tmp/café.png")
        );
    }
}

#[cfg(test)]
mod daemon_start_tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    /// A scratch directory with executable stub scripts; removed on drop,
    /// which also ends the stub daemons (they run while it exists).
    struct Stubs(PathBuf);

    impl Stubs {
        fn new(tag: &str) -> Self {
            let name = format!("minimal-awww-{tag}-{}", std::process::id());
            let dir = std::env::temp_dir().join(name);
            let _ = std::fs::remove_dir_all(&dir);
            std::fs::create_dir_all(&dir).expect("stub dir");
            Self(dir)
        }

        fn script(&self, name: &str, body: &str) -> String {
            let path = self.0.join(name);
            std::fs::write(&path, format!("#!/bin/sh\n{body}")).expect("write stub");
            std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755))
                .expect("chmod stub");
            path.to_string_lossy().into_owned()
        }

        fn starts(&self) -> Vec<String> {
            std::fs::read_to_string(self.0.join("starts"))
                .unwrap_or_default()
                .lines()
                .map(str::to_string)
                .collect()
        }

        fn start(&self, cli: &str, daemon: &str) -> bool {
            start_daemon(cli, daemon, &self.0.join("start.lock"), no_log).is_ok()
        }
    }

    impl Drop for Stubs {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    /// Like awww: a second daemon finds the socket taken and fails; the
    /// first answers queries after a short start-up.
    const DAEMON: &str = r#"d=$(dirname "$0")
echo "start $*" >> "$d/starts"
mkdir "$d/socket" 2>/dev/null || exit 1
sleep 0.3
: > "$d/ready"
while [ -d "$d" ]; do sleep 0.1; done
"#;
    const QUERY: &str = r#"[ -f "$(dirname "$0")/ready" ]
"#;
    /// An older daemon that does not know `--quiet`.
    const REFUSE_QUIET: &str = r#"if [ "$1" = --quiet ]; then
    echo refused >> "$(dirname "$0")/starts"
    exit 2
fi
"#;

    fn no_log() -> Stdio {
        Stdio::null()
    }

    #[test]
    fn a_wedged_daemon_query_is_bounded() {
        let stubs = Stubs::new("wedged");
        let cli = stubs.script("awww", "exec sleep 60\n");

        let started = std::time::Instant::now();
        let running = query_daemon(&cli, DAEMON_QUERY_TIMEOUT);
        let elapsed = started.elapsed();

        assert!(
            !running,
            "a hung `awww query` must not count as a live daemon"
        );
        assert!(
            elapsed < DAEMON_QUERY_TIMEOUT + Duration::from_secs(2),
            "query took {:?}, expected it to be killed",
            elapsed
        );
    }

    #[test]
    fn simultaneous_starts_launch_one_quiet_daemon() {
        let stubs = std::sync::Arc::new(Stubs::new("race"));
        let cli = stubs.script("q-stub", QUERY);
        let daemon = stubs.script("d-stub-race", DAEMON);

        let mut callers = Vec::new();
        for _ in 0..4 {
            let (stubs, cli, daemon) = (stubs.clone(), cli.clone(), daemon.clone());
            callers.push(thread::spawn(move || stubs.start(&cli, &daemon)));
        }
        for caller in callers {
            assert!(caller.join().expect("caller thread"));
        }
        assert_eq!(stubs.starts(), ["start --quiet"]);
    }

    #[test]
    fn a_daemon_without_quiet_is_started_again_without_it() {
        let stubs = Stubs::new("noquiet");
        let cli = stubs.script("q-stub", QUERY);
        let daemon = stubs.script("d-stub-old", &format!("{REFUSE_QUIET}{DAEMON}"));

        assert!(stubs.start(&cli, &daemon));
        assert_eq!(stubs.starts(), ["refused", "start "]);
    }

    #[test]
    fn a_running_daemon_is_left_alone() {
        let stubs = Stubs::new("running");
        let cli = stubs.script("q-stub", "exit 0\n");
        let daemon = stubs.script("d-stub-idle", DAEMON);

        assert!(stubs.start(&cli, &daemon));
        assert!(stubs.starts().is_empty());
    }
}
