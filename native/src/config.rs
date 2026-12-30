use std::{
    collections::HashSet,
    env, fs, io,
    os::{
        fd::{AsRawFd, FromRawFd, OwnedFd},
        unix::fs::OpenOptionsExt,
    },
    path::{Path, PathBuf},
    process::{Command, Output, Stdio},
    time::{Duration, Instant},
};

pub type Result<T = ()> = std::result::Result<T, Box<dyn std::error::Error>>;

pub fn error(s: impl Into<String>) -> Box<dyn std::error::Error> {
    io::Error::other(s.into()).into()
}

/// The user's home: `$HOME`, else the passwd entry, else the temp dir. Some
/// launchers (systemd units, `env -i`) start helpers without HOME, and a panic
/// there would abort a wallpaper or theme change half-way.
pub fn home() -> PathBuf {
    if let Some(home) = env::var_os("HOME").filter(|value| !value.is_empty()) {
        return PathBuf::from(home);
    }
    extern "C" {
        fn geteuid() -> u32;
    }
    let uid = unsafe { geteuid() };
    fs::read_to_string("/etc/passwd")
        .ok()
        .and_then(|passwd| passwd_home(&passwd, uid))
        .unwrap_or_else(env::temp_dir)
}

fn passwd_home(passwd: &str, uid: u32) -> Option<PathBuf> {
    passwd.lines().find_map(|line| {
        let fields: Vec<&str> = line.split(':').collect();
        (fields.len() >= 7
            && fields[2].parse::<u32>().ok() == Some(uid)
            && fields[5].starts_with('/'))
        .then(|| PathBuf::from(fields[5]))
    })
}

pub fn xdg(key: &str, fallback: &str) -> PathBuf {
    env::var_os(key)
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(fallback))
}

pub fn state() -> PathBuf {
    xdg("XDG_STATE_HOME", ".local/state").join("minimal")
}

pub fn cache() -> PathBuf {
    xdg("XDG_CACHE_HOME", ".cache").join("minimal")
}

/// Identity for disposable image caches. A restored modification time alone
/// cannot hide a replacement or an in-place edit. Skip coarse timestamps.
pub fn image_stamp(file: &fs::Metadata) -> Option<serde_json::Value> {
    use std::os::unix::fs::MetadataExt;
    if !file.is_file() || file.ino() == 0 || (file.mtime_nsec() == 0 && file.ctime_nsec() == 0) {
        return None;
    }
    const STAMP_VERSION: u8 = 1;
    Some(serde_json::json!([
        STAMP_VERSION,
        file.dev(),
        file.ino(),
        file.len(),
        file.mtime(),
        file.mtime_nsec(),
        file.ctime(),
        file.ctime_nsec()
    ]))
}

/// Greeter assets normally live in /var/lib; tests can use an isolated root.
pub fn shared() -> PathBuf {
    env::var_os("MINIMAL_SHARED_DIR")
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/var/lib/minimal"))
}

/// Atomically replace `path`: write a unique sibling temporary file, flush it
/// to disk, then rename it over the target. The temporary name keeps the full
/// file name, so `a.json` and `a.conf` in one directory never collide.
/// Wallpaper and palette outputs go through `transaction.rs`; this durable
/// single-file variant is kept for other configuration writers.
#[allow(dead_code)]
pub fn atomic(path: &Path, contents: impl AsRef<[u8]>) -> Result {
    replace_file(path, contents.as_ref(), true)
}

/// Like [`atomic`], but without `fsync`. For frequently rewritten runtime
/// state (the notification snapshot, rewritten ~30 times a second while
/// animating) where readers only need never to see a partial file.
pub fn atomic_runtime(path: &Path, contents: impl AsRef<[u8]>) -> Result {
    replace_file(path, contents.as_ref(), false)
}

fn replace_file(path: &Path, contents: &[u8], durable: bool) -> Result {
    use std::io::Write;
    use std::sync::atomic::{AtomicUsize, Ordering};
    static NEXT: AtomicUsize = AtomicUsize::new(0);

    let parent = match path.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent.to_path_buf(),
        _ => PathBuf::from("."),
    };
    fs::create_dir_all(&parent)?;
    let name = path
        .file_name()
        .ok_or_else(|| error(format!("Not a file path: {}", path.display())))?
        .to_string_lossy()
        .into_owned();
    let temp = parent.join(format!(
        ".{name}.tmp-{}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    let result = (|| -> Result {
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&temp)?;
        file.write_all(contents)?;
        if durable {
            file.sync_all()?;
        }
        fs::rename(&temp, path)?;
        if durable {
            // Persist the rename itself; failure here is not fatal.
            if let Ok(dir) = fs::File::open(&parent) {
                let _ = dir.sync_all();
            }
        }
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temp);
    }
    result
}

pub fn text(path: &Path) -> String {
    fs::read_to_string(path).unwrap_or_default().trim().into()
}

pub fn run(cmd: &str, args: &[&str]) -> io::Result<Output> {
    Command::new(cmd).args(args).output()
}

