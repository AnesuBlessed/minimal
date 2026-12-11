//! The lock screen's date: the big day number in the wallpaper accent and the
//! weekday turned on its side, read upwards, in the lock screen's text colour.
//!
//! Hyprlock draws text in one flat colour and cannot rotate it, so both are
//! images. Their shapes never change, only their colours, so the shapes ship
//! as opacity masks (assets/lock-date, drawn by
//! tools/render-lock-date-masks.py) built into this binary. Whenever the
//! palette is written, every day (01-31) and every weekday is painted in the
//! new colours and the directory is published with the palette, in the same
//! transaction. So the date and the wallpaper always change together, and
//! midnight only has to name another file that already exists: the lock
//! screen never shows a plain number first and the faded one later.
//!
//! `~/.cache/minimal/lock-date/current` names the published directory;
//! scripts/lock-day.sh reads it for Hyprlock. Hyprlock's config names
//! `$HOME/.cache`, so XDG_CACHE_HOME is not used here.

use crate::{config::*, transaction::FileTransaction};
use image::{codecs::png::PngEncoder, ExtendedColorType, ImageEncoder, ImageFormat};
use serde_json::Value;
use std::{
    fs,
    path::{Path, PathBuf},
};

/// Bumped whenever the masks change, so an old set is never reused.
const DESIGN: u32 = 2;
const DEFAULT_ACCENT: [u8; 3] = [0xa5, 0xd8, 0xc8];
/// Hyprlock's `$text` while Minimal does not manage its palette.
const DEFAULT_TEXT: [u8; 3] = [0xe4, 0xeb, 0xf5];

macro_rules! mask {
    ($name:literal) => {
        (
            $name,
            include_bytes!(concat!(
                env!("CARGO_MANIFEST_DIR"),
                "/../assets/lock-date/",
                $name,
                ".png"
            )) as &[u8],
        )
    };
}

type Plain<T = ()> = std::result::Result<T, String>;

const MASKS: [(&str, &[u8]); 38] = [
    mask!("day-01"),
    mask!("day-02"),
    mask!("day-03"),
    mask!("day-04"),
    mask!("day-05"),
    mask!("day-06"),
    mask!("day-07"),
    mask!("day-08"),
    mask!("day-09"),
    mask!("day-10"),
    mask!("day-11"),
    mask!("day-12"),
    mask!("day-13"),
    mask!("day-14"),
    mask!("day-15"),
    mask!("day-16"),
    mask!("day-17"),
    mask!("day-18"),
    mask!("day-19"),
    mask!("day-20"),
    mask!("day-21"),
    mask!("day-22"),
    mask!("day-23"),
    mask!("day-24"),
    mask!("day-25"),
    mask!("day-26"),
    mask!("day-27"),
    mask!("day-28"),
    mask!("day-29"),
    mask!("day-30"),
    mask!("day-31"),
    mask!("weekday-1"),
    mask!("weekday-2"),
    mask!("weekday-3"),
    mask!("weekday-4"),
    mask!("weekday-5"),
    mask!("weekday-6"),
    mask!("weekday-7"),
];

fn root() -> PathBuf {
    home().join(".cache/minimal/lock-date")
}

fn pointer() -> PathBuf {
    root().join("current")
}

/// The directory the lock screen currently reads, if any.
fn published() -> Option<PathBuf> {
    let raw = fs::read_to_string(pointer()).ok()?;
    let path = PathBuf::from(raw.trim());
    if path.is_absolute() {
        Some(path)
    } else {
        None
    }
}

fn hex(value: Option<&str>) -> Option<[u8; 3]> {
    let digits = value?.strip_prefix('#')?;
    if digits.len() != 6 || !digits.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    let channel = |i: usize| u8::from_str_radix(&digits[i..i + 2], 16).ok();
    Some([channel(0)?, channel(2)?, channel(4)?])
}

/// The accent (the day) and the text colour (the weekday) Hyprlock uses for
/// this palette: `$text` is the palette's onSurface only while Minimal
/// manages Hyprlock's colours (scripts/manage-theme-integration.sh).
fn colours(palette: &Value, managed: bool) -> ([u8; 3], [u8; 3]) {
    let mode = if palette["mode"].as_str() == Some("light") {
        "light"
    } else {
        "dark"
    };
    let group = if palette[mode].is_object() {
        &palette[mode]
    } else {
        &palette["dark"]
    };
    let accent = hex(group["primary"].as_str()).unwrap_or(DEFAULT_ACCENT);
    let text = if managed {
        hex(group["onSurface"].as_str()).unwrap_or(DEFAULT_TEXT)
    } else {
        DEFAULT_TEXT
    };
    (accent, text)
}

