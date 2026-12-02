# Changes made during this conversation

This records the repository changes made after the initial review of commit
`30184c332c0a3a8b5badc99370ce081bac3eab15`. The review itself changed no files.

## Safety and installation

- `install.sh`: requires explicit confirmation (or `--yes`), backs up existing
  user configuration, SDDM theme/config/shared assets, and records systemd
  service/default-target state before installation. It refuses key directory
  symlinks instead of modifying their targets, replaces destination links safely,
  preserves an existing palette, uses the locked Rust build, and stops if final
  verification fails. It also checks the actual `Hyprland` executable name.
- `scripts/check.sh`: missing required commands or native binaries now produce
  a nonzero exit status instead of an unconditional success message.
- `README.md`: explains installer effects, backups, recovery, the retained
  checkout requirement, build/test commands, and wallpaper recovery limits.

## Wallpaper and theme updates

- `native/src/transaction.rs`: stages generated files, preflights destination
  writes, preserves old files/symlinks and modes in a durable undo journal,
  serializes publication through the existing mutation lock, rolls back failed
  or interrupted publication, and refuses to overwrite unrelated external edits
  during recovery. Per-file renames are atomic; this is **not** an atomic
  multi-file/compositor switch.
- `native/src/wallpaper.rs`, `wallpaper_align.rs`, `palette.rs`, `theme.rs`,
  `main.rs` and `config.rs`: stage wallpaper stills, crops, palettes, consumer
  configs, shared greeter assets and state before changing the renderer. Failed
  changes restore files and attempt to restore the recorded previous wallpaper;
  the next mutation or `wallpaper recover` retries interrupted recovery. Theme
  and alignment changes use the same journal. Video startup is checked and the
  all-output argument uses mpvpaper's `ALL` form.
- Important limits: independent readers can observe intermediate file versions;
  the compositor cannot join the filesystem transaction; renderer recovery
  requires the old file and a working compositor. There is no recorded previous
  display on a first selection, and the single saved wallpaper cannot restore
  distinct prior wallpapers for multiple outputs. A conflicting external edit
  requires manual resolution; do not delete the pending journal blindly.
- `native/src/config.rs` and `wallpaper.rs`: wallpaper discovery no longer
  follows directory-symlink cycles, and `file://` decoding preserves UTF-8 and
  percent-encoded bytes.
- `hypr/paths.lua`: reads the installer root file from `XDG_CONFIG_HOME` when set.

## Desktop behavior

- `native/src/notify.rs`, `native/zenith-notifyctl.c`, and
  `services/NotificationBridge.qml`: publish a new revision for changed
  animation snapshots, distinguish restarted daemon sessions, bound socket read
  waits, and use a private, ownership-checked notification directory instead of
  a shared `/tmp/zenith` fallback. The QML bridge also resolves the shell root
  correctly when `ZENITH_ROOT` is absent.
- `scripts/sessionctl.sh`: uses logind's `CanSuspend`/`CanHibernate` responses
  instead of unsupported `systemctl` verbs, including authorization challenges.
- `scripts/capturectl.sh` and `services/CaptureService.qml`: atomically reserve
  unique screenshot and recording filenames, reject invalid screenshot output
  modes, and tell `wf-recorder` to use its reserved recording path without an
  overwrite prompt.
- `services/WeatherService.qml` and `scripts/lock-status.sh`: store and check
  the weather temperature unit and display cached Fahrenheit values as °F.

## Developer experience and tests

- `.gitignore`, `native/Cargo.toml`, and `native/Cargo.lock`: track locked Rust
  application dependencies and declare Rust 1.88 as the minimum version.
- `.github/workflows/checks.yml`: runs locked Rust tests, shell syntax and
  regression tests, and compiles the C clients on pushes and pull requests.
- `tests/shell-tests.sh`: tests logind probing, capture name uniqueness, weather
  units, and verification failure using isolated directories and mock commands.
- Rust unit tests cover notification revisions and hover expiry, private runtime
  directory handling, wallpaper URL decoding, symlink-cycle discovery, journal
  rollback and recovery conflicts. `native/tests/wallpaper_transaction.rs` tests
  renderer failure and preflight failure using a mock daemon and isolated XDG
  and greeter directories, with the real image crate when run through Cargo.

## Validation performed here

Shell regression and syntax checks, and strict C client compilation, were run
in the sandbox. Rust unit tests and the wallpaper integration test also passed
in an isolated harness using the actual project sources, real serde dependencies,
and a **stubbed image crate** because the sandbox cannot download crates.io
archives. The complete locked Rust suite with the real image crate and live
Hyprland, SDDM, hardware and compositor tests still need to run in CI or on a
supported Linux machine.
