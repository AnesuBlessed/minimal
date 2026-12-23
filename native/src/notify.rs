//! Display-only notification engine.
//!
//! Quickshell still owns the freedesktop D-Bus NotificationServer and the
//! history. This module owns the transient island *presentation*: a bounded,
//! spring-animated stack, hover freezing and timeout expiry. It is fed by the
//! QML bridge, writes an atomic JSON snapshot, and is driven from QML by the
//! small C client in `native/minimal-notifyctl.c`.

use crate::config::{atomic_runtime, cache, error, Result};
use serde_json::{json, Value};
use std::{
    collections::{HashMap, HashSet},
    env, fs,
    io::{self, ErrorKind, Read, Write},
    os::{
        fd::AsRawFd,
        unix::{
            fs::{DirBuilderExt, MetadataExt, OpenOptionsExt, PermissionsExt},
            net::UnixListener,
            net::UnixStream,
        },
    },
    path::{Path, PathBuf},
    sync::mpsc,
    thread,
    time::{Duration, Instant},
};

const MAX_VISIBLE: usize = 3;
const TICK_MS: u64 = 8;
const IDLE_TICK_MS: u64 = 100;
const PARENT_CHECK: Duration = Duration::from_secs(1);
const SNAPSHOT_MS: u64 = 32;
const DROP_IN_MS: f64 = 650.0;
const DROP_OUT_MS: f64 = 400.0;
/// A card that waited in the queue and has less than this left (or half its
/// timeout, if shorter) goes straight to history instead of dropping in for
/// a moment and leaving again.
const LATE_ENTRY_MS: f64 = 1500.0;
/// Card movement below this many pixels (or pixels per second) is invisible.
const SETTLED_PX: f64 = 0.01;
/// Steady countdown snapshots keep the card ring on the engine's clock.
const COUNTDOWN_PUBLISH_MS: u64 = 250;
const REDUCED_COUNTDOWN_PUBLISH_MS: u64 = 1000;
/// open(2) flag: refuse to follow a symlink. The same value on every Linux
/// architecture (x86, arm, riscv all share asm-generic's O_NOFOLLOW).
const O_NOFOLLOW: i32 = 0o400000;
/// flock(2) operations (asm-generic/fcntl.h).
const LOCK_EX: i32 = 2;
const LOCK_NB: i32 = 4;
const LOCK_UN: i32 = 8;

fn runtime_minimal_dir() -> PathBuf {
    env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(|dir| PathBuf::from(dir).join("minimal"))
        .unwrap_or_else(|| cache().join("notify-runtime"))
}

// The socket and snapshots contain private notification text. Reject a
// pre-existing symlink or another user's directory before touching its mode.
fn ensure_private_dir(dir: &Path) -> Result {
    let mut builder = fs::DirBuilder::new();
    builder.recursive(true).mode(0o700);
    builder.create(dir)?;
    let metadata = fs::symlink_metadata(dir)?;
    extern "C" {
        fn geteuid() -> u32;
    }
    let uid = unsafe { geteuid() };
    if !metadata.file_type().is_dir() || metadata.uid() != uid {
        return Err(error(format!(
            "Notification directory is not owned by this user: {}",
            dir.display()
        )));
    }
    fs::set_permissions(dir, fs::Permissions::from_mode(0o700))?;
    Ok(())
}

fn socket_path() -> PathBuf {
    runtime_minimal_dir().join("notify.sock")
}

fn state_path() -> PathBuf {
    runtime_minimal_dir().join("notify-state.json")
}

#[derive(Clone)]
struct SpringPart {
    value: f64,
    target: f64,
    velocity: f64,
}

/// Additive damped spring. A new target adds a part instead of restarting the
/// existing ones, so velocity survives an interrupted animation (drip rule).
#[derive(Clone)]
struct Spring {
    parts: Vec<SpringPart>,
    stiffness: f64,
    damping: f64,
}

impl Spring {
    fn new(value: f64, stiffness: f64, damping: f64) -> Self {
        Self {
            parts: vec![SpringPart {
                value,
                target: value,
                velocity: 0.0,
            }],
            stiffness,
            damping,
        }
    }

    fn value(&self) -> f64 {
        self.parts.iter().map(|part| part.value).sum()
    }

    fn retarget(&mut self, target: f64) {
        for part in &mut self.parts {
            part.target = 0.0;
        }
        self.parts.push(SpringPart {
            value: 0.0,
            target,
            velocity: 0.0,
        });
    }

    fn step(&mut self, dt: f64) {
        for part in &mut self.parts {
            let accel = -self.stiffness * (part.value - part.target) - self.damping * part.velocity;
            part.velocity += accel * dt;
            part.value += part.velocity * dt;
        }
        self.parts.retain(|part| {
            (part.target - part.value).abs() > 0.0005
                || part.velocity.abs() > 0.0005
                || part.target.abs() > 0.0005
        });
    }

    /// At rest to well under a pixel: nothing visible would change.
    fn settled(&self) -> bool {
        self.parts.iter().all(|part| {
            (part.target - part.value).abs() <= SETTLED_PX && part.velocity.abs() <= SETTLED_PX
        })
    }
}

#[derive(Clone)]
struct Card {
    key: String,
    id: u64,
    timestamp: i64,
    app: String,
    title: String,
    body: String,
    icon: String,
    image: String,
    critical: bool,
    action_labels: Vec<String>,
    width: f64,
    height: f64,
    gap: f64,
    timeout_ms: u64,
    // Time spent on screen while not frozen. Wall-clock age is wrong: hovering
    // sets `frozen`, and if age were wall clock the card would expire the
    // instant the pointer left, no matter how long the user held it.
    age_ms: f64,
    reduced_motion: bool,
    entrance_ms: f64,
    exit_ms: Option<f64>,
    finish_reason: &'static str,
    y: Spring,
    target_y: f64,
}

fn json_string(value: &Value, key: &str) -> String {
    value
        .get(key)
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string()
}

fn json_number(value: &Value, key: &str, fallback: f64) -> f64 {
    value.get(key).and_then(Value::as_f64).unwrap_or(fallback)
}

