//! Staged, recoverable publication of wallpaper and theme files.
//!
//! Individual renames are atomic; multiple unrelated paths and the compositor
//! cannot share a kernel transaction. A durable undo journal lets the next
//! mutation recover if publication is interrupted between those renames.
use crate::config::{error, Result};
use serde_json::{json, Value};
use std::{
    ffi::OsString,
    fs::{self, File, OpenOptions},
    io::{self, Write},
    os::unix::{
        ffi::{OsStrExt, OsStringExt},
        fs::{symlink, DirBuilderExt, OpenOptionsExt, PermissionsExt},
    },
    path::{Path, PathBuf},
};

fn encode_path(path: &Path) -> String {
    path.as_os_str()
        .as_bytes()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}
fn decode_path(value: &str) -> Result<PathBuf> {
    let (pairs, rest) = value.as_bytes().as_chunks::<2>();
    if !rest.is_empty() || !value.is_ascii() {
        return Err(error("Invalid transaction path"));
    }
    let bytes = pairs
        .iter()
        .map(|pair| {
            let hex = std::str::from_utf8(pair).map_err(|_| error("Invalid transaction path"))?;
            u8::from_str_radix(hex, 16).map_err(|_| error("Invalid transaction path"))
        })
        .collect::<Result<Vec<_>>>()?;
    Ok(PathBuf::from(OsString::from_vec(bytes)))
}
fn sync_dir(path: &Path) -> Result {
    File::open(path)?.sync_all()?;
    Ok(())
}
fn write_durable(path: &Path, bytes: &[u8]) -> Result {
    let mut file = File::create(path)?;
    file.write_all(bytes)?;
    file.sync_all()?;
    Ok(())
}
fn write_journal(dir: &Path, value: &Value) -> Result {
    let temp = dir.join("journal.tmp");
    write_durable(&temp, &serde_json::to_vec(value)?)?;
    fs::rename(temp, dir.join("journal.json"))?;
    sync_dir(dir)
}

/// Install a staged file through a sibling temporary file so rename works
/// even when the state directory and destination are on different filesystems.
fn prepare_sibling(
    source: &Path,
    target: &Path,
    mode: u32,
    serial: usize,
) -> Result<(PathBuf, File)> {
    let parent = target
        .parent()
        .ok_or_else(|| error("Target has no parent"))?;
    fs::create_dir_all(parent)?;
    let temp = parent.join(format!(".minimal-txn-{}-{serial}.tmp", std::process::id()));
    let result = (|| {
        let mut input = File::open(source)?;
        let mut output = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(mode & 0o7777)
            .open(&temp)?;
        io::copy(&mut input, &mut output)?;
        output.set_permissions(fs::Permissions::from_mode(mode & 0o7777))?;
        Ok((temp.clone(), output))
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temp);
    }
    result
}
fn replace_file(source: &Path, target: &Path, mode: u32, serial: usize) -> Result {
    let (temp, output) = prepare_sibling(source, target, mode, serial)?;
    let result = (|| {
        output.sync_all()?;
        fs::rename(&temp, target)?;
        sync_dir(
            target
                .parent()
                .ok_or_else(|| error("Target has no parent"))?,
        )
    })();
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}

// Group independent flushes so the filesystem can satisfy several fsyncs
// with one disk barrier. Always join before advancing the undo journal.
fn flush_batch(files: &[File]) -> io::Result<()> {
    if files.len() < 4 {
        return files.iter().try_for_each(File::sync_all);
    }
    std::thread::scope(|scope| {
        let mut workers = Vec::new();
        for chunk in files.chunks(files.len().div_ceil(4)) {
            workers.push(
                std::thread::Builder::new()
                    .spawn_scoped(scope, move || chunk.iter().try_for_each(File::sync_all))?,
            );
        }
        for worker in workers {
            worker
                .join()
                .map_err(|_| io::Error::other("transaction flush stopped"))??;
        }
        Ok(())
    })
}

pub struct FileTransaction {
    dir: PathBuf,
    targets: Vec<PathBuf>,
    sibling_temps: Vec<PathBuf>,
    prepared: bool,
}

impl FileTransaction {
    pub fn new(base: &Path) -> Result<Self> {
        fs::create_dir_all(base)?;
        let dir = base.join("pending-transaction");
        if fs::symlink_metadata(&dir).is_ok() {
            return Err(error("An unfinished Minimal transaction needs recovery"));
        }
        fs::DirBuilder::new().mode(0o700).create(&dir)?;
        sync_dir(base)?;
        Ok(Self {
            dir,
            targets: Vec::new(),
            sibling_temps: Vec::new(),
            prepared: false,
        })
    }

