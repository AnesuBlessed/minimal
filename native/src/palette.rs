use crate::{config::*, transaction::FileTransaction};
use serde_json::{json, Value};
use std::{fs, os::unix::fs::MetadataExt, path::Path};

/// Minimal palette engine — turns a seed colour into the Material-style token
/// set that `core/Theme.qml` and the picker both consume.

#[derive(Clone, Copy)]
pub struct Hsl {
    pub h: f64,
    pub s: f64,
    pub l: f64,
}

pub fn parse_hex(text: &str) -> Option<(u8, u8, u8)> {
    let t = text.trim().trim_start_matches('#');
    // Byte length is not UTF-8 safety: "#aécde" is six bytes but slicing at
    // byte 2 would split a code point and panic (panic=abort in this crate).
    // `get` returns None instead, and `is_ascii_hexdigit` also rejects the
    // full-width hex digits `from_str_radix` would never accept anyway.
    let t = t.as_bytes();
    if t.len() != 6 || !t.iter().all(u8::is_ascii_hexdigit) {
        return None;
    }
    let pair = |i: usize| -> Option<u8> {
        let s = std::str::from_utf8(&t[i..i + 2]).ok()?;
        u8::from_str_radix(s, 16).ok()
    };
    Some((pair(0)?, pair(2)?, pair(4)?))
}

pub fn to_hex(r: f64, g: f64, b: f64) -> String {
    let c = |v: f64| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
    format!("#{:02x}{:02x}{:02x}", c(r), c(g), c(b))
}

fn linear_channel(value: u8) -> f64 {
    let v = value as f64 / 255.0;
    if v <= 0.03928 {
        v / 12.92
    } else {
        ((v + 0.055) / 1.055).powf(2.4)
    }
}

fn relative_luminance(hex: &str) -> Option<f64> {
    let (r, g, b) = parse_hex(hex)?;
    Some(0.2126 * linear_channel(r) + 0.7152 * linear_channel(g) + 0.0722 * linear_channel(b))
}

fn contrast_ratio(a: &str, b: &str) -> Option<f64> {
    let (lighter, darker) = {
        let la = relative_luminance(a)?;
        let lb = relative_luminance(b)?;
        if la >= lb {
            (la, lb)
        } else {
            (lb, la)
        }
    };
    Some((lighter + 0.05) / (darker + 0.05))
}

/// Keep the scheme's tinted foreground when it already reads, otherwise use
/// the pure foreground with the most contrast. Any background is at least
/// ~4.58:1 from black or white, so themed text never falls below WCAG AA
/// because a bright wallpaper seed produced a pale accent.
fn readable_on(background: &str, preferred: &str) -> String {
    if contrast_ratio(background, preferred).unwrap_or(0.0) >= 4.5 {
        return preferred.to_string();
    }
    let black = contrast_ratio(background, "#000000").unwrap_or(0.0);
    let white = contrast_ratio(background, "#ffffff").unwrap_or(0.0);
    if black >= white {
        "#000000".into()
    } else {
        "#ffffff".into()
    }
}

pub fn rgb_to_hsl(r: u8, g: u8, b: u8) -> Hsl {
    let r = r as f64 / 255.0;
    let g = g as f64 / 255.0;
    let b = b as f64 / 255.0;
    let max = r.max(g).max(b);
    let min = r.min(g).min(b);
    let delta = max - min;
    let l = (max + min) / 2.0;
    if delta < f64::EPSILON {
        return Hsl { h: 0.0, s: 0.0, l };
    }
    let s = if l > 0.5 {
        delta / (2.0 - max - min)
    } else {
        delta / (max + min)
    };
    let h = if max == r {
        ((g - b) / delta + if g < b { 6.0 } else { 0.0 }) / 6.0
    } else if max == g {
        ((b - r) / delta + 2.0) / 6.0
    } else {
        ((r - g) / delta + 4.0) / 6.0
    };
    Hsl { h: h * 360.0, s, l }
}