fn managed() -> bool {
    state().join("hyprlock-managed").exists()
}

fn dir_name(accent: [u8; 3], text: [u8; 3]) -> String {
    let [a, b, c] = accent;
    let [d, e, f] = text;
    format!("{DESIGN}-{a:02x}{b:02x}{c:02x}-{d:02x}{e:02x}{f:02x}")
}

/// One mask painted in `colour`: every pixel carries the colour and only the
/// opacity varies, so scaling on the GPU cannot pull dark fringes in.
fn paint(name: &str, mask: &[u8], colour: [u8; 3]) -> Plain<Vec<u8>> {
    let mask = image::load_from_memory_with_format(mask, ImageFormat::Png)
        .map_err(|err| format!("{name}: {err}"))?
        .into_luma8();
    let (width, height) = mask.dimensions();
    let mut pixels = Vec::with_capacity(mask.as_raw().len() * 4);
    for &alpha in mask.as_raw() {
        pixels.extend_from_slice(&[colour[0], colour[1], colour[2], alpha]);
    }
    let mut png = Vec::new();
    PngEncoder::new(&mut png)
        .write_image(&pixels, width, height, ExtendedColorType::Rgba8)
        .map_err(|err| format!("{name}: {err}"))?;
    Ok(png)
}

fn paint_part(dir: &Path, part: &[(&str, &[u8])], accent: [u8; 3], text: [u8; 3]) -> Plain {
    for (name, mask) in part {
        let colour = if name.starts_with("day-") {
            accent
        } else {
            text
        };
        let png = paint(name, mask, colour)?;
        fs::write(dir.join(format!("{name}.png")), png).map_err(|err| format!("{name}: {err}"))?;
    }
    Ok(())
}

/// Paints all 38 images, on every core (two on the N4000): the set is
/// built while the wallpaper transition plays.
fn paint_all(dir: &Path, accent: [u8; 3], text: [u8; 3]) -> Plain {
    let workers = std::thread::available_parallelism()
        .map_or(1, |n| n.get())
        .clamp(1, 4);
    let per_worker = MASKS.len().div_ceil(workers);
    std::thread::scope(|scope| {
        let mut handles = Vec::new();
        for part in MASKS.chunks(per_worker) {
            handles.push(scope.spawn(move || paint_part(dir, part, accent, text)));
        }
        for handle in handles {
            match handle.join() {
                Ok(outcome) => outcome?,
                Err(_) => return Err("a lock date worker stopped".to_string()),
            }
        }
        Ok(())
    })
}

fn complete(dir: &Path) -> bool {
    dir.join(".complete").is_file()
}

/// Paints a whole set into a private directory and renames it into place,
/// so a reader never finds half a set.
fn build(root: &Path, dir: &Path, accent: [u8; 3], text: [u8; 3]) -> Result {
    let work = root.join(format!(".build-{}", std::process::id()));
    if work.exists() {
        fs::remove_dir_all(&work)?;
    }
    fs::create_dir_all(&work)?;
    if let Err(err) = paint_all(&work, accent, text) {
        let _ = fs::remove_dir_all(&work);
        return Err(error(err));
    }
    fs::write(work.join(".complete"), b"")?;
    if dir.exists() {
        fs::remove_dir_all(dir)?;
    }
    fs::rename(&work, dir)?;
    Ok(())
}

/// Removes every set except the ones in `keep` (the new set and the one the
/// lock screen reads until the transaction publishes the new one). Callers
/// hold the mutation lock, so no other build is running.
fn prune(root: &Path, keep: &[&Path]) {
    let entries = match fs::read_dir(root) {
        Ok(v) => v,
        _ => {
        return;
        }
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() && !keep.contains(&path.as_path()) {
            let _ = fs::remove_dir_all(&path);
        }
    }
}

/// Makes sure the set for `palette` exists and returns its directory.
fn prepare(palette: &Value) -> Result<PathBuf> {
    let (accent, text) = colours(palette, managed());
    let root = root();
    fs::create_dir_all(&root)?;
    let dir = root.join(dir_name(accent, text));
    let current = published();
    let mut keep = vec![dir.as_path()];
    if let Some(current) = current.as_deref() {
        keep.push(current);
    }
    prune(&root, &keep);
    if !complete(&dir) {
        build(&root, &dir, accent, text)?;
    }
    Ok(dir)
}

