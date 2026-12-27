//! One resident watcher for the services that used to need a native process
//! each: wallpaper-daemon crash recovery, new wallpaper library files and
//! Rofi's desktop-entry cache. Sharing one binary mapping and event loop
//! supervisor keeps the login session from carrying three copies of the
//! native helper.
//!
//! The two inotify loops run on small stacks beside the daemon watcher. If a
//! loop fails (for example the wallpaper library is not mounted yet) it logs
//! and retries on its own, so a temporary library failure does not restart
//! the daemon watcher. The process still ends with the shell and when the
//! session ends; the shell restarts it only if the whole helper exits
//! abnormally.

use crate::config::Result;
use crate::{daemon_watch, library_watch, rofi_cache_watch};
use std::{thread, time::Duration};

const RETRY: Duration = Duration::from_secs(60);
const WORKER_STACK: usize = 256 * 1024;

fn retry_on_error(name: &str, run: fn() -> Result) {
    loop {
        if let Err(err) = run() {
            eprintln!("minimal-native: {name} stopped: {err}");
            thread::sleep(RETRY);
        } else {
            return;
        }
    }
}

pub fn watch() -> Result {
    for (name, run) in [
        (
            "wallpaper library watcher",
            library_watch::watch as fn() -> Result,
        ),
        (
            "Rofi cache watcher",
            rofi_cache_watch::watch as fn() -> Result,
        ),
    ] {
        thread::Builder::new()
            .name(name.into())
            .stack_size(WORKER_STACK)
            .spawn(move || retry_on_error(name, run))?;
    }
    daemon_watch::watch()
}