fn card_from_value(value: &Value) -> Card {
    let id = value.get("id").and_then(Value::as_u64).unwrap_or(0);
    let timestamp = value.get("timestamp").and_then(Value::as_i64).unwrap_or(0);
    let key = {
        let supplied = json_string(value, "key");
        if supplied.is_empty() {
            format!("{id}:{timestamp}")
        } else {
            supplied
        }
    };

    Card {
        key,
        id,
        timestamp,
        app: json_string(value, "app"),
        title: json_string(value, "title"),
        body: json_string(value, "body"),
        icon: json_string(value, "icon"),
        image: json_string(value, "image"),
        critical: value
            .get("critical")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        action_labels: value
            .get("actionLabels")
            .and_then(Value::as_array)
            .map(|values| {
                values
                    .iter()
                    .filter_map(Value::as_str)
                    .filter(|label| !label.is_empty())
                    .take(3)
                    .map(|label| label.to_string())
                    .collect()
            })
            .unwrap_or_else(|| {
                let single = json_string(value, "actionLabel");
                if single.is_empty() {
                    Vec::new()
                } else {
                    vec![single]
                }
            }),
        width: json_number(value, "width", 720.0),
        height: json_number(value, "height", 74.0),
        gap: json_number(value, "gap", 8.0),
        timeout_ms: json_number(value, "timeout", 5000.0).max(1.0) as u64,
        age_ms: 0.0,
        reduced_motion: value
            .get("reducedMotion")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        entrance_ms: 0.0,
        exit_ms: None,
        finish_reason: "expired",
        y: Spring::new(0.0, 260.0, 26.0),
        target_y: 0.0,
    }
}

impl Card {
    fn late_entry_ms(&self) -> f64 {
        LATE_ENTRY_MS.min(self.timeout_ms as f64 * 0.5)
    }

    /// Waited in the queue until too little of its lifetime is left to be
    /// worth an entrance. Critical alerts always wait for a slot.
    fn waited_too_long(&self) -> bool {
        !self.critical
            && self.age_ms > 0.0
            && self.timeout_ms as f64 - self.age_ms <= self.late_entry_ms()
    }
}

fn retarget(spring: &mut Spring, current: &mut f64, target: f64) {
    if (*current - target).abs() > 0.001 {
        spring.retarget(target);
        *current = target;
    }
}

fn is_hover_hold(source: &str) -> bool {
    source == "hover" || source.starts_with("hover:")
}

#[derive(Default)]
struct Engine {
    cards: Vec<Card>,
    revision: u64,
    session: String,
    holds: HashSet<String>,
    expired: Vec<Value>,
}

impl Engine {
    fn sync(&mut self, incoming: &[Value]) {
        let previous: HashMap<String, Card> = self
            .cards
            .drain(..)
            .map(|card| (card.key.clone(), card))
            .collect();
        let mut next = Vec::with_capacity(incoming.len());

        // Expirations remain published until the service sends a list without
        // them; file watchers may coalesce rapid snapshot writes.
        self.expired.retain(|expired| {
            incoming.iter().any(|value| {
                value.get("id") == expired.get("id")
                    && value.get("timestamp") == expired.get("timestamp")
            })
        });
        for value in incoming {
            let mut fresh = card_from_value(value);
            if self.expired.iter().any(|expired| {
                expired.get("id").and_then(Value::as_u64) == Some(fresh.id)
                    && expired.get("timestamp").and_then(Value::as_i64) == Some(fresh.timestamp)
            }) {
                continue;
            }
            if let Some(mut existing) = previous.get(&fresh.key).cloned() {
                if existing.timestamp != fresh.timestamp {
                    // A replacement stays in its slot but gets a fresh lifetime.
                    existing.timestamp = fresh.timestamp;
                    existing.age_ms = 0.0;
                    existing.exit_ms = None;
                    existing.finish_reason = "expired";
                }
                existing.app = fresh.app;
                existing.title = fresh.title;
                existing.body = fresh.body;
                existing.icon = fresh.icon;
                existing.image = fresh.image;
                existing.critical = fresh.critical;
                existing.action_labels = fresh.action_labels;
                existing.width = fresh.width;
                existing.height = fresh.height;
                existing.gap = fresh.gap;
                existing.timeout_ms = fresh.timeout_ms;
                existing.reduced_motion = fresh.reduced_motion;
                next.push(existing);
            } else {
                let slot = next.len() as f64 * (fresh.height + fresh.gap);
                fresh.y = Spring::new(slot, 260.0, 26.0);
                fresh.target_y = slot;
                next.push(fresh);
            }
        }
        self.cards = next;
    }

    /// Nothing can move: no cards, or the whole stack is frozen by the lock
    /// or a hidden surface (a hover hold still lets the cards move).
    fn resting(&self) -> bool {
        self.cards.is_empty() || self.holds.iter().any(|source| !is_hover_hold(source))
    }

    /// Something on screen is animating: a card dropping in or out, or the
    /// stack sliding. A steady countdown is not movement; the shell draws the
    /// countdown ring itself from the published `remaining` and `timeoutMs`.
    fn moving(&self) -> bool {
        self.cards.iter().enumerate().any(|(index, card)| {
            let drop_in = if card.reduced_motion { 1.0 } else { DROP_IN_MS };
            let visible_card_moving =
                index < MAX_VISIBLE && (card.entrance_ms < drop_in || card.exit_ms.is_some());
            !card.y.settled() || visible_card_moving
        })
    }

    /// Steady countdown updates match the shell's prior reduced-motion cadence.
    fn countdown_publish_interval(&self) -> Duration {
        let interval = if self
            .cards
            .iter()
            .take(MAX_VISIBLE)
            .all(|card| card.reduced_motion)
        {
            REDUCED_COUNTDOWN_PUBLISH_MS
        } else {
            COUNTDOWN_PUBLISH_MS
        };
        Duration::from_millis(interval)
    }

    /// Time until the first visible card runs out, or a waiting card goes to
    /// history, while the clock runs.
    fn next_expiry(&self) -> Option<Duration> {
        if !self.holds.is_empty() {
            return None;
        }
        self.cards
            .iter()
            .enumerate()
            .filter(|(_, card)| card.exit_ms.is_none())
            .filter_map(|(index, card)| {
                let left = card.timeout_ms as f64 - card.age_ms;
                if index < MAX_VISIBLE {
                    Some(left)
                } else if card.critical {
                    None
                } else {
                    Some(left - card.late_entry_ms())
                }
            })
            .map(|ms| ms.max(0.0))
            .min_by(f64::total_cmp)
            .map(|ms| Duration::from_secs_f64(ms / 1000.0))
    }

