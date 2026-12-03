//! End-to-end transaction checks with a fake wallpaper daemon and isolated XDG roots.
use image::{Rgb, RgbImage};
use std::{
    fs,
    os::unix::fs::PermissionsExt,
    path::{Path, PathBuf},
    process::{Command, Output},
    sync::atomic::{AtomicUsize, Ordering},
};
static NEXT: AtomicUsize = AtomicUsize::new(0);

struct Fixture {
    root: PathBuf,
    bin: PathBuf,
    log: PathBuf,
}
impl Fixture {
    fn new() -> Self {
        let root = std::env::temp_dir().join(format!(
            "zenith-wall-test-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let bin = root.join("bin");
        for dir in [
            "bin",
            "home",
            "config",
            "cache",
            "state",
            "shared",
            "repo/wallpapers",
        ] {
            fs::create_dir_all(root.join(dir)).unwrap();
        }
        let log = root.join("renderer.log");
        for (name, script) in [
            ("awww", "#!/bin/sh\nif [ \"$1\" = img ]; then echo \"$2\" >> \"$MOCK_LOG\"; case \"$2\" in */fail.png) exit 1;; esac; fi\nexit 0\n"),
            ("hyprctl", "#!/bin/sh\nif [ \"$1\" = monitors ]; then echo '[{\"focused\":true,\"width\":32,\"height\":24}]'; fi\nexit 0\n"),
            ("pkill", "#!/bin/sh\nexit 0\n"),
            ("notify-send", "#!/bin/sh\necho notification >> \"$MOCK_LOG.notify\"\nexit 0\n"),
        ] {
            let file = bin.join(name);
            fs::write(&file, script).unwrap();
            fs::set_permissions(file, fs::Permissions::from_mode(0o755)).unwrap();
        }
        for (name, color) in [
            ("old.png", [180, 80, 120]),
            ("new.png", [20, 160, 90]),
            ("fail.png", [60, 70, 220]),
        ] {
            let image = RgbImage::from_pixel(16, 16, Rgb(color));
            image.save(root.join("repo/wallpapers").join(name)).unwrap();
        }
        Self { root, bin, log }
    }
    fn run(&self, args: &[&str]) -> Output {
        let path = format!(
            "{}:{}",
            self.bin.display(),
            std::env::var("PATH").unwrap_or_default()
        );
        Command::new(env!("CARGO_BIN_EXE_zenith-native"))
            .args(args)
            .env("PATH", path)
            .env("HOME", self.root.join("home"))
            .env("XDG_CONFIG_HOME", self.root.join("config"))
            .env("XDG_CACHE_HOME", self.root.join("cache"))
            .env("XDG_STATE_HOME", self.root.join("state"))
            .env("ZENITH_ROOT", self.root.join("repo"))
            .env("ZENITH_SHARED_DIR", self.root.join("shared"))
            .env("MOCK_LOG", &self.log)
            .output()
            .unwrap()
    }
    fn wallpaper(&self, name: &str) -> PathBuf {
        self.root.join("repo/wallpapers").join(name)
    }
    fn set(&self, name: &str) -> Output {
        let wall = self.wallpaper(name);
        self.run(&[
            "wallpaper",
            "set",
            wall.to_str().unwrap(),
            "--reduced-motion",
        ])
    }
    fn read(&self, path: &str) -> Vec<u8> {
        fs::read(self.root.join(path)).unwrap()
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.root);
    }
}

fn assert_success(output: &Output) {
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
}

#[test]
fn failed_renderer_and_preflight_keep_old_wallpaper_and_artifacts() {
    let f = Fixture::new();
    let success = f.set("old.png");
    assert_success(&success);
    assert!(String::from_utf8_lossy(&success.stdout).contains("COMMITTED=true"));
    assert!(!f.root.join("renderer.log.notify").exists(), "successful wallpaper changes should be silent");
    let paths = [
        "state/zenith/current_wallpaper",
        "state/zenith/palette.json",
        "cache/zenith/wall.lock.png",
        "config/hypr/colors.lua",
        "config/foot/colors.ini",
        "shared/lock-bg.png",
        "shared/palette.qml",
    ];
    let before: Vec<_> = paths.iter().map(|p| f.read(p)).collect();
    let failed = f.set("fail.png");
    assert!(!failed.status.success());
    for (path, original) in paths.iter().zip(&before) {
        assert_eq!(&f.read(path), original, "{path}");
    }
    let log = fs::read_to_string(&f.log).unwrap();
    assert!(log.lines().last().unwrap().ends_with("old.png"));
    assert!(!f.root.join("state/zenith/pending-transaction").exists());

    // A non-file destination fails during preparation, before the daemon is called.
    let foot = f.root.join("config/foot/colors.ini");
    let backup = f.root.join("config/foot/saved-colors.ini");
    fs::rename(&foot, &backup).unwrap();
    fs::create_dir(&foot).unwrap();
    let old_log = fs::read(&f.log).unwrap();
    assert!(!f.set("new.png").status.success());
    assert_eq!(fs::read(&f.log).unwrap(), old_log);
    assert_eq!(f.read("state/zenith/current_wallpaper"), before[0]);
    assert!(Path::new(&foot).is_dir());
}

#[test]
fn first_selection_uses_daemon_image_as_rollback_when_unambiguous() {
    let f = Fixture::new();
    let awww = f.bin.join("awww");
    let script = format!(
        "#!/bin/sh\nif [ \"$1\" = query ]; then printf '%s\\n' 'HDMI-A-1: 1920x1080, scale: 1, currently displaying: image: {}'; elif [ \"$1\" = img ]; then echo \"$2\" >> \"$MOCK_LOG\"; case \"$2\" in */fail.png) exit 1;; esac; fi\nexit 0\n",
        f.wallpaper("old.png").display());
    fs::write(&awww, script).unwrap();
    fs::set_permissions(&awww, fs::Permissions::from_mode(0o755)).unwrap();
    let pgrep = f.bin.join("pgrep");
    fs::write(&pgrep, "#!/bin/sh\nexit 1\n").unwrap();
    fs::set_permissions(pgrep, fs::Permissions::from_mode(0o755)).unwrap();

    assert!(!f.set("fail.png").status.success());
    let log = fs::read_to_string(&f.log).unwrap();
    assert!(log.lines().last().unwrap().ends_with("old.png"));
    assert!(!f.root.join("state/zenith/current_wallpaper").exists());
    assert!(!f.root.join("state/zenith/pending-transaction").exists());
}
