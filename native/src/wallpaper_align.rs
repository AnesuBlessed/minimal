use crate::{
    config::*,
    resample::{self, CropRect},
    transaction::FileTransaction,
};
use image::{imageops::FilterType, DynamicImage, GenericImageView};
use serde_json::{json, Value};
use std::{
    borrow::Cow,
    fs,
    path::{Path, PathBuf},
};

/// A monitor as it appears on screen: physical pixels plus the compositor
/// scale. Rofi lays its windows out in logical pixels (physical / scale).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MonitorGeometry {
    pub width: u32,
    pub height: u32,
    pub scale: f64,
}

const LAUNCHER_WINDOW_WIDTH: u32 = 960;
const LAUNCHER_WINDOW_HEIGHT: u32 = 420;
const LAUNCHER_PANE_WIDTH: u32 = 480;
// Keep this in sync with `window { border: 1px; }` in launcher.rasi.
const LAUNCHER_WINDOW_BORDER: u32 = 1;

const FALLBACK: MonitorGeometry = MonitorGeometry {
    width: 1920,
    height: 1080,
    scale: 1.0,
};

impl MonitorGeometry {
    /// A logical length in physical pixels, at least 1.
    fn physical(&self, logical: u32) -> u32 {
        ((f64::from(logical) * self.scale).round() as u32).max(1)
    }

    fn logical_width(&self) -> u32 {
        (f64::from(self.width) / self.scale).round() as u32
    }

    fn logical_height(&self) -> u32 {
        (f64::from(self.height) / self.scale).round() as u32
    }
}

/// Geometry of the focused monitor (or the first one) as it appears on
/// screen. `hyprctl monitors -j` reports the mode's pixel size before
/// rotation, so odd Wayland transforms (90°/270°, flipped or not) swap the
/// axes; otherwise a portrait monitor would get a landscape lock background.
pub fn monitor_geometry(monitors: &Value) -> MonitorGeometry {
    let list = match monitors.as_array() {
        Some(v) => v,
        None => return FALLBACK,
    };
    let monitor = match list
        .iter()
        .find(|m| m["focused"].as_bool() == Some(true))
        .or_else(|| list.first())
    {
        Some(v) => v,
        None => return FALLBACK,
    };
    let dimension = |key: &str, fallback: u32| {
        monitor[key]
            .as_u64()
            .filter(|value| (1..=u64::from(u16::MAX)).contains(value))
            .map_or(fallback, |value| value as u32)
    };
    let width = dimension("width", FALLBACK.width);
    let height = dimension("height", FALLBACK.height);
    // Hyprland accepts scales from 0.25 upwards; anything else is bogus data.
    let scale = monitor["scale"]
        .as_f64()
        .filter(|value| value.is_finite() && (0.25..=8.0).contains(value))
        .unwrap_or(1.0);
    let rotated = monitor["transform"].as_u64().is_some_and(|t| t % 2 == 1);
    if rotated {
        MonitorGeometry {
            width: height,
            height: width,
            scale,
        }
    } else {
        MonitorGeometry {
            width,
            height,
            scale,
        }
    }
}

pub fn active_monitor() -> MonitorGeometry {
    run("hyprctl", &["monitors", "-j"])
        .ok()
        .and_then(|output| serde_json::from_slice::<Value>(&output.stdout).ok())
        .map_or(FALLBACK, |monitors| monitor_geometry(&monitors))
}

/// The source has already been centred and cropped to the monitor.
fn launcher_slice_rect(mon: MonitorGeometry) -> CropRect {
    let win_x = (mon.logical_width().saturating_sub(LAUNCHER_WINDOW_WIDTH)) / 2;
    let win_y = (mon.logical_height().saturating_sub(LAUNCHER_WINDOW_HEIGHT)) / 2;
    let width = mon.physical(LAUNCHER_PANE_WIDTH).min(mon.width).max(1);
    let height = mon
        .physical(LAUNCHER_WINDOW_HEIGHT.saturating_sub(2 * LAUNCHER_WINDOW_BORDER))
        .min(mon.height)
        .max(1);
    CropRect {
        x: mon
            .physical(win_x + LAUNCHER_WINDOW_BORDER)
            .min(mon.width.saturating_sub(width)),
        y: mon
            .physical(win_y + LAUNCHER_WINDOW_BORDER)
            .min(mon.height.saturating_sub(height)),
        width,
        height,
    }
}