    /// Advance the full elapsed lifetime after a delayed wake. Substep only
    /// while a spring or drip is moving; when settled, jump to the next timer
    /// boundary instead of replaying every idle frame.
    fn advance(&mut self, seconds: f64) {
        let mut left = seconds.max(0.0);
        while left > 0.0 && !self.cards.is_empty() {
            // Lock/surface holds pause both animation and lifetime. Hover only
            // pauses lifetime, so let an in-flight drip finish under the pointer.
            if self.holds.iter().any(|source| !is_hover_hold(source)) {
                break;
            }
            let step = if self.moving() {
                left.min(0.05)
            } else if self.holds.is_empty() {
                match self.next_expiry() {
                    Some(expiry) => left.min(expiry.as_secs_f64().max(0.000_001)),
                    None => break,
                }
            } else {
                // A settled stack under hover has no animation or running clock.
                break;
            };
            self.tick(step);
            left = (left - step).max(0.0);
        }
    }

    fn tick(&mut self, dt: f64) {
        // Hover pauses the clock, not the liquid movement: a user may close a
        // hovered card. Lock/hidden-surface holds pause the entire presentation.
        if self.holds.iter().any(|source| !is_hover_hold(source)) {
            return;
        }
        let clock_held = !self.holds.is_empty();
        let mut previous_ready = true;
        let mut expired_keys = Vec::new();
        for (index, card) in self.cards.iter_mut().enumerate() {
            let slot = index as f64 * (card.height + card.gap);
            if card.reduced_motion {
                card.y = Spring::new(slot, 260.0, 26.0);
                card.target_y = slot;
            } else {
                retarget(&mut card.y, &mut card.target_y, slot);
                card.y.step(dt);
            }
            if card.entrance_ms == 0.0 && card.exit_ms.is_none() && card.waited_too_long() {
                expired_keys.push((card.id, card.timestamp, "expired"));
                continue;
            }
            if index >= MAX_VISIBLE {
                // A waiting card's lifetime runs from its arrival (as in mako
                // or dunst), so a burst drains into history instead of keeping
                // the stack animating for one full timeout per card.
                if !clock_held && !card.critical {
                    card.age_ms = (card.age_ms + dt * 1000.0).min(card.timeout_ms as f64);
                }
                continue;
            }
            if !previous_ready && card.entrance_ms == 0.0 && card.exit_ms.is_none() {
                continue;
            }

            let drop_in = if card.reduced_motion { 1.0 } else { DROP_IN_MS };
            let drop_out = if card.reduced_motion {
                1.0
            } else {
                DROP_OUT_MS
            };
            let mut elapsed = dt * 1000.0;
            if card.entrance_ms < drop_in {
                let portion = elapsed.min(drop_in - card.entrance_ms);
                card.entrance_ms += portion;
                elapsed -= portion;
            }
            if let Some(exit) = card.exit_ms.as_mut() {
                *exit += elapsed;
                if *exit >= drop_out {
                    expired_keys.push((card.id, card.timestamp, card.finish_reason));
                }
            } else if card.entrance_ms >= drop_in && !clock_held {
                card.age_ms = (card.age_ms + elapsed).min(card.timeout_ms as f64);
                if card.age_ms >= card.timeout_ms as f64 {
                    card.exit_ms = Some(0.0);
                    card.finish_reason = "expired";
                }
            }
            previous_ready = card.entrance_ms >= drop_in * 0.8 || card.exit_ms.is_some();
        }
        if !expired_keys.is_empty() {
            self.revision = self.revision.wrapping_add(1);
            self.cards.retain(|card| {
                !expired_keys
                    .iter()
                    .any(|(id, timestamp, _)| card.id == *id && card.timestamp == *timestamp)
            });
            for (id, timestamp, reason) in expired_keys {
                self.expired
                    .push(json!({ "id": id, "timestamp": timestamp, "reason": reason }));
            }
        }
    }

    fn snapshot(&self) -> Value {
        let cards: Vec<Value> = self
            .cards
            .iter()
            .take(MAX_VISIBLE)
            .enumerate()
            .map(|(index, card)| {
                json!({
                    "key": card.key,
                    "id": card.id,
                    "timestamp": card.timestamp,
                    "app": card.app,
                    "title": card.title,
                    "body": card.body,
                    "icon": card.icon,
                    "image": card.image,
                    "critical": card.critical,
                    "actionLabels": card.action_labels,
                    "actionLabel": card
                        .action_labels
                        .first()
                        .cloned()
                        .unwrap_or_default(),
                    "x": 0.0,
                    "y": (card.y.value() * 100.0).round() / 100.0,
                    "width": card.width,
                    "height": card.height,
                    "morph": match card.exit_ms {
                        Some(exit) => (1.0 - exit / if card.reduced_motion { 1.0 } else { DROP_OUT_MS }).clamp(0.0, 1.0),
                        None => (card.entrance_ms / if card.reduced_motion { 1.0 } else { DROP_IN_MS }).clamp(0.0, 1.0),
                    },
                    "remaining": (1.0 - card.age_ms / card.timeout_ms as f64).clamp(0.0, 1.0),
                    "timeoutMs": card.timeout_ms,
                    "exiting": card.exit_ms.is_some(),
                    "depth": index,
                })
            })
            .collect();

        let result = json!({
            "revision": self.revision,
            "session": self.session,
            "active": !self.cards.is_empty(),
            "frozen": !self.holds.is_empty(),
            "cards": cards,
            "overflow": self.cards.len().saturating_sub(MAX_VISIBLE),
            "expired": self.expired,
        });
        result
    }

    /// Publish only when the snapshot content changes, and give each published
    /// frame a revision that the QML bridge will accept. The daemon throttles a
    /// settled countdown to 4 Hz, so the ring reads the same clock that expires
    /// the card instead of estimating it with a second client-side timer.
    fn changed_snapshot(&mut self, previous: &str) -> Option<(String, String)> {
        let mut snapshot = self.snapshot();
        snapshot["revision"] = json!(0);
        let signature = snapshot.to_string();
        if signature == previous {
            return None;
        }
        self.revision = self.revision.wrapping_add(1);
        snapshot["revision"] = json!(self.revision);
        Some((signature, snapshot.to_string()))
    }