fn hue_to_rgb(p: f64, q: f64, mut t: f64) -> f64 {
    if t < 0.0 {
        t += 1.0
    }
    if t > 1.0 {
        t -= 1.0
    }
    if t < 1.0 / 6.0 {
        return p + (q - p) * 6.0 * t;
    }
    if t < 0.5 {
        return q;
    }
    if t < 2.0 / 3.0 {
        return p + (q - p) * (2.0 / 3.0 - t) * 6.0;
    }
    p
}

pub fn hsl_to_hex(h: f64, s: f64, l: f64) -> String {
    let h = ((h % 360.0) + 360.0) % 360.0 / 360.0;
    let s = s.clamp(0.0, 1.0);
    let l = l.clamp(0.0, 1.0);
    if s < f64::EPSILON {
        return to_hex(l, l, l);
    }
    let q = if l < 0.5 {
        l * (1.0 + s)
    } else {
        l + s - l * s
    };
    let p = 2.0 * l - q;
    to_hex(
        hue_to_rgb(p, q, h + 1.0 / 3.0),
        hue_to_rgb(p, q, h),
        hue_to_rgb(p, q, h - 1.0 / 3.0),
    )
}

struct Scheme {
    saturation: f64,
    hue_shift: f64,
}

fn scheme_for(name: &str) -> Scheme {
    match name {
        "scheme-vibrant" => Scheme {
            saturation: 0.86,
            hue_shift: 0.0,
        },
        "scheme-content" => Scheme {
            saturation: 0.62,
            hue_shift: 0.0,
        },
        "scheme-expressive" => Scheme {
            saturation: 0.78,
            hue_shift: 18.0,
        },
        "scheme-fidelity" => Scheme {
            saturation: 0.55,
            hue_shift: -12.0,
        },
        "scheme-fruit-salad" => Scheme {
            saturation: 0.74,
            hue_shift: 105.0,
        },
        "scheme-neutral" => Scheme {
            saturation: 0.18,
            hue_shift: 0.0,
        },
        "scheme-monochrome" => Scheme {
            saturation: 0.02,
            hue_shift: 0.0,
        },
        "scheme-rainbow" => Scheme {
            saturation: 0.72,
            hue_shift: 60.0,
        },
        _ => Scheme {
            saturation: 0.56,
            hue_shift: 0.0,
        },
    }
}

fn tone(hue: f64, sat: f64, light: f64, chroma: f64) -> String {
    hsl_to_hex(hue, sat * chroma, light)
}

fn palette_for(seed: (u8, u8, u8), scheme: &str, light_mode: bool) -> Value {
    let base = rgb_to_hsl(seed.0, seed.1, seed.2);
    let s = scheme_for(scheme);
    let hue = base.h + s.hue_shift;
    let chroma = s.saturation.max(0.12);
    if light_mode {
        let primary = tone(hue, chroma, 0.40, 1.0);
        let primary_container = tone(hue, 0.85, 0.90, chroma);
        let on_primary = readable_on(&primary, "#ffffff");
        let on_primary_container = readable_on(&primary_container, &tone(hue, 0.55, 0.16, chroma));
        json!({
            "primary": primary,
            "onPrimary": on_primary,
            "primaryContainer": primary_container,
            "onPrimaryContainer": on_primary_container,
            "secondary": tone(hue + 8.0, 0.22, 0.42, chroma),
            "tertiary": tone(hue + 60.0, 0.32, 0.42, chroma),
            "surface": tone(hue, 0.30, 0.985, chroma),
            "surfaceContainerLow": tone(hue, 0.30, 0.962, chroma),
            "surfaceContainer": tone(hue, 0.32, 0.938, chroma),
            "surfaceContainerHigh": tone(hue, 0.34, 0.912, chroma),
            "onSurface": tone(hue, 0.35, 0.11, chroma),
            "onSurfaceVariant": tone(hue, 0.20, 0.32, chroma),
            "outline": tone(hue, 0.16, 0.50, chroma),
            "outlineVariant": tone(hue, 0.20, 0.80, chroma),
            "error": "#ba1a1a",
            "warning": "#805600",
            "success": "#216e45",
        })
    } else {
        let primary = tone(hue, chroma, 0.82, 0.78);
        let primary_container = tone(hue, 0.65, 0.40, chroma);
        let on_primary = readable_on(&primary, &tone(hue, 0.60, 0.18, chroma));
        let on_primary_container = readable_on(&primary_container, &tone(hue, 0.42, 0.94, chroma));
        json!({
            "primary": primary,
            "onPrimary": on_primary,
            "primaryContainer": primary_container,
            "onPrimaryContainer": on_primary_container,
            "secondary": tone(hue + 8.0, 0.26, 0.82, chroma),
            "tertiary": tone(hue + 60.0, 0.40, 0.80, chroma),
            "surface": tone(hue, 0.26, 0.055, chroma),
            "surfaceContainerLow": tone(hue, 0.26, 0.085, chroma),
            "surfaceContainer": tone(hue, 0.28, 0.112, chroma),
            "surfaceContainerHigh": tone(hue, 0.30, 0.148, chroma),
            "onSurface": tone(hue, 0.30, 0.93, chroma),
            "onSurfaceVariant": tone(hue, 0.22, 0.79, chroma),
            "outline": tone(hue, 0.16, 0.62, chroma),
            "outlineVariant": tone(hue, 0.20, 0.30, chroma),
            "error": "#ffb4ab",
            "warning": "#f4c46b",
            "success": "#8bd5a5",
        })
    }
}