/// Generates the wallpaper-derived cache images: the clipboard header tile,
/// the monitor-aligned Rofi banner and rail, the lock screen background and
/// the avatar. Rofi loads the small cached launcher images instead of decoding
/// the full wallpaper on its startup path.
/// Gaussian blur at full resolution is the most expensive step of every
/// wallpaper transaction (hundreds of ms on the N4000 for the full monitor).
/// Downscaling first, blurring, then upscaling produces the same soft wash —
/// the up-scale itself acts as another smoothing pass — at a fraction of
/// the cost.
fn blur_sharpness_respecting_size(image: &DynamicImage, radius: f32) -> DynamicImage {
    const DOWNSCALE: u32 = 3;
    let (w, h) = image.dimensions();
    let small_w = (w / DOWNSCALE).max(8);
    let small_h = (h / DOWNSCALE).max(8);
    image
        .resize_exact(small_w, small_h, FilterType::Triangle)
        .blur(radius / DOWNSCALE as f32)
        .resize_exact(w, h, FilterType::Triangle)
}

/// Deterministic per-pixel grain in 0..1, so a regenerated lock image is
/// byte-identical for the same wallpaper.
fn grain(x: u32, y: u32) -> f32 {
    let mut h = x.wrapping_mul(0x9E37_79B1) ^ y.wrapping_mul(0x85EB_CA77);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2C1B_3C6D);
    h ^= h >> 12;
    (h & 0xFFFF) as f32 / 65535.0
}

fn smoothstep(edge0: f32, edge1: f32, x: f32) -> f32 {
    let t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// Finish the lock image like looking at the wallpaper through the
/// terminal: a dark glass tint in foot's background colour, a little less
/// opaque than foot's 0.70 so the wallpaper keeps its detail, with the same
/// vibrancy, brightness and noise as Hyprland's glass (hypr/looknfeel.lua)
/// and a soft vignette. The wallpaper is not blurred: a blur here made the
/// lock look misty and hid the picture. The lock and greeter share these
/// pixels; no compositor effect is needed on each frame.
///
/// Bright areas behind the left text column are also shaded (up to
/// `TEXT_SHADE`), so the white and grey lines stay readable on a light
/// wallpaper. Dark wallpapers are left as they are. Baking this in costs
/// nothing at lock time, unlike Hyprlock label shadows (each one is a
/// full-screen framebuffer drawn on every frame).
fn tint_lock_rows(pixels: &mut [u8], (w, h): (u32, u32), first: u32) {
    const TEXT_SHADE: f32 = 0.42;
    const VIBRANCY: f32 = 0.18;
    // Full contrast: lowering it lifts the blacks towards grey, which read
    // as fog over a sharp picture.
    const CONTRAST: f32 = 1.0;
    const BRIGHTNESS: f32 = 0.92;
    const NOISE: f32 = 0.008;
    // foot's background is alpha 0.70; the lock sits a step lighter.
    const GLASS: f32 = 0.55;
    const GLASS_TINT: [f32; 3] = [10.0 / 255.0, 10.0 / 255.0, 16.0 / 255.0];
    let cx = w as f32 / 2.0;
    let cy = h as f32 / 2.0;
    let max_r2 = (cx * cx + cy * cy).max(1.0);
    // The vignette and text shade are separable. Keep the horizontal
    // terms for one row and evaluate the vertical terms only once per row.
    let columns: Vec<_> = (0..w)
        .map(|x| {
            let dx = x as f32 - cx;
            (dx * dx, 1.0 - smoothstep(0.30, 0.50, x as f32 / w as f32))
        })
        .collect();
    let levels: [f32; 256] = std::array::from_fn(|i| i as f32 / 255.0);
    let (pixels, _) = pixels.as_chunks_mut::<3>();
    for (index, row) in pixels.chunks_exact_mut(w as usize).enumerate() {
        let y = first + index as u32;
        let dy = y as f32 - cy;
        let fy = y as f32 / h as f32;
        let down = smoothstep(0.05, 0.18, fy) * (1.0 - smoothstep(0.78, 0.92, fy));
        for (x, (p, &(dx2, across))) in row.iter_mut().zip(&columns).enumerate() {
            let rgb = p.map(|c| levels[c as usize]);
            let luma = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
            let max = levels[p[0].max(p[1]).max(p[2]) as usize];
            let min = levels[p[0].min(p[1]).min(p[2]) as usize];
            // Vibrancy lifts muted colours more than already vivid ones.
            let boost = 1.0 + VIBRANCY * (1.0 - (max - min));
            let vignette = 1.0 - 0.16 * ((dx2 + dy * dy) / max_r2).min(1.0);
            let noise = (grain(x as u32, y) - 0.5) * 2.0 * NOISE;
            let finished = rgb.map(|channel| {
                let vivid = luma + (channel - luma) * boost;
                let shaped = ((vivid - 0.5) * CONTRAST + 0.5) * BRIGHTNESS;
                shaped * (1.0 - GLASS)
            });
            let mut out = [0.0; 3];
            for (i, value) in finished.iter().enumerate() {
                out[i] = (value + GLASS_TINT[i] * GLASS) * vignette;
            }
            let weight = across * down;
            let shade = if weight > 0.0 {
                let out_luma = 0.2126 * out[0] + 0.7152 * out[1] + 0.0722 * out[2];
                1.0 - TEXT_SHADE * weight * smoothstep(0.25, 0.55, out_luma)
            } else {
                1.0
            };
            for (i, value) in out.iter().enumerate() {
                p[i] = resample::round_channel((value * shade + noise) * 255.0);
            }
        }
    }
}

const LOCK: &str = "wall.lock.png";
const BANNER: &str = "wall.launcher.png";
const CLIPBOARD: &str = "wall.clipboard.frame.png";
const AVATAR: &str = "avatar.png";
const SHARED_LOCK: &str = "lock-bg.png";
const RECORD: &str = "wall-crops.json";

fn avatar_path() -> PathBuf {
    xdg("XDG_CONFIG_HOME", ".config").join("minimal/avatar.png")
}

/// A single disposable record covers the last set of published crops. Capture
/// the inputs before decoding and check them again after the transaction.
pub struct Alignment<'a> {
    source: &'a Path,
    mon: MonitorGeometry,
    inputs: Option<Value>,
}