/// Longest a single ffmpeg frame grab may take. A broken or network-mounted
/// video must not hang a wallpaper change or thumbnail scan.
pub const FFMPEG_TIMEOUT: Duration = Duration::from_secs(20);

/// Write one frame of `source`, `seek` seconds in, to `target` with ffmpeg.
/// `-nostdin` and a null stdin keep ffmpeg from consuming the caller's input
/// (it reads keyboard commands from stdin by default).
pub fn ffmpeg_frame(source: &Path, target: &Path, seek: &str, filters: &[&str]) -> bool {
    if !exists("ffmpeg") {
        return false;
    }
    let child = Command::new("ffmpeg")
        .args(["-nostdin", "-y", "-loglevel", "error", "-ss", seek, "-i"])
        .arg(source)
        .args(["-vframes", "1"])
        .args(filters)
        .arg(target)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .spawn();
    let ok = match child {
        Ok(child) => wait_with_timeout(child, FFMPEG_TIMEOUT),
        Err(_) => false,
    };
    if !ok {
        let _ = fs::remove_file(target);
    }
    ok && target.is_file()
}

extern "C" {
    fn minimal_pidfd_open(pid: i32) -> i32;
    fn minimal_pidfd_poll(fd: i32, timeout_ms: i32) -> i32;
}

/// A Linux exit notification for a process we can identify by pid.
pub(crate) struct ExitEvent(OwnedFd);

impl ExitEvent {
    pub fn open(pid: i32) -> Option<Self> {
        // SAFETY: the wrapper takes a pid and returns a fresh fd or -1.
        let fd = unsafe { minimal_pidfd_open(pid) };
        // SAFETY: ownership of a successful pidfd_open passes to us.
        (fd >= 0).then(|| Self(unsafe { OwnedFd::from_raw_fd(fd) }))
    }

    pub fn wait(&self, timeout: Duration) -> io::Result<bool> {
        let ms = timeout.as_nanos().div_ceil(1_000_000).min(i32::MAX as u128);
        // SAFETY: the borrowed descriptor stays open throughout poll.
        match unsafe { minimal_pidfd_poll(self.0.as_raw_fd(), ms as i32) } {
            -1 => Err(io::Error::last_os_error()),
            n => Ok(n > 0),
        }
    }
}

/// Wait for `child`, killing it after `limit`. True only on a zero exit.
pub fn wait_with_timeout(child: std::process::Child, limit: Duration) -> bool {
    let exit = ExitEvent::open(child.id() as i32);
    wait_for_child(child, limit, exit)
}

fn wait_for_child(
    mut child: std::process::Child,
    limit: Duration,
    mut exit: Option<ExitEvent>,
) -> bool {
    let started = Instant::now();
    let mut delay = Duration::from_millis(1);
    loop {
        match child.try_wait() {
            Ok(Some(status)) => return status.success(),
            Ok(None) => {}
            Err(_) => break,
        }
        let remaining = limit.saturating_sub(started.elapsed());
        if remaining.is_zero() {
            break;
        }
        if let Some(event) = &exit {
            // try_wait owns the exit status and reaps the child. Recheck the
            // deadline after signals or a timeout instead of extending it.
            match event.wait(remaining) {
                Ok(_) => continue,
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(_) => exit = None,
            }
        }
        std::thread::sleep(delay.min(remaining));
        delay = (delay * 2).min(Duration::from_millis(20));
    }
    let _ = child.kill();
    let _ = child.wait();
    false
}

/// True when `cmd` resolves to an executable file, searching `PATH` directly
/// instead of spawning `which` (not guaranteed on minimal systems).
pub fn exists(cmd: &str) -> bool {
    if cmd.is_empty() {
        return false;
    }
    if cmd.contains('/') {
        return is_executable(Path::new(cmd));
    }
    env::var_os("PATH").is_some_and(|paths| {
        env::split_paths(&paths)
            .filter(|dir| !dir.as_os_str().is_empty())
            .any(|dir| is_executable(&dir.join(cmd)))
    })
}

fn is_executable(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt;
    fs::metadata(path).is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
}

/// Walk ordinary directories only. Symlinked files are allowed, but symlinked
/// directories are not followed: wallpaper libraries can contain cycles.
pub fn walk(dir: &Path) -> Vec<PathBuf> {
    fn visit(dir: &Path, seen: &mut HashSet<PathBuf>, files: &mut Vec<PathBuf>) {
        let canonical = match dir.canonicalize() {
            Ok(v) => v,
            _ => return,
        };
        if !seen.insert(canonical) {
            return;
        }
        if let Ok(entries) = fs::read_dir(dir) {
            for entry in entries.flatten() {
                let path = entry.path();
                let kind = match entry.file_type() {
                    Ok(v) => v,
                    _ => continue,
                };
                if kind.is_dir() {
                    visit(&path, seen, files);
                } else if kind.is_file() || (kind.is_symlink() && path.is_file()) {
                    files.push(path);
                }
            }
        }
    }
    let mut files = Vec::new();
    visit(dir, &mut HashSet::new(), &mut files);
    files
}

