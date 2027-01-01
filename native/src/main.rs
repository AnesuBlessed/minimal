mod blur;
mod clipboard;
mod config;
mod daemon_watch;
mod library_watch;
mod lock_date;
mod lock_hover;
mod notify;
mod palette;
mod resample;
mod resident;
mod rofi_cache_watch;
mod sensors;
mod theme;
mod thumbs;
mod transaction;
mod wallpaper;
mod wallpaper_align;
mod watch;

use config::*;
use std::io::{self, Write};
use std::os::unix::ffi::OsStrExt;
use std::path::PathBuf;

// FFI to the C helper binaries, compiled into a static library by build.rs.
// Each C file's main() was renamed so all five live in one binary.
extern "C" {
    fn ctl_main(argc: i32, argv: *mut *mut std::ffi::c_char) -> i32;
    fn usbd_main(argc: i32, argv: *mut *mut std::ffi::c_char) -> i32;
    fn polkit_main(argc: i32, argv: *mut *mut std::ffi::c_char) -> i32;
    fn notifyctl_main(argc: i32, argv: *mut *mut std::ffi::c_char) -> i32;
    fn audio_main(argc: i32, argv: *mut *mut std::ffi::c_char) -> i32;
    fn bench_main(argc: i32, argv: *mut *mut std::ffi::c_char) -> i32;
}

/// Run a C main function with the subcommand name removed from argv.
///
/// The C helpers read their own command from `argv[1]`, so `minimal-native
/// usbd` must call `usbd_main` with `["minimal-native"]` — not with
/// `["minimal-native", "usbd"]`, which the helper would mistake for its
/// command (and reject).
fn run_c_main(c_main: unsafe extern "C" fn(i32, *mut *mut std::ffi::c_char) -> i32) -> Result {
    use std::ffi::CString;

    let argv: Vec<std::ffi::OsString> = std::env::args_os()
        .enumerate()
        .filter(|(index, _)| *index != 1)
        .map(|(_, arg)| arg)
        .collect();
    let c_argv: Vec<CString> = argv
        .iter()
        .map(|s| CString::new(s.as_bytes().to_vec()).unwrap())
        .collect();
    let mut c_ptrs: Vec<*mut std::ffi::c_char> = c_argv
        .iter()
        .map(|s| s.as_ptr() as *mut std::ffi::c_char)
        .collect();
    let code = unsafe { c_main(c_ptrs.len() as i32, c_ptrs.as_mut_ptr()) };
    if code == 0 {
        Ok(())
    } else {
        Err(error(format!("C helper exited with code {code}")))
    }
}

/// Lossy UTF-8 view of process arguments. `std::env::args()` panics on a
/// non-UTF-8 argument (a wallpaper file name with raw bytes, say); the C
/// helpers already take the raw `args_os()` bytes, and the Rust
/// subcommands must fail soft the same way instead of aborting. A path with
/// invalid bytes becomes its lossy rendering, which then simply misses.
fn lossy_strings<I>(args: I) -> Vec<String>
where
    I: IntoIterator<Item = std::ffi::OsString>,
{
    args.into_iter()
        .map(|arg| arg.to_string_lossy().into_owned())
        .collect()
}

fn main() {
    let args: Vec<String> = lossy_strings(std::env::args_os().skip(1));
    if let Err(e) = dispatch(&args) {
        // A disappearing panel can close both pipes before the helper exits.
        // Do not turn a failed status write into a second panic on stderr.
        let _ = writeln!(io::stderr().lock(), "Minimal-Native Error: {e}");
        std::process::exit(1);
    }
}

fn flag(args: &[String], name: &str) -> Option<String> {
    let index = args.iter().position(|a| a.as_str() == name)?;
    args.get(index + 1).cloned()
}

/// Value-taking options of `wallpaper set`. Their values are never taken for
/// the wallpaper path.
const SET_VALUE_FLAGS: [&str; 3] = ["--transition", "--duration", "--monitor"];

/// Positional arguments with the value options above removed. `--` ends option
/// parsing, so a file whose name starts with a dash can be passed after it.
/// Without this, `wallpaper set --transition fade wall.png` (the option order
/// the help text invites) treated `--transition` as the wallpaper path.
fn positionals<'a>(args: &'a [String], value_flags: &[&str]) -> Vec<&'a str> {
    let mut out = Vec::new();
    let mut iter = args.iter();
    let mut literal = false;
    // A `for` loop borrows the iterator for the whole body, so the value of a
    // value option could not be consumed here.
    while let Some(arg) = iter.next() {
        if !literal && arg.as_str() == "--" {
            literal = true;
            continue;
        }
        if !literal && value_flags.contains(&arg.as_str()) {
            // Drop the option's value, whether or not it is present.
            let _ = iter.next();
            continue;
        }
        if !literal && arg.starts_with("--") {
            continue;
        }
        out.push(arg.as_str());
    }
    out
}