    fn handle(&mut self, cmd: &str, payload: &Value) -> Value {
        match cmd {
            "sync" => {
                if let Some(cards) = payload.get("cards").and_then(Value::as_array) {
                    self.sync(cards);
                    self.revision = self.revision.wrapping_add(1);
                }
                json!({ "ok": true, "cards": self.cards.len() })
            }
            "hold" => {
                let source = payload
                    .get("source")
                    .and_then(Value::as_str)
                    .filter(|source| !source.is_empty() && source.len() <= 64)
                    .unwrap_or("legacy");
                self.holds.insert(source.to_owned());
                self.revision = self.revision.wrapping_add(1);
                json!({ "ok": true })
            }
            "release" => {
                let source = payload
                    .get("source")
                    .and_then(Value::as_str)
                    .filter(|source| !source.is_empty() && source.len() <= 64)
                    .unwrap_or("legacy");
                self.holds.remove(source);
                self.revision = self.revision.wrapping_add(1);
                json!({ "ok": true })
            }
            "clear" => {
                self.cards.clear();
                self.revision = self.revision.wrapping_add(1);
                json!({ "ok": true })
            }
            "dismiss" => {
                let id = payload.get("id").and_then(Value::as_u64).unwrap_or(0);
                let timestamp = payload
                    .get("timestamp")
                    .and_then(Value::as_i64)
                    .unwrap_or(0);
                if let Some(card) = self
                    .cards
                    .iter_mut()
                    .find(|card| card.id == id && card.timestamp == timestamp)
                {
                    if card.exit_ms.is_none() {
                        // Close buttons retract the card first, then tell D-Bus.
                        card.entrance_ms = DROP_IN_MS;
                        card.exit_ms = Some(0.0);
                        card.finish_reason = "dismissed";
                        self.revision = self.revision.wrapping_add(1);
                    }
                }
                json!({ "ok": true })
            }
            "ping" => json!({ "ok": true, "cards": self.cards.len() }),
            _ => json!({ "ok": false, "error": "unknown command" }),
        }
    }
}

/// The parent PID from `/proc/self/stat`, or None where procfs is unusable.
fn parent_pid() -> Option<u32> {
    let stat = fs::read_to_string("/proc/self/stat").ok()?;
    parse_parent_pid(&stat)
}

fn parse_parent_pid(stat: &str) -> Option<u32> {
    // The command name may itself contain ") ", so split after the last one.
    let tail = &stat[stat.rfind(')')? + 1..];
    tail.split_whitespace().nth(1)?.parse().ok()
}

/// Whether the process that started the daemon (the QML shell) still owns
/// it. A dead parent's children are reparented, to PID 1 or to a subreaper
/// such as `systemd --user`, so any change of parent means the shell is gone.
/// An unknown parent leaves the lifetime to the QML Process (`quit`).
fn parent_alive(original: Option<u32>) -> bool {
    match (original, parent_pid()) {
        (Some(1), _) => false,
        (Some(start), Some(now)) => start == now,
        _ => true,
    }
}

/// Hold an exclusive lock for the daemon's lifetime. Checking the socket and
/// then replacing it is racy: two daemons starting together would both see
/// no listener, and the second would unlink the first one's socket.
fn acquire_daemon_lock(dir: &Path) -> Result<fs::File> {
    extern "C" {
        fn flock(fd: i32, operation: i32) -> i32;
    }
    let file = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .mode(0o600)
        .custom_flags(O_NOFOLLOW)
        .open(dir.join("notify.lock"))?;
    if unsafe { flock(file.as_raw_fd(), LOCK_EX | LOCK_NB) } != 0 {
        let err = std::io::Error::last_os_error();
        return Err(if err.kind() == ErrorKind::WouldBlock {
            error("notify daemon is already running")
        } else {
            err.into()
        });
    }
    Ok(file)
}

// lock.sh holds this flock for its lifetime. Rechecking it lets a restarted
// presentation daemon rediscover a Minimal-managed lock without relying on a
// one-shot socket message. None means the check failed: retain the old state.
fn minimal_lock_held() -> Option<bool> {
    extern "C" {
        fn geteuid() -> u32;
        fn flock(fd: i32, operation: i32) -> i32;
    }
    let uid = unsafe { geteuid() };
    // The same directory lock.sh picks: the runtime directory when it is a
    // real directory, otherwise the user's own cache (never world-writable
    // /tmp).
    let runtime = env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .filter(|dir| fs::symlink_metadata(dir).is_ok_and(|m| m.file_type().is_dir()))
        .unwrap_or_else(cache);
    let path = runtime.join(format!("minimal-lock-{uid}.lock"));
    let metadata = match fs::symlink_metadata(&path) {
        Ok(metadata) => metadata,
        Err(error) if error.kind() == ErrorKind::NotFound => return Some(false),
        Err(_) => return None,
    };
    if !metadata.file_type().is_file() || metadata.uid() != uid {
        return None;
    }
    let file = fs::File::open(path).ok()?;
    // A conflicting flock returns EWOULDBLOCK on Linux.
    if unsafe { flock(file.as_raw_fd(), LOCK_EX | LOCK_NB) } == 0 {
        unsafe {
            flock(file.as_raw_fd(), LOCK_UN);
        }
        Some(false)
    } else if std::io::Error::last_os_error().kind() == ErrorKind::WouldBlock {
        Some(true)
    } else {
        None
    }
}

fn refresh_minimal_lock(engine: &mut Engine) {
    match minimal_lock_held() {
        Some(true) => {
            engine.holds.insert("lock".into());
        }
        Some(false) => {
            engine.holds.remove("lock");
        }
        None => {}
    }
}

// Bound both total request size and total read time, not just the gap between
// bytes: a slow sender must not stall animation and other clients indefinitely.
fn read_request(mut stream: &UnixStream) -> io::Result<Vec<u8>> {
    const LIMIT: usize = 2 * 1024 * 1024;
    let deadline = Instant::now() + Duration::from_millis(500);
    let mut result = Vec::new();
    let mut buffer = [0u8; 8192];
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Err(io::Error::new(ErrorKind::TimedOut, "request deadline"));
        }
        stream.set_read_timeout(Some(left))?;
        let count = stream.read(&mut buffer)?;
        if count == 0 {
            return Err(io::Error::new(
                ErrorKind::UnexpectedEof,
                "incomplete request",
            ));
        }
        let end = buffer[..count].iter().position(|byte| *byte == b'\n');
        let take = end.map_or(count, |index| index + 1);
        if result.len() + take > LIMIT {
            return Err(io::Error::new(ErrorKind::InvalidData, "request too large"));
        }
        result.extend_from_slice(&buffer[..take]);
        if end.is_some() {
            return Ok(result);
        }
    }
}

const MAX_CLIENTS_PER_TICK: usize = 32;

/// Accept clients on their own thread so the presentation loop can sleep
/// until a command arrives instead of polling the socket. A fatal accept
/// error is passed on and ends the thread.
fn spawn_acceptor(listener: UnixListener) -> mpsc::Receiver<io::Result<UnixStream>> {
    let (sender, receiver) = mpsc::channel();
    thread::spawn(move || loop {
        let accepted = match listener.accept() {
            Ok((stream, _)) => Ok(stream),
            Err(err) if err.kind() == ErrorKind::Interrupted => continue,
            Err(err) => Err(err),
        };
        let fatal = accepted.is_err();
        if sender.send(accepted).is_err() || fatal {
            break;
        }
    });
    receiver
}

