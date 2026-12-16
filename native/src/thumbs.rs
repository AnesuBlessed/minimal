use crate::config::*;
use image::ImageEncoder;
use std::{
    fs::File,
    io::BufWriter,
    path::{Path, PathBuf},
};

/// Thumbnail service for the wallpaper picker. Images are decoded with the same
/// `image` crate the aligner uses, so no ImageMagick dependency is required.
pub fn thumb_dir() -> PathBuf {
    cache().join("thumbs")
}

fn thumbnail(source: &Path, target: &Path) -> Result {
    if let Some(parent) = target.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let image = image::open(source)?;
    let scaled = if image.height() > 500 {
        let ratio = 500.0 / image.height() as f64;
        let width = (image.width() as f64 * ratio).round().max(1.0) as u32;
        // `thumbnail` averages whole source pixels per target pixel: several
        // times faster than a Triangle resize of a full-size photo, and the
        // same look at 500 px.
        image.thumbnail_exact(width, 500)
    } else {
        image
    };
    let rgb = scaled.to_rgb8();
    // Encode into a sibling temporary file and rename it into place, so the
    // picker never loads a half-written thumbnail.
    let name = target
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "thumb".into());
    let temp = target.with_file_name(format!(".{name}.tmp-{}", std::process::id()));
    let encoded = (|| -> Result {
        let file = BufWriter::new(File::create(&temp)?);
        // JPEG, not PNG: photo thumbnails decode several times faster, which is
        // exactly what the picker's per-card Image items pay at open time.
        // QML Image detects the real format from content, not the file name.
        image::codecs::jpeg::JpegEncoder::new_with_quality(file, 86).write_image(
            rgb.as_raw(),
            rgb.width(),
            rgb.height(),
            image::ExtendedColorType::Rgb8,
        )?;
        std::fs::rename(&temp, target)?;
        Ok(())
    })();
    if encoded.is_err() {
        let _ = std::fs::remove_file(&temp);
    }
    encoded
}

fn video_still(source: &Path, target: &Path) -> bool {
    ffmpeg_frame(source, target, "2", &["-vf", "scale='min(2560,iw)':-2"])
}

pub fn picker_dir() -> PathBuf {
    cache().join("picker")
}

/// Flat symlink index consumed by the QML picker, whose FolderListModel cannot
/// recurse into the bundled wallpaper subdirectories. Names are de-duplicated
/// because two categories may contain a file with the same basename.
/// Public wrapper: `wallpaper list` reports each item's thumbnail file name
/// (the picker index naming, which dedupes collisions) for a list the caller
/// already discovered. Taking the items avoids a second full library walk,
/// which the picker paid on every refresh.
pub fn unique_names_for(items: &[crate::wallpaper::WallpaperItem]) -> Vec<String> {
    unique_names(items)
}

fn unique_names(items: &[crate::wallpaper::WallpaperItem]) -> Vec<String> {
    let mut used = std::collections::HashSet::new();
    // Thumbnail files are named after the stem, so two different extensions
    // with the same stem would overwrite each other (foo.jpg vs foo.mp4).
    let mut stems = std::collections::HashSet::new();
    let mut names = Vec::with_capacity(items.len());
    for item in items {
        let base = item
            .path
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| "wallpaper".into());
        let stem = Path::new(&base)
            .file_stem()
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_else(|| "wallpaper".into());
        let ext = Path::new(&base)
            .extension()
            .map(|e| format!(".{}", e.to_string_lossy()))
            .unwrap_or_default();
        let mut candidate = base.clone();
        let mut suffix = 2usize;
        loop {
            let candidate_stem = Path::new(&candidate)
                .file_stem()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_default();
            if !used.contains(&candidate) && !stems.contains(&candidate_stem) {
                used.insert(candidate.clone());
                stems.insert(candidate_stem);
                break;
            }
            candidate = format!("{stem}-{suffix}{ext}");
            suffix += 1;
        }
        names.push(candidate);
    }
    names
}

fn refresh_picker_index(items: &[crate::wallpaper::WallpaperItem], names: &[String]) -> Result {
    let dir = picker_dir();
    std::fs::create_dir_all(&dir)?;
    let mut wanted = std::collections::HashSet::new();
    for (item, name) in items.iter().zip(names.iter()) {
        wanted.insert(name.clone());
        let link = dir.join(name);
        let correct = std::fs::read_link(&link)
            .map(|target| target == item.path)
            .unwrap_or(false);
        if correct {
            continue;
        }
        let _ = std::fs::remove_file(&link);
        std::os::unix::fs::symlink(&item.path, &link)?;
    }
    if let Ok(entries) = std::fs::read_dir(&dir) {
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            // `.current` is picker metadata, not an index entry.
            if name == ".current" {
                continue;
            }
            if !wanted.contains(&name) {
                let _ = std::fs::remove_file(entry.path());
            }
        }
    }
    Ok(())
}

/// Rebuilds the flat symlink index without touching thumbnails.
pub fn refresh_index() -> Result {
    let items = crate::wallpaper::discover();
    let names = unique_names(&items);
    refresh_picker_index(&items, &names)
}

