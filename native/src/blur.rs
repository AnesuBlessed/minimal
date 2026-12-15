//! Blur saver: turn Hyprland's blur off on battery and back on with AC power.
//!
//! Replaces scripts/blur-saver.sh. Calls hyprctl to toggle blur at runtime
//! (config files are never touched) and uses a marker file tied to the
//! current Hyprland instance signature to remember that the blur being off
//! was our doing — blur that was already off is never switched back on.

use std::env;
use std::fs;
use std::path::PathBuf;
use std::process::Command;

const MARKER_NAME: &str = "minimal-blur-saver";

/// Run a hyprctl command, returning the trimmed stdout.
fn hyprctl(args: &[&str]) -> Option<String> {
    let output = Command::new("hyprctl").args(args).output().ok()?;
    if !output.status.success() {
        return None;
    }
    Some(String::from_utf8_lossy(&output.stdout).trim().to_string())
}

/// Set Hyprland's blur enabled state via `hyprctl eval`, and toggle the
/// `minimal_unblurred_opaque` window rule so translucent windows don't
/// show text from behind them while blur is off.
fn set_blur<F: Fn(&[&str]) -> Option<String>>(run: &F, enabled: bool) -> bool {
    let blur_val = if enabled { "true" } else { "false" };
    let eval = format!("hl.config({{ decoration = {{ blur = {{ enabled = {blur_val} }} }} }})");
    match run(&["eval", &eval]) {
        Some(out) if out == "ok" => {}
        _ => return false,
    }
    let opaque = if enabled { "false" } else { "true" };
    let rule =
        format!("hl.window_rule({{ name = \"minimal_unblurred_opaque\", enabled = {opaque} }})");
    // The rule toggle is best-effort: a failure here doesn't undo the blur change.
    let _ = run(&["eval", &rule]);
    true
}

/// Check whether blur is currently enabled.
fn blur_enabled_with<F: Fn(&[&str]) -> Option<String>>(run: &F) -> Option<bool> {
    let raw = run(&["-j", "getoption", "decoration:blur:enabled"])?;
    // hyprctl returns {"int": 1} or {"bool": true} depending on version.
    if let Ok(parsed) = serde_json::from_str::<serde_json::Value>(&raw) {
        if let Some(v) = parsed.get("int").and_then(|v| v.as_i64()) {
            return Some(v != 0);
        }
        if let Some(v) = parsed.get("bool").and_then(|v| v.as_bool()) {
            return Some(v);
        }
    }
    None
}

/// The environment a blur command acts on: the Hyprland instance signature
/// and the runtime directory holding the marker. Read once from the process
/// environment; tests build one by hand instead of changing the environment
/// (cargo runs all tests in one process).
struct Context {
    signature: String,
    runtime: Option<PathBuf>,
}

impl Context {
    fn from_env() -> Self {
        let runtime = env::var("XDG_RUNTIME_DIR")
            .ok()
            .map(PathBuf::from)
            .filter(|dir| dir.is_dir());
        let signature = env::var("HYPRLAND_INSTANCE_SIGNATURE").unwrap_or_default();
        Self { signature, runtime }
    }

    /// The marker file, or None when there is no runtime directory to put it
    /// in (the configuration has no XDG_RUNTIME_DIR, or it is not a folder).
    fn marker(&self) -> Option<PathBuf> {
        self.runtime.as_ref().map(|dir| dir.join(MARKER_NAME))
    }
}

/// Apply `off` or `on` with the given hyprctl runner and environment.
fn apply<F: Fn(&[&str]) -> Option<String>>(run: &F, ctx: &Context, mode: &str) {
    if ctx.signature.is_empty() {
        return;
    }
    let Some(marker) = ctx.marker() else {
        return;
    };

    if mode == "off" {
        // Only turn blur off if it is currently on.
        match blur_enabled_with(run) {
            Some(true) => {}
            // Already off — not our doing, so leave no marker behind.
            _ => return,
        }
        if set_blur(run, false) {
            let _ = fs::write(&marker, format!("{}\n", ctx.signature));
        }
    } else {
        // Only restore blur if we turned it off in this Hyprland instance.
        match fs::read_to_string(&marker) {
            Ok(existing) if existing.trim() == ctx.signature => {}
            Ok(_) | Err(_) => {
                // Stale marker (different instance) or missing — nothing to restore.
                let _ = fs::remove_file(&marker);
                return;
            }
        }
        if set_blur(run, true) {
            let _ = fs::remove_file(&marker);
        }
    }
}

