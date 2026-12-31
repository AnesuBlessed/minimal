//! End-to-end transaction checks with a fake wallpaper daemon and isolated XDG roots.
use image::{Rgb, RgbImage};
use std::{
    fs,
    os::unix::fs::{MetadataExt, PermissionsExt},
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
            "minimal-wall-test-{}-{}",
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
            ("hyprctl", r#"#!/bin/sh
if [ "$1" = monitors ]; then
    echo query >> "$MOCK_LOG.monitors"
    echo '[{"name":"DP-1","focused":true,"width":32,"height":24}]'
fi
exit 0
"#),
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
        Command::new(env!("CARGO_BIN_EXE_minimal-native"))
            .args(args)
            .env("PATH", path)
            .env("HOME", self.root.join("home"))
            .env("XDG_CONFIG_HOME", self.root.join("config"))
            .env("XDG_CACHE_HOME", self.root.join("cache"))
            .env("XDG_STATE_HOME", self.root.join("state"))
            .env("MINIMAL_ROOT", self.root.join("repo"))
            .env("MINIMAL_SHARED_DIR", self.root.join("shared"))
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
fn thumbnail_cache_tracks_replacement_removal_and_duplicate_names() {
    let f = Fixture::new();
    let library = f.root.join("home/Pictures/Wallpapers");
    let cards = f.root.join("cache/minimal/thumbs");
    let index = f.root.join("cache/minimal/picker");
    for (album, width) in [("A", 30), ("B", 50)] {
        fs::create_dir_all(library.join(album)).unwrap();
        RgbImage::new(width, 10)
            .save(library.join(album).join("photo.png"))
            .unwrap();
    }
    let scan = || {
        let output = f.run(&["wallpaper", "thumbs"]);
        assert_success(&output);
        String::from_utf8(output.stdout).unwrap()
    };
    assert!(scan().contains("THUMBS=2"));
    assert!(scan().contains("THUMBS=0"));
    // Cards keep the source filename, but their contents are always JPEG.
    let dimensions = || {
        image::ImageReader::open(cards.join("photo.png"))
            .unwrap()
            .with_guessed_format()
            .unwrap()
            .into_dimensions()
            .unwrap()
    };
    assert_eq!(dimensions(), (30, 10));
    fs::write(index.join(".current"), "keep").unwrap();
    fs::write(cards.join("unrelated"), "keep").unwrap();

    // Replace a file under the same name, then drop it. The older photo
    // from B now occupies A's slot and must get its own preview there.
    std::thread::sleep(std::time::Duration::from_millis(25));
    RgbImage::new(40, 10)
        .save(library.join("A/photo.png"))
        .unwrap();
    assert!(scan().contains("THUMBS=1"));
    assert_eq!(dimensions(), (40, 10));
    fs::remove_file(library.join("A/photo.png")).unwrap();
    assert!(scan().contains("THUMBS=1"));
    assert_eq!(dimensions(), (50, 10));
    assert!(!cards.join("photo-2.png").exists());
    assert!(cards.join("unrelated").exists());
    assert!(index.join(".current").exists());
}

#[test]
fn short_video_uses_first_frame_and_keeps_only_one_card() {
    let f = Fixture::new();
    let library = f.root.join("home/Pictures/Wallpapers");
    fs::create_dir_all(&library).unwrap();
    fs::write(library.join("short.mp4"), "clip").unwrap();
    for (name, body) in [
        ("mpvpaper", "exit 0"),
        (
            "ffmpeg",
            r#"for arg; do target=$arg; done
            [ "$5" = "-ss" ] && [ "$6" = "0" ] || exit 0
            printf preview > "$target""#,
        ),
    ] {
        let path = f.bin.join(name);
        fs::write(&path, format!("#!/bin/sh\n{body}\n")).unwrap();
        fs::set_permissions(path, fs::Permissions::from_mode(0o755)).unwrap();
    }
    assert_success(&f.run(&["wallpaper", "thumbs"]));
    assert_eq!(f.read("cache/minimal/thumbs/short.jpg"), b"preview");
    assert_eq!(
        fs::read_dir(f.root.join("cache/minimal/thumbs"))
            .unwrap()
            .count(),
        1
    );
}

#[test]
fn published_lock_images_match_but_do_not_share_an_inode() {
    let f = Fixture::new();
    assert_success(&f.set("old.png"));
    let private = f.root.join("cache/minimal/wall.lock.png");
    let shared = f.root.join("shared/lock-bg.png");
    let identity = |path: &Path| {
        let meta = fs::symlink_metadata(path).unwrap();
        assert!(meta.is_file());
        (meta.dev(), meta.ino())
    };
    assert_eq!(fs::read(&private).unwrap(), fs::read(&shared).unwrap());
    assert_ne!(identity(&private), identity(&shared));
}

#[test]
fn unchanged_login_and_repaint_reuse_only_the_finished_images() {
    let f = Fixture::new();
    assert_success(&f.set("old.png"));
    let targets = [
        "cache/minimal/wall.lock.png",
        "cache/minimal/wall.launcher.png",
        "cache/minimal/wall.clipboard.frame.png",
        "cache/minimal/avatar.png",
        "shared/lock-bg.png",
        "shared/avatar.png",
        "cache/minimal/wall-crops.json",
    ];
    let inodes = || targets.map(|name| fs::metadata(f.root.join(name)).unwrap().ino());
    let before = inodes();

    // The image can stay the same while the user's colour preference changes.
    fs::create_dir_all(f.root.join("config/minimal")).unwrap();
    fs::write(
        f.root.join("config/minimal/settings.json"),
        r##"{"appearance":{"themeSourceMode":"color","themeSourceColor":"#be74dd"}}"##,
    )
    .unwrap();
    fs::write(&f.log, "").unwrap();
    assert_success(&f.run(&["wallpaper", "ensure"]));
    assert_eq!(inodes(), before);
    assert_eq!(f.read("cache/minimal/current_seed"), b"#be74dd\n");
    assert_success(&f.run(&["wallpaper", "repaint"]));
    assert_eq!(inodes(), before);
    let shown = fs::read_to_string(&f.log).unwrap();
    assert_eq!(
        shown
            .lines()
            .filter(|line| line.ends_with("old.png"))
            .count(),
        2
    );

    // An all-output request already queried the geometry. A targeted
    // request must still obtain it separately when naming its one output.
    let queries = || {
        f.read("renderer.log.monitors")
            .iter()
            .filter(|&&b| b == b'\n')
            .count()
    };
    assert_eq!(queries(), 3);
    let targeted = f.run(&[
        "wallpaper",
        "set",
        f.wallpaper("old.png").to_str().unwrap(),
        "--monitor",
        "DP-1",
        "--reduced-motion",
        "--preview-palette",
    ]);
    assert_success(&targeted);
    assert!(String::from_utf8_lossy(&targeted.stdout).contains("PREVIEW="));
    assert_eq!(queries(), 4);
    assert_eq!(inodes(), before);

    // An explicit repair still rewrites images and establishes a new record.
    assert_success(&f.run(&["align"]));
    let rebuilt = inodes();
    assert_ne!(before[0], rebuilt[0]);
    assert_success(&f.run(&["wallpaper", "repaint"]));
    assert_eq!(inodes(), rebuilt);
}

#[test]
fn repaint_follows_geometry_avatar_and_source_replacements() {
    let f = Fixture::new();
    assert_success(&f.set("old.png"));
    let repaint = || assert_success(&f.run(&["wallpaper", "repaint"]));
    let lock = f.root.join("cache/minimal/wall.lock.png");
    let monitor = |geometry: &str| {
        fs::write(
            f.bin.join("hyprctl"),
            format!("#!/bin/sh\nif [ \"$1\" = monitors ]; then echo '[{geometry}]'; fi\n"),
        )
        .unwrap();
    };
    let inode = fs::metadata(&lock).unwrap().ino();
    monitor(r#"{"width":32,"height":24,"scale":1.25}"#);
    repaint();
    assert_ne!(inode, fs::metadata(&lock).unwrap().ino());
    monitor(r#"{"width":32,"height":24,"scale":1.25,"transform":1}"#);
    repaint();
    assert_eq!(image::image_dimensions(&lock).unwrap(), (24, 32));

    let custom = f.root.join("config/minimal/avatar.png");
    fs::create_dir_all(custom.parent().unwrap()).unwrap();
    let avatar = || f.read("cache/minimal/avatar.png");
    let initial = avatar();
    fs::copy(f.wallpaper("new.png"), &custom).unwrap();
    repaint();
    let changed = avatar();
    assert_ne!(initial, changed);
    assert_eq!(changed, f.read("shared/avatar.png"));
    fs::copy(f.wallpaper("fail.png"), &custom).unwrap();
    repaint();
    assert_ne!(changed, avatar());
    fs::remove_file(&custom).unwrap();
    repaint();
    assert_eq!(initial, avatar());

    // Repainting bypasses palette lookup. It must still revalidate the source.
    let old = fs::read(&lock).unwrap();
    let source = f.wallpaper("old.png");
    let modified = fs::metadata(&source).unwrap().modified().unwrap();
    fs::rename(f.wallpaper("new.png"), &source).unwrap();
    fs::File::open(&source)
        .unwrap()
        .set_modified(modified)
        .unwrap();
    repaint();
    assert_ne!(old, fs::read(&lock).unwrap());
    assert_eq!(fs::read(&lock).unwrap(), f.read("shared/lock-bg.png"));
}

#[test]
fn missing_or_edited_crops_are_repaired_and_the_record_is_optional() {
    let f = Fixture::new();
    assert_success(&f.set("old.png"));
    let repaint = || assert_success(&f.run(&["wallpaper", "repaint"]));
    let private = f.root.join("cache/minimal/wall.launcher.png");
    let expected = fs::read(&private).unwrap();
    fs::write(&private, b"damaged").unwrap();
    repaint();
    assert_eq!(expected, fs::read(&private).unwrap());

    let mirror = f.root.join("shared/lock-bg.png");
    fs::remove_file(&mirror).unwrap();
    repaint();
    assert_eq!(
        fs::read(&mirror).unwrap(),
        f.read("cache/minimal/wall.lock.png")
    );
    let other = f.root.join("untouched.png");
    fs::rename(&private, &other).unwrap();
    std::os::unix::fs::symlink(&other, &private).unwrap();
    repaint();
    assert!(private.symlink_metadata().unwrap().is_file());
    assert_eq!(expected, fs::read(&other).unwrap());

    let record = f.root.join("cache/minimal/wall-crops.json");
    let valid = fs::read(&record).unwrap();
    fs::write(&record, vec![b'x'; valid.len()]).unwrap();
    let inode = fs::metadata(&private).unwrap().ino();
    repaint();
    assert_ne!(inode, fs::metadata(&private).unwrap().ino());
    fs::remove_file(&record).unwrap();
    fs::create_dir(&record).unwrap();
    assert_success(&f.set("old.png"));
    assert!(record.is_dir());
    assert_eq!(expected, fs::read(&private).unwrap());
}

#[test]
fn failed_renderer_and_preflight_keep_old_wallpaper_and_artifacts() {
    let f = Fixture::new();
    let success = f.set("old.png");
    assert_success(&success);
    assert!(!String::from_utf8_lossy(&success.stdout).contains("PREVIEW="));
    assert!(String::from_utf8_lossy(&success.stdout).contains("COMMITTED=true"));
    assert!(
        !f.root.join("renderer.log.notify").exists(),
        "successful wallpaper changes should be silent"
    );
    let paths = [
        "state/minimal/current_wallpaper",
        "state/minimal/palette.json",
        "cache/minimal/wall.lock.png",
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
    assert!(!f.root.join("state/minimal/pending-transaction").exists());

    // A non-file destination fails while the files are prepared. The new
    // picture is shown first (that is what makes a change feel instant), so
    // the old one must be put back on screen and on disk.
    let foot = f.root.join("config/foot/colors.ini");
    let backup = f.root.join("config/foot/saved-colors.ini");
    fs::rename(&foot, &backup).unwrap();
    fs::create_dir(&foot).unwrap();
    assert!(!f.set("new.png").status.success());
    let log = fs::read_to_string(&f.log).unwrap();
    assert!(log.lines().last().unwrap().ends_with("old.png"));
    assert_eq!(f.read("state/minimal/current_wallpaper"), before[0]);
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
    assert!(!f.root.join("state/minimal/current_wallpaper").exists());
    assert!(!f.root.join("state/minimal/pending-transaction").exists());
}

#[test]
fn wallpaper_seed_survives_a_custom_palette_and_expires_with_the_source() {
    let f = Fixture::new();
    fs::create_dir_all(f.root.join("config/minimal")).unwrap();
    fs::write(
        f.root.join("config/minimal/settings.json"),
        r##"{"appearance":{"themeSourceMode":"color","themeSourceColor":"#be74dd"}}"##,
    )
    .unwrap();
    let palette = || -> String {
        let doc: serde_json::Value =
            serde_json::from_slice(&f.read("state/minimal/palette.json")).unwrap();
        doc["seed"].as_str().unwrap().to_owned()
    };
    let memo = f.root.join("cache/minimal/image-seed.json");
    assert_success(&f.set("old.png"));
    assert_eq!(palette(), "#be74dd");
    assert_eq!(f.read("cache/minimal/current_seed"), b"#be74dd\n");
    let entry = fs::metadata(&memo).unwrap();
    assert_success(&f.run(&["theme", "refresh"]));
    assert_eq!(palette(), "#b05070");
    assert_eq!(fs::metadata(&memo).unwrap().ino(), entry.ino());

    // Preserve the old mtime, as a file synchronization tool might.
    let source = f.wallpaper("old.png");
    let modified = fs::metadata(&source).unwrap().modified().unwrap();
    fs::rename(f.wallpaper("new.png"), &source).unwrap();
    fs::File::open(&source)
        .unwrap()
        .set_modified(modified)
        .unwrap();
    assert_success(&f.run(&["theme", "refresh"]));
    assert_eq!(palette(), "#10a050");

    // An in-place edit also needs a fresh seed.
    fs::copy(f.wallpaper("fail.png"), &source).unwrap();
    assert_success(&f.run(&["theme", "refresh"]));
    assert_eq!(palette(), "#3040d0");
}

#[test]
fn invalid_or_unwritable_image_seed_cache_is_optional() {
    let f = Fixture::new();
    assert_success(&f.set("old.png"));
    let expected = f.read("state/minimal/palette.json");
    let memo = f.root.join("cache/minimal/image-seed.json");
    let mut entry: serde_json::Value = serde_json::from_slice(&fs::read(&memo).unwrap()).unwrap();
    entry["seed"] = "#zzzzzz".into();
    fs::write(&memo, entry.to_string()).unwrap();
    assert_success(&f.run(&["theme", "refresh"]));
    assert_eq!(f.read("state/minimal/palette.json"), expected);
    fs::remove_file(&memo).unwrap();
    fs::create_dir(&memo).unwrap();
    assert_success(&f.run(&["theme", "refresh"]));
    assert_eq!(f.read("state/minimal/palette.json"), expected);
    assert!(memo.is_dir());
}

#[test]
fn dark_apps_do_not_change_the_shells_light_palette() {
    let f = Fixture::new();
    fs::create_dir_all(f.root.join("config/minimal")).unwrap();
    fs::write(
        f.root.join("config/minimal/settings.json"),
        r#"{"appearance":{"mode":"light"}}"#,
    )
    .unwrap();
    assert_success(&f.run(&["theme", "color", "#8844cc"]));
    let palette: serde_json::Value =
        serde_json::from_slice(&f.read("state/minimal/palette.json")).unwrap();
    assert_eq!(palette["mode"], "light");
    let dark_bg = palette["dark"]["surface"]
        .as_str()
        .unwrap()
        .trim_start_matches('#');
    let light_bg = palette["light"]["surface"]
        .as_str()
        .unwrap()
        .trim_start_matches('#');
    let foot = String::from_utf8(f.read("config/foot/colors.ini")).unwrap();
    assert!(foot.contains(&format!("background={dark_bg}")));
    let rofi = String::from_utf8(f.read("cache/minimal/theme-override.rasi")).unwrap();
    assert!(rofi.contains(&format!("main-bg:   #{dark_bg}e6")));
    fs::create_dir_all(f.root.join("state/minimal/app-theme")).unwrap();
    fs::write(f.root.join("state/minimal/app-theme/disabled"), "").unwrap();
    assert_success(&f.run(&["theme", "color", "#8844cc"]));
    let foot = String::from_utf8(f.read("config/foot/colors.ini")).unwrap();
    assert!(foot.contains(&format!("background={light_bg}")));
}

#[test]
fn opt_in_preview_matches_the_published_document() {
    let f = Fixture::new();
    let path = f.wallpaper("new.png");
    let output = f.run(&[
        "wallpaper",
        "set",
        path.to_str().unwrap(),
        "--reduced-motion",
        "--preview-palette",
    ]);
    assert_success(&output);
    let stdout = String::from_utf8(output.stdout).unwrap();
    let mut lines = stdout.lines();
    let preview = lines.next().unwrap().strip_prefix("PREVIEW=").unwrap();
    assert!(lines.any(|line| line == "COMMITTED=true"));
    let preview: serde_json::Value = serde_json::from_str(preview).unwrap();
    let published: serde_json::Value =
        serde_json::from_slice(&f.read("state/minimal/palette.json")).unwrap();
    assert_eq!(preview, published);
}

#[test]
fn probe_reports_failed_writes_without_aborting() {
    let probe = || {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_minimal-native"));
        cmd.env_clear()
            .env("PATH", "/nonexistent")
            .args(["wallpaper", "probe"]);
        cmd
    };
    let output = probe().output().unwrap();
    assert!(output.status.success());
    assert_eq!(output.stdout, b"STATE=missing\n");

    let (reader, writer) = std::io::pipe().unwrap();
    drop(reader);
    let full = fs::File::options().write(true).open("/dev/full").unwrap();
    for sink in [std::process::Stdio::from(writer), full.into()] {
        let output = probe().stdout(sink).output().unwrap();
        assert_eq!(output.status.code(), Some(1));
        assert!(String::from_utf8_lossy(&output.stderr).contains("Minimal-Native Error"));
    }
}
