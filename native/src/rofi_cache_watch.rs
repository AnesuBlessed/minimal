//! Keeps Rofi's desktop-entry cache fresh without walking every application
//! directory on the launcher's hot path.
//!
//! `minimal-native ctl toggle launcher` only compares the cache and this
//! watcher's dirty stamp. This process does the one-time startup reconciliation
//! and watches XDG application folders for changes while the shell is alive.

use crate::config::{xdg, Result};
use std::{
    env,
    ffi::CString,
    fs,
    io::Write,
    os::{
        fd::{AsRawFd, FromRawFd, OwnedFd},
        raw::{c_char, c_int, c_ulong, c_void},
        unix::{ffi::OsStrExt, fs::OpenOptionsExt},
    },
    path::{Path, PathBuf},
    time::SystemTime,
};

const IN_NONBLOCK: c_int = 0o4000;
const IN_CLOEXEC: c_int = 0o2000000;
const IN_ATTRIB: u32 = 0x4;
const IN_CLOSE_WRITE: u32 = 0x8;
const IN_MOVED_FROM: u32 = 0x40;
const IN_MOVED_TO: u32 = 0x80;
const IN_CREATE: u32 = 0x100;
const IN_DELETE: u32 = 0x200;
const IN_DELETE_SELF: u32 = 0x400;
const IN_MOVE_SELF: u32 = 0x800;
const IN_IGNORED: u32 = 0x8000;
const IN_Q_OVERFLOW: u32 = 0x4000;
const IN_ISDIR: u32 = 0x4000_0000;
const DIRECTORY_EVENTS: u32 = IN_CREATE | IN_MOVED_FROM | IN_MOVED_TO | IN_DELETE;
const ENTRY_EVENTS: u32 =
    IN_ATTRIB | IN_CLOSE_WRITE | IN_CREATE | IN_MOVED_FROM | IN_MOVED_TO | IN_DELETE;
const WATCH_MASK: u32 = ENTRY_EVENTS | DIRECTORY_EVENTS | IN_DELETE_SELF | IN_MOVE_SELF;
const MAX_WATCHES: usize = 512;
const MAX_DEPTH: usize = 16;
const SETTLE_MS: c_int = 120;
const POLLIN: i16 = 1;
/// prctl(2) option: deliver a signal when the parent thread dies.
const PR_SET_PDEATHSIG: c_int = 1;
/// The signal delivered by PR_SET_PDEATHSIG when the shell ends.
const SIGTERM: c_ulong = 15;

extern "C" {
    fn inotify_init1(flags: c_int) -> c_int;
    fn inotify_add_watch(fd: c_int, path: *const c_char, mask: u32) -> c_int;
    fn read(fd: c_int, buf: *mut c_void, count: usize) -> isize;
    fn poll(fds: *mut PollFd, nfds: c_ulong, timeout: c_int) -> c_int;
    fn prctl(option: c_int, ...) -> c_int;
}

#[repr(C)]
struct PollFd {
    fd: c_int,
    events: i16,
    revents: i16,
}

fn cache_path() -> PathBuf {
    xdg("XDG_CACHE_HOME", ".cache").join("rofi-drun-desktop.cache")
}

fn dirty_path() -> PathBuf {
    cache_path().with_file_name("rofi-drun-desktop.cache.dirty")
}

fn application_roots() -> Vec<PathBuf> {
    let mut roots = vec![xdg("XDG_DATA_HOME", ".local/share").join("applications")];
    let data_dirs = env::var_os("XDG_DATA_DIRS")
        .filter(|value| !value.is_empty())
        .unwrap_or_else(|| "/usr/local/share:/usr/share".into());
    roots.extend(
        env::split_paths(&data_dirs)
            .filter(|path| path.is_absolute())
            .map(|path| path.join("applications")),
    );
    roots
}

fn is_desktop_entry(name: &[u8]) -> bool {
    name.len() >= b".desktop".len()
        && name[name.len() - b".desktop".len()..].eq_ignore_ascii_case(b".desktop")
}

fn is_newer(path: &Path, since: SystemTime) -> bool {
    fs::metadata(path)
        .and_then(|metadata| metadata.modified())
        .is_ok_and(|modified| modified > since)
}

