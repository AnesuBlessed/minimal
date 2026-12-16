//! Keeps the wallpaper on screen when the wallpaper daemon dies.
//!
//! awww-daemon can abort (a Rust panic turned into abort()). Nothing
//! noticed: the desktop stayed bare until the next wallpaper change, and the
//! panic message was lost because the daemon's output went to /dev/null.
//! The aborts seen so far came from two daemons started at the same moment
//! at login (`wallpaper::start_daemon` now lets only one start) and from
//! Hyprland closing the Wayland socket under the daemon at logout
//! (`scripts/sessionctl.sh` now stops it first).
//!
//! The daemon's stderr now goes to `wallpaper-daemon.log` in the state
//! directory, and `minimal-native wallpaper watch`, started by the shell,
//! sleeps on a pidfd (no polling) until the daemon exits, then starts a new
//! one and repaints the current wallpaper.

use crate::{config::*, wallpaper};
use std::{
    fs,
    io::{ErrorKind, Write},
    os::{
        fd::{AsRawFd, FromRawFd, OwnedFd},
        raw::{c_int, c_long, c_ulong},
        unix::{
            ffi::OsStrExt,
            fs::{MetadataExt, OpenOptionsExt},
        },
    },
    path::{Path, PathBuf},
    process::Stdio,
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

/// Kept small: the log is for the last crash or two, not history.
const LOG_LIMIT: u64 = 256 * 1024;
/// More restarts than this within `RESTART_WINDOW` means the daemon cannot
/// run right now; wait instead of restarting it in a tight loop.
const MAX_RESTARTS: usize = 5;
const RESTART_WINDOW: Duration = Duration::from_secs(600);
/// pidfd_open(2); the same number on every Linux architecture.
const SYS_PIDFD_OPEN: c_long = 434;
const POLLIN: i16 = 1;
const O_NOFOLLOW: i32 = 0o400000;
/// flock(2) operation: exclusive lock, blocking.
const LOCK_EX: c_int = 2;
/// prctl(2) option: deliver a signal when the parent thread dies.
const PR_SET_PDEATHSIG: c_int = 1;
/// waitpid(2) option: report the state only, never block.
const WNOHANG: c_int = 1;
/// The signal delivered by PR_SET_PDEATHSIG when the shell ends.
const SIGTERM: c_ulong = 15;

extern "C" {
    fn syscall(number: c_long, ...) -> c_long;
    fn poll(fds: *mut PollFd, nfds: c_ulong, timeout: c_int) -> c_int;
    fn geteuid() -> u32;
    fn flock(fd: c_int, operation: c_int) -> c_int;
    fn waitpid(pid: c_int, status: *mut c_int, options: c_int) -> c_int;
    fn prctl(option: c_int, ...) -> c_int;
}

#[repr(C)]
struct PollFd {
    fd: c_int,
    events: i16,
    revents: i16,
}

fn log_path() -> PathBuf {
    state().join("wallpaper-daemon.log")
}

fn unix_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|elapsed| elapsed.as_secs())
        .unwrap_or(0)
}

/// Opens the log for appending, moving a full one aside to `.log.1` first.
fn open_log(path: &Path) -> Option<fs::File> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir).ok()?;
    }
    if fs::metadata(path).is_ok_and(|meta| meta.len() > LOG_LIMIT) {
        let mut rotated = path.as_os_str().to_owned();
        rotated.push(".1");
        let _ = fs::rename(path, rotated);
    }
    fs::OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .custom_flags(O_NOFOLLOW)
        .open(path)
        .ok()
}

fn note(message: &str) {
    if let Some(mut file) = open_log(&log_path()) {
        let _ = writeln!(file, "--- {message} (unix time {})", unix_now());
    }
}

/// Where a newly started daemon's stderr goes, so the message of its next
/// panic is kept.
pub fn daemon_stderr() -> Stdio {
    match open_log(&log_path()) {
        Some(mut file) => {
            let _ = writeln!(file, "--- daemon started (unix time {})", unix_now());
            Stdio::from(file)
        }
        None => Stdio::null(),
    }
}