impl<'a> Alignment<'a> {
    pub fn new(source: &'a Path, geometry: Option<MonitorGeometry>) -> Self {
        // Video, explicit align and targeted renderer commands may have
        // skipped output discovery. Query the monitor once in those cases.
        let mon = geometry.unwrap_or_else(active_monitor);
        Self {
            source,
            mon,
            inputs: Self::inputs(source, mon),
        }
    }

    fn inputs(source: &Path, mon: MonitorGeometry) -> Option<Value> {
        // A newly sampled video frame must always be processed.
        if crate::wallpaper::is_video(source) {
            return None;
        }
        let wall = image_stamp(&source.metadata().ok()?)?;
        let format = source.extension()?.to_str()?;
        let avatar = match avatar_path().metadata() {
            Ok(file) => image_stamp(&file)?,
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => Value::Null,
            Err(_) => return None,
        };
        // Bump when changing the crop, tint or encoding rules.
        const CROP_VERSION: u8 = 1;
        Some(json!([
            CROP_VERSION,
            wall,
            format,
            avatar,
            mon.width,
            mon.height,
            mon.scale.to_bits()
        ]))
    }

    fn record(&self) -> Option<Vec<u8>> {
        let inputs = self.inputs.as_ref()?;
        let cache_dir = cache();
        let mut files = Vec::with_capacity(6);
        let mut add = |path: PathBuf| {
            // An output replaced by a symlink needs normal publication.
            files.push(image_stamp(&path.symlink_metadata().ok()?)?);
            Some(())
        };
        for name in [LOCK, CLIPBOARD, BANNER, AVATAR] {
            add(cache_dir.join(name))?;
        }
        let shared_dir = shared();
        if shared_dir.is_dir() {
            add(shared_dir.join(SHARED_LOCK))?;
            add(shared_dir.join(AVATAR))?;
        }
        serde_json::to_vec(&(inputs, files)).ok()
    }

    pub fn current(&self) -> bool {
        let Some(expected) = self.record() else {
            return false;
        };
        let path = cache().join(RECORD);
        path.symlink_metadata()
            .is_ok_and(|m| m.is_file() && m.len() == expected.len() as u64)
            && fs::read(path).is_ok_and(|data| data == expected)
            && self.inputs == Self::inputs(self.source, self.mon)
    }