/// Reads `appearance.mode` from the QML settings file so an explicit light or
/// dark choice survives palette regeneration.
pub fn preferred_mode() -> String {
    let path = xdg("XDG_CONFIG_HOME", ".config").join("minimal/settings.json");
    if let Ok(raw) = fs::read_to_string(path) {
        if let Ok(value) = serde_json::from_str::<Value>(&raw) {
            if let Some(mode) = value["appearance"]["mode"].as_str() {
                if mode == "light" {
                    return "light".into();
                }
            }
        }
    }
    "dark".into()
}

// Theme changes often need only the colour from a still that was just
// decoded during selection. Keep one disposable entry, separate from
// current_seed (which may contain the user's custom colour).
pub struct ImageSeed {
    source: Option<Value>,
    hit: Option<String>,
}

impl ImageSeed {
    fn identity(path: &Path) -> Option<Value> {
        // A video refresh samples a different frame size from selection.
        if crate::wallpaper::is_video(path) {
            return None;
        }
        let file = path.metadata().ok()?;
        // Coarse timestamps cannot distinguish rapid in-place edits.
        if !file.is_file() || file.ino() == 0 || (file.mtime_nsec() == 0 && file.ctime_nsec() == 0)
        {
            return None;
        }
        const SEED_VERSION: u8 = 1;
        Some(json!([
            SEED_VERSION,
            file.dev(),
            file.ino(),
            file.len(),
            file.mtime(),
            file.mtime_nsec(),
            file.ctime(),
            file.ctime_nsec()
        ]))
    }

    pub fn lookup(path: &Path) -> Self {
        let source = Self::identity(path);
        let hit = source.as_ref().and_then(|identity| {
            let file = cache().join("image-seed.json");
            let meta = file.symlink_metadata().ok()?;
            if !meta.is_file() || meta.len() > 512 {
                return None;
            }
            let data: Value = serde_json::from_slice(&fs::read(file).ok()?).ok()?;
            let seed = data["seed"].as_str()?;
            (&data["source"] == identity
                && seed.len() == 7
                && seed.starts_with('#')
                && parse_hex(seed).is_some())
            .then(|| seed.to_owned())
        });
        Self { source, hit }
    }

    pub fn for_pixels(&self, path: &Path, img: &image::DynamicImage) -> String {
        if let Some(seed) = &self.hit {
            if self.source == Self::identity(path) {
                return seed.clone();
            }
        }
        seed_from_image(img)
    }

    pub fn remember(self, path: &Path, seed: &str) {
        // Ignore replacements during the decode. Losing this cache on a
        // read-only filesystem or a crash just costs one decode next time.
        if self.hit.is_some() || self.source.is_none() || self.source != Self::identity(path) {
            return;
        }
        let entry = json!({"source": self.source, "seed": seed});
        let _ = atomic_runtime(&cache().join("image-seed.json"), entry.to_string());
    }
}