    /// Register a target and return the private path where its new bytes are
    /// to be generated. No live consumer sees the staged file.
    pub fn stage_path(&mut self, target: &Path) -> Result<PathBuf> {
        if self.prepared || !target.is_absolute() || self.targets.iter().any(|p| p == target) {
            return Err(error(format!(
                "Invalid or duplicate transaction target: {}",
                target.display()
            )));
        }
        let staged = self.dir.join(format!("new-{}", self.targets.len()));
        self.targets.push(target.to_path_buf());
        Ok(staged)
    }
    pub fn stage(&mut self, target: &Path, data: impl AsRef<[u8]>) -> Result {
        let path = self.stage_path(target)?;
        // prepare() flushes all staged files before the journal is published.
        fs::write(path, data)?;
        Ok(())
    }
    pub fn scratch(&self, name: &str) -> PathBuf {
        self.dir.join(name)
    }

    /// Back up every old value before the renderer or any destination changes.
    /// `renderer` records the previous desktop selection for crash recovery.
    pub fn prepare(&mut self, renderer: Option<(&str, &str)>) -> Result {
        let mut entries = Vec::with_capacity(self.targets.len());
        let mut files = Vec::new();
        for (i, target) in self.targets.iter().enumerate() {
            let staged = self.dir.join(format!("new-{i}"));
            files.push(File::open(&staged)?);
            let old = match fs::symlink_metadata(target) {
                Ok(meta) if meta.file_type().is_symlink() => {
                    json!({"kind":"symlink", "link":encode_path(&fs::read_link(target)?)})
                }
                Ok(meta) if meta.is_file() => {
                    let backup = self.dir.join(format!("old-{i}"));
                    fs::copy(target, &backup)?;
                    files.push(File::open(backup)?);
                    json!({"kind":"file", "mode":meta.permissions().mode() & 0o7777})
                }
                Ok(_) => {
                    return Err(error(format!(
                        "Transaction target is not a file: {}",
                        target.display()
                    )))
                }
                Err(err) if err.kind() == io::ErrorKind::NotFound => json!({"kind":"absent"}),
                Err(err) => return Err(err.into()),
            };
            let mode = old["mode"].as_u64().unwrap_or(0o644) as u32;
            // Validate destination permissions and space before touching the renderer.
            let (sibling, output) = prepare_sibling(&staged, target, mode, i)?;
            files.push(output);
            self.sibling_temps.push(sibling.clone());
            entries.push(
                json!({"target":encode_path(target), "staged":encode_path(&sibling), "old":old}),
            );
        }
        flush_batch(&files)?;
        self.flush_parents()?;
        let renderer =
            renderer.map(|(previous, monitor)| json!({"previous":previous,"monitor":monitor}));
        let journal =
            json!({"version":1, "status":"pending", "entries":entries, "renderer":renderer});
        write_journal(&self.dir, &journal)?;
        self.prepared = true;
        Ok(())
    }

    fn flush_parents(&self) -> Result {
        let parents: std::collections::BTreeSet<_> =
            self.targets.iter().filter_map(|p| p.parent()).collect();
        let dirs = parents
            .into_iter()
            .map(File::open)
            .collect::<io::Result<Vec<_>>>()?;
        flush_batch(&dirs)?;
        Ok(())
    }

    pub fn commit(&mut self) -> Result {
        if !self.prepared {
            return Err(error("Transaction was not prepared"));
        }
        for (i, target) in self.targets.iter().enumerate() {
            fs::rename(&self.sibling_temps[i], target)?;
        }
        self.flush_parents()?;
        let path = self.dir.join("journal.json");
        let mut journal: Value = serde_json::from_slice(&fs::read(path)?)?;
        journal["status"] = json!("committed");
        write_journal(&self.dir, &journal)?;
        // A committed journal may safely be cleaned up by the next run.
        if let Err(err) = fs::remove_dir_all(&self.dir) {
            eprintln!("minimal-native: committed transaction cleanup deferred: {err}");
        }
        self.prepared = false;
        Ok(())
    }
}
impl Drop for FileTransaction {
    fn drop(&mut self) {
        if !self.prepared {
            for path in &self.sibling_temps {
                let _ = fs::remove_file(path);
            }
            let _ = fs::remove_dir_all(&self.dir);
        }
    }
}