/// `minimal-native blur on|off|status`
pub fn blur(mode: &str) -> Result<(), String> {
    match mode {
        "on" | "off" | "status" => {}
        _ => return Err("usage: minimal-native blur on|off|status".into()),
    }

    if mode == "status" {
        // Print "1" when blur is on, "0" when off, nothing on failure.
        match blur_enabled_with(&hyprctl) {
            Some(true) => println!("1"),
            Some(false) => println!("0"),
            None => {}
        }
        return Ok(());
    }

    apply(&hyprctl, &Context::from_env(), mode);
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::cell::{Cell, RefCell};
    use std::path::Path;

    use super::*;

    /// Stand-in for hyprctl: holds the blur option, answers `getoption` and
    /// `eval` of the blur configuration, and records every call.
    struct Fake {
        enabled: Cell<bool>,
        calls: RefCell<Vec<String>>,
        eval_fails: Cell<bool>,
        fail_next_config: Cell<bool>,
    }

    impl Fake {
        fn new(enabled: bool) -> Self {
            Self {
                enabled: Cell::new(enabled),
                calls: RefCell::new(Vec::new()),
                eval_fails: Cell::new(false),
                fail_next_config: Cell::new(false),
            }
        }

        fn run(&self, args: &[&str]) -> Option<String> {
            self.calls.borrow_mut().push(args.join(" "));
            match args {
                ["-j", "getoption", "decoration:blur:enabled"] => Some(format!(
                    "{{\"option\":\"decoration:blur:enabled\",\"bool\":{},\"set\":true}}",
                    self.enabled.get()
                )),
                ["eval", expr] => {
                    if self.eval_fails.get() {
                        return None;
                    }
                    if expr.contains("decoration = { blur") {
                        if self.fail_next_config.replace(false) {
                            return None;
                        }
                        self.enabled.set(expr.contains("enabled = true"));
                    }
                    Some("ok".to_string())
                }
                _ => None,
            }
        }

        /// How many times the blur option itself was changed (not the rule).
        fn blur_changes(&self) -> usize {
            self.calls
                .borrow()
                .iter()
                .filter(|call| call.starts_with("eval hl.config"))
                .count()
        }

        fn window_rules(&self) -> Vec<String> {
            self.calls
                .borrow()
                .iter()
                .filter(|call| call.starts_with("eval hl.window_rule"))
                .cloned()
                .collect()
        }
    }

    fn scratch(name: &str) -> PathBuf {
        let dir = env::temp_dir().join(format!("minimal-blur-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn context(dir: &Path, signature: &str) -> Context {
        Context {
            signature: signature.to_string(),
            runtime: Some(dir.to_path_buf()),
        }
    }

    #[test]
    fn off_turns_blur_off_writes_the_marker_and_makes_windows_opaque() {
        let dir = scratch("off");
        let marker = dir.join(MARKER_NAME);
        let fake = Fake::new(true);
        let run = |args: &[&str]| fake.run(args);
        let ctx = context(&dir, "instance-a");

        apply(&run, &ctx, "off");

        assert!(!fake.enabled.get(), "blur must be off on battery");
        assert_eq!(fs::read_to_string(&marker).unwrap(), "instance-a\n");
        assert_eq!(
            fake.window_rules(),
            vec!["eval hl.window_rule({ name = \"minimal_unblurred_opaque\", enabled = true })"]
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_second_off_does_not_touch_the_configuration_again() {
        let dir = scratch("off-twice");
        let fake = Fake::new(true);
        let run = |args: &[&str]| fake.run(args);
        let ctx = context(&dir, "instance-a");

        apply(&run, &ctx, "off");
        apply(&run, &ctx, "off");

        assert_eq!(fake.blur_changes(), 1);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn on_restores_blur_and_removes_the_marker() {
        let dir = scratch("on");
        let marker = dir.join(MARKER_NAME);
        let fake = Fake::new(true);
        let run = |args: &[&str]| fake.run(args);
        let ctx = context(&dir, "instance-a");

        apply(&run, &ctx, "off");
        apply(&run, &ctx, "on");

        assert!(fake.enabled.get(), "AC power must restore blur");
        assert!(!marker.exists(), "the marker goes once blur is restored");
        assert_eq!(
            fake.window_rules().last().unwrap(),
            "eval hl.window_rule({ name = \"minimal_unblurred_opaque\", enabled = false })"
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn blur_that_was_already_off_is_never_switched_on() {
        let dir = scratch("already-off");
        let marker = dir.join(MARKER_NAME);
        let fake = Fake::new(false);
        let run = |args: &[&str]| fake.run(args);
        let ctx = context(&dir, "instance-a");

        apply(&run, &ctx, "off");
        assert!(
            !marker.exists(),
            "nothing to remember when blur was already off"
        );
        assert_eq!(fake.blur_changes(), 0);

        apply(&run, &ctx, "on");
        assert!(
            !fake.enabled.get(),
            "blur the user turned off must stay off"
        );
        assert_eq!(fake.blur_changes(), 0);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn on_without_a_marker_leaves_blur_alone() {
        let dir = scratch("no-marker");
        let fake = Fake::new(true);
        let run = |args: &[&str]| fake.run(args);

        apply(&run, &context(&dir, "instance-a"), "on");

        assert!(fake.enabled.get());
        assert_eq!(fake.blur_changes(), 0);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_marker_from_another_instance_is_cleared_without_touching_blur() {
        let dir = scratch("stale-marker");
        let marker = dir.join(MARKER_NAME);
        fs::write(&marker, "instance-old\n").unwrap();
        let fake = Fake::new(false);
        let run = |args: &[&str]| fake.run(args);

        apply(&run, &context(&dir, "instance-new"), "on");

        assert!(!marker.exists(), "a stale marker must be removed");
        assert_eq!(fake.blur_changes(), 0, "another session's blur stays off");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_missing_signature_or_runtime_directory_does_nothing() {
        let dir = scratch("no-env");
        let fake = Fake::new(true);
        let run = |args: &[&str]| fake.run(args);

        apply(&run, &context(&dir, ""), "off");
        let no_runtime = Context {
            signature: "instance-a".to_string(),
            runtime: None,
        };
        apply(&run, &no_runtime, "off");

        assert!(fake.enabled.get());
        assert_eq!(fake.blur_changes(), 0);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_failed_eval_leaves_no_marker_to_restore_from() {
        let dir = scratch("eval-fails");
        let marker = dir.join(MARKER_NAME);
        let fake = Fake::new(true);
        fake.eval_fails.set(true);
        let run = |args: &[&str]| fake.run(args);

        apply(&run, &context(&dir, "instance-a"), "off");

        assert!(!marker.exists());
        assert!(fake.enabled.get());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_failed_restore_keeps_the_marker_for_the_next_attempt() {
        let dir = scratch("restore-fails");
        let marker = dir.join(MARKER_NAME);
        let fake = Fake::new(true);
        let run = |args: &[&str]| fake.run(args);
        let ctx = context(&dir, "instance-a");
        apply(&run, &ctx, "off");

        fake.fail_next_config.set(true);
        apply(&run, &ctx, "on");

        assert!(
            marker.exists(),
            "the marker must stay so blur is restored later"
        );
        assert!(!fake.enabled.get());

        apply(&run, &ctx, "on");
        assert!(fake.enabled.get());
        assert!(!marker.exists());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn status_reads_both_getoption_shapes_and_rejects_garbage() {
        let int_one = |_: &[&str]| Some("{\"int\":1}".to_string());
        let int_zero = |_: &[&str]| Some("{\"int\":0}".to_string());
        let bool_true = |_: &[&str]| Some("{\"bool\":true}".to_string());
        let bool_false = |_: &[&str]| Some("{\"bool\":false}".to_string());
        let garbage = |_: &[&str]| Some("not json".to_string());
        let other_shape = |_: &[&str]| Some("{\"float\":1.0}".to_string());
        let failed: fn(&[&str]) -> Option<String> = |_| None;

        assert_eq!(blur_enabled_with(&int_one), Some(true));
        assert_eq!(blur_enabled_with(&int_zero), Some(false));
        assert_eq!(blur_enabled_with(&bool_true), Some(true));
        assert_eq!(blur_enabled_with(&bool_false), Some(false));
        assert_eq!(blur_enabled_with(&garbage), None);
        assert_eq!(blur_enabled_with(&other_shape), None);
        assert_eq!(blur_enabled_with(&failed), None);
    }

    #[test]
    fn an_unknown_mode_is_a_usage_error() {
        assert!(blur("bogus").is_err());
        assert!(blur("").is_err());
    }
}