    pub fn remember(self) {
        if self.inputs.is_none() || self.inputs != Self::inputs(self.source, self.mon) {
            return;
        }
        if let Some(record) = self.record() {
            let _ = atomic_runtime(&cache().join(RECORD), record);
        }
    }

    /// Rebuild without changing the palette. The caller holds MutationLock.
    pub fn rebuild(mut self) -> Result {
        let mut tx = FileTransaction::new(&state())?;
        self.stage(&mut tx, image::open(self.source)?)?;
        crate::wallpaper::publish_files(&mut tx)?;
        self.remember();
        Ok(())
    }

    /// Consume the image shared with the palette so the lock encoder can
    /// reuse its allocation when the source matches the monitor.
    pub fn stage(&mut self, tx: &mut FileTransaction, img: DynamicImage) -> Result {
        let mon = self.mon;
        let cache_dir = cache();
        fs::create_dir_all(&cache_dir)?;

        let (img_w, img_h) = img.dimensions();

        if img_w == 0 || img_h == 0 {
            return Err(error("Invalid wallpaper dimensions"));
        }

        // The clipboard needs the full source, while the other crops use the
        // visible viewport. Release the source before encoding the lock screen.
        let (tile, view) = std::thread::scope(|scope| -> Result<_> {
            let job = scope.spawn(|| clipboard_tile(&img));
            let view = fill_screen(&img, mon.width, mon.height);
            let tile = job
                .join()
                .map_err(|_| error("The clipboard worker stopped"))?;
            Ok((tile, view))
        })?;
        let screen = match view {
            Cow::Borrowed(_) => img,
            Cow::Owned(resized) => {
                drop(img);
                resized
            }
        };

        let launcher = launcher_slice_rect(mon);
        let banner = screen.crop_imm(launcher.x, launcher.y, launcher.width, launcher.height);
        let avatar = match image::open(avatar_path()) {
            Ok(custom) => avatar_crop(&custom),
            Err(image::ImageError::IoError(e)) if e.kind() == std::io::ErrorKind::NotFound => {
                avatar_crop(&screen)
            }
            Err(_) => {
                // Retry unreadable custom images even if the timestamps stay unchanged.
                self.inputs = None;
                avatar_crop(&screen)
            }
        };
        let lock = tx.stage_path(&cache_dir.join(LOCK))?;
        {
            let mut file = std::io::BufWriter::new(fs::File::create(&lock)?);
            encode_lock(screen, &mut file, || {
                stage_small_images(tx, &tile, banner, &avatar, mon)
            })?;
            std::io::Write::flush(&mut file)?;
        }
        let shared_dir = shared();
        if shared_dir.is_dir() {
            let mirror = tx.stage_path(&shared_dir.join(SHARED_LOCK))?;
            // Both staged names are private and immutable. Publication still
            // creates separate files on each destination filesystem.
            if fs::hard_link(&lock, &mirror).is_err() {
                fs::copy(&lock, mirror)?;
            }
        }
        Ok(())
    }
}

/// Crop in source coordinates before resizing. Scaling a panorama to the
/// monitor height first can allocate a surface many screens wide. All three
/// consumers need the same centred viewport, including the lock screen.
fn fill_screen(img: &DynamicImage, width: u32, height: u32) -> Cow<'_, DynamicImage> {
    let (w, h) = img.dimensions();
    if (w, h) == (width, height) {
        return Cow::Borrowed(img);
    }
    let scale = (f64::from(w) / f64::from(width)).min(f64::from(h) / f64::from(height));
    let crop_w = ((f64::from(width) * scale).round() as u32).clamp(1, w);
    let crop_h = ((f64::from(height) * scale).round() as u32).clamp(1, h);
    let x = (w - crop_w) / 2;
    let y = (h - crop_h) / 2;
    Cow::Owned(resample::viewport(
        img,
        CropRect {
            x,
            y,
            width: crop_w,
            height: crop_h,
        },
        (width, height),
    ))
}