/// Restore files from an unfinished transaction; keep the journal until the
/// caller has also restored the renderer. Safe to retry after another crash.
pub fn recover(base: &Path) -> Result<Option<Option<(String, String)>>> {
    let dir = base.join("pending-transaction");
    let meta = match fs::symlink_metadata(&dir) {
        Ok(meta) => meta,
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(err) => return Err(err.into()),
    };
    if !meta.file_type().is_dir() {
        return Err(error("Unsafe transaction directory"));
    }
    let journal_path = dir.join("journal.json");
    let data = match fs::read(&journal_path) {
        Ok(data) => data,
        Err(err) if err.kind() == io::ErrorKind::NotFound => {
            fs::remove_dir_all(dir)?;
            return Ok(None);
        }
        Err(err) => return Err(err.into()),
    };
    let journal: Value = serde_json::from_slice(&data)?;
    if journal["version"] != 1 {
        return Err(error("Unsupported transaction journal"));
    }
    if journal["status"] == "committed" {
        fs::remove_dir_all(dir)?;
        return Ok(None);
    }
    if journal["status"] != "pending" {
        return Err(error("Invalid transaction journal status"));
    }
    let entries = journal["entries"]
        .as_array()
        .ok_or_else(|| error("Invalid transaction entries"))?;
    for (i, entry) in entries.iter().enumerate().rev() {
        let target = decode_path(
            entry["target"]
                .as_str()
                .ok_or_else(|| error("Missing transaction target"))?,
        )?;
        if !target.is_absolute() {
            return Err(error("Transaction target must be absolute"));
        }
        // Do not overwrite a third-party edit made after the crash. A target
        // should still contain either the old value or our staged new value.
        let metadata = match fs::symlink_metadata(&target) {
            Ok(meta) => Some(meta),
            Err(err) if err.kind() == io::ErrorKind::NotFound => None,
            Err(err) => return Err(err.into()),
        };
        let kind = entry["old"]["kind"]
            .as_str()
            .ok_or_else(|| error("Invalid transaction backup"))?;
        let already_old = match kind {
            "absent" => metadata.is_none(),
            "file" if metadata.as_ref().is_some_and(|m| m.is_file()) => {
                fs::read(&target)? == fs::read(dir.join(format!("old-{i}")))?
            }
            "symlink"
                if metadata
                    .as_ref()
                    .is_some_and(|m| m.file_type().is_symlink()) =>
            {
                fs::read_link(&target)?
                    == decode_path(
                        entry["old"]["link"]
                            .as_str()
                            .ok_or_else(|| error("Missing symlink target"))?,
                    )?
            }
            _ => false,
        };
        if already_old {
            continue;
        }
        let is_our_new_file = metadata.as_ref().is_some_and(|m| m.is_file())
            && fs::read(&target)? == fs::read(dir.join(format!("new-{i}")))?;
        if !is_our_new_file {
            return Err(error(format!("Recovery conflict: {} was changed outside Minimal; preserve it and resolve the pending journal manually", target.display())));
        }
        match Some(kind) {
            Some("file") => replace_file(
                &dir.join(format!("old-{i}")),
                &target,
                entry["old"]["mode"].as_u64().unwrap_or(0o644) as u32,
                i + entries.len(),
            )?,
            Some("symlink") => {
                let old = decode_path(
                    entry["old"]["link"]
                        .as_str()
                        .ok_or_else(|| error("Missing symlink target"))?,
                )?;
                let parent = target
                    .parent()
                    .ok_or_else(|| error("Target has no parent"))?;
                fs::create_dir_all(parent)?;
                let temp = parent.join(format!(".minimal-txn-{}-link-{i}", std::process::id()));
                symlink(old, &temp)?;
                if let Err(err) = fs::rename(&temp, &target) {
                    let _ = fs::remove_file(temp);
                    return Err(err.into());
                }
                sync_dir(parent)?;
            }
            Some("absent") => match fs::remove_file(&target) {
                Ok(()) => {
                    if let Some(parent) = target.parent() {
                        sync_dir(parent)?;
                    }
                }
                Err(err) if err.kind() == io::ErrorKind::NotFound => {}
                Err(err) => return Err(err.into()),
            },
            _ => return Err(error("Invalid transaction backup")),
        }
    }
    for entry in entries {
        if let Some(path) = entry["staged"].as_str() {
            let temp = decode_path(path)?;
            match fs::remove_file(temp) {
                Ok(()) => {}
                Err(err) if err.kind() == io::ErrorKind::NotFound => {}
                Err(err) => return Err(err.into()),
            }
        }
    }
    let renderer = journal["renderer"].as_object().map(|r| {
        (
            r.get("previous")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string(),
            r.get("monitor")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string(),
        )
    });
    Ok(Some(renderer))
}