fn seed_from_image(img: &image::DynamicImage) -> String {
    let rgb = crate::resample::resize(
        img,
        crate::resample::CropRect::full(img),
        (48, 48),
        image::imageops::FilterType::Triangle,
    )
    .into_rgb8();
    let mut best = (168u8, 153u8, 230u8);
    let mut best_score = 0.0f64;
    for pixel in rgb.pixels() {
        let q = [pixel[0] / 16 * 16, pixel[1] / 16 * 16, pixel[2] / 16 * 16];
        let hsl = rgb_to_hsl(q[0], q[1], q[2]);
        if hsl.l < 0.18 || hsl.l > 0.90 {
            continue;
        }
        let score = hsl.s * hsl.s * (1.0 - (hsl.l - 0.55).abs());
        if score > best_score {
            best_score = score;
            best = (q[0], q[1], q[2]);
        }
    }
    to_hex(
        best.0 as f64 / 255.0,
        best.1 as f64 / 255.0,
        best.2 as f64 / 255.0,
    )
}

fn cached_seed() -> Option<String> {
    let raw = fs::read_to_string(cache().join("current_seed")).ok()?;
    let seed = raw.trim().to_string();
    parse_hex(&seed).map(|_| seed)
}

/// Seeds a video wallpaper from a decoded frame; falls back to the last working
/// seed when ffmpeg is unavailable so animated walls never reset the theme.
fn video_seed(path: &Path) -> Option<String> {
    // Only the seed needs this frame. Bound the PNG before decoding in Rust.
    let frame = cache().join(format!("video-seed-{}.png", std::process::id()));
    let ok = ffmpeg_frame(path, &frame, "1", &["-vf", "scale=192:192:flags=area"]);
    let seed = if ok {
        image::open(&frame).ok().map(|img| seed_from_image(&img))
    } else {
        None
    };
    let _ = fs::remove_file(&frame);
    seed
}

pub fn extract_seed(path: &Path) -> String {
    let cached = ImageSeed::lookup(path);
    if let Some(seed) = cached.hit {
        return seed;
    }
    if let Ok(img) = image::open(path) {
        let seed = seed_from_image(&img);
        cached.remember(path, &seed);
        return seed;
    }
    if crate::wallpaper::is_video(path) {
        if let Some(seed) = video_seed(path) {
            return seed;
        }
    }
    cached_seed().unwrap_or_else(|| "#a899e6".into())
}

/// Stage the palette and all consumers for one recoverable publication.
pub fn write_palette(
    tx: &mut FileTransaction,
    seed_hex: &str,
    scheme: &str,
    mode: &str,
) -> Result<Value> {
    let document = palette_document(seed_hex, scheme, mode)?;
    stage_palette(tx, &document)?;
    Ok(document)
}

fn palette_document(seed_hex: &str, scheme: &str, mode: &str) -> Result<Value> {
    let seed =
        parse_hex(seed_hex).ok_or_else(|| error(format!("Invalid seed colour: {seed_hex}")))?;
    let document = json!({
        "mode": if mode == "light" { "light" } else { "dark" },
        "seed": format!("#{:02x}{:02x}{:02x}", seed.0, seed.1, seed.2),
        "scheme": scheme,
        "dark": palette_for(seed, scheme, false),
        "light": palette_for(seed, scheme, true),
    });
    Ok(document)
}

pub fn stage_palette(tx: &mut FileTransaction, document: &Value) -> Result {
    tx.stage(
        &state().join("palette.json"),
        serde_json::to_vec_pretty(document)?,
    )?;

    // Mirror for the greeter before consumer writes; a bad rofi/foot/hyprlock
    // target must never leave SDDM with stale colors.
    write_sddm_palette(tx, document)?;
    write_consumers(tx, document)?;
    // The lock screen's date in the new accent, published with the palette.
    crate::lock_date::stage(tx, document)?;
    Ok(())
}

fn token<'a>(palette: &'a Value, group: &str, key: &str) -> &'a str {
    palette[group][key].as_str().unwrap_or("#000000")
}

fn app_palette_group(group: &str, enabled: bool) -> &str {
    if enabled {
        "dark"
    } else {
        group
    }
}

