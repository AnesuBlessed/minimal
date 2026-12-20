//! A single lock.sh child tracks the pointer without repeatedly spawning
//! hyprctl, pgrep, jq and sleep. Only the hovered button number is published.
//! The caption is cosmetic and has no role in handling clicks or unlocking.
use crate::config::{atomic_runtime, Result};
use serde_json::Value;
use std::{
    env,
    io::{Read, Write},
    os::unix::net::UnixStream,
    path::{Path, PathBuf},
    thread,
    time::{Duration, Instant},
};

fn query(socket: &Path, request: &[u8]) -> Option<Value> {
    let mut stream = UnixStream::connect(socket).ok()?;
    let timeout = Some(Duration::from_millis(180));
    stream.set_read_timeout(timeout).ok()?;
    stream.set_write_timeout(timeout).ok()?;
    stream.write_all(request).ok()?;
    let mut reply = Vec::new();
    stream.take(256 * 1024).read_to_end(&mut reply).ok()?;
    serde_json::from_slice(&reply).ok()
}

#[derive(Debug)]
struct Output {
    left: i64,
    top: i64,
    right: i64,
    bottom: i64,
}

impl Output {
    fn parse(m: &Value) -> Option<Self> {
        let left = m["x"].as_i64()?;
        let top = m["y"].as_i64()?;
        let scale = m["scale"].as_f64().unwrap_or(1.0);
        if !(0.25..=8.0).contains(&scale) {
            return None;
        }
        let mut w = m["width"].as_u64()?;
        let mut h = m["height"].as_u64()?;
        if m["transform"].as_u64().unwrap_or(0) % 2 == 1 {
            std::mem::swap(&mut w, &mut h);
        }
        Some(Self {
            left,
            top,
            right: left.checked_add((w as f64 / scale) as i64)?,
            bottom: top.checked_add((h as f64 / scale) as i64)?,
        })
    }

    // Keep the rounded hitboxes in sync with lock-hover.sh state and the
    // transparent click targets in hypr/hyprlock.conf.
    fn cell(&self, x: i64, y: i64, scale: f64) -> Option<u8> {
        if !(self.left..self.right).contains(&x) || !(self.top..self.bottom).contains(&y) {
            return None;
        }
        let px = |n: f64| (n * scale).round() as i64;
        let dx = self.right.saturating_sub(x);
        let dy = self.bottom.saturating_sub(y);
        if (px(40.)..=px(98.)).contains(&dy) {
            for i in 1..=4 {
                let left = 320. - f64::from(i) * 56.;
                if dx <= px(left) && dx > px(left - 56.) {
                    return Some(i);
                }
            }
        }
        Some(0)
    }
}

fn cursor(socket: &Path) -> Option<(i64, i64)> {
    let pos = query(socket, b"j/cursorpos")?;
    Some((pos["x"].as_i64()?, pos["y"].as_i64()?))
}

fn delay(rest: u32) -> Duration {
    Duration::from_millis(match rest {
        0..=7 => 200,
        8..=59 => 400,
        _ => 750,
    })
}

extern "C" {
    fn getppid() -> i32;
}

pub fn watch() -> Result {
    let run = PathBuf::from(env::var("XDG_RUNTIME_DIR")?);
    let socket = run
        .join("hypr")
        .join(env::var("HYPRLAND_INSTANCE_SIGNATURE")?)
        .join(".socket.sock");
    let state = run.join("minimal-lock-hover");
    let scale = env::var("MINIMAL_LOCK_LAYOUT_SCALE")
        .ok()
        .and_then(|v| v.parse::<f64>().ok())
        .filter(|v| (0.25..=1.).contains(v))
        .unwrap_or(1.);
    // lock.sh stops its child on unlock. If the wrapper itself dies, exit
    // without querying the process table or signalling the locker.
    // SAFETY: getppid has no arguments or preconditions.
    let parent = || unsafe { getppid() };
    let owner = parent();
    let mut screens = Vec::new();
    let mut refresh = Instant::now();
    let mut previous = None;
    let mut published = None;
    let mut rest: u32 = 0;
    while owner > 1 && parent() == owner {
        let pos = cursor(&socket);
        rest = if pos == previous {
            rest.saturating_add(1)
        } else {
            0
        };
        previous = pos;
        // Re-evaluate after a hotplug, rotation or scale change, even if
        // the pointer stays still. Avoid parsing monitor JSON on every tick.
        if pos.is_some() && Instant::now() >= refresh {
            if let Some(Value::Array(monitors)) = query(&socket, b"j/monitors") {
                screens = monitors.iter().filter_map(Output::parse).collect();
            }
            refresh = Instant::now() + Duration::from_secs(if screens.is_empty() { 1 } else { 10 });
        }
        let cell = pos
            .and_then(|(x, y)| screens.iter().find_map(|m| m.cell(x, y, scale)))
            .unwrap_or(0);
        if published != Some(cell) {
            atomic_runtime(&state, [b'0' + cell, b'\n'])?;
            published = Some(cell);
        }
        thread::sleep(delay(rest));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn hitboxes_match_the_four_power_buttons() {
        let m = Output::parse(&json!({"x":0, "y":0, "width":1280, "height":720})).unwrap();
        for (x, expected) in [
            (1015, 0),
            (1016, 1),
            (1072, 2),
            (1128, 3),
            (1184, 4),
            (1239, 4),
            (1240, 0),
        ] {
            assert_eq!(m.cell(x, 650, 1.), Some(expected));
        }
        assert_eq!(m.cell(1214, 500, 1.), Some(0));
        assert_eq!(m.cell(1214, 680, 1.), Some(4));
        assert_eq!(m.cell(1214, 681, 1.), Some(0));
        assert_eq!(m.cell(1280, 650, 1.), None);
    }

    #[test]
    fn rotation_monitor_and_layout_scales_are_independent() {
        let m = Output::parse(
            &json!({"x":-720,"y":0,"width":1920,"height":1080,"transform":1,"scale":1.5}),
        )
        .unwrap();
        assert_eq!(m.cell(-66, 1210, 1.), Some(4));
        let m = Output::parse(&json!({"x":0,"y":0,"width":816,"height":480})).unwrap();
        assert_eq!(m.cell(765, 440, 0.769), Some(4));
        assert!(Output::parse(&json!({"x":0,"y":0,"width":1,"height":1,"scale":0})).is_none());
    }

    #[test]
    fn polling_backs_off_at_rest_and_resumes_on_motion() {
        assert!(delay(0) < delay(8));
        assert!(delay(8) < delay(60));
        assert!(delay(u32::MAX) < Duration::from_secs(1));
    }
}