pub fn finish_recovery(base: &Path) -> Result {
    fs::remove_dir_all(base.join("pending-transaction"))?;
    sync_dir(base)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};
    static NEXT: AtomicUsize = AtomicUsize::new(0);
    fn temp() -> PathBuf {
        let root = std::env::temp_dir().join(format!(
            "minimal-transaction-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&root).unwrap();
        root
    }

    #[test]
    fn incomplete_commit_restores_files_symlinks_and_absences() {
        let root = temp();
        let base = root.join("state");
        let first = root.join("first");
        let link = root.join("link");
        let added = root.join("added");
        fs::write(&first, b"old").unwrap();
        fs::set_permissions(&first, fs::Permissions::from_mode(0o600)).unwrap();
        symlink("first", &link).unwrap();
        {
            let mut tx = FileTransaction::new(&base).unwrap();
            tx.stage(&first, b"new").unwrap();
            tx.stage(&link, b"new link").unwrap();
            tx.stage(&added, b"new file").unwrap();
            tx.prepare(Some(("/old-wall.png", "HDMI-A-1"))).unwrap();
            for (i, target) in tx.targets.iter().enumerate() {
                fs::rename(&tx.sibling_temps[i], target).unwrap();
            }
            // Simulate a process dying before writing the committed marker.
        }
        assert_eq!(fs::read(&first).unwrap(), b"new");
        assert_eq!(
            recover(&base).unwrap(),
            Some(Some(("/old-wall.png".into(), "HDMI-A-1".into())))
        );
        assert_eq!(fs::read(&first).unwrap(), b"old");
        assert_eq!(
            fs::metadata(&first).unwrap().permissions().mode() & 0o777,
            0o600
        );
        assert_eq!(fs::read_link(&link).unwrap(), PathBuf::from("first"));
        assert!(!added.exists());
        // Recovery remains repeatable until the renderer has been restored.
        assert!(recover(&base).unwrap().is_some());
        finish_recovery(&base).unwrap();
        assert!(recover(&base).unwrap().is_none());
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn recovery_refuses_to_overwrite_external_edits() {
        let root = temp();
        let base = root.join("state");
        let target = root.join("target");
        fs::write(&target, b"old").unwrap();
        {
            let mut tx = FileTransaction::new(&base).unwrap();
            tx.stage(&target, b"new").unwrap();
            tx.prepare(None).unwrap();
            fs::rename(&tx.sibling_temps[0], &target).unwrap();
        }
        fs::write(&target, b"external edit").unwrap();
        assert!(recover(&base).is_err());
        assert_eq!(fs::read(&target).unwrap(), b"external edit");
        assert!(base.join("pending-transaction/journal.json").is_file());
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn commit_and_preflight_failure_leave_expected_values() {
        let root = temp();
        let base = root.join("state");
        let target = root.join("target");
        fs::write(&target, b"old").unwrap();
        {
            let mut tx = FileTransaction::new(&base).unwrap();
            tx.stage(&target, b"new").unwrap();
            tx.prepare(None).unwrap();
            assert_eq!(fs::read(&target).unwrap(), b"old");
            tx.commit().unwrap();
        }
        assert_eq!(fs::read(&target).unwrap(), b"new");
        assert!(recover(&base).unwrap().is_none());
        // Force a publication error after the first rename, then restore.
        let second = root.join("second");
        fs::write(&second, b"old second").unwrap();
        {
            let mut tx = FileTransaction::new(&base).unwrap();
            tx.stage(&target, b"broken first").unwrap();
            tx.stage(&second, b"broken second").unwrap();
            tx.prepare(None).unwrap();
            fs::remove_file(&tx.sibling_temps[1]).unwrap();
            assert!(tx.commit().is_err());
        }
        assert_eq!(fs::read(&target).unwrap(), b"broken first");
        assert_eq!(recover(&base).unwrap(), Some(None));
        assert_eq!(fs::read(&target).unwrap(), b"new");
        assert_eq!(fs::read(&second).unwrap(), b"old second");
        finish_recovery(&base).unwrap();
        let directory = root.join("directory");
        fs::create_dir(&directory).unwrap();
        {
            let mut tx = FileTransaction::new(&base).unwrap();
            tx.stage(&target, b"unexpected").unwrap();
            tx.stage(&directory, b"not a file").unwrap();
            assert!(tx.prepare(None).is_err());
        }
        assert_eq!(fs::read(&target).unwrap(), b"new");
        assert!(directory.is_dir());
        assert!(!base.join("pending-transaction").exists());
        fs::remove_dir_all(root).unwrap();
    }
}