/// The initial reconciliation runs here, at shell startup, rather than each
/// time the launcher opens. Only directory timestamps and .desktop files
/// matter; icon trees and unrelated files cannot invalidate Rofi's cache.
fn tree_is_newer(path: &Path, since: SystemTime, depth: usize) -> bool {
    if is_newer(path, since) {
        return true;
    }
    let Ok(entries) = fs::read_dir(path) else {
        return false;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        if name.as_bytes().starts_with(b".") {
            continue;
        }
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        if kind.is_dir() && depth < MAX_DEPTH {
            if tree_is_newer(&entry.path(), since, depth + 1) {
                return true;
            }
        } else if (kind.is_file() || kind.is_symlink())
            && is_desktop_entry(name.as_bytes())
            && is_newer(&entry.path(), since)
        {
            return true;
        }
    }
    false
}

fn folders(roots: &[PathBuf], limit: usize) -> Vec<PathBuf> {
    let mut found = Vec::new();
    let mut seen = std::collections::HashSet::new();
    let mut pending: Vec<PathBuf> = roots.iter().rev().cloned().collect();
    while let Some(dir) = pending.pop() {
        if found.len() >= limit {
            break;
        }
        let Ok(canonical) = dir.canonicalize() else {
            continue;
        };
        if !canonical.is_dir() || !seen.insert(canonical.clone()) {
            continue;
        }
        if let Ok(entries) = fs::read_dir(&canonical) {
            let mut children: Vec<PathBuf> = entries
                .flatten()
                .filter(|entry| !entry.file_name().as_bytes().starts_with(b"."))
                .filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_dir()))
                .map(|entry| entry.path())
                .collect();
            children.sort();
            pending.extend(children.into_iter().rev());
        }
        found.push(canonical);
    }
    found
}

fn add_watches(fd: c_int, dirs: &[PathBuf]) {
    for dir in dirs {
        let Ok(path) = CString::new(dir.as_os_str().as_bytes()) else {
            continue;
        };
        // SAFETY: an inotify descriptor and a NUL-terminated path.
        unsafe { inotify_add_watch(fd, path.as_ptr(), WATCH_MASK) };
    }
}

fn relevant(mask: u32, name: &[u8]) -> bool {
    if mask & IN_Q_OVERFLOW != 0 {
        return true;
    }
    if mask & IN_IGNORED != 0 {
        return false;
    }
    if mask & (IN_DELETE_SELF | IN_MOVE_SELF) != 0 {
        return true;
    }
    if mask & IN_ISDIR != 0 {
        return mask & DIRECTORY_EVENTS != 0;
    }
    mask & ENTRY_EVENTS != 0 && is_desktop_entry(name)
}

/// Parses `struct inotify_event` records (wd, mask, cookie, len, name).
fn any_relevant(buffer: &[u8]) -> bool {
    let mut offset = 0;
    while offset + 16 <= buffer.len() {
        let mask = u32::from_ne_bytes(buffer[offset + 4..offset + 8].try_into().unwrap());
        let len = u32::from_ne_bytes(buffer[offset + 12..offset + 16].try_into().unwrap()) as usize;
        let end = offset + 16 + len;
        if end > buffer.len() {
            break;
        }
        let name = buffer[offset + 16..end]
            .split(|byte| *byte == 0)
            .next()
            .unwrap_or_default();
        if relevant(mask, name) {
            return true;
        }
        offset = end;
    }
    false
}

/// Waits for events and drains the current inotify queue.
fn wait_for_events(fd: c_int, timeout: c_int) -> bool {
    let mut poll_fd = PollFd {
        fd,
        events: POLLIN,
        revents: 0,
    };
    // SAFETY: one valid pollfd.
    if unsafe { poll(&mut poll_fd, 1, timeout) } <= 0 {
        return false;
    }
    let mut buffer = [0u8; 8192];
    let mut found = false;
    loop {
        // SAFETY: `buffer` is writable for the supplied length.
        let read_bytes = unsafe { read(fd, buffer.as_mut_ptr().cast(), buffer.len()) };
        if read_bytes <= 0 {
            break;
        }
        found |= any_relevant(&buffer[..read_bytes as usize]);
    }
    found
}

fn mark_dirty() -> std::io::Result<()> {
    let path = dirty_path();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(path)?;
    file.write_all(b"changed\n")?;
    file.flush()
}

fn reconcile(cache: &Path, roots: &[PathBuf]) -> std::io::Result<()> {
    let Ok(metadata) = fs::metadata(cache) else {
        // The launcher already forces Rofi to create a missing cache.
        return Ok(());
    };
    let modified = metadata.modified()?;
    if roots.iter().any(|root| tree_is_newer(root, modified, 0)) {
        mark_dirty()?;
    }
    Ok(())
}