/// Paints the set for a palette being written and publishes it with that
/// palette. A failure only costs the lock screen its date images (it falls
/// back to a plain number), never the wallpaper change.
pub fn stage(tx: &mut FileTransaction, palette: &Value) -> Result {
    match prepare(palette) {
        Ok(dir) => tx.stage(&pointer(), format!("{}\n", dir.display())),
        Err(err) => {
            eprintln!("minimal-native: the lock screen date was not drawn: {err}");
            Ok(())
        }
    }
}

/// `minimal-native lock-date`: paints and publishes the set for the current
/// palette (first run after an update, or when Hyprlock's text colour
/// changes), then prints its directory.
pub fn refresh() -> Result {
    let raw = fs::read(state().join("palette.json"))
        .map_err(|err| error(format!("No palette yet: {err}")))?;
    let palette: Value = serde_json::from_slice(&raw)?;
    let dir = prepare(&palette)?;
    if published().as_deref() != Some(dir.as_path()) {
        atomic(&pointer(), format!("{}\n", dir.display()))?;
    }
    println!("{}", dir.display());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn mask_size(bytes: &[u8]) -> (u32, u32) {
        image::load_from_memory_with_format(bytes, ImageFormat::Png)
            .unwrap()
            .into_luma8()
            .dimensions()
    }

    #[test]
    fn every_day_and_every_weekday_shares_one_canvas() {
        // Hyprlock scales an image by its shorter side: equal canvases keep
        // the number the same size every day and the weekday's foot in place.
        let day = mask_size(MASKS[0].1);
        let weekday = mask_size(MASKS[31].1);
        assert!(day.1 > day.0, "the day number is tall");
        assert!(weekday.1 > weekday.0 * 8, "the weekday stands on its side");
        for (name, bytes) in MASKS {
            let expected = if name.starts_with("day-") {
                day
            } else {
                weekday
            };
            assert_eq!(mask_size(bytes), expected, "{name}");
        }
    }

    #[test]
    fn colours_follow_the_palette_mode_and_hyprlock_ownership() {
        let palette = json!({
            "mode": "light",
            "dark": { "primary": "#112233", "onSurface": "#eeeeee" },
            "light": { "primary": "#445566", "onSurface": "#101010" },
        });
        let light = [0x44, 0x55, 0x66];
        assert_eq!(colours(&palette, false), (light, DEFAULT_TEXT));
        assert_eq!(colours(&palette, true), (light, [0x10, 0x10, 0x10]));
        let broken = json!({ "mode": "dark", "dark": { "primary": "#12345" } });
        assert_eq!(colours(&broken, true), (DEFAULT_ACCENT, DEFAULT_TEXT));
        assert_eq!(
            dir_name(light, DEFAULT_TEXT),
            format!("{DESIGN}-445566-e4ebf5")
        );
    }

    fn rgb_everywhere(image: &image::RgbaImage, rgb: [u8; 3]) -> bool {
        image.pixels().all(|p| p.0[..3] == rgb)
    }

    #[test]
    fn a_built_set_holds_every_date_in_its_colour() {
        let id = std::process::id();
        let tmp = std::env::temp_dir();
        let root = tmp.join(format!("minimal-lock-date-{id}"));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).unwrap();
        let dir = root.join("set");
        build(&root, &dir, [0x44, 0x55, 0x66], [1, 2, 3]).unwrap();
        assert!(complete(&dir));
        for (name, _) in MASKS {
            assert!(dir.join(format!("{name}.png")).is_file(), "{name}");
        }
        let day = image::open(dir.join("day-05.png")).unwrap().into_rgba8();
        assert!(rgb_everywhere(&day, [0x44, 0x55, 0x66]));
        assert!(day.pixels().any(|p| p[3] > 200), "solid at the top");
        let weekday = image::open(dir.join("weekday-3.png")).unwrap().into_rgba8();
        assert!(rgb_everywhere(&weekday, [1, 2, 3]));
        // A second set replaces the first when pruned.
        let other = root.join("other");
        build(&root, &other, [9, 9, 9], [9, 9, 9]).unwrap();
        prune(&root, &[other.as_path()]);
        assert!(!dir.exists() && complete(&other));
        let _ = fs::remove_dir_all(&root);
    }
}