fn dispatch(args: &[String]) -> Result {
    let (cmd, rest) = args
        .split_first()
        .map(|(c, r)| (c.as_str(), r))
        .unwrap_or(("help", &[]));

    match cmd {
        "resident-index" => resident::index(rest),
        "clipboard-previews" => clipboard::previews(rest),
        "clipboard-mode" => clipboard::clipboard_mode(),
        "lock-hover" => lock_hover::watch(),
        "watch" => watch::watch(),
        "wallpaper" => {
            let sub = rest.first().map(String::as_str).unwrap_or("list");
            match sub {
                "list" => {
                    // `path<TAB>thumb`: the island gallery decodes the shared
                    // 500px JPEG thumbnails instead of the full originals.
                    // One discovery feeds both columns: a second walk cost a
                    // full library scan on every picker refresh, and a file
                    // that appeared between the two walks could pair an entry
                    // with the wrong thumbnail name.
                    let items = wallpaper::discover();
                    let names = thumbs::unique_names_for(&items);
                    let mut out = io::BufWriter::new(io::stdout().lock());
                    for (item, name) in items.iter().zip(names.iter()) {
                        let thumb = thumbs::card_name(name);
                        writeln!(out, "{}\t{}", item.path.display(), thumb)?;
                    }
                    out.flush()?;
                    Ok(())
                }
                "list-long" => {
                    let mut out = io::BufWriter::new(io::stdout().lock());
                    for item in wallpaper::discover() {
                        writeln!(
                            out,
                            "{}\t{}\t{}",
                            item.category,
                            item.stem,
                            item.path.display()
                        )?;
                    }
                    out.flush()?;
                    Ok(())
                }
                "current" => {
                    writeln!(io::stdout().lock(), "{}", wallpaper::current())?;
                    Ok(())
                }
                "set" | "apply" => {
                    let path = positionals(&rest[1..], &SET_VALUE_FLAGS)
                        .first()
                        .copied()
                        .ok_or("Expected wallpaper path")?;
                    let transition = flag(rest, "--transition").unwrap_or_else(|| "random".into());
                    let duration = flag(rest, "--duration").unwrap_or_else(|| "1.0".into());
                    let monitor = flag(rest, "--monitor").unwrap_or_default();
                    let reduced = rest.iter().any(|a| a.as_str() == "--reduced-motion");
                    wallpaper::set(
                        &PathBuf::from(path),
                        &transition,
                        &duration,
                        &monitor,
                        reduced,
                        rest.iter().any(|a| a == "--preview-palette"),
                    )
                }
                "random" => wallpaper::apply_random(),
                "probe" => wallpaper::probe(),
                "recover" => {
                    let _lock = MutationLock::acquire()?;
                    wallpaper::recover_pending()?;
                    writeln!(io::stdout().lock(), "RECOVERY=complete")?;
                    Ok(())
                }
                "ensure" => wallpaper::ensure(),
                "repaint" => wallpaper::repaint(),
                "library" => wallpaper::library(),
                // Long-running: restarts the wallpaper daemon if it dies.
                "watch" => daemon_watch::watch(),
                // Long-running: thumbnails new library files as they land.
                "library-watch" => library_watch::watch(),
                "thumbs" => {
                    let force = rest.iter().any(|a| a.as_str() == "--force");
                    wallpaper::thumbnails(force)
                }
                _ => Err(error(format!("Unknown wallpaper subcommand: {sub}"))),
            }
        }
        "notify" => {
            let sub = rest.first().map(String::as_str).unwrap_or("snapshot");
            match sub {
                "daemon" => notify::daemon(),
                "snapshot" => notify::snapshot(),
                _ => Err(error(format!("Unknown notify subcommand: {sub}"))),
            }
        }
        "rofi" => match rest.first().map(String::as_str).unwrap_or("") {
            "cache-watch" => rofi_cache_watch::watch(),
            sub => Err(error(format!("Unknown rofi subcommand: {sub}"))),
        },
        // C helper binaries, now subcommands of the single minimal-native
        // binary. The C code is compiled into a static library by build.rs.
        "ctl" => run_c_main(ctl_main),
        "usbd" => run_c_main(usbd_main),
        "polkit" => run_c_main(polkit_main),
        "notifyctl" => run_c_main(notifyctl_main),
        "audio-watch" => run_c_main(audio_main),
        "bench" => run_c_main(bench_main),
        "align" => {
            let _lock = MutationLock::acquire()?;
            wallpaper::recover_pending()?;
            let current = wallpaper::current();
            if current.is_empty() {
                drop(_lock);
                wallpaper::apply_random()
            } else {
                let visual = text(&state().join("current_wallpaper_image"));
                let target = if visual.is_empty() {
                    PathBuf::from(current)
                } else {
                    PathBuf::from(visual)
                };
                wallpaper_align::Alignment::new(&target, None).rebuild()
            }
        }
        "blur" => {
            let sub = rest.first().map(String::as_str).unwrap_or("");
            blur::blur(sub).map_err(|e| -> Box<dyn std::error::Error> { e.into() })
        }
        "sensors" => sensors::sensors().map_err(|e| -> Box<dyn std::error::Error> { e.into() }),
        "theme" => {
            let _lock = MutationLock::acquire()?;
            wallpaper::recover_pending()?;
            let sub = rest.first().map(String::as_str).unwrap_or("refresh");
            match sub {
                "refresh" => theme::refresh(),
                "color" => {
                    let color = rest.get(1).ok_or("Expected a #rrggbb colour")?;
                    theme::from_color(color)
                }
                _ => Err(error(format!("Unknown theme subcommand: {sub}"))),
            }
        }
        "lock-date" => {
            let _lock = MutationLock::acquire()?;
            wallpaper::recover_pending()?;
            lock_date::refresh()
        }
        "help" | "--help" | "-h" => {
            println!("Minimal Native Engine\n");
            println!("Usage: minimal-native <subcommand> [args]\n");
            println!("Subcommands:");
            println!(
                "  wallpaper list                  List discovered wallpapers (absolute paths)"
            );
            println!(
                "  wallpaper list-long             List wallpapers as category<TAB>name<TAB>path"
            );
            println!("  wallpaper set <path> [--transition T] [--duration S] [--monitor M] [--reduced-motion]");
            println!("  wallpaper random                Apply a random wallpaper");
            println!("  wallpaper ensure                Re-apply the last wallpaper (or pick one)");
            println!("  wallpaper probe                 Report wallpaper daemon availability");
            println!("  wallpaper recover               Recover an interrupted wallpaper or theme update");
            println!("  wallpaper current               Print the active wallpaper path");
            println!(
                "  watch                           Run the resident wallpaper/library/Rofi watcher"
            );
            println!("  wallpaper watch                 Restart the wallpaper daemon if it exits");
            println!("  wallpaper thumbs [--force]      Generate picker thumbnails");
            println!("  wallpaper library               Create and seed the wallpaper folder");
            println!("  wallpaper library-watch         Thumbnail new library files as they land");
            println!("  theme [refresh|color <#hex>]    Regenerate or override the palette");
            println!("  align                           Regenerate launcher/clipboard crops");
            println!("  lock-date                       Paint the lock screen date in the palette colours");
            println!("  lock-hover                      Track the lock screen power caption");
            println!("  notify daemon                   Run the notification presentation engine");
            println!("  notify snapshot                 Print the current notification snapshot");
            println!("  rofi cache-watch                Keep the desktop-entry cache fresh");
            println!("  ctl toggle <target>             Toggle launcher/clipboard/window/picker");
            println!("  ctl capture <action> [output]  Capture area/window/screen");
            println!("  usbd [--file-manager CMD]      USB drives mount on plug-in");
            println!("  polkit                         Polkit authentication agent");
            println!("  notifyctl <command>            Notification bridge client");
            println!("  audio-watch                    Stream audio routes until stdin closes");
            println!("  bench <target> [runs]          Toggle latency benchmark (developer)");
            Ok(())
        }
        _ => Err(error(format!("Unknown command: {cmd}"))),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(values: &[&str]) -> Vec<String> {
        values.iter().map(|value| value.to_string()).collect()
    }

    #[test]
    fn the_documented_path_first_form_parses() {
        let values = args(&["wall.png", "--transition", "fade"]);
        assert_eq!(positionals(&values, &SET_VALUE_FLAGS), vec!["wall.png"]);
        assert_eq!(flag(&values, "--transition").as_deref(), Some("fade"));
    }

    #[test]
    fn options_before_the_path_do_not_become_the_path() {
        let values = args(&["--transition", "fade", "--duration", "0.4", "wall.png"]);
        assert_eq!(positionals(&values, &SET_VALUE_FLAGS), vec!["wall.png"]);
        assert_eq!(flag(&values, "--monitor"), None);
    }

    #[test]
    fn a_value_option_at_the_end_is_not_a_path() {
        let values = args(&["--transition"]);
        assert!(positionals(&values, &SET_VALUE_FLAGS).is_empty());
        assert_eq!(flag(&values, "--transition"), None);
    }

    #[test]
    fn a_path_starting_with_a_dash_needs_the_terminator() {
        let values = args(&["--", "--odd-name.png"]);
        assert_eq!(
            positionals(&values, &SET_VALUE_FLAGS).first().copied(),
            Some("--odd-name.png")
        );
    }

    #[test]
    fn boolean_options_do_not_shift_the_path() {
        let values = args(&["--reduced-motion", "wall.png"]);
        assert_eq!(positionals(&values, &SET_VALUE_FLAGS), vec!["wall.png"]);
    }

    #[test]
    fn non_utf8_arguments_do_not_panic() {
        use std::os::unix::ffi::OsStringExt;
        // std::env::args() would panic on this; the lossy view must not.
        let mut bytes = vec![b'w', 0xff];
        bytes.extend_from_slice(b".png");
        let raw = std::ffi::OsString::from_vec(bytes);
        assert_eq!(
            lossy_strings(vec![raw]),
            vec![String::from("w\u{fffd}.png")]
        );
        let mut plain: Vec<std::ffi::OsString> = Vec::new();
        for value in args(&["wallpaper", "list"]) {
            plain.push(value.into());
        }
        assert_eq!(lossy_strings(plain), args(&["wallpaper", "list"]));
    }
}