#[derive(PartialEq, Eq, Debug)]
enum Served {
    Continue,
    Quit,
}

/// Answer one client request. `quit` is acknowledged before the daemon stops,
/// so `minimal-notifyctl quit` can report success.
fn serve_client(stream: UnixStream, engine: &mut Engine) -> Served {
    let _ = stream.set_write_timeout(Some(Duration::from_millis(500)));
    let mut served = Served::Continue;
    let response = match read_request(&stream)
        .ok()
        .and_then(|line| serde_json::from_slice::<Value>(&line).ok())
    {
        Some(request) => {
            let cmd = request.get("cmd").and_then(Value::as_str).unwrap_or("");
            if cmd == "quit" {
                served = Served::Quit;
                json!({ "ok": true })
            } else {
                engine.handle(cmd, &request)
            }
        }
        None => json!({ "ok": false, "error": "invalid or oversized request" }),
    };
    let mut writer = stream;
    let _ = writer.write_all(response.to_string().as_bytes());
    let _ = writer.write_all(b"\n");
    let _ = writer.flush();
    served
}

/// Run the background presentation engine. Called as `minimal-native notify daemon`.
pub fn daemon() -> Result {
    let dir = runtime_minimal_dir();
    ensure_private_dir(&dir)?;
    let sock = socket_path();

    // A second shell must not take over an already running stack. The lock
    // is released by the kernel however this process ends, so a socket left
    // behind by a crash is safe to replace once the lock is ours.
    let _lock = acquire_daemon_lock(&dir)?;
    if UnixStream::connect(&sock).is_ok() {
        // A daemon from a release without the lock still owns the socket.
        return Err(error("notify daemon is already running"));
    }
    let _ = fs::remove_file(&sock);
    let listener = UnixListener::bind(&sock)?;
    fs::set_permissions(&sock, fs::Permissions::from_mode(0o600))?;
    let clients = spawn_acceptor(listener);

    let target = state_path();
    let mut engine = Engine::default();
    refresh_minimal_lock(&mut engine);
    let epoch = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    engine.session = format!("{}-{epoch}", std::process::id());
    let mut last = Instant::now();
    let mut since_snapshot = Duration::ZERO;
    let mut last_snapshot = String::new();
    // Commands wake the receiver immediately. Back off housekeeping only
    // when no cards or holds need lock or countdown updates.
    let mut last_parent_check = Instant::now();
    let original_parent = parent_pid();
    let mut snapshot_error_reported = false;
    // Publish the new session before sleeping so the shell can replay its state.
    let mut snapshot_pending = true;

    loop {
        let idle = engine.cards.is_empty() && engine.holds.is_empty();
        let check_interval = if idle {
            Duration::from_secs(10)
        } else {
            PARENT_CHECK
        };
        if last_parent_check.elapsed() >= check_interval {
            last_parent_check = Instant::now();
            refresh_minimal_lock(&mut engine);
            if !parent_alive(original_parent) {
                break;
            }
        }

        // At rest (nothing on screen, or the stack frozen under the lock) the
        // loop sleeps until a command arrives or the next parent/lock check
        // is due. While cards move it ticks every TICK_MS. A steady stack
        // publishes its native countdown at 4 Hz, or wakes sooner for expiry.
        let until_check = check_interval.saturating_sub(last_parent_check.elapsed());
        let wait = if snapshot_pending {
            Duration::ZERO
        } else if engine.resting() {
            until_check
        } else if !engine.moving() {
            let countdown_refresh = if engine.cards.is_empty() || !engine.holds.is_empty() {
                until_check
            } else {
                engine
                    .countdown_publish_interval()
                    .saturating_sub(since_snapshot)
                    .max(Duration::from_millis(1))
            };
            engine
                .next_expiry()
                .map_or(until_check, |expiry| expiry.min(until_check))
                .min(countdown_refresh)
                .max(Duration::from_millis(1))
        } else {
            Duration::ZERO
        };
        // Wait for the first command, then move the clock across the wait
        // BEFORE applying it: a card added now must start its entrance from
        // zero instead of being credited the idle time.
        let mut pending = None;
        if !wait.is_zero() {
            match clients.recv_timeout(wait) {
                Ok(next) => pending = Some(next),
                Err(mpsc::RecvTimeoutError::Timeout) => {}
                Err(mpsc::RecvTimeoutError::Disconnected) => {
                    return Err(error("notify socket listener stopped"));
                }
            }
        }
        if idle && pending.is_some() {
            // Re-read the lock before the first new card can be published.
            refresh_minimal_lock(&mut engine);
        }
        let now = Instant::now();
        let elapsed = now.duration_since(last);
        last = now;
        engine.advance(elapsed.as_secs_f64());

        // Drain every pending client before animating: one per loop would
        // add a frame of latency to each queued command.
        let mut quit = false;
        for _ in 0..MAX_CLIENTS_PER_TICK {
            let next = match pending.take() {
                Some(next) => next,
                None => match clients.try_recv() {
                    Ok(next) => next,
                    Err(mpsc::TryRecvError::Empty) => break,
                    Err(mpsc::TryRecvError::Disconnected) => {
                        return Err(error("notify socket listener stopped"));
                    }
                },
            };
            if serve_client(next?, &mut engine) == Served::Quit {
                quit = true;
                break;
            }
        }
        if quit {
            break;
        }

        // Before any long sleep (at rest, or a steady stack) the snapshot is
        // flushed, so the last frame of a movement is never left unwritten.
        since_snapshot += elapsed;
        let settled = engine.resting() || !engine.moving();
        if since_snapshot >= Duration::from_millis(SNAPSHOT_MS) || settled {
            snapshot_pending = false;
            if let Some((signature, snapshot)) = engine.changed_snapshot(&last_snapshot) {
                // A failed write (runtime directory removed, disk full) must
                // not take the presentation engine down; retry next frame.
                match atomic_runtime(&target, snapshot.as_bytes()) {
                    Ok(()) => {
                        last_snapshot = signature;
                        snapshot_error_reported = false;
                    }
                    Err(err) => {
                        if !snapshot_error_reported {
                            eprintln!("minimal notify: snapshot write failed: {err}");
                            snapshot_error_reported = true;
                        }
                        let _ = ensure_private_dir(&dir);
                        snapshot_pending = true;
                    }
                }
            }
            since_snapshot = Duration::ZERO;
        }
        if !settled {
            thread::sleep(Duration::from_millis(TICK_MS));
        } else if snapshot_pending {
            // A failed write is retried at the old idle cadence.
            thread::sleep(Duration::from_millis(IDLE_TICK_MS));
        }
    }

    let _ = fs::remove_file(&sock);
    Ok(())
}