/// The state letter from `/proc/<pid>/stat` (`R`, `S`, `Z`, ...). The command
/// name before it is in parentheses and may itself contain spaces or `)`.
fn process_state(stat: &str) -> Option<char> {
    let (_, after) = stat.rsplit_once(')')?;
    after.trim_start().chars().next()
}

fn same_wayland_session(environment: &[u8], runtime: &[u8], display: &[u8]) -> bool {
    let mut runtime_matches = false;
    let mut display_matches = false;
    for field in environment.split(|&byte| byte == 0) {
        if let Some(value) = field.strip_prefix(b"XDG_RUNTIME_DIR=") {
            runtime_matches = value == runtime;
        }
        if let Some(value) = field.strip_prefix(b"WAYLAND_DISPLAY=") {
            display_matches = value == display;
        }
    }
    runtime_matches && display_matches
}

/// The newest running process of ours with this command name. Zombies are
/// skipped: a daemon this watcher restarted is its child, and stays listed
/// under the same name after it dies until it is reaped.
pub(crate) fn daemon_pid(name: &str) -> Option<i32> {
    // SAFETY: geteuid has no preconditions and cannot fail.
    let uid = unsafe { geteuid() };
    let runtime = std::env::var_os("XDG_RUNTIME_DIR").filter(|value| !value.is_empty());
    let display = std::env::var_os("WAYLAND_DISPLAY").filter(|value| !value.is_empty());
    let session = runtime.as_deref().zip(display.as_deref());
    let mut found: Option<i32> = None;
    for entry in fs::read_dir("/proc").ok()?.flatten() {
        let file_name = entry.file_name();
        let pid = match file_name.to_str().and_then(|s| s.parse::<i32>().ok()) {
            Some(v) => v,
            None => continue,
        };
        let comm = match fs::read_to_string(entry.path().join("comm")) {
            Ok(v) => v,
            _ => continue,
        };
        let owner = entry.metadata().map(|meta| meta.uid()).ok();
        if comm.trim_end() != name || owner != Some(uid) {
            continue;
        }
        let stat_path = entry.path().join("stat");
        let stat = fs::read_to_string(stat_path).unwrap_or_default();
        if matches!(process_state(&stat), None | Some('Z' | 'X')) {
            continue;
        }
        // Another session for this UID can have a healthy daemon on its own
        // socket. It cannot serve us and must not block a local start.
        if let Some((runtime, display)) = session {
            if !fs::read(entry.path().join("environ"))
                .is_ok_and(|env| same_wayland_session(&env, runtime.as_bytes(), display.as_bytes()))
            {
                continue;
            }
        }
        found = Some(found.map_or(pid, |other| other.max(pid)));
    }
    found
}

fn pidfd(pid: i32) -> Option<OwnedFd> {
    // SAFETY: pidfd_open takes (pid_t, unsigned int flags) and returns a new
    // descriptor, or -1 on failure (old kernel, process already gone).
    let fd = unsafe { syscall(SYS_PIDFD_OPEN, pid, 0_u32) };
    if fd < 0 {
        return None;
    }
    // SAFETY: the kernel just created this descriptor; nothing else owns it.
    Some(unsafe { OwnedFd::from_raw_fd(fd as c_int) })
}

/// The shell that started the watcher is gone (it was reparented), or the
/// Wayland session has ended.
fn session_gone(parent: u32) -> bool {
    if std::os::unix::process::parent_id() != parent {
        return true;
    }
    let dir = std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_default();
    if dir.is_empty() {
        return false;
    }
    let dir = PathBuf::from(dir);
    let signature = std::env::var("HYPRLAND_INSTANCE_SIGNATURE").unwrap_or_default();
    if session_ending(&dir, &signature) {
        return true;
    }
    let display = std::env::var_os("WAYLAND_DISPLAY").unwrap_or_default();
    !display.is_empty() && !dir.join(display).exists()
}