fn write_consumers(tx: &mut FileTransaction, document: &Value) -> Result {
    let mode = document["mode"].as_str().unwrap_or("dark");
    let group = if mode == "light" { "light" } else { "dark" };
    let accent = token(document, group, "primary");
    let accent_soft = token(document, group, "primaryContainer");
    let bg = token(document, group, "surface");
    let surface = token(document, group, "surfaceContainer");
    let fg = token(document, group, "onSurface");
    let border_dark = token(document, group, "outline");

    let lua = format!(
        "-- Minimal generated palette — rewritten by minimal-native on every wallpaper change\n\
         return {{\n\
             accent        = \"0xff{}\",\n\
             accent_subtle = \"0xff{}\",\n\
             border_dark   = \"0xff{}\",\n\
             bg            = \"0xf0{}\",\n\
             fg            = \"0xff{}\",\n\
             surface       = \"0xff{}\",\n\
         }}\n",
        &accent[1..],
        &accent_soft[1..],
        &border_dark[1..],
        &bg[1..],
        &fg[1..],
        &surface[1..]
    );
    tx.stage(
        &xdg("XDG_CONFIG_HOME", ".config").join("hypr/colors.lua"),
        lua,
    )?;

    // Application dark preference is independent of the Minimal shell mode.
    // Disabling the integration restores the previous shared-mode behavior.
    let app_group = app_palette_group(group, !state().join("app-theme/disabled").is_file());
    let app_accent = token(document, app_group, "primary");
    let app_accent_soft = token(document, app_group, "primaryContainer");
    let app_bg = token(document, app_group, "surface");
    let app_surface = token(document, app_group, "surfaceContainer");
    let app_fg = token(document, app_group, "onSurface");
    let app_outline = token(document, app_group, "outlineVariant");

    let foot = format!(
        "[colors-dark]\n\
         foreground={}\n\
         background={}\n\
         selection-background={}\n\
         selection-foreground={}\n\
         regular0={}\n\
         regular1=ff6b81\n\
         regular2=5fd38d\n\
         regular3=f5c86b\n\
         regular4={}\n\
         regular5={}\n\
         regular6=7fd6e8\n\
         regular7={}\n\
         bright0={}\n\
         bright1=ff8fa3\n\
         bright2=8ee9b0\n\
         bright3=ffd98a\n\
         bright4={}\n\
         bright5={}\n\
         bright6=a8e8f2\n\
         bright7={}\n",
        &app_fg[1..],
        &app_bg[1..],
        &app_accent[1..],
        &app_bg[1..],
        &app_bg[1..],
        &app_accent[1..],
        &app_accent_soft[1..],
        &app_fg[1..],
        &app_outline[1..],
        &app_accent[1..],
        &app_accent_soft[1..],
        &app_fg[1..]
    );
    tx.stage(
        &xdg("XDG_CONFIG_HOME", ".config").join("foot/colors.ini"),
        foot,
    )?;

    let rasi = format!(
        "/** Minimal generated palette tokens **/\n\
         * {{\n\
             main-bg:   {}e6;\n\
             main-bg-unblurred: {}f7;\n\
             main-fg:   {};\n\
             main-br:   {}cc;\n\
             main-ex:   {}b3;\n\
             select-bg: {};\n\
             select-fg: {};\n\
             launcher-bg:   linear-gradient(135deg, {}, {});\n\
             launcher-rail: linear-gradient(180deg, {}, {});\n\
         }}\n",
        app_bg,
        app_bg,
        app_fg,
        app_accent,
        app_surface,
        app_accent,
        app_bg,
        app_surface,
        app_bg,
        app_surface,
        app_bg
    );
    tx.stage(&cache().join("theme-override.rasi"), rasi)?;

    splice_hyprlock(tx, document)?;
    Ok(())
}

