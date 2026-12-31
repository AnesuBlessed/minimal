//! Resize a borrowed rectangle without a second crop or a full floating-point
//! image. A 3840-pixel source scaled to 1080 rows otherwise needs about 63 MiB
//! for the vertical pass alone. Keep one row hot for the horizontal pass.

use image::{imageops::FilterType, DynamicImage};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CropRect {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}

impl CropRect {
    pub fn full(image: &DynamicImage) -> Self {
        Self {
            x: 0,
            y: 0,
            width: image.width(),
            height: image.height(),
        }
    }
}

struct TapRange {
    first: usize,
    weights: Vec<f32>,
}

/// Round a channel and saturate it to a byte without three roundf calls
/// per RGB pixel. The greatest float below 0.5 would round up to 1.0 on
/// addition, so check the first half-step before adding the bias.
#[inline]
pub fn round_channel(value: f32) -> u8 {
    if value < 0.5 {
        0
    } else {
        (value + 0.5) as u8
    }
}

fn sinc(x: f32) -> f32 {
    if x == 0.0 {
        return 1.0;
    }
    let angle = x * std::f32::consts::PI;
    angle.sin() / angle
}

// Sample at pixel centres. Stretch the window for minification and
// renormalize clipped taps at the edges of the viewport.
fn axis(input: u32, output: u32, filter: FilterType) -> impl Iterator<Item = TapRange> {
    let ratio = input as f32 / output as f32;
    let scale = ratio.max(1.0);
    let triangle = filter == FilterType::Triangle;
    let radius = if triangle { scale } else { 3.0 * scale };
    (0..output).map(move |i| {
        let centre = (i as f32 + 0.5) * ratio;
        let first = ((centre - radius).floor() as usize).min(input as usize - 1);
        let end = ((centre + radius).ceil() as usize).clamp(first + 1, input as usize);
        let mut weights: Vec<f32> = (first..end)
            .map(|p| {
                let offset = (p as f32 - (centre - 0.5)) / scale;
                if triangle {
                    (1.0 - offset.abs()).max(0.0)
                } else if offset.abs() < 3.0 {
                    sinc(offset) * sinc(offset / 3.0)
                } else {
                    0.0
                }
            })
            .collect();
        let sum: f32 = weights.iter().sum();
        for weight in &mut weights {
            *weight /= sum;
        }
        TapRange { first, weights }
    })
}

// When a screen-sized crop needs more than a 2:1 reduction, first average
// blocks into a double-size thumbnail. Keep just the lines the Lanczos pass
// can revisit. At exactly 2:1 its window spans at most twelve source lines.
struct Thumbnail<const C: usize> {
    columns: Vec<std::ops::Range<usize>>,
    y_scale: f32,
    height: usize,
    sums: Vec<[u32; C]>,
    lines: [(usize, Vec<[u8; C]>); 12],
}

fn block(i: usize, scale: f32, end: usize) -> std::ops::Range<usize> {
    let start = i as f32 * scale;
    (start.ceil() as usize).min(end - 1)..((start + scale).ceil() as usize).min(end)
}

impl<const C: usize> Thumbnail<C> {
    fn new(crop: CropRect, width: u32, height: u32) -> Self {
        let scale = crop.width as f32 / width as f32;
        Self {
            columns: (0..width as usize)
                .map(|x| block(x, scale, crop.width as usize))
                .collect(),
            y_scale: crop.height as f32 / height as f32,
            height: crop.height as usize,
            sums: vec![[0; C]; crop.width as usize],
            lines: std::array::from_fn(|_| (usize::MAX, vec![[0; C]; width as usize])),
        }
    }

    fn row<'a>(&mut self, y: usize, source: impl Fn(usize) -> &'a [u8]) -> &[u8] {
        let slot = y % self.lines.len();
        let (index, line) = &mut self.lines[slot];
        if *index != y {
            let rows = block(y, self.y_scale, self.height);
            self.sums.fill([0; C]);
            for r in rows.clone() {
                for (sum, &byte) in self.sums.as_flattened_mut().iter_mut().zip(source(r)) {
                    *sum += u32::from(byte);
                }
            }
            for (pixel, columns) in line.iter_mut().zip(&self.columns) {
                let count = (rows.len() * columns.len()) as u64;
                let mut sum = [count / 2; C];
                for value in &self.sums[columns.clone()] {
                    for channel in 0..C {
                        sum[channel] += u64::from(value[channel]);
                    }
                }
                *pixel = match count {
                    1 => sum.map(|n| n as u8),
                    2 => sum.map(|n| (n / 2) as u8),
                    4 => sum.map(|n| (n / 4) as u8),
                    _ => sum.map(|n| (n / count) as u8),
                };
            }
            *index = y;
        }
        line.as_flattened()
    }
}