/// `scripts/sessionctl.sh` writes the Hyprland instance signature here just
/// before it stops the daemon and ends the session, so the daemon's exit is
/// not mistaken for a crash. A marker from an earlier login names another
/// instance and is ignored.
fn session_ending(runtime_dir: &Path, signature: &str) -> bool {
    !signature.is_empty()
        && fs::read_to_string(runtime_dir.join("minimal-session-ending"))
            .is_ok_and(|marker| marker.trim() == signature)
}

#[derive(Debug, PartialEq)]
enum Wait {
    Exited,
    SessionGone,
}

/// Blocks until `pid` exits. Wakes once a minute to notice the end of the
/// session; polls every 5 s only on kernels without pidfd.
fn wait_for_exit(pid: i32, parent: u32) -> Wait {
    let fd = pidfd(pid);
    loop {
        if session_gone(parent) {
            return Wait::SessionGone;
        }
        match &fd {
            Some(fd) => {
                let mut entry = PollFd {
                    fd: fd.as_raw_fd(),
                    events: POLLIN,
                    revents: 0,
                };
                // SAFETY: one valid pollfd that outlives the call.
                let ready = unsafe { poll(&mut entry, 1, 60_000) };
                if ready > 0 && entry.revents != 0 {
                    return Wait::Exited;
                }
                if ready < 0 {
                    // EINTR and the like: retry, without spinning.
                    thread::sleep(Duration::from_secs(1));
                }
            }
            None => {
                if !Path::new(&format!("/proc/{pid}")).exists() {
                    return Wait::Exited;
                }
                thread::sleep(Duration::from_secs(5));
            }
        }
    }
}

/// Opens `path` (created private, never through a symlink) and waits for an
/// exclusive flock on it. The lock lasts as long as the returned file. std
/// opens files close-on-exec, so a daemon started meanwhile does not keep it.
pub(crate) fn lock_exclusive(path: &Path) -> Result<fs::File> {
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir)?;
    }
    let file = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .mode(0o600)
        .custom_flags(O_NOFOLLOW)
        .open(path)?;
    // SAFETY: a valid descriptor; LOCK_EX, blocking.
    while unsafe { flock(file.as_raw_fd(), LOCK_EX) } != 0 {
        let err = std::io::Error::last_os_error();
        if err.kind() != ErrorKind::Interrupted {
            return Err(err.into());
        }
    }
    Ok(file)
}

/// One watcher per user. A new shell's watcher waits here until the previous
/// one has exited (it follows its shell, see `watch`).
fn watch_lock() -> Result<fs::File> {
    lock_exclusive(&state().join("wallpaper-watch.lock"))
}

fn restore() {
    if let Err(e) = wallpaper::ensure_daemon() {
        note(&format!("could not restart the daemon: {e}"));
        return;
    }
    // The wallpaper module reads the latest committed path while holding the
    // same mutation lock as selections. A video already above the daemon is
    // left playing; static wallpapers are repainted after a crash.
    if let Err(e) = wallpaper::repaint_after_daemon_restart() {
        note(&format!("could not repaint the wallpaper: {e}"));
    }
}