/// Lock screen background: the full monitor, sharp, tinted like the
/// terminal's glass and vignetted, as PNG bytes. Hyprlock needs a real image
/// file — pointing it at a state text file renders as a black screen. The
/// whole treatment is baked in here so the lock screen and the SDDM greeter
/// (which reads the same bytes) cannot drift apart, and so hyprlock only has
/// to draw one texture: blur_passes = 0 in hyprlock.conf.
fn encode_lock(
    screen: DynamicImage,
    writer: impl std::io::Write,
    stage_others: impl FnOnce() -> Result,
) -> Result {
    let mut lock_image = screen.into_rgb8();
    // The other crops finish much earlier than a full screen tint. Share
    // the rows between those same two workers, using global coordinates
    // for the grain and vignette so there is no seam at the split.
    let size = lock_image.dimensions();
    let middle = size.1 / 2;
    let (top, bottom) = lock_image
        .as_mut()
        .split_at_mut(middle as usize * size.0 as usize * 3);
    std::thread::scope(|scope| -> Result {
        let job =
            std::thread::Builder::new().spawn_scoped(scope, || tint_lock_rows(top, size, 0))?;
        stage_others()?;
        tint_lock_rows(bottom, size, middle);
        job.join()
            .map_err(|_| error("The lock background worker stopped"))
    })?;
    lock_image.write_with_encoder(png_encoder(writer))?;
    Ok(())
}

/// PNG with one fixed row filter instead of the default adaptive choice,
/// which tries every filter on every row: several times faster on the
/// N4000 for photographs, at a slightly larger file that decodes as fast.
fn png_encoder<W: std::io::Write>(writer: W) -> image::codecs::png::PngEncoder<W> {
    image::codecs::png::PngEncoder::new_with_quality(
        writer,
        image::codecs::png::CompressionType::Fast,
        image::codecs::png::FilterType::Up,
    )
}

// The whole wallpaper fits within a 106 x 60 frame at double resolution.
// Letterboxing is transparent so it blends with the panel's own colour.
fn clipboard_tile(img: &DynamicImage) -> DynamicImage {
    let (img_w, img_h) = img.dimensions();
    let tile_w = 212u32;
    let tile_h = 120u32;
    // Lanczos over a full 4K image for a 212 px tile is wasted work: shrink
    // it cheaply to twice the tile first, then filter that properly.
    let fitted = if img_w > tile_w * 4 && img_h > tile_h * 4 {
        img.thumbnail(tile_w * 2, tile_h * 2)
            .resize(tile_w, tile_h, FilterType::Lanczos3)
            .into_rgba8()
    } else {
        img.resize(tile_w, tile_h, FilterType::Lanczos3)
            .into_rgba8()
    };
    let mut tile = image::RgbaImage::new(tile_w, tile_h);
    let tile_x = (tile_w.saturating_sub(fitted.width())) / 2;
    let tile_y = (tile_h.saturating_sub(fitted.height())) / 2;
    image::imageops::overlay(&mut tile, &fitted, tile_x as i64, tile_y as i64);
    DynamicImage::ImageRgba8(tile)
}

fn avatar_crop(source: &DynamicImage) -> DynamicImage {
    let side = source.width().min(source.height());
    let square = CropRect {
        x: (source.width() - side) / 2,
        y: (source.height() - side) / 2,
        width: side,
        height: side,
    };
    resample::resize(source, square, (256, 256), FilterType::Lanczos3)
}

fn stage_small_images(
    tx: &mut FileTransaction,
    tile: &DynamicImage,
    banner: DynamicImage,
    avatar: &DynamicImage,
    mon: MonitorGeometry,
) -> Result {
    let cache_dir = cache();
    stage_image(tx, tile, &cache_dir.join(CLIPBOARD))?;
    // Bake the frosted rail into the banner at the same physical scale.
    let rail_width = mon.physical(56).min(banner.width());
    let rail = banner.crop_imm(0, 0, rail_width, banner.height());
    let mut banner = banner.into_rgb8();
    let mut rail = blur_sharpness_respecting_size(&rail, 10.0 * mon.scale as f32).into_rgb8();
    for pixel in rail.pixels_mut() {
        pixel[0] = ((pixel[0] as f32 * 0.75) + 12.0) as u8;
        pixel[1] = ((pixel[1] as f32 * 0.75) + 16.0) as u8;
        pixel[2] = ((pixel[2] as f32 * 0.75) + 24.0) as u8;
    }
    image::imageops::replace(&mut banner, &rail, 0, 0);
    stage_image(
        tx,
        &DynamicImage::ImageRgb8(banner),
        &cache_dir.join(BANNER),
    )?;

    let mut png = Vec::new();
    avatar.write_with_encoder(png_encoder(&mut png))?;
    tx.stage(&cache_dir.join(AVATAR), &png)?;
    // SDDM's greeter runs as its own user and cannot read $HOME, so the
    // avatar (like the lock background) is mirrored into a shared path.
    let shared_dir = shared();
    if shared_dir.is_dir() {
        tx.stage(&shared_dir.join(AVATAR), &png)?;
    }

    Ok(())
}

