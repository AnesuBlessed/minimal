use crate::config::*;
use image::ImageEncoder;
use std::os::unix::fs::MetadataExt;
use std::{
    fs::File,
    io::{self, BufWriter, Write},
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
    // Publish only finished JPEGs, even for videos and interrupted scans.
    let name = target.file_name().unwrap_or_default().to_string_lossy();
    let temp = target.with_file_name(format!(".{name}.tmp-{}", std::process::id()));
    let encoded = (|| -> Result {
        if crate::wallpaper::is_video(source) {
            // Extract the final card directly. The desktop uses a separate
            // still, so retaining a high-resolution copy here wasted space.
            let filters = [
                "-vf", "scale=w='min(900,iw)':h='min(500,ih)':force_original_aspect_ratio=decrease:out_range=full,format=yuvj420p",
                "-q:v", "3", "-c:v", "mjpeg", "-f", "image2", "-update", "1",
            ];
            // Prefer a frame beyond the opening fade, but support short clips.
            if !ffmpeg_frame(source, &temp, "2", &filters)
                && !ffmpeg_frame(source, &temp, "0", &filters)
            {
                return Err(error("no video frame available"));
            }
        } else {
            let image = image::open(source)?;
            // Bound panoramas as well as portrait photos. Drop full-size
            // pixels before encoding and reuse an RGB buffer when possible.
            let scaled = if image.height() > 500 || image.width() > 900 {
                let scaled = image.thumbnail(900, 500);
                drop(image);
                scaled
            } else {
                image
            };
            let rgb = scaled.into_rgb8();
            let mut file = BufWriter::new(File::create(&temp)?);
            image::codecs::jpeg::JpegEncoder::new_with_quality(&mut file, 86).write_image(
                rgb.as_raw(),
                rgb.width(),
                rgb.height(),
                image::ExtendedColorType::Rgb8,
            )?;
            std::io::Write::flush(&mut file)?;
        }
        std::fs::rename(&temp, target)?;
        Ok(())
    })();
    if encoded.is_err() {
        let _ = std::fs::remove_file(&temp);
    }
    encoded
}

pub fn card_name(name: &str) -> String {
    let path = Path::new(name);
    if crate::wallpaper::is_video(path) {
        path.with_extension("jpg").to_string_lossy().into_owned()
    } else {
        name.to_owned()
    }
}

fn fresh(source: &Path, target: &Path) -> bool {
    let Ok(card) = target.symlink_metadata() else {
        return false;
    };
    // ctime catches replacements even if a copy preserved the original mtime.
    card.is_file()
        && card.len() > 0
        && source.metadata().is_ok_and(|file| {
            (file.ctime(), file.ctime_nsec()) <= (card.ctime(), card.ctime_nsec())
        })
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
    // Stems must also be unique across extensions (foo.jpg and foo.mp4
    // both use foo.jpg). Remember the next suffix per stem: restarting
    // from 2 on each collision made repeated filenames quadratic to index.
    let mut suffixes = std::collections::HashMap::with_capacity(items.len());
    let mut names = Vec::with_capacity(items.len());
    for item in items {
        let base = item
            .path
            .file_name()
            .unwrap_or_else(|| std::ffi::OsStr::new("wallpaper"))
            .to_string_lossy();
        let path = Path::new(base.as_ref());
        let stem = path
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("wallpaper");
        let Some(mut suffix) = suffixes.get(stem).copied() else {
            suffixes.insert(stem.to_owned(), 2usize);
            names.push(base.into_owned());
            continue;
        };
        loop {
            let candidate = format!("{stem}-{suffix}");
            suffix += 1;
            if !suffixes.contains_key(&candidate) {
                suffixes.insert(stem.to_owned(), suffix);
                let ext = base.strip_prefix(stem).unwrap_or_default();
                names.push(format!("{candidate}{ext}"));
                suffixes.insert(candidate, 2);
                break;
            }
        }
    }
    names
}

fn refresh_picker_index(items: &[crate::wallpaper::WallpaperItem], names: &[String]) -> Result {
    let dir = picker_dir();
    std::fs::create_dir_all(&dir)?;
    let mut wanted = std::collections::HashSet::new();
    let cards = thumb_dir();
    // A duplicate basename may now point to a different (even older) file.
    // Evict only the card attached to the retired index entry.
    let evict = |name: &str| {
        let card = cards.join(card_name(name));
        if !cards.is_symlink() && card.symlink_metadata().is_ok_and(|m| m.is_file()) {
            let _ = std::fs::remove_file(card);
        }
    };
    for (item, name) in items.iter().zip(names.iter()) {
        wanted.insert(name.clone());
        let link = dir.join(name);
        let correct = std::fs::read_link(&link)
            .map(|target| target == item.path)
            .unwrap_or(false);
        if correct {
            continue;
        }
        if link.is_symlink() {
            evict(name);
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
            if !wanted.contains(&name) && entry.path().is_symlink() {
                evict(&name);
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
    // Login, picker warmup and the watcher can all request a scan at once.
    // Use a separate lock so normal wallpaper changes never wait on ffmpeg.
    let _scan = crate::daemon_watch::lock_exclusive(&cache().join("thumbs.lock"))?;
    sweep_temps(&dir);
    let mut generated = 0usize;
    let items = crate::wallpaper::discover();
    let names = unique_names(&items);
    refresh_picker_index(&items, &names)?;
    for (item, name) in items.iter().zip(names.iter()) {
        let target = dir.join(card_name(name));
        if !force && fresh(&item.path, &target) {
            continue;
        }
        match thumbnail(&item.path, &target) {
            Ok(()) => {
                generated += 1;
                if report {
                    writeln!(io::stdout().lock(), "THUMB {name}")?;
                }
            }
            Err(err) => {
                let _ = writeln!(
                    io::stderr().lock(),
                    "Minimal: thumbnail failed for {name}: {err}"
                );
            }
        }
    }
    if report {
        writeln!(io::stdout().lock(), "THUMBS={generated}")?;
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
    fn suffixes_skip_existing_names_and_work_for_nested_collisions() {
        let items = [
            item("/a/a.b.png"),
            item("/a/a.b-2.jpg"),
            item("/b/a.b.mp4"),
            item("/b/a.b-2.jpg"),
            item("/c/a.b.png"),
        ];
        assert_eq!(
            unique_names(&items),
            [
                "a.b.png",
                "a.b-2.jpg",
                "a.b-3.mp4",
                "a.b-2-2.jpg",
                "a.b-4.png"
            ]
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
        assert!(fresh(&source, &target));
        image::RgbImage::new(2000, 500).save(&source).unwrap();
        thumbnail(&source, &target).unwrap();
        assert_eq!(image::image_dimensions(&target).unwrap(), (900, 225));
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