/// The flat symlink that currently points at `path`, if the picker index has one.
pub fn link_for(path: &Path) -> Option<PathBuf> {
    let canonical = path.canonicalize().ok()?;
    let picker = picker_dir();
    if let Some(name) = canonical.file_name() {
        let direct = picker.join(name);
        if std::fs::read_link(&direct).is_ok_and(|target| target == canonical) {
            return Some(direct);
        }
    }
    // A duplicate basename may have a suffix assigned by the index.
    for entry in std::fs::read_dir(picker).ok()?.flatten() {
        if entry.file_name().to_string_lossy().starts_with('.') {
            continue;
        }
        if std::fs::read_link(entry.path()).is_ok_and(|target| target == canonical) {
            return Some(entry.path());
        }
    }
    None
}

pub fn generate(force: bool) -> Result {
    generate_reporting(force, true)
}

/// `generate(false)` without the progress lines, for the library watcher.
pub fn generate_quiet() -> Result {
    generate_reporting(false, false)
}

/// Remove `.<name>.tmp-<pid>` leftovers from a thumbnail run that was killed
/// mid-encode. A temp file is only removed when it is a plain file and its
/// owning pid is gone, so a concurrent generation is never disturbed and a
/// symlink planted in the directory is never touched.
fn sweep_temps(dir: &Path) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if !name.starts_with('.') {
            continue;
        }
        let Some((_, tail)) = name.rsplit_once(".tmp-") else {
            continue;
        };
        let Ok(pid) = tail.parse::<u32>() else {
            continue;
        };
        if pid == std::process::id() {
            continue;
        }
        let Ok(meta) = entry.path().symlink_metadata() else {
            continue;
        };
        if !meta.file_type().is_file() {
            continue;
        }
        if Path::new(&format!("/proc/{pid}")).exists() {
            continue;
        }
        let _ = std::fs::remove_file(entry.path());
    }
}

fn generate_reporting(force: bool, report: bool) -> Result {
    let dir = thumb_dir();
    std::fs::create_dir_all(&dir)?;
    sweep_temps(&dir);
    let mut generated = 0usize;
    let items = crate::wallpaper::discover();
    let names = unique_names(&items);
    refresh_picker_index(&items, &names)?;
    for (item, name) in items.iter().zip(names.iter()) {
        if crate::wallpaper::is_video(&item.path) {
            let stem = Path::new(name)
                .file_stem()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_default();
            let still = dir.join(format!("{stem}.hq.jpg"));
            let card = dir.join(format!("{stem}.jpg"));
            if (force || !still.is_file()) && !video_still(&item.path, &still) {
                continue;
            }
            if (force || !card.is_file()) && thumbnail(&still, &card).is_ok() {
                generated += 1;
            }
            continue;
        }
        let target = dir.join(name);
        if !force && target.is_file() {
            continue;
        }
        match thumbnail(&item.path, &target) {
            Ok(()) => {
                generated += 1;
                if report {
                    println!("THUMB {name}");
                }
            }
            Err(err) => eprintln!("Minimal: thumbnail failed for {name}: {err}"),
        }
    }
    if report {
        println!("THUMBS={generated}");
    }
    Ok(())
}
#[cfg(test)]
mod tests {
    use super::*;
    use crate::wallpaper::WallpaperItem;

    fn item(path: &str) -> WallpaperItem {
        let path = PathBuf::from(path);
        WallpaperItem {
            stem: path.file_stem().unwrap().to_string_lossy().into_owned(),
            category: "General".into(),
            path,
        }
    }

    #[test]
    fn unique_names_dedupe_basenames_and_stems() {
        let items = [
            item("/a/sky.png"),
            item("/b/sky.png"),
            item("/c/sky.mp4"),
            item("/d/lake.jpg"),
        ];
        assert_eq!(
            unique_names(&items),
            vec!["sky.png", "sky-2.png", "sky-3.mp4", "lake.jpg"]
        );
    }

    #[test]
    fn thumbnails_are_bounded_and_written_atomically() {
        let dir = std::env::temp_dir().join(format!("minimal-thumb-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let source = dir.join("tall.png");
        image::RgbImage::from_pixel(300, 1000, image::Rgb([10, 20, 30]))
            .save(&source)
            .unwrap();
        let target = dir.join("out/tall.jpg");
        thumbnail(&source, &target).unwrap();
        let thumb = image::open(&target).unwrap();
        assert_eq!((thumb.width(), thumb.height()), (150, 500));
        let leftovers: Vec<_> = std::fs::read_dir(dir.join("out"))
            .unwrap()
            .flatten()
            .filter(|e| e.file_name().to_string_lossy().starts_with('.'))
            .collect();
        assert!(leftovers.is_empty());
        assert!(thumbnail(&dir.join("missing.png"), &dir.join("out/missing.png")).is_err());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn stale_temp_files_are_swept() {
        let dir = std::env::temp_dir().join(format!("minimal-thumb-swp-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        // u32::MAX is never a live pid, so its temp file is stale.
        let stale = dir.join(".old.jpg.tmp-4294967295");
        let busy_name = format!(".busy.jpg.tmp-{}", std::process::id());
        let live = dir.join(&busy_name);
        let keep = dir.join("thumb.jpg");
        std::fs::write(&stale, b"x").unwrap();
        std::fs::write(&live, b"x").unwrap();
        std::fs::write(&keep, b"x").unwrap();
        sweep_temps(&dir);
        assert!(!stale.exists());
        assert!(live.exists());
        assert!(keep.exists());
        std::fs::remove_dir_all(dir).unwrap();
    }
}