pub fn watch() -> Result {
    // End with Quickshell if it exits. SAFETY: PR_SET_PDEATHSIG with SIGTERM.
    unsafe { prctl(PR_SET_PDEATHSIG, SIGTERM) };
    let raw = unsafe { inotify_init1(IN_NONBLOCK | IN_CLOEXEC) };
    if raw < 0 {
        return Err(std::io::Error::last_os_error().into());
    }
    // SAFETY: `raw` is a fresh inotify descriptor owned only by this process.
    let inotify = unsafe { OwnedFd::from_raw_fd(raw) };
    let fd = inotify.as_raw_fd();
    let roots = application_roots();
    add_watches(fd, &folders(&roots, MAX_WATCHES));
    if let Err(err) = reconcile(&cache_path(), &roots) {
        eprintln!("minimal-native: Rofi cache reconciliation failed: {err}");
    }

    loop {
        if !wait_for_events(fd, -1) {
            continue;
        }
        while wait_for_events(fd, SETTLE_MS) {}
        // Watch directories created by an app install before the next change.
        add_watches(fd, &folders(&roots, MAX_WATCHES));
        if let Err(err) = mark_dirty() {
            eprintln!("minimal-native: could not mark Rofi desktop cache dirty: {err}");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn event(mask: u32, name: &[u8]) -> Vec<u8> {
        let len = name.len().div_ceil(4) * 4;
        let mut bytes = Vec::new();
        for field in [1u32, mask, 0, len as u32] {
            bytes.extend_from_slice(&field.to_ne_bytes());
        }
        bytes.extend_from_slice(name);
        bytes.resize(16 + len, 0);
        bytes
    }

    #[test]
    fn only_desktop_entries_and_application_directories_invalidate() {
        assert!(relevant(IN_CLOSE_WRITE, b"browser.desktop"));
        assert!(relevant(IN_MOVED_TO, b"new.desktop"));
        assert!(relevant(IN_DELETE, b"removed.desktop"));
        assert!(relevant(IN_CREATE | IN_ISDIR, b"Utilities"));
        assert!(relevant(IN_Q_OVERFLOW, b""));
        assert!(!relevant(IN_CLOSE_WRITE, b"index.theme"));
        assert!(!relevant(IN_CREATE, b"unfinished.txt"));
        assert!(!relevant(IN_IGNORED, b""));
    }

    #[test]
    fn parses_batched_inotify_events() {
        let mut buffer = event(IN_CLOSE_WRITE, b"icon.png");
        assert!(!any_relevant(&buffer));
        buffer.extend(event(IN_CLOSE_WRITE, b"browser.desktop"));
        assert!(any_relevant(&buffer));
        assert!(!any_relevant(&event(IN_IGNORED, b"")));
    }

    #[test]
    fn startup_reconciliation_checks_desktop_files_but_not_other_assets() {
        use std::time::Duration;

        let root = env::temp_dir().join(format!("minimal-rofi-watch-{}", std::process::id()));
        let applications = root.join("applications");
        let sub = applications.join("sub");
        let theme = sub.join("index.theme");
        let entry = sub.join("browser.desktop");
        fs::create_dir_all(&sub).unwrap();
        fs::write(&theme, b"icon").unwrap();
        fs::write(&entry, b"app").unwrap();

        // Consecutive writes can share a timestamp. Keep both directories
        // unchanged so only the desktop entry can trigger reconciliation.
        let cache_time = SystemTime::UNIX_EPOCH + Duration::from_secs(1_700_000_000);
        let newer = cache_time + Duration::from_secs(2);
        let set_mtime =
            |path: &Path, time| fs::File::open(path).unwrap().set_modified(time).unwrap();
        for path in [&applications, &sub, &entry] {
            set_mtime(path, cache_time);
        }
        set_mtime(&theme, newer);
        assert!(!tree_is_newer(&applications, cache_time, 0));
        set_mtime(&entry, newer);
        assert!(tree_is_newer(&applications, cache_time, 0));
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn finds_nested_application_directories_without_hidden_trees() {
        let root = env::temp_dir().join(format!("minimal-rofi-folders-{}", std::process::id()));
        fs::create_dir_all(root.join("Utilities/Nested")).unwrap();
        fs::create_dir_all(root.join(".hidden")).unwrap();
        let found = folders(std::slice::from_ref(&root), MAX_WATCHES);
        assert_eq!(
            found,
            vec![
                root.canonicalize().unwrap(),
                root.join("Utilities").canonicalize().unwrap(),
                root.join("Utilities/Nested").canonicalize().unwrap(),
            ]
        );
        fs::remove_dir_all(root).unwrap();
    }
}
