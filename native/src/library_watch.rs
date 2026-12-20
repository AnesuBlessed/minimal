//! `minimal-native wallpaper library-watch`: keeps the picker ready for new
//! wallpapers.
//!
//! Without it, a picture copied into the library only appeared once the
//! picker was opened: 0.7 s later the index was refreshed, and only then was
//! its thumbnail decoded while the picker was already on screen. This watcher,
//! started by the shell, sleeps on inotify until a file in a library folder is
//! finished (written and closed, moved in, moved out or deleted), waits for
//! the burst to settle, then refreshes the index and makes the missing
//! thumbnails at once. It prints `LIBRARY=changed` so the shell can reload its
//! visible previews. It ends with the shell.

use crate::{config::*, thumbs, wallpaper};
use std::{
    ffi::{CString, OsStr},
    fs,
    io::Write,
    os::{
        fd::{AsRawFd, FromRawFd, OwnedFd},
        raw::{c_char, c_int, c_ulong, c_void},
        unix::ffi::OsStrExt,
    },
    path::{Path, PathBuf},
};

const IN_NONBLOCK: c_int = 0o4000;
const IN_CLOEXEC: c_int = 0o2000000;
const IN_CLOSE_WRITE: u32 = 0x8;
const IN_MOVED_FROM: u32 = 0x40;
const IN_MOVED_TO: u32 = 0x80;
const IN_CREATE: u32 = 0x100;
const IN_DELETE: u32 = 0x200;
const IN_DELETE_SELF: u32 = 0x400;
const IN_MOVE_SELF: u32 = 0x800;
const IN_IGNORED: u32 = 0x8000;
const IN_ISDIR: u32 = 0x4000_0000;
const IN_Q_OVERFLOW: u32 = 0x4000;
const MOVES: u32 = IN_MOVED_FROM | IN_MOVED_TO | IN_MOVE_SELF;
const DELETES: u32 = IN_DELETE | IN_DELETE_SELF;
/// Events that mean a finished file appeared or went away.
const FINISHED: u32 = IN_CLOSE_WRITE | MOVES | DELETES;
const WATCH_MASK: u32 = FINISHED | IN_CREATE;
/// A wallpaper folder can hold a deep tree of sub-folders; inotify watches
/// are a per-user kernel budget shared with every other program.
const MAX_WATCHES: usize = 512;
/// A copy of many files arrives as a burst; act once it is quiet this long.
/// Only finished files count (close-after-write, moves, deletes), so a short
/// pause is safe even for a large file that is still being copied: its
/// creation is ignored and its final close arrives when it is complete.
const SETTLE_MS: c_int = 300;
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

// Only directory changes need a second tree walk to register watches.
#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
enum Change {
    None,
    Files,
    Folders,
}

fn change(mask: u32, name: &[u8]) -> Change {
    if mask & IN_IGNORED != 0 {
        return Change::None;
    }
    if mask & (IN_Q_OVERFLOW | IN_MOVE_SELF | IN_DELETE_SELF) != 0
        || mask & IN_ISDIR != 0 && mask & (IN_CREATE | MOVES | DELETES) != 0
    {
        return Change::Folders;
    }
    // IN_CREATE alone fires before the file is ready. Ignore editor
    // temporaries, metadata and other files discovery would skip.
    let path = Path::new(OsStr::from_bytes(name));
    if mask & FINISHED != 0 && (wallpaper::is_picture(path) || wallpaper::is_video(path)) {
        Change::Files
    } else {
        Change::None
    }
}

fn u32_at(buffer: &[u8], at: usize) -> u32 {
    u32::from_ne_bytes([buffer[at], buffer[at + 1], buffer[at + 2], buffer[at + 3]])
}

/// Walks a raw inotify buffer: `struct inotify_event` is wd, mask, cookie and
/// len (four 32-bit fields) followed by `len` name bytes.
fn changes(buffer: &[u8]) -> Change {
    let mut result = Change::None;
    let mut offset = 0;
    while offset + 16 <= buffer.len() {
        let mask = u32_at(buffer, offset + 4);
        let len = u32_at(buffer, offset + 12) as usize;
        let start = offset + 16;
        let Some(name) = buffer.get(start..start.saturating_add(len)) else {
            break;
        };
        let end = name.iter().position(|b| *b == 0).unwrap_or(len);
        result = result.max(change(mask, &name[..end]));
        offset = start + len;
    }
    result
}

/// Every library folder to watch: the roots and their sub-folders, skipping
/// hidden ones, at most `limit`.
fn folders(roots: &[PathBuf], limit: usize) -> Vec<PathBuf> {
    let mut found = Vec::new();
    let mut seen = std::collections::HashSet::new();
    let mut pending: Vec<PathBuf> = roots.iter().rev().cloned().collect();
    while let Some(dir) = pending.pop() {
        if found.len() >= limit {
            break;
        }
        let canonical = match dir.canonicalize() {
            Ok(v) => v,
            _ => continue,
        };
        if !canonical.is_dir() || !seen.insert(canonical) {
            continue;
        }
        if let Ok(entries) = fs::read_dir(&dir) {
            let mut children: Vec<PathBuf> = entries
                .flatten()
                .filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_dir()))
                .filter(|entry| !entry.file_name().as_bytes().starts_with(b"."))
                .map(|entry| entry.path())
                .collect();
            children.sort();
            pending.extend(children.into_iter().rev());
        }
        found.push(dir);
    }
    found
}

