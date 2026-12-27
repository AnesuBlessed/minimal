//! Both inotify workers must deliver changes while daemon recovery is idle.
use std::{
    fs,
    path::PathBuf,
    process::{Child, Command},
    thread,
    time::{Duration, Instant},
};

struct Fixture(PathBuf, Child);

impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = self.1.kill();
        let _ = self.1.wait();
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn one_watcher_refreshes_the_library_and_marks_rofi_dirty() {
    let home = std::env::temp_dir().join(format!("minimal-watch-{}", std::process::id()));
    fs::create_dir(&home).unwrap();
    let apps = home.join("data/applications");
    let library = home.join("Pictures/Wallpapers");
    for dir in [
        &apps,
        &library,
        &home.join(".cache"),
        &home.join(".local/state/minimal"),
    ] {
        fs::create_dir_all(dir).unwrap();
    }
    fs::write(home.join(".cache/rofi-drun-desktop.cache"), []).unwrap();
    let output = home.join("events");
    let child = Command::new(env!("CARGO_BIN_EXE_minimal-native"))
        .arg("watch")
        .env_clear()
        .env("HOME", &home)
        .env("PATH", &home)
        .env("XDG_DATA_HOME", home.join("data"))
        .env("XDG_DATA_DIRS", home.join("empty"))
        .stdout(fs::File::create(&output).unwrap())
        .spawn()
        .unwrap();
    let mut fixture = Fixture(home.clone(), child);
    let deadline = Instant::now() + Duration::from_secs(8);
    // Repeat after the debounce period in case the initial writes race startup.
    loop {
        fs::write(apps.join("example.desktop"), "[Desktop Entry]\n").unwrap();
        image::RgbImage::new(16, 16)
            .save(library.join("example.png"))
            .unwrap();
        thread::sleep(Duration::from_millis(1100));
        assert!(fixture.1.try_wait().unwrap().is_none());
        if home.join(".cache/rofi-drun-desktop.cache.dirty").is_file()
            && fs::read_to_string(&output)
                .unwrap()
                .lines()
                .any(|line| line == "LIBRARY=changed")
        {
            break;
        }
        assert!(Instant::now() < deadline, "missing library or Rofi event");
    }
}