/// Writes the shared palette component consumed by the SDDM greeter. Keeping
/// this in /var/lib/minimal means both hyprlock (via hyprlock.conf) and SDDM
/// follow the same generated tokens after every wallpaper change.
fn write_sddm_palette(tx: &mut FileTransaction, document: &Value) -> Result {
    let shared = shared();
    if !shared.is_dir() {
        return Ok(());
    }

    let mode = document["mode"].as_str().unwrap_or("dark");
    let group = if mode == "light" { "light" } else { "dark" };
    let qml = format!(
        "import QtQml\n\n\
         QtObject {{\n\
             readonly property color accent: \"{}\"\n\
             readonly property color surface: \"{}\"\n\
             readonly property color onSurface: \"{}\"\n\
             readonly property color onSurfaceVariant: \"{}\"\n\
             readonly property color error: \"{}\"\n\
             readonly property color outlineVariant: \"{}\"\n\
         }}\n",
        token(document, group, "primary"),
        token(document, group, "surfaceContainerHigh"),
        token(document, group, "onSurface"),
        token(document, group, "onSurfaceVariant"),
        token(document, group, "error"),
        token(document, group, "outlineVariant"),
    );
    let path = shared.join("palette.qml");
    if fs::read_to_string(&path).is_ok_and(|existing| existing == qml) {
        return Ok(());
    }
    tx.stage(&path, qml)
}

/// Splices the generated palette into the managed block of hyprlock.conf so
/// the lock screen follows the rice. Only rewrites when the marker lines are
/// present ("manage-theme-integration.sh hyprlock enable" owns the block);
/// an unmanaged or absent config is left untouched.
fn splice_hyprlock(tx: &mut FileTransaction, document: &Value) -> Result {
    const BEGIN: &str = "# >>> MINIMAL PALETTE";
    const END: &str = "# <<< MINIMAL PALETTE";
    let conf_path = xdg("XDG_CONFIG_HOME", ".config").join("hypr/hyprlock.conf");
    let conf = match fs::read_to_string(&conf_path) {
        Ok(text) => text,
        Err(_) => return Ok(()),
    };
    if !conf.contains(BEGIN) || !conf.contains(END) {
        return Ok(());
    }
    let mode = document["mode"].as_str().unwrap_or("dark");
    let group = if mode == "light" { "light" } else { "dark" };
    let rgb = |key: &str| hex_to_rgb_str(token(document, group, key));
    let block = format!(
        "{BEGIN}\n\
         $accent   = rgb({})\n\
         $base     = rgb({})\n\
         $surface  = rgba({}, 0.75)\n\
         $border   = rgba({}, 0.35)\n\
         $text     = rgb({})\n\
         $muted    = rgb({})\n\
         $critical = rgb({})\n\
         $popup    = rgba({}, 0.92)\n\
         {END}\n",
        rgb("primary"),
        rgb("surface"),
        rgb("surfaceContainer"),
        rgb("outlineVariant"),
        rgb("onSurface"),
        rgb("onSurfaceVariant"),
        rgb("error"),
        rgb("surfaceContainerHigh"),
    );
    let mut updated = String::with_capacity(conf.len() + block.len());
    let mut inside = false;
    for line in conf.lines() {
        if line.contains(BEGIN) {
            updated.push_str(&block);
            inside = true;
            continue;
        }
        if line.contains(END) {
            inside = false;
            continue;
        }
        if !inside {
            updated.push_str(line);
            updated.push('\n');
        }
    }
    tx.stage(&conf_path, updated)
}

/// "#a899e6" -> "168, 153, 230" (hyprlock's rgb()/rgba() want decimal)
fn hex_to_rgb_str(hex: &str) -> String {
    let digits = hex.strip_prefix('#').unwrap_or(hex);
    if digits.len() != 6 {
        return "0, 0, 0".into();
    }
    let (r, rest) = digits.split_at(2);
    let (g, b) = rest.split_at(2);
    format!(
        "{}, {}, {}",
        u8::from_str_radix(r, 16).unwrap_or(0),
        u8::from_str_radix(g, 16).unwrap_or(0),
        u8::from_str_radix(b, 16).unwrap_or(0)
    )
}

/// Applies the palette for a wallpaper, honouring an explicit colour seed from
/// settings when the user picked "custom colour". `seed` is the wallpaper's
/// own seed, computed from the image the caller already decoded, so the
/// wallpaper is not decoded a second time.
pub fn from_seed(seed: String) -> Result<Value> {
    configured_palette(seed, true)
}