/// Print the last snapshot for debugging: `minimal-native notify snapshot`.
pub fn snapshot() -> Result {
    let raw = fs::read_to_string(state_path()).unwrap_or_else(|_| "{}".into());
    println!("{raw}");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn runtime_directory_is_private_and_rejects_symlinks() {
        use std::os::unix::fs::symlink;
        let base = env::temp_dir().join(format!("minimal-notify-private-{}", std::process::id()));
        fs::create_dir_all(&base).unwrap();
        let private = base.join("private");
        ensure_private_dir(&private).unwrap();
        assert_eq!(
            fs::metadata(&private).unwrap().permissions().mode() & 0o777,
            0o700
        );
        let link = base.join("link");
        symlink(&private, &link).unwrap();
        assert!(ensure_private_dir(&link).is_err());
        fs::remove_dir_all(base).unwrap();
    }

    #[test]
    fn drip_frames_and_countdown_follow_the_real_clock() {
        let mut engine = Engine::default();
        engine.handle(
            "sync",
            &json!({"cards": [{"id": 1, "timestamp": 10, "timeout": 1000}]}),
        );
        engine.tick(0.10);
        let (signature, first) = engine.changed_snapshot("").unwrap();
        engine.tick(0.10);
        let (next_signature, second) = engine.changed_snapshot(&signature).unwrap();
        let first: Value = serde_json::from_str(&first).unwrap();
        let second: Value = serde_json::from_str(&second).unwrap();
        assert!(second["revision"].as_u64().unwrap() > first["revision"].as_u64().unwrap());
        assert!(
            second["cards"][0]["morph"].as_f64().unwrap()
                > first["cards"][0]["morph"].as_f64().unwrap()
        );
        assert_eq!(second["cards"][0]["remaining"], 1.0);
        assert!(engine.changed_snapshot(&next_signature).is_none());
        engine.tick(0.45); // finish entrance
        engine.tick(0.25);
        assert!(
            (engine.snapshot()["cards"][0]["remaining"].as_f64().unwrap() - 0.75).abs() < 0.001
        );
    }

    #[test]
    fn hover_pauses_countdown_but_not_entrance_or_manual_exit() {
        let mut engine = Engine::default();
        engine.handle(
            "sync",
            &json!({"cards": [{"id": 7, "timestamp": 20, "timeout": 100}]}),
        );
        engine.handle("hold", &json!({"source": "hover:7:20"}));
        engine.tick(0.65);
        assert_eq!(engine.cards[0].entrance_ms, DROP_IN_MS);
        assert_eq!(engine.cards[0].age_ms, 0.0);
        assert_eq!(engine.snapshot()["cards"][0]["remaining"], 1.0);
        engine.handle("release", &json!({"source": "hover:7:20"}));
        engine.tick(0.05);
        engine.handle("hold", &json!({"source": "hover:7:20"}));
        engine.tick(1.0);
        assert_eq!(engine.cards[0].age_ms, 50.0);
        assert_eq!(engine.snapshot()["cards"][0]["remaining"], 0.5);
        engine.handle("dismiss", &json!({"id": 7, "timestamp": 20}));
        engine.tick(0.20);
        let during = engine.snapshot();
        assert_eq!(during["cards"][0]["exiting"], true);
        assert!((during["cards"][0]["morph"].as_f64().unwrap() - 0.5).abs() < 0.001);
        engine.tick(0.20);
        assert!(engine.cards.is_empty());
        assert_eq!(engine.expired[0]["reason"], "dismissed");
    }

    #[test]
    fn queued_cards_wait_for_a_visible_slot_and_drop_in_order() {
        // Critical alerts never age in the queue, so all four are shown.
        let mut engine = Engine::default();
        let cards: Vec<Value> = (1..=4)
            .map(|id| json!({"id": id, "timestamp": id, "timeout": 100, "critical": true}))
            .collect();
        engine.handle("sync", &json!({"cards": cards}));
        engine.tick(0.10);
        assert!(engine.cards[0].entrance_ms > 0.0);
        assert_eq!(engine.cards[1].entrance_ms, 0.0);
        assert_eq!(engine.cards[3].entrance_ms, 0.0);
        assert_eq!(engine.snapshot()["cards"].as_array().unwrap().len(), 3);
        assert_eq!(engine.snapshot()["overflow"], 1);
        // Let the first three finish, then acknowledge their expiry.
        for _ in 0..100 {
            engine.tick(0.05);
        }
        assert!(engine.expired.iter().any(|e| e["id"] == 4));
        assert_eq!(engine.expired.len(), 4);
        assert_eq!(engine.expired[0]["id"], 1);
    }

    #[test]
    fn a_burst_drains_waiting_cards_into_history() {
        let mut engine = Engine::default();
        let cards: Vec<Value> = (1..=6)
            .map(|id| json!({"id": id, "timestamp": id, "timeout": 5000}))
            .collect();
        engine.handle("sync", &json!({"cards": cards}));
        assert_eq!(engine.snapshot()["overflow"], 3);
        // The three visible cards drop in; the waiting ones age meanwhile.
        engine.advance(2.0);
        assert!((engine.cards[3].age_ms - 2000.0).abs() < 1.0);
        assert!((engine.cards[0].age_ms - (2000.0 - DROP_IN_MS)).abs() < 1.0);
        // With 1.5 s left they go to history without an entrance, in order,
        // and the badge counts down. The visible cards are untouched.
        let left = engine.next_expiry().unwrap().as_secs_f64();
        assert!((left - 1.5).abs() < 0.01, "left {left}");
        engine.advance(1.6);
        let expired: Vec<u64> = engine
            .expired
            .iter()
            .map(|e| e["id"].as_u64().unwrap())
            .collect();
        assert_eq!(expired, vec![4, 5, 6]);
        assert!(engine.expired.iter().all(|e| e["reason"] == "expired"));
        assert_eq!(engine.snapshot()["overflow"], 0);
        assert_eq!(engine.cards.len(), 3);
        assert!(engine.cards.iter().all(|card| card.exit_ms.is_none()));
    }

    #[test]
    fn overflow_badge_counts_down_as_waiting_cards_expire() {
        let mut engine = Engine::default();
        // Three waiters with different timeouts leave the queue one at a
        // time; the "+N waiting" badge must follow them down, not jump 3->0.
        let cards: Vec<Value> = (1..=6)
            .map(|id| {
                let timeout = if id == 4 {
                    5000
                } else if id == 5 {
                    5500
                } else {
                    6000
                };
                json!({"id": id, "timestamp": id, "timeout": timeout})
            })
            .collect();
        engine.handle("sync", &json!({"cards": cards}));
        assert_eq!(engine.snapshot()["overflow"], 3);
        engine.advance(2.0);
        engine.advance(1.5);
        assert_eq!(engine.snapshot()["overflow"], 3);
        engine.advance(0.5);
        assert_eq!(
            engine.snapshot()["overflow"],
            2,
            "first waiter should leave"
        );
        engine.advance(0.5);
        assert_eq!(
            engine.snapshot()["overflow"],
            1,
            "second waiter should leave"
        );
        engine.advance(0.5);
        assert_eq!(engine.snapshot()["overflow"], 0);
        let expired: Vec<u64> = engine
            .expired
            .iter()
            .map(|e| e["id"].as_u64().unwrap())
            .collect();
        assert_eq!(expired, vec![4, 5, 6]);
        assert!(engine.expired.iter().all(|e| e["reason"] == "expired"));
        assert_eq!(engine.cards.len(), 3);
    }

    #[test]
    fn hover_and_critical_alerts_keep_waiting_cards_queued() {
        let mut engine = Engine::default();
        let mut cards: Vec<Value> = (1..=4)
            .map(|id| json!({"id": id, "timestamp": id, "timeout": 2000}))
            .collect();
        cards.push(json!({"id": 5, "timestamp": 5, "timeout": 2000, "critical": true}));
        engine.handle("sync", &json!({"cards": cards}));
        engine.handle("hold", &json!({"source": "hover"}));
        engine.advance(1.0);
        assert_eq!(engine.cards[3].age_ms, 0.0);
        engine.handle("release", &json!({"source": "hover"}));
        engine.advance(1.1);
        // The plain card waited 1 s of its 2 s: half is the late threshold.
        assert!(engine.expired.iter().any(|e| e["id"] == 4));
        let critical = engine.cards.iter().find(|card| card.id == 5).unwrap();
        assert_eq!(critical.age_ms, 0.0);
    }

    #[test]
    fn a_card_that_waited_still_gets_its_slot_with_enough_time_left() {
        let mut engine = Engine::default();
        let cards: Vec<Value> = (1..=4)
            .map(|id| json!({"id": id, "timestamp": id, "timeout": 10000}))
            .collect();
        engine.handle("sync", &json!({"cards": cards}));
        engine.advance(1.0);
        engine.handle("dismiss", &json!({"id": 1, "timestamp": 1}));
        engine.advance(1.0);
        // Card 4 waited about 1.4 s, then dropped in with its age kept.
        let card = engine.cards.iter().find(|card| card.id == 4).unwrap();
        assert!(card.entrance_ms > 0.0);
        assert!(
            card.age_ms >= 1000.0 && card.age_ms < 2000.0,
            "age {}",
            card.age_ms
        );
        assert!(!engine.expired.iter().any(|e| e["id"] == 4));
    }

    #[test]
    fn replacement_updates_in_place_and_restarts_its_lifetime() {
        let mut engine = Engine::default();
        engine.handle(
            "sync",
            &json!({"cards": [
                {"id": 1, "timestamp": 1, "key": "stable", "title": "Building", "timeout": 1000},
                {"id": 2, "timestamp": 2, "timeout": 1000}
            ]}),
        );
        engine.tick(0.75);
        let y = engine.cards[0].y.value();
        assert_eq!(engine.cards[0].age_ms, 100.0);
        engine.handle(
            "sync",
            &json!({"cards": [
                {"id": 1, "timestamp": 3, "key": "stable", "title": "Done", "timeout": 1000},
                {"id": 2, "timestamp": 2, "timeout": 1000}
            ]}),
        );
        assert_eq!(engine.cards[0].title, "Done");
        assert_eq!(engine.cards[0].timestamp, 3);
        assert_eq!(engine.cards[0].age_ms, 0.0);
        assert_eq!(engine.cards[0].entrance_ms, DROP_IN_MS);
        assert_eq!(engine.cards[0].y.value(), y);
        assert_eq!(engine.cards[1].id, 2);
    }

    #[test]
    fn pause_reasons_do_not_release_each_other() {
        let mut engine = Engine::default();
        engine.handle("sync", &json!({"cards": [{"id": 1, "timeout": 100}]}));
        engine.handle("hold", &json!({"source": "hover"}));
        engine.handle("hold", &json!({"source": "lock"}));
        engine.handle("release", &json!({"source": "hover"}));
        engine.tick(1.0);
        assert_eq!(engine.cards[0].entrance_ms, 0.0);
        assert_eq!(engine.snapshot()["frozen"], true);
        engine.handle("release", &json!({"source": "lock"}));
        engine.tick(0.70);
        assert_eq!(engine.cards[0].age_ms, 50.0);
    }

    #[test]
    fn a_steady_countdown_publishes_engine_remaining_and_sleeps_until_expiry() {
        let mut engine = Engine::default();
        engine.handle(
            "sync",
            &json!({"cards": [{"id": 1, "timestamp": 10, "timeout": 2000}]}),
        );
        assert!(engine.moving());
        engine.advance(0.70); // entrance done, stack settled
        assert!(!engine.moving());
        let (signature, settled) = engine.changed_snapshot("").unwrap();
        let settled: Value = serde_json::from_str(&settled).unwrap();
        assert_eq!(settled["cards"][0]["timeoutMs"], 2000);
        let initial_remaining = settled["cards"][0]["remaining"].as_f64().unwrap();
        // A steady countdown publishes its native value for the ring to draw.
        engine.advance(0.50);
        let (next_signature, update) = engine
            .changed_snapshot(&signature)
            .expect("countdown changes must publish");
        let update: Value = serde_json::from_str(&update).unwrap();
        assert!(update["cards"][0]["remaining"].as_f64().unwrap() < initial_remaining);
        assert!(engine.changed_snapshot(&next_signature).is_none());
        let left = engine.next_expiry().unwrap().as_secs_f64();
        assert!((left - 1.45).abs() < 0.01, "left {left}");
        // A hover hold stops the clock: nothing to wake up for.
        engine.handle("hold", &json!({"source": "hover"}));
        assert!(engine.next_expiry().is_none());
        engine.handle("release", &json!({"source": "hover"}));
        // Running out starts the exit, which is movement again.
        engine.advance(1.50);
        assert!(engine.moving());
        assert!(engine.cards[0].exit_ms.is_some());
    }

    #[test]
    fn a_delayed_wakeup_catches_up_notification_expiry() {
        let mut engine = Engine::default();
        engine.handle(
            "sync",
            &json!({"cards": [{"id": 1, "timestamp": 10, "timeout": 1000}]}),
        );
        engine.advance(10.0);
        assert!(
            engine.cards.is_empty(),
            "expired notification stayed visible"
        );
        assert_eq!(engine.expired[0]["reason"], "expired");
    }

    #[test]
    fn a_delayed_wakeup_respects_an_active_lock_hold() {
        let mut engine = Engine::default();
        engine.handle(
            "sync",
            &json!({"cards": [{"id": 1, "timestamp": 10, "timeout": 1000}]}),
        );
        engine.handle("hold", &json!({"source": "lock"}));
        engine.advance(10.0);
        assert_eq!(engine.cards[0].age_ms, 0.0);
        assert_eq!(engine.cards[0].entrance_ms, 0.0);
        assert_eq!(engine.snapshot()["frozen"], true);
    }

    #[test]
    fn the_daemon_rests_only_when_nothing_can_move() {
        let mut engine = Engine::default();
        assert!(engine.resting());
        engine.handle("sync", &json!({"cards": [{"id": 1, "timeout": 100}]}));
        assert!(!engine.resting());
        // Hover stops the clock but cards still move, so frames keep coming.
        engine.handle("hold", &json!({"source": "hover"}));
        assert!(!engine.resting());
        // Under the lock nothing moves: no 125 Hz loop while the screen is locked.
        engine.handle("hold", &json!({"source": "lock"}));
        assert!(engine.resting());
        engine.handle("release", &json!({"source": "lock"}));
        engine.handle("release", &json!({"source": "hover"}));
        assert!(!engine.resting());
    }

    #[test]
    fn the_acceptor_hands_clients_over_without_polling() {
        let dir = env::temp_dir().join(format!("minimal-acceptor-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let sock = dir.join("notify.sock");
        let clients = spawn_acceptor(UnixListener::bind(&sock).unwrap());
        // Nothing pending: a bounded wait returns instead of blocking forever.
        assert_eq!(
            clients.recv_timeout(Duration::from_millis(20)).err(),
            Some(mpsc::RecvTimeoutError::Timeout)
        );
        let _client = UnixStream::connect(&sock).unwrap();
        let accepted = clients.recv_timeout(Duration::from_secs(5)).unwrap();
        assert!(accepted.is_ok());
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn reduced_motion_finishes_morph_without_skipping_the_clock() {
        let mut engine = Engine::default();
        engine.handle(
            "sync",
            &json!({"cards": [{"id": 1, "timestamp": 1,
            "timeout": 100, "reducedMotion": true}]}),
        );
        engine.tick(0.001);
        assert_eq!(engine.snapshot()["cards"][0]["morph"], 1.0);
        assert_eq!(engine.snapshot()["cards"][0]["remaining"], 1.0);
        engine.tick(0.10);
        assert_eq!(engine.snapshot()["cards"][0]["remaining"], 0.0);
        engine.tick(0.001);
        assert!(engine.cards.is_empty());
    }

    #[test]
    fn expiration_is_retained_until_service_acknowledges_it() {
        let mut engine = Engine::default();
        let request = json!({"cards": [{"id": 5, "timestamp": 8, "timeout": 1}]});
        engine.handle("sync", &request);
        engine.tick(0.66);
        assert_eq!(engine.snapshot()["cards"][0]["exiting"], true);
        engine.tick(0.40);
        assert_eq!(engine.snapshot()["expired"].as_array().unwrap().len(), 1);
        assert_eq!(engine.expired[0]["reason"], "expired");
        engine.handle("sync", &request);
        assert!(engine.cards.is_empty());
        assert_eq!(engine.snapshot()["expired"].as_array().unwrap().len(), 1);
        engine.handle("sync", &json!({"cards": []}));
        assert!(engine.expired.is_empty());
    }

    fn exchange(request: &[u8], engine: &mut Engine) -> (Served, Value) {
        let (mut client, server) = UnixStream::pair().unwrap();
        client.write_all(request).unwrap();
        let served = serve_client(server, engine);
        let mut reply = String::new();
        client.read_to_string(&mut reply).unwrap();
        (served, serde_json::from_str(reply.trim()).unwrap())
    }

    #[test]
    fn quit_is_acknowledged_before_the_daemon_stops() {
        let mut engine = Engine::default();
        let (served, reply) = exchange(b"{\"cmd\":\"ping\"}\n", &mut engine);
        assert_eq!(served, Served::Continue);
        assert_eq!(reply["ok"], json!(true));
        let (served, reply) = exchange(b"{\"cmd\":\"quit\"}\n", &mut engine);
        assert_eq!(served, Served::Quit);
        assert_eq!(reply["ok"], json!(true));
    }

    #[test]
    fn malformed_and_unknown_requests_are_rejected() {
        let mut engine = Engine::default();
        let (served, reply) = exchange(b"{not json}\n", &mut engine);
        assert_eq!(served, Served::Continue);
        assert_eq!(reply["ok"], json!(false));
        let (_, reply) = exchange(b"{\"cmd\":\"nope\"}\n", &mut engine);
        assert_eq!(reply["ok"], json!(false));
    }

    #[test]
    fn parent_pid_survives_spaces_and_parentheses_in_the_name() {
        assert_eq!(
            parse_parent_pid("42 (minimal-native) S 4242 42 42"),
            Some(4242)
        );
        assert_eq!(parse_parent_pid("42 (a) b (c) ) R 7 42 42"), Some(7));
        assert_eq!(parse_parent_pid("garbage"), None);
    }

    #[test]
    fn a_changed_or_init_parent_means_the_shell_is_gone() {
        let now = parent_pid();
        assert!(parent_alive(now));
        assert!(parent_alive(None));
        assert!(!parent_alive(Some(1)));
        // Reparenting to a subreaper changes the PID without it becoming 1.
        assert!(!parent_alive(now.map(|pid| pid.wrapping_add(1))));
    }

    #[test]
    fn only_one_daemon_can_hold_the_startup_lock() {
        let dir = std::env::temp_dir().join(format!("minimal-notify-lock-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let first = acquire_daemon_lock(&dir).expect("first lock");
        let second = acquire_daemon_lock(&dir);
        assert!(second.unwrap_err().to_string().contains("already running"));
        drop(first);
        assert!(acquire_daemon_lock(&dir).is_ok());
        fs::remove_dir_all(&dir).unwrap();
    }
}