fn rows<const CHANNELS: usize>(
    source: &[u8],
    stride: usize,
    crop: CropRect,
    size: (u32, u32),
    filter: FilterType,
    reduce: bool,
    output: &mut [u8],
) {
    let raw = |y| {
        let start = (crop.y as usize + y) * stride + crop.x as usize * CHANNELS;
        &source[start..start + crop.width as usize * CHANNELS]
    };
    let (width, height) = if reduce {
        (size.0 * 2, size.1 * 2)
    } else {
        (crop.width, crop.height)
    };
    let mut thumbnail = reduce.then(|| Thumbnail::<CHANNELS>::new(crop, width, height));
    let columns: Vec<_> = axis(width, size.0, filter).collect();
    let mut row = vec![[0.0f32; CHANNELS]; width as usize];
    let pitch = size.0 as usize * CHANNELS;
    for (pixels, vertical) in output
        .chunks_exact_mut(pitch)
        .zip(axis(height, size.1, filter))
    {
        row.fill([0.0; CHANNELS]);
        for (i, &weight) in vertical.weights.iter().enumerate() {
            let y = vertical.first + i;
            let input = match &mut thumbnail {
                Some(small) => small.row(y, raw),
                None => raw(y),
            };
            for (sum, &byte) in row.as_flattened_mut().iter_mut().zip(input) {
                *sum += f32::from(byte) * weight;
            }
        }
        let (pixels, _) = pixels.as_chunks_mut::<CHANNELS>();
        for (pixel, column) in pixels.iter_mut().zip(&columns) {
            let mut sample = [0.0; CHANNELS];
            for (value, &weight) in row[column.first..].iter().zip(&column.weights) {
                for channel in 0..CHANNELS {
                    sample[channel] += value[channel] * weight;
                }
            }
            *pixel = sample.map(round_channel);
        }
    }
}

pub fn resize(
    image: &DynamicImage,
    crop: CropRect,
    size: (u32, u32),
    filter: FilterType,
) -> DynamicImage {
    resize_inner(image, crop, size, filter, false)
}

/// The screen crop alone uses the 2x thumbnail before the final filter.
/// The avatar and palette need the direct filter even at large reductions.
pub fn viewport(image: &DynamicImage, crop: CropRect, size: (u32, u32)) -> DynamicImage {
    let reduce = crop.width > size.0.saturating_mul(2) && crop.height > size.1.saturating_mul(2);
    resize_inner(image, crop, size, FilterType::Lanczos3, reduce)
}

