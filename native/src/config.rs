use std::{
    env, fs,
    io,
    collections::HashSet,
    path::{Path, PathBuf},
    process::{Command, Output},
    os::{fd::AsRawFd, unix::fs::OpenOptionsExt},
};

pub type Result<T = ()> = std::result::Result<T, Box<dyn std::error::Error>>;

pub fn error(s: impl Into<String>) -> Box<dyn std::error::Error> {
    io::Error::other(s.into()).into()
}

pub fn home() -> PathBuf {
    PathBuf::from(env::var_os("HOME").expect("HOME must be set"))
}

pub fn xdg(key: &str, fallback: &str) -> PathBuf {
    env::var_os(key)
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(fallback))
}

pub fn state() -> PathBuf {
    xdg("XDG_STATE_HOME", ".local/state").join("zenith")
}

pub fn cache() -> PathBuf {
    xdg("XDG_CACHE_HOME", ".cache").join("zenith")
}

/// Greeter assets normally live in /var/lib; tests can use an isolated root.
pub fn shared() -> PathBuf {
    env::var_os("ZENITH_SHARED_DIR")
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/var/lib/zenith"))
}

pub fn root() -> PathBuf {
    env::var_os("ZENITH_ROOT")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(env!("CARGO_MANIFEST_DIR"))
                .parent()
                .unwrap()
                .to_path_buf()
        })
}

pub fn atomic(path: &Path, contents: impl AsRef<[u8]>) -> Result {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let temp = path.with_extension(format!("tmp-{}", std::process::id()));
    let result = (|| {
        fs::write(&temp, contents)?;
        fs::rename(&temp, path)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}

pub fn text(path: &Path) -> String {
    fs::read_to_string(path).unwrap_or_default().trim().into()
}

pub fn run(cmd: &str, args: &[&str]) -> io::Result<Output> {
    Command::new(cmd).args(args).output()
}

pub fn exists(cmd: &str) -> bool {
    run("which", &[cmd]).is_ok_and(|o| o.status.success())
}

/// Walk ordinary directories only. Symlinked files are allowed, but symlinked
/// directories are not followed: wallpaper libraries can contain cycles.
pub fn walk(dir: &Path) -> Vec<PathBuf> {
    fn visit(dir: &Path, seen: &mut HashSet<PathBuf>, files: &mut Vec<PathBuf>) {
        let Ok(canonical) = dir.canonicalize() else { return };
        if !seen.insert(canonical) { return; }
        if let Ok(entries) = fs::read_dir(dir) {
            for entry in entries.flatten() {
                let path = entry.path();
                let Ok(kind) = entry.file_type() else { continue };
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
        let file = fs::OpenOptions::new().read(true).write(true).create(true)
            .mode(0o600).open(dir.join("mutation.lock"))?;
        extern "C" { fn flock(fd: i32, operation: i32) -> i32; }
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
    use std::os::unix::fs::symlink;

    #[test]
    fn walk_does_not_follow_directory_symlink_cycles() {
        let dir = env::temp_dir().join(format!("zenith-walk-{}", std::process::id()));
        fs::create_dir_all(dir.join("sub")).unwrap();
        fs::write(dir.join("sub/image.png"), b"image").unwrap();
        symlink(&dir, dir.join("sub/loop")).unwrap();
        let result = walk(&dir);
        assert_eq!(result, vec![dir.join("sub/image.png")]);
        fs::remove_dir_all(dir).unwrap();
    }
}
