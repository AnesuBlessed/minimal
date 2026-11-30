use crate::config::*;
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

/// Computes the exact 1:1 pixel crops for the centered launcher and top-right clipboard.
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

pub fn generate_alignment_crops(wall_path: &Path) -> Result {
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

    // Center offset inside the aspect-filled canvas
    let delta_x = (scaled_w.saturating_sub(mon.width)) / 2;
    let delta_y = (scaled_h.saturating_sub(mon.height)) / 2;

    // -------------------------------------------------------------------------
    // 2. Dual-Pane Launcher Crop (Window: 960x420 centered on screen)
    // -------------------------------------------------------------------------
    let win_w = 960u32;
    let win_h = 420u32;
    let pane_w = 480u32; // Left half of dual-pane window

    let win_x = (mon.width.saturating_sub(win_w)) / 2;
    let win_y = (mon.height.saturating_sub(win_h)) / 2;

    // Rofi's window border (2px on every side) insets the content box, so the
    // banner element is 480x(win_h-4). Cropping exactly that size keeps the
    // background-image 1:1 — if the crop were the full window height, rofi's
    // "height" sizing would rescale it (~1% shrink) and shift it ~2px, breaking
    // the seam against the desktop.
    let pane_w = pane_w.min(screen.width()).max(1);
    let launcher_h = win_h.saturating_sub(4).min(screen.height()).max(1);
    // The banner background starts inside the window's 2px border (padding is 0).
    let launcher_crop_x = (win_x + 2 + delta_x).min(screen.width().saturating_sub(pane_w));
    let launcher_crop_y = (win_y + 2 + delta_y).min(screen.height().saturating_sub(launcher_h));

    // A. 1:1 Exact crisp wallpaper slice for left banner
    let launcher_slice = screen.crop_imm(launcher_crop_x, launcher_crop_y, pane_w, launcher_h);
    let launcher_slice_path = cache_dir.join("wall.launcher.png");
    save_atomic(&launcher_slice, &launcher_slice_path)?;

    // B. Frosted Glass Vertical Rail (56px width with edge-padded Gaussian blur)
    let rail_w = 56u32.min(screen.width()).max(1);
    let rail_slice = blur_sharpness_respecting_size(
        &screen.crop_imm(launcher_crop_x, launcher_crop_y, rail_w, launcher_h), 10.0);
    
    // Subtle dark tint for glass depth
    let mut rail_tinted = rail_slice.to_rgba8();
    for p in rail_tinted.pixels_mut() {
        p[0] = ((p[0] as f32 * 0.75) + 12.0) as u8;
        p[1] = ((p[1] as f32 * 0.75) + 16.0) as u8;
        p[2] = ((p[2] as f32 * 0.75) + 24.0) as u8;
    }
    let launcher_blur_path = cache_dir.join("wall.launcher.blur.png");
    save_atomic(&DynamicImage::ImageRgba8(rail_tinted), &launcher_blur_path)?;

    // -------------------------------------------------------------------------
    // 3. Anchored Clipboard Crop (Window: 360x430, top-right anchor)
    // -------------------------------------------------------------------------
    let clip_w = 360u32;
    let clip_h = 430u32;
    let clip_x = mon.width.saturating_sub(clip_w + 12);
    let clip_y = 44u32; // Underneath the Dynamic Island

    let clip_w = clip_w.min(screen.width()).max(1);
    let clip_h = clip_h.min(screen.height()).max(1);
    let clip_crop_x = (clip_x + delta_x).min(screen.width().saturating_sub(clip_w));
    let clip_crop_y = (clip_y + delta_y).min(screen.height().saturating_sub(clip_h));

    let clip_slice = blur_sharpness_respecting_size(
        &screen.crop_imm(clip_crop_x, clip_crop_y, clip_w, clip_h), 12.0);
    let clip_slice_path = cache_dir.join("wall.clipboard.png");
    save_atomic(&clip_slice, &clip_slice_path)?;

    // ---------------------------------------------------------------------
    // 4. Clipboard wallpaper strips (rofi clipboard.rasi geometry)
    //    Window: 360px at north-east (x-offset -12px, y-offset 36px, 2px
    //    border, 0.5em mainbox padding, 10px em). The 50x38 frame gets a
    //    crisp 1:1 slice like the launcher banner; the 346x38 wallbox gets
    //    a matching blurred slice instead of a squeezed full crop.
    // ---------------------------------------------------------------------
    let strip_y = 43u32;
    let frame_w = 50u32;
    let strip_h = 38u32;
    let box_w = 346u32;
    let strip_sx = ((mon.width.saturating_sub(365)) + delta_x)
        .min(screen.width().saturating_sub(frame_w));
    let strip_sy = (strip_y + delta_y).min(screen.height().saturating_sub(strip_h));

    let clip_frame = screen
        .crop_imm(strip_sx, strip_sy, frame_w, strip_h);
    save_atomic(&clip_frame, &cache_dir.join("wall.clipboard.frame.png"))?;

    let clip_blur = blur_sharpness_respecting_size(
        &screen.crop_imm(strip_sx, strip_sy, box_w, strip_h), 10.0);
    save_atomic(&DynamicImage::ImageRgba8(clip_blur.to_rgba8()),
        &cache_dir.join("wall.clipboard.blur.png"))?;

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
    save_atomic(&lock_image, &cache_dir.join("wall.lock.png"))?;

    // SDDM greeter runs as its own user and cannot read $HOME, so mirror the
    // exact same processed background and avatar into a world-readable path.
    let shared_dir = Path::new("/var/lib/zenith");
    if shared_dir.is_dir() {
        let _ = save_atomic(&lock_image, &shared_dir.join("lock-bg.png"));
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
    save_atomic(&avatar, &avatar_path)?;
    if shared_dir.is_dir() {
        if let Ok(bytes) = fs::read(&avatar_path) {
            let _ = atomic(&shared_dir.join("avatar.png"), bytes);
        }
    }

    Ok(())
}

/// Writes an image through a temp file + rename so a rofi window opened
/// mid-transaction can never read a half-written PNG.
pub fn save_atomic(image: &DynamicImage, path: &Path) -> Result {
    // Temp name keeps the .png suffix: `image::save` picks the encoder from it.
    let temp = path.with_file_name(format!(
        "{}.tmp-{}.png",
        path.file_stem().and_then(|s| s.to_str()).unwrap_or("crop"),
        std::process::id()
    ));
    let result = (|| {
        image.save(&temp)?;
        fs::rename(&temp, path)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temp);
    }
    result
}