/// Encode into private staging; publication happens only after all outputs exist.
fn stage_image(tx: &mut FileTransaction, image: &DynamicImage, path: &Path) -> Result {
    let staged = tx.stage_path(path)?;
    let mut file = std::io::BufWriter::new(fs::File::create(staged)?);
    image.write_with_encoder(png_encoder(&mut file))?;
    std::io::Write::flush(&mut file)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn downsampling_a_view_matches_a_copied_crop() {
        let rgba = DynamicImage::ImageRgba8(image::RgbaImage::from_fn(301, 180, |x, y| {
            image::Rgba([x as u8, y as u8, (x * y) as u8, (x + y) as u8])
        }));
        for img in [DynamicImage::ImageRgb8(rgba.to_rgb8()), rgba] {
            let expected = img
                .crop_imm(30, 0, 240, 180)
                .thumbnail_exact(80, 60)
                .resize_exact(40, 30, FilterType::Lanczos3);
            assert_eq!(fill_screen(&img, 40, 30).as_ref(), &expected);
        }
    }

    #[test]
    fn screen_uses_the_centre_of_both_portraits_and_panoramas() {
        for (w, h) in [(60, 4), (4, 60), (4, 4)] {
            let img = DynamicImage::ImageRgb8(image::RgbImage::from_fn(w, h, |x, y| {
                image::Rgb([x as u8, y as u8, 50])
            }));
            let screen = fill_screen(&img, 4, 4);
            assert_eq!(screen.dimensions(), (4, 4));
            assert_eq!(
                screen.get_pixel(0, 0),
                img.get_pixel((w - 4) / 2, (h - 4) / 2)
            );
            assert_eq!(matches!(screen, Cow::Borrowed(_)), w == 4 && h == 4);
            let mut png = Vec::new();
            encode_lock(screen.into_owned(), &mut png, || Ok(())).unwrap();
            let lock = image::load_from_memory(&png).unwrap();
            assert_eq!(lock.color(), image::ColorType::Rgb8);
            assert_eq!(lock.dimensions(), (4, 4));
        }
        let thin = DynamicImage::new_rgb8(1, 500);
        assert_eq!(fill_screen(&thin, 16, 9).dimensions(), (16, 9));
    }

    fn tint_lock_background(image: &mut image::RgbImage) {
        let size = image.dimensions();
        tint_lock_rows(image, size, 0);
    }

    #[test]
    fn parallel_lock_rows_keep_the_same_global_coordinates() {
        for h in [1, 2, 53, 110] {
            let mut rgb = image::RgbImage::from_fn(67, h, |x, y| {
                image::Rgb([(x * 4) as u8, (x + y) as u8, (y * 7) as u8])
            });
            let mut png = Vec::new();
            encode_lock(DynamicImage::ImageRgb8(rgb.clone()), &mut png, || Ok(())).unwrap();
            tint_lock_background(&mut rgb);
            assert_eq!(image::load_from_memory(&png).unwrap().into_rgb8(), rgb);
        }
    }

    #[test]
    fn lock_background_keeps_detail_at_the_edges() {
        let mut pixels = image::RgbImage::from_pixel(100, 100, image::Rgb([200, 200, 200]));
        tint_lock_background(&mut pixels);
        let centre = pixels.get_pixel(50, 50);
        let corner = pixels.get_pixel(0, 0);
        // Glass a step lighter than the terminal's: about 0.44 of the light,
        // grain of ±2.
        assert!((84..=93).contains(&centre[0]), "centre {}", centre[0]);
        assert!((69..=79).contains(&corner[0]), "corner {}", corner[0]);
        assert!(corner[0] < centre[0]);
    }

    #[test]
    fn light_wallpapers_are_shaded_behind_the_text_column() {
        let mut light = image::RgbImage::from_pixel(200, 100, image::Rgb([255, 255, 255]));
        tint_lock_background(&mut light);
        let behind_text = u16::from(light.get_pixel(30, 50)[0]);
        let right = u16::from(light.get_pixel(170, 50)[0]);
        assert!(
            behind_text + 18 < right,
            "text {behind_text}, right {right}"
        );

        let mut dark = image::RgbImage::from_pixel(200, 100, image::Rgb([40, 40, 50]));
        tint_lock_background(&mut dark);
        let behind_text = i16::from(dark.get_pixel(30, 50)[0]);
        let right = i16::from(dark.get_pixel(170, 50)[0]);
        assert!(
            (behind_text - right).abs() <= 8,
            "dark {behind_text} vs {right}"
        );
    }

    #[test]
    fn focused_monitor_is_preferred() {
        let monitors = json!([
            { "focused": false, "width": 1280, "height": 1024, "transform": 0 },
            { "focused": true, "width": 2560, "height": 1440, "transform": 0 }
        ]);
        assert_eq!(
            monitor_geometry(&monitors),
            MonitorGeometry {
                width: 2560,
                height: 1440,
                scale: 1.0
            }
        );
    }

    #[test]
    fn rotated_monitors_swap_axes() {
        for transform in [1, 3, 5, 7] {
            let monitors =
                json!([{ "focused": true, "width": 1920, "height": 1080, "transform": transform }]);
            assert_eq!(
                monitor_geometry(&monitors),
                MonitorGeometry {
                    width: 1080,
                    height: 1920,
                    scale: 1.0
                }
            );
        }
        for transform in [0, 2, 4, 6] {
            let monitors =
                json!([{ "focused": true, "width": 1920, "height": 1080, "transform": transform }]);
            assert_eq!(
                monitor_geometry(&monitors),
                MonitorGeometry {
                    width: 1920,
                    height: 1080,
                    scale: 1.0
                }
            );
        }
    }

    #[test]
    fn launcher_crop_matches_the_declared_one_pixel_border() {
        let mon = MonitorGeometry {
            width: 1920,
            height: 1080,
            scale: 1.0,
        };
        assert_eq!(
            launcher_slice_rect(mon),
            CropRect {
                x: 481,
                y: 331,
                width: 480,
                height: 418,
            }
        );
    }

    #[test]
    fn launcher_crop_uses_physical_scale_in_the_centred_viewport() {
        let mon = MonitorGeometry {
            width: 3840,
            height: 2160,
            scale: 2.0,
        };
        assert_eq!(
            launcher_slice_rect(mon),
            CropRect {
                x: 962,
                y: 662,
                width: 960,
                height: 836,
            }
        );
    }

    #[test]
    fn invalid_input_falls_back_safely() {
        assert_eq!(monitor_geometry(&json!({})), FALLBACK);
        assert_eq!(monitor_geometry(&json!([])), FALLBACK);
        let zero = json!([{ "focused": true, "width": 0, "height": 0 }]);
        assert_eq!(monitor_geometry(&zero), FALLBACK);
        let first = json!([{ "width": 800, "height": 600 }]);
        assert_eq!(
            monitor_geometry(&first),
            MonitorGeometry {
                width: 800,
                height: 600,
                scale: 1.0
            }
        );
    }

    #[test]
    fn scale_maps_logical_rofi_geometry_to_physical_pixels() {
        let monitors = json!([{ "focused": true, "width": 3840, "height": 2160, "scale": 2.0 }]);
        let mon = monitor_geometry(&monitors);
        assert_eq!((mon.logical_width(), mon.logical_height()), (1920, 1080));
        assert_eq!(mon.physical(480), 960);
        let fractional =
            monitor_geometry(&json!([{ "width": 2880, "height": 1800, "scale": 1.5 }]));
        assert_eq!(
            (fractional.logical_width(), fractional.physical(416)),
            (1920, 624)
        );
        for bogus in [json!(0), json!(-1), json!(100), json!("2")] {
            let mon = monitor_geometry(&json!([{ "width": 1920, "height": 1080, "scale": bogus }]));
            assert_eq!(mon.scale, 1.0);
        }
    }
}
