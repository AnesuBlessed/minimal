//! Read the desktop index in one process. The reaper still owns all policy,
//! process identity checks, window checks and shutdown decisions.
use crate::config::Result;
use std::{
    fs,
    io::{BufRead, BufReader, Write},
    path::Path,
};

fn entry(input: impl BufRead) -> Option<(String, String)> {
    let (mut name, mut exec) = (String::new(), String::new());
    for line in input.lines() {
        let line = line.ok()?;
        if let Some(value) = line.strip_prefix("Exec=").filter(|_| exec.is_empty()) {
            exec = value.to_owned();
        } else if let Some(value) = line.strip_prefix("Name=").filter(|_| name.is_empty()) {
            name = value.to_owned();
        }
        if !name.is_empty() && !exec.is_empty() {
            break;
        }
    }
    let mut words = exec.split_ascii_whitespace().peekable();
    if words.peek() == Some(&"flatpak") {
        words.nth(1);
    }
    for token in words {
        let word = token.replace(['"', '\''], "");
        if word.starts_with('%') || word.contains('=') {
            continue;
        }
        let base = word.rsplit('/').next()?;
        match base {
            "" | "env" | "sh" | "bash" | "flatpak" | "systemd-run" | "gtk-launch" | "gio" => {
                continue
            }
            _ if !base.contains('\0') && !name.contains('\0') => {
                return Some((base.to_owned(), name))
            }
            _ => return None,
        }
    }
    None
}

pub fn index(dirs: &[String]) -> Result {
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for dir in dirs {
        let Ok(files) = fs::read_dir(Path::new(dir)) else {
            continue;
        };
        let mut paths: Vec<_> = files
            .flatten()
            .map(|f| f.path())
            .filter(|p| {
                p.extension().is_some_and(|ext| ext == "desktop")
                    && p.file_name()
                        .is_some_and(|name| !name.as_encoded_bytes().starts_with(b"."))
                    && p.is_file()
            })
            .collect();
        paths.sort_unstable();
        for path in paths {
            let Ok(file) = fs::File::open(path) else {
                continue;
            };
            if let Some((base, name)) = entry(BufReader::new(file)) {
                write!(out, "{base}\0{name}\0")?;
            }
        }
    }
    // Empty key marks a complete snapshot, including an empty directory.
    out.write_all(b"\0")?;
    out.flush()?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn desktop_commands() {
        for (cmd, expected) in [
            ("env A=1 /opt/app/demo %f", "demo"),
            ("flatpak run org.demo.App", "org.demo.App"),
            ("bash /opt/demo.sh", "demo.sh"),
        ] {
            let data = format!("Name=Demo\nExec={cmd}\nName=Other\nExec=wrong\n");
            assert_eq!(
                entry(data.as_bytes()),
                Some((expected.into(), "Demo".into()))
            );
        }
        assert!(entry(b"Exec=env TEST=1 %U\n".as_slice()).is_none());
    }
}
