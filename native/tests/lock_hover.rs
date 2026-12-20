//! Exercise the wrapper and watcher against a private compositor socket.
use std::{
    fs,
    io::{self, Read, Write},
    os::unix::{fs::symlink, net::UnixListener},
    path::PathBuf,
    process::{Child, Command},
    thread,
    time::{Duration, Instant},
};

struct Watcher(Child, PathBuf);
impl Drop for Watcher {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
        let _ = fs::remove_dir_all(&self.1);
    }
}

#[test]
fn publishes_only_changed_cells_and_clears_an_unavailable_pointer() {
    let run = std::env::temp_dir().join(format!("minimal-hover-test-{}", std::process::id()));
    fs::create_dir(&run).unwrap();
    fs::create_dir_all(run.join("hypr/test")).unwrap();
    let listener = UnixListener::bind(run.join("hypr/test/.socket.sock")).unwrap();
    listener.set_nonblocking(true).unwrap();
    for sub in ["scripts", "build"] {
        fs::create_dir(run.join(sub)).unwrap();
    }
    let wrapper = run.join("scripts/lock-hover.sh");
    fs::copy(
        concat!(env!("CARGO_MANIFEST_DIR"), "/../scripts/lock-hover.sh"),
        &wrapper,
    )
    .unwrap();
    symlink(
        env!("CARGO_BIN_EXE_minimal-native"),
        run.join("build/minimal-native"),
    )
    .unwrap();
    let child = Command::new("sh")
        .arg(wrapper)
        .arg("watch")
        .env_clear()
        .env("PATH", "/usr/bin:/bin")
        .env("HYPRLAND_INSTANCE_SIGNATURE", "test")
        .env("XDG_RUNTIME_DIR", &run)
        .spawn()
        .unwrap();
    let _guard = Watcher(child, run.clone());
    let state = run.join("minimal-lock-hover");
    let deadline = Instant::now() + Duration::from_secs(8);
    let mut tick = 0;
    let mut first = None;
    loop {
        assert!(
            Instant::now() < deadline,
            "watcher timed out at sample {tick}"
        );
        let (mut client, _) = match listener.accept() {
            Ok(pair) => pair,
            Err(e) if e.kind() == io::ErrorKind::WouldBlock => {
                thread::sleep(Duration::from_millis(5));
                continue;
            }
            Err(e) => panic!("{e}"),
        };
        client
            .set_read_timeout(Some(Duration::from_secs(1)))
            .unwrap();
        let mut request = [0; 32];
        let n = client.read(&mut request).unwrap();
        match &request[..n] {
            b"j/monitors" => client
                .write_all(br#"[{"x":0,"y":0,"width":1280,"height":720}]"#)
                .unwrap(),
            b"j/cursorpos" => {
                match tick {
                    0 => (),
                    1 => {
                        assert_eq!(fs::read_to_string(&state).unwrap(), "4\n");
                        first = Some(fs::metadata(&state).unwrap().modified().unwrap());
                    }
                    2 => {
                        assert_eq!(
                            first.unwrap(),
                            fs::metadata(&state).unwrap().modified().unwrap()
                        );
                        tick += 1;
                        continue; // Drop the socket without a response.
                    }
                    _ => {
                        assert_eq!(fs::read_to_string(&state).unwrap(), "0\n");
                        break;
                    }
                }
                client.write_all(br#"{"x":1214,"y":650}"#).unwrap();
                tick += 1;
            }
            other => panic!("unexpected request {other:?}"),
        }
    }
}