/// `minimal-native wallpaper watch`: runs until the shell or session ends.
pub fn watch() -> Result {
    let parent = std::os::unix::process::parent_id();
    // End with the shell: PR_SET_PDEATHSIG, SIGTERM. A parent that died
    // before this call is caught by `session_gone` below.
    // SAFETY: prctl with an option and one integer argument.
    unsafe { prctl(PR_SET_PDEATHSIG, SIGTERM) };
    let _lock = watch_lock()?;
    let daemon = wallpaper::daemon_name();
    let mut restarts: Vec<Instant> = Vec::new();
    loop {
        if session_gone(parent) {
            return Ok(());
        }
        let pid = match daemon_pid(daemon) {
            Some(v) => v,
            None => {
                // At login the shell starts the daemon itself; give it time
                // before starting one here.
                thread::sleep(Duration::from_secs(10));
                if daemon_pid(daemon).is_none() && !session_gone(parent) {
                    restore();
                    if daemon_pid(daemon).is_none() {
                        thread::sleep(Duration::from_secs(30));
                    }
                }
                continue;
            }
        };
        let waited = wait_for_exit(pid, parent);
        // Reap it if this watcher started it; otherwise this does nothing.
        // SAFETY: WNOHANG never blocks; a null status pointer is allowed.
        unsafe { waitpid(pid, std::ptr::null_mut(), WNOHANG) };
        if waited == Wait::SessionGone {
            return Ok(());
        }
        // The daemon also exits when the session ends; do not restart then.
        thread::sleep(Duration::from_secs(1));
        if session_gone(parent) {
            return Ok(());
        }
        note(&format!("{daemon} (pid {pid}) exited; restarting it"));
        restarts.retain(|at| at.elapsed() < RESTART_WINDOW);
        restarts.push(Instant::now());
        if restarts.len() > MAX_RESTARTS {
            note("restarted too often; waiting 10 minutes");
            thread::sleep(RESTART_WINDOW);
            restarts.clear();
        }
        restore();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process::Command;

    #[test]
    fn finds_its_own_process_by_command_name() {
        let comm = fs::read_to_string("/proc/self/comm").unwrap();
        let pid = daemon_pid(comm.trim_end()).unwrap();
        assert!(pid >= std::process::id() as i32);
        assert_eq!(daemon_pid("no-such-command-x"), None);
    }

    #[test]
    fn daemon_environment_must_match_runtime_and_display() {
        let env = b"OTHER=wayland-1\0WAYLAND_DISPLAY=wayland-2\0XDG_RUNTIME_DIR=/run/user/1000\0";
        assert!(same_wayland_session(env, b"/run/user/1000", b"wayland-2"));
        assert!(!same_wayland_session(env, b"/run/user/1000", b"wayland-1"));
        assert!(!same_wayland_session(
            env,
            b"/tmp/other-session",
            b"wayland-2"
        ));
    }

    #[test]
    fn only_this_sessions_marker_means_it_is_ending() {
        let dir = std::env::temp_dir().join(format!("minimal-ending-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        assert!(!session_ending(&dir, "abc"));
        fs::write(dir.join("minimal-session-ending"), "abc\n").unwrap();
        assert!(session_ending(&dir, "abc"));
        assert!(!session_ending(&dir, "next-login"));
        assert!(!session_ending(&dir, ""));
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn reads_the_process_state() {
        assert_eq!(process_state("42 (awww-daemon) S 1 42"), Some('S'));
        assert_eq!(process_state("42 (a) b) Z 1 42"), Some('Z'));
        assert_eq!(process_state("garbage"), None);
    }

    #[test]
    fn skips_an_unreaped_child() {
        let mut child = Command::new("sleep").arg("0").spawn().unwrap();
        let pid = child.id() as i32;
        let stat = format!("/proc/{pid}/stat");
        let started = Instant::now();
        while process_state(&fs::read_to_string(&stat).unwrap()) != Some('Z') {
            assert!(started.elapsed() < Duration::from_secs(5));
            thread::sleep(Duration::from_millis(10));
        }
        assert_ne!(daemon_pid("sleep"), Some(pid));
        child.wait().unwrap();
    }

    #[test]
    fn waits_for_a_process_to_exit() {
        let mut child = Command::new("sleep").arg("0.2").spawn().unwrap();
        let parent = std::os::unix::process::parent_id();
        let started = Instant::now();
        assert_eq!(wait_for_exit(child.id() as i32, parent), Wait::Exited);
        assert!(started.elapsed() >= Duration::from_millis(150));
        child.wait().unwrap();
    }

    #[test]
    fn rotates_a_full_log() {
        let name = format!("minimal-watch-{}", std::process::id());
        let dir = std::env::temp_dir().join(name);
        let path = dir.join("daemon.log");
        fs::create_dir_all(&dir).unwrap();
        fs::write(&path, vec![b'x'; LOG_LIMIT as usize + 1]).unwrap();
        let mut file = open_log(&path).unwrap();
        writeln!(file, "fresh").unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "fresh\n");
        assert_eq!(
            fs::metadata(dir.join("daemon.log.1")).unwrap().len(),
            LOG_LIMIT + 1
        );
        fs::remove_dir_all(&dir).unwrap();
    }
}