/// A watch follows the inode even if the folder leaves the library. Build
/// a fresh set on directory changes so moved folders stop consuming watches.
fn watch_folders(roots: &[PathBuf]) -> Result<OwnedFd> {
    // The shell's seeding job starts later. Polling an empty watch set
    // would miss the very first additions until the next login.
    for root in roots {
        fs::create_dir_all(root)?;
    }
    // SAFETY: inotify_init1 returns a new descriptor or -1.
    let raw = unsafe { inotify_init1(IN_NONBLOCK | IN_CLOEXEC) };
    if raw < 0 {
        return Err(std::io::Error::last_os_error().into());
    }
    // SAFETY: the descriptor just created is owned only here.
    let inotify = unsafe { OwnedFd::from_raw_fd(raw) };
    let mut watching = false;
    for dir in folders(roots, MAX_WATCHES) {
        let path = CString::new(dir.as_os_str().as_bytes())?;
        // SAFETY: a valid inotify descriptor and a NUL-terminated path.
        if unsafe { inotify_add_watch(raw, path.as_ptr(), WATCH_MASK) } >= 0 {
            watching = true;
        } else if roots.contains(&dir) {
            return Err(std::io::Error::last_os_error().into());
        }
    }
    if !watching {
        return Err(error("No wallpaper directory to watch"));
    }
    Ok(inotify)
}

/// Waits up to `timeout` ms (-1: forever) for events and reports whether any
/// relevant one arrived. Drains everything that is queued.
fn wait_for_events(fd: c_int, timeout: c_int) -> Change {
    let mut poll_fd = PollFd {
        fd,
        events: POLLIN,
        revents: 0,
    };
    // SAFETY: one valid pollfd.
    if unsafe { poll(&mut poll_fd, 1, timeout) } <= 0 {
        return Change::None;
    }
    let mut buffer = [0u8; 8192];
    let mut found = Change::None;
    loop {
        // SAFETY: reading into a buffer of the stated size.
        let read_bytes = unsafe { read(fd, buffer.as_mut_ptr().cast(), buffer.len()) };
        if read_bytes <= 0 {
            break;
        }
        found = found.max(changes(&buffer[..read_bytes as usize]));
    }
    found
}

fn refresh() {
    if let Err(err) = thumbs::generate_quiet() {
        eprintln!("minimal-native: library refresh failed: {err}");
    }
    let mut stdout = std::io::stdout();
    // The shell may have gone; PDEATHSIG ends this process soon after.
    if writeln!(stdout, "LIBRARY=changed").is_ok() {
        let _ = stdout.flush();
    }
}

pub fn watch() -> Result {
    // SAFETY: prctl(PR_SET_PDEATHSIG, SIGTERM): end with the shell.
    unsafe { prctl(PR_SET_PDEATHSIG, SIGTERM) };
    let roots = wallpaper::roots();
    let mut inotify = watch_folders(&roots)?;
    loop {
        let fd = inotify.as_raw_fd();
        let mut batch = wait_for_events(fd, -1);
        if batch == Change::None {
            continue;
        }
        loop {
            let next = wait_for_events(fd, SETTLE_MS);
            if next == Change::None {
                break;
            }
            batch = batch.max(next);
        }
        if batch == Change::Folders {
            drop(inotify);
            inotify = watch_folders(&roots)?;
        }
        refresh();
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
    fn only_finished_files_and_new_folders_count() {
        assert_eq!(change(IN_CLOSE_WRITE, b"winter.JPG"), Change::Files);
        assert_eq!(change(IN_MOVED_TO, b"clip.mp4"), Change::Files);
        assert_eq!(change(IN_DELETE, b"sky.webp"), Change::Files);
        assert_eq!(change(IN_CREATE | IN_ISDIR, b"Art"), Change::Folders);
        assert_eq!(change(IN_CREATE, b"winter.jpg"), Change::None);
        assert_eq!(change(IN_CLOSE_WRITE, b".download.part"), Change::None);
        assert_eq!(change(IN_DELETE, b"readme.txt"), Change::None);
        assert_eq!(change(IN_Q_OVERFLOW, b""), Change::Folders);
    }

    #[test]
    fn parses_a_buffer_of_events() {
        let mut buffer = event(IN_CREATE, b"half.jpg");
        assert_eq!(changes(&buffer), Change::None);
        buffer.extend(event(IN_CLOSE_WRITE, b"half.jpg"));
        assert_eq!(changes(&buffer), Change::Files);
        buffer.extend(event(IN_MOVED_TO | IN_ISDIR, b"new"));
        assert_eq!(changes(&buffer), Change::Folders);
        assert_eq!(changes(&event(IN_IGNORED, b"")), Change::None);
    }

    #[test]
    fn an_absent_library_gets_a_live_watch_before_seeding() {
        let root = std::env::temp_dir().join(format!("minimal-new-library-{}", std::process::id()));
        let watch = watch_folders(std::slice::from_ref(&root)).unwrap();
        fs::write(root.join("first.jpg"), b"finished").unwrap();
        assert_eq!(wait_for_events(watch.as_raw_fd(), 1000), Change::Files);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn watches_sub_folders_but_not_hidden_ones() {
        let dir = std::env::temp_dir().join(format!("minimal-library-{}", std::process::id()));
        fs::create_dir_all(dir.join("Anime/Night")).unwrap();
        fs::create_dir_all(dir.join(".thumbnails")).unwrap();
        let roots = vec![dir.clone(), dir.join("missing")];
        let watched = folders(&roots, MAX_WATCHES);
        let expected = [dir.clone(), dir.join("Anime"), dir.join("Anime/Night")];
        assert_eq!(watched, expected);
        assert_eq!(folders(&roots, 1), vec![dir.clone()]);
        fs::remove_dir_all(&dir).unwrap();
    }
}
