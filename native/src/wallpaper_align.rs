use crate::{config::*, transaction::FileTransaction};
use image::{imageops::FilterType, DynamicImage, GenericImageView};
use serde_json::Value;
use std::{fs, path::Path};

pub struct MonitorGeometry {
    pub width: u32,
    pub height: u32,
}

pub fn active_monitor() -> MonitorGeometry {
    let mut geom = MonitorGeometry {
        width: 1920,
        height: 1080,
    };

    if let Ok(o) = run("hyprctl", &["monitors", "-j"]) {
        if let Ok(Value::Array(a)) = serde_json::from_slice(&o.stdout) {
            if let Some(m) = a
                .iter()
                .find(|m| m["focused"].as_bool() == Some(true))
                .or_else(|| a.first())
            {
                let w = m["width"].as_u64().unwrap_or(1920) as u32;
                let h = m["height"].as_u64().unwrap_or(1080) as u32;

                geom = MonitorGeometry {
                    width: w,
                    height: h,
                };
            }
        }
    }
    geom
}

/// Generates the wallpaper-derived cache images: the clipboard header tile,
/// the lock screen background and the avatar. The launcher no longer needs a
/// wallpaper crop — it uses palette-driven gradients that paint on the first
/// frame instead of appearing ~250 ms after Rofi's async image load.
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

pub fn generate_alignment_crops(tx: &mut FileTransaction, wall_path: &Path) -> Result {
    let mon = active_monitor();
    let cache_dir = cache();
    fs::create_dir_all(&cache_dir)?;

    let img = image::open(wall_path)?;
    let (img_w, img_h) = img.dimensions();

    if img_w == 0 || img_h == 0 {
        return Err(error("Invalid wallpaper dimensions"));
    }

    // 1. Calculate aspect-fill scaling factor identical to swww/hyprpaper
    let scale_x = mon.width as f64 / img_w as f64;
    let scale_y = mon.height as f64 / img_h as f64;
    let s = scale_x.max(scale_y);

    let scaled_w = (img_w as f64 * s).round() as u32;
    let scaled_h = (img_h as f64 * s).round() as u32;

    // Rescale source image to fill monitor viewport
    let screen = img.resize_to_fill(scaled_w, scaled_h, FilterType::Lanczos3);

    // -------------------------------------------------------------------------
    // 2. Clipboard header tile (106x60 frame in rofi/clipboard.rasi)
    //    A real preview of the whole wallpaper, fitted into the frame and
    //    centred on transparency, at 2x so rofi downsamples instead of
    //    upscaling a corner slice. Transparent letterboxing lets the panel's
    //    own palette colour show through for non-16:9 wallpapers.
    // -------------------------------------------------------------------------
    let tile_w = 212u32;
    let tile_h = 120u32;
    let fitted = img
        .resize(tile_w, tile_h, FilterType::Lanczos3)
        .to_rgba8();
    let mut tile = image::RgbaImage::new(tile_w, tile_h);
    let tile_x = (tile_w.saturating_sub(fitted.width())) / 2;
    let tile_y = (tile_h.saturating_sub(fitted.height())) / 2;
    image::imageops::overlay(&mut tile, &fitted, tile_x as i64, tile_y as i64);
    stage_image(
        tx, &DynamicImage::ImageRgba8(tile),
        &cache_dir.join("wall.clipboard.frame.png"),
    )?;

    // 5. Lock screen background: the full monitor, blurred, dimmed and
    //    vignetted. Hyprlock needs a real image file — pointing it at a state
    //    text file renders as a black screen. The whole treatment is baked in
    //    here so the lock screen and the SDDM greeter (which reads the same
    //    bytes) cannot drift apart, and so hyprlock only has to draw one
    //    texture: blur_passes = 0 in hyprlock.conf.
    let lock_bg = blur_sharpness_respecting_size(
        &screen.crop_imm(0, 0, mon.width.min(screen.width()),
            mon.height.min(screen.height())), 14.0);
    let mut lock_tinted = lock_bg.to_rgba8();
    let (vw, vh) = lock_tinted.dimensions();
    let cx = vw as f32 / 2.0;
    let cy = vh as f32 / 2.0;
    let max_r2 = cx * cx + cy * cy;
    for (x, y, p) in lock_tinted.enumerate_pixels_mut() {
        // 1.0 in the centre, 0.60 in the corners: text and chips sit on the
        // edges, the clock sits on the brightest part.
        let dx = x as f32 - cx;
        let dy = y as f32 - cy;
        let v = 1.0 - 0.40 * ((dx * dx + dy * dy) / max_r2).min(1.0);
        p[0] = (p[0] as f32 * 0.66 * v) as u8;
        p[1] = (p[1] as f32 * 0.66 * v) as u8;
        p[2] = (p[2] as f32 * 0.70 * v) as u8;
    }
    let lock_image = DynamicImage::ImageRgba8(lock_tinted);
    stage_image(tx, &lock_image, &cache_dir.join("wall.lock.png"))?;

    // SDDM greeter runs as its own user and cannot read $HOME, so mirror the
    // exact same processed background and avatar into a world-readable path.
    let shared_dir = shared();
    if shared_dir.is_dir() {
        stage_image(tx, &lock_image, &shared_dir.join("lock-bg.png"))?;
    }

    // A user avatar override at ~/.config/zenith/avatar.png wins over the
    // wallpaper crop, so a custom face survives every wallpaper transaction.
    // The lock screen reads ~/.cache/zenith/avatar.png; lock-avatar.sh applies
    // the same rule when the screen is locked without a wallpaper change.
    let avatar_override = xdg("XDG_CONFIG_HOME", ".config").join("zenith/avatar.png");
    let avatar = match image::open(&avatar_override) {
        Ok(img) => {
            let side = img.width().min(img.height());
            let x = (img.width() - side) / 2;
            let y = (img.height() - side) / 2;
            img.crop_imm(x, y, side, side)
                .resize_exact(256, 256, FilterType::Lanczos3)
        }
        // No override: use a square centre-crop of the same wallpaper, so
        // both the lock screen and SDDM show the rice instead of a monogram.
        Err(_) => {
            let side = screen.width().min(screen.height());
            let avatar_x = (screen.width() - side) / 2;
            let avatar_y = (screen.height() - side) / 2;
            screen
                .crop_imm(avatar_x, avatar_y, side, side)
                .resize_exact(256, 256, FilterType::Lanczos3)
        }
    };
    let avatar_path = cache_dir.join("avatar.png");
    stage_image(tx, &avatar, &avatar_path)?;
    if shared_dir.is_dir() {
        stage_image(tx, &avatar, &shared_dir.join("avatar.png"))?;
    }

    Ok(())
}

/// Encode into private staging; publication happens only after all outputs exist.
fn stage_image(tx: &mut FileTransaction, image: &DynamicImage, path: &Path) -> Result {
    let staged = tx.stage_path(path)?;
    image.save_with_format(staged, image::ImageFormat::Png)?;
    Ok(())
}