fn resize_inner(
    image: &DynamicImage,
    crop: CropRect,
    size: (u32, u32),
    filter: FilterType,
    reduce: bool,
) -> DynamicImage {
    let CropRect {
        x,
        y,
        width,
        height,
    } = crop;
    if size == (width, height) {
        return image.crop_imm(x, y, width, height);
    }
    if !matches!(filter, FilterType::Lanczos3 | FilterType::Triangle)
        || !matches!(
            image,
            DynamicImage::ImageLuma8(_)
                | DynamicImage::ImageLumaA8(_)
                | DynamicImage::ImageRgb8(_)
                | DynamicImage::ImageRgba8(_)
        )
        || size.0 == 0
        || size.1 == 0
        || width == 0
        || height == 0
    {
        let cropped;
        let source = if crop == CropRect::full(image) {
            image
        } else {
            cropped = image.crop_imm(x, y, width, height);
            &cropped
        };
        if reduce {
            return source
                .thumbnail_exact(size.0 * 2, size.1 * 2)
                .resize_exact(size.0, size.1, filter);
        }
        return source.resize_exact(size.0, size.1, filter);
    }
    let mut out = DynamicImage::new(size.0, size.1, image.color());
    out.set_color_space(image.color_space())
        .expect("same pixel format");
    let stride = image.width() as usize * image.color().bytes_per_pixel() as usize;
    match &mut out {
        DynamicImage::ImageLuma8(bytes) => {
            rows::<1>(image.as_bytes(), stride, crop, size, filter, reduce, bytes)
        }
        DynamicImage::ImageLumaA8(bytes) => {
            rows::<2>(image.as_bytes(), stride, crop, size, filter, reduce, bytes)
        }
        DynamicImage::ImageRgb8(bytes) => {
            rows::<3>(image.as_bytes(), stride, crop, size, filter, reduce, bytes)
        }
        DynamicImage::ImageRgba8(bytes) => {
            rows::<4>(image.as_bytes(), stride, crop, size, filter, reduce, bytes)
        }
        _ => unreachable!(),
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn byte_rounding_matches_both_sides_of_every_half_step() {
        for n in -1..=256 {
            let half = n as f32 + 0.5;
            for v in [half.next_down(), half, half.next_up()] {
                assert_eq!(round_channel(v), v.round() as u8, "{v:?}");
            }
        }
    }

    fn fixture(w: u32, h: u32) -> DynamicImage {
        let mut noise = 12345_u32;
        DynamicImage::ImageRgba8(image::RgbaImage::from_fn(w, h, |_, _| {
            noise = noise.wrapping_mul(1664525).wrapping_add(1013904223);
            image::Rgba(noise.to_le_bytes())
        }))
    }

    #[test]
    fn matches_the_full_frame_pixel_for_pixel() {
        for (width, height, target) in [
            (1, 1, (8, 3)),
            (1, 59, (8, 27)),
            (47, 1, (15, 11)),
            (15, 43, (15, 43)),
            (19, 61, (19, 37)),
            (71, 17, (28, 17)),
            (59, 43, (16, 9)),
            (35, 13, (150, 47)),
            (256, 256, (128, 128)),
            (327, 519, (256, 256)),
            (1366, 768, (48, 48)),
        ] {
            let full = fixture(width + 7, height + 5);
            let crop = CropRect {
                x: 2,
                y: 3,
                width,
                height,
            };
            for image in [
                DynamicImage::ImageLuma8(full.to_luma8()),
                DynamicImage::ImageLumaA8(full.to_luma_alpha8()),
                DynamicImage::ImageRgb8(full.to_rgb8()),
                full,
            ] {
                for filter in [FilterType::Lanczos3, FilterType::Triangle] {
                    let expected = image
                        .crop_imm(2, 3, width, height)
                        .resize_exact(target.0, target.1, filter);
                    let actual = resize(&image, crop, target, filter);
                    assert_eq!(actual.color_space(), expected.color_space());
                    assert_eq!(actual.color(), expected.color());
                    assert_eq!(actual.width(), target.0);
                    assert_eq!(actual.height(), target.1);
                    let diff = actual
                        .as_bytes()
                        .iter()
                        .zip(expected.as_bytes())
                        .position(|(a, b)| a != b);
                    assert_eq!(
                        diff,
                        None,
                        "{width}x{height} to {target:?}, {:?} {filter:?}",
                        actual.color()
                    );
                }
            }
        }
    }

    #[test]
    fn streamed_thumbnail_preserves_block_rounding_and_cropped_edges() {
        for (width, height, tw, th) in [
            (3, 3, 1, 1),
            (195, 129, 97, 64),
            (154, 200, 57, 74),
            (625, 351, 99, 56),
            (512, 511, 3, 2),
        ] {
            let full = fixture(width + 7, height + 5);
            let crop = CropRect {
                x: 4,
                y: 1,
                width,
                height,
            };
            for image in [
                DynamicImage::ImageLuma8(full.to_luma8()),
                DynamicImage::ImageLumaA8(full.to_luma_alpha8()),
                DynamicImage::ImageRgb8(full.to_rgb8()),
                DynamicImage::ImageRgba16(full.to_rgba16()),
                full,
            ] {
                let expected = image
                    .crop_imm(4, 1, width, height)
                    .thumbnail_exact(tw * 2, th * 2)
                    .resize_exact(tw, th, FilterType::Lanczos3);
                let actual = viewport(&image, crop, (tw, th));
                assert_eq!(actual.color_space(), expected.color_space());
                assert_eq!(actual.color(), expected.color());
                assert_eq!(actual.width(), tw);
                assert_eq!(actual.height(), th);
                assert!(
                    actual.as_bytes() == expected.as_bytes(),
                    "{width}x{height} to {tw}x{th}, {:?}",
                    actual.color()
                );
            }
        }
    }

    #[test]
    fn retains_precision_for_other_source_formats() {
        let img = DynamicImage::ImageRgb16(fixture(29, 59).to_rgb16());
        for filter in [FilterType::Lanczos3, FilterType::Triangle] {
            assert_eq!(
                resize(&img, CropRect::full(&img), (18, 19), filter),
                img.resize_exact(18, 19, filter)
            );
            let crop = CropRect {
                x: 3,
                y: 17,
                width: 23,
                height: 23,
            };
            assert_eq!(
                resize(&img, crop, (18, 19), filter),
                img.crop_imm(3, 17, 23, 23).resize_exact(18, 19, filter)
            );
        }
    }
}