/// Regenerates from the wallpaper itself, ignoring a stored custom colour. Used
/// when the user explicitly switches the theme source back to the wallpaper.
pub fn regenerate_wallpaper(tx: &mut FileTransaction, path: &Path) -> Result<Value> {
    let document = configured_palette(extract_seed(path), false)?;
    stage_palette(tx, &document)?;
    Ok(document)
}

fn configured_palette(mut seed: String, honor_color: bool) -> Result<Value> {
    let settings = xdg("XDG_CONFIG_HOME", ".config").join("minimal/settings.json");
    let mut scheme = "scheme-content".to_string();
    if let Ok(raw) = fs::read_to_string(settings) {
        if let Ok(value) = serde_json::from_str::<Value>(&raw) {
            let appearance = &value["appearance"];
            if honor_color && appearance["themeSourceMode"].as_str() == Some("color") {
                if let Some(color) = appearance["themeSourceColor"].as_str() {
                    if parse_hex(color).is_some() {
                        seed = color.to_string();
                    }
                }
            }
            if let Some(name) = value["wallpaper"]["scheme"].as_str() {
                scheme = name.to_string();
            }
        }
    }
    let mode = preferred_mode();
    palette_document(&seed, &scheme, &mode)
}
#[cfg(test)]
mod parse_hex_tests {
    use super::parse_hex;

    #[test]
    fn non_ascii_and_short_input_never_panic() {
        // Six bytes, but byte 2 splits a multi-byte character. Must not abort.
        assert_eq!(parse_hex("#aécde"), None);
        assert_eq!(parse_hex("ééé"), None);
        assert_eq!(parse_hex("#11223"), None);
        assert_eq!(parse_hex("#GGHHII"), None);
        assert_eq!(parse_hex("#aabbcc"), Some((0xaa, 0xbb, 0xcc)));
    }
}

#[cfg(test)]
mod app_dark_tests {
    use super::app_palette_group;

    #[test]
    fn apps_stay_dark_independently_of_shell_mode() {
        assert_eq!(app_palette_group("light", true), "dark");
        assert_eq!(app_palette_group("dark", true), "dark");
        assert_eq!(app_palette_group("light", false), "light");
    }
}

#[cfg(test)]
mod contrast_tests {
    use super::{contrast_ratio, palette_for};

    /// Every generated scheme must keep body text legible on the surfaces it
    /// is drawn on. A bright wallpaper seed previously produced a pale accent
    /// with white ink on it; the readable foregrounds fix that.
    #[test]
    fn generated_palettes_meet_wcag_aa_for_text() {
        let schemes = [
            "scheme-vibrant",
            "scheme-content",
            "scheme-expressive",
            "scheme-fidelity",
            "scheme-fruit-salad",
            "scheme-neutral",
            "scheme-monochrome",
            "scheme-rainbow",
            "scheme-tonal-spot",
        ];
        let seeds = [
            (255, 255, 255),
            (0, 0, 0),
            (255, 0, 0),
            (0, 255, 0),
            (0, 0, 255),
            (255, 255, 0),
            (0, 255, 255),
            (255, 0, 255),
            (232, 182, 76),
            (76, 182, 232),
            (120, 120, 120),
            (18, 18, 22),
        ];
        let pairs = [
            ("onPrimary", "primary", 4.5),
            ("onPrimaryContainer", "primaryContainer", 4.5),
            ("onSurface", "surface", 4.5),
            ("onSurface", "surfaceContainer", 4.5),
            ("onSurfaceVariant", "surfaceContainerHigh", 4.5),
        ];
        for scheme in schemes {
            for seed in seeds {
                for light in [true, false] {
                    let palette = palette_for(seed, scheme, light);
                    for (fg, bg, need) in pairs {
                        let a = palette[fg].as_str().unwrap();
                        let b = palette[bg].as_str().unwrap();
                        let ratio = contrast_ratio(a, b).unwrap();
                        assert!(
                            ratio >= need,
                            "{scheme} {seed:?} light={light}: {fg} on {bg} is {ratio:.2}, need {need}"
                        );
                    }
                }
            }
        }
    }
}