/// Cross-process lock for wallpaper, palette and crop mutations. The kernel
/// releases it even when a helper crashes; never unlink the lock file.
pub struct MutationLock(std::fs::File);
impl MutationLock {
    pub fn acquire() -> Result<Self> {
        let dir = state();
        fs::create_dir_all(&dir)?;
        let file = fs::OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .mode(0o600)
            .open(dir.join("mutation.lock"))?;
        extern "C" {
            fn flock(fd: i32, operation: i32) -> i32;
        }
        const LOCK_EX: i32 = 2;
        if unsafe { flock(file.as_raw_fd(), LOCK_EX) } != 0 {
            return Err(io::Error::last_os_error().into());
        }
        Ok(Self(file))
    }
}
impl Drop for MutationLock {
    fn drop(&mut self) {
        // Closing the descriptor releases the lock; reading it keeps the field
        // intentional and avoids a dead-code warning.
        let _ = self.0.as_raw_fd();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn passwd_home_matches_the_uid_exactly() {
        let passwd = "root:x:0:0:root:/root:/bin/bash\nann:x:1000:1000::/home/ann:/bin/zsh\nbob:x:10000:10000::relative:/bin/sh\n";
        assert_eq!(
            super::passwd_home(passwd, 1000),
            Some(PathBuf::from("/home/ann"))
        );
        assert_eq!(super::passwd_home(passwd, 0), Some(PathBuf::from("/root")));
        assert_eq!(super::passwd_home(passwd, 10000), None);
        assert_eq!(super::passwd_home(passwd, 42), None);
    }

    #[test]
    fn timeouts_and_exit_status_still_work_without_pidfds() {
        for (command, success) in [("true", true), ("false", false)] {
            let child = Command::new(command).spawn().unwrap();
            assert_eq!(
                super::wait_for_child(child, Duration::from_secs(5), None),
                success
            );
        }
        let child = Command::new("sleep").arg("30").spawn().unwrap();
        let stat = format!("/proc/{}/stat", child.id());
        assert!(!super::wait_for_child(
            child,
            Duration::from_millis(20),
            None
        ));
        assert!(!std::path::Path::new(&stat).exists());
    }

    #[test]
    fn a_hung_child_is_killed_at_the_timeout() {
        let child = Command::new("sleep").arg("30").spawn().unwrap();
        let started = Instant::now();
        assert!(!super::wait_with_timeout(child, Duration::from_millis(200)));
        assert!(started.elapsed() < Duration::from_secs(5));
        let child = Command::new("true").spawn().unwrap();
        assert!(super::wait_with_timeout(child, Duration::from_secs(5)));
        let child = Command::new("false").spawn().unwrap();
        assert!(!super::wait_with_timeout(child, Duration::from_secs(5)));
    }

    use std::os::unix::fs::symlink;

    #[test]
    fn walk_does_not_follow_directory_symlink_cycles() {
        let dir = env::temp_dir().join(format!("minimal-walk-{}", std::process::id()));
        fs::create_dir_all(dir.join("sub")).unwrap();
        fs::write(dir.join("sub/image.png"), b"image").unwrap();
        symlink(&dir, dir.join("sub/loop")).unwrap();
        let result = walk(&dir);
        assert_eq!(result, vec![dir.join("sub/image.png")]);
        fs::remove_dir_all(dir).unwrap();
    }

    fn scratch(name: &str) -> PathBuf {
        let dir = env::temp_dir().join(format!("minimal-config-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn atomic_replaces_content_without_leaving_temporaries() {
        let dir = scratch("atomic");
        let target = dir.join("palette.json");
        atomic(&target, b"one").unwrap();
        atomic(&target, b"two").unwrap();
        atomic(&dir.join("palette.conf"), b"three").unwrap();
        assert_eq!(fs::read(&target).unwrap(), b"two");
        let mut names: Vec<String> = fs::read_dir(&dir)
            .unwrap()
            .flatten()
            .map(|entry| entry.file_name().to_string_lossy().into_owned())
            .collect();
        names.sort();
        assert_eq!(names, vec!["palette.conf", "palette.json"]);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn exists_checks_executable_bit_and_paths() {
        use std::os::unix::fs::PermissionsExt;
        let dir = scratch("exists");
        let tool = dir.join("tool");
        fs::write(&tool, b"#!/bin/sh\n").unwrap();
        fs::set_permissions(&tool, fs::Permissions::from_mode(0o644)).unwrap();
        assert!(!exists(tool.to_str().unwrap()));
        fs::set_permissions(&tool, fs::Permissions::from_mode(0o755)).unwrap();
        assert!(exists(tool.to_str().unwrap()));
        assert!(!exists(""));
        assert!(exists("sh"));
        assert!(!exists("minimal-definitely-not-a-command"));
        fs::remove_dir_all(dir).unwrap();
    }
}
