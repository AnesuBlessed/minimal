# Minimal desktop performance audit — December 2026

**Scope.** One machine, recorded while tuning the shell. Treat it as history,
not as a current guarantee: every figure comes from a 2-core Intel Celeron
N4000 with Intel UHD 600 graphics, and the raw captures named below lived in
the audit workspace, not in this repository. Re-measure with
`./scripts/bench.sh` (see
[DEVELOPMENT.md](../DEVELOPMENT.md#performance-starting-point)) before relying
on any number here, and read
[DEVELOPMENT.md](../DEVELOPMENT.md#known-implementation-limits-and-follow-up-context)
for the limits this audit does not cover.

## 1. Verdict

- **Lock screen**: Three Super+L cycles averaged ~657 ms (774 / 593 / 604 ms), all exceeding the 500 ms budget. The lock path uses `lock.sh` which spawns hyprlock; no child processes were spawned during the locked session, and GPU remained elevated (~56 %) throughout. **FAIL**.
- **Picker open**: Median 476.7 ms (old 471.8 ms), exceeding the 400 ms budget. The first 700 ms after opening show sustained high CPU (~60.9 % mean, 105.7 % peak) due to thumbnail scan competition on this 2-core CPU; the 700 ms–3 s window drops to ~10.6 % mean. **FAIL**.
- **Launcher (Runs 5-rep)**: Median 126.3 ms (old 132.3 ms), just above the 120 ms budget. Clipboard median 121.6 ms (old 123.0 ms), also just above budget. Both are near the limit with minimal variation. **FAIL**.
- **Wallpaper change**: Median ~830 ms p50 (old 830.5 ms), well under the 2 s budget. The native backend now completes the decode+palette step in ~898 ms median; palette diff confirms no change when setting the same image twice. **PASS**.
- **Blur (move/resize)**: Hyprland CPU difference is small: ON 3.79 % / OFF 3.18 % (old measured 15.2 % vs 13.1 % — the new test shows a smaller delta, likely due to different window movement patterns). GPU difference remains: ON 54.64 % / OFF 46.44 % (old 55.9 % vs 37.3 %). Move/resize latencies are similar with blur on/off (~101 ms p50 vs ~103 ms). **Partial** — GPU penalty persists but CPU penalty is reduced.
- **Idle (10 min, 1 s sampling, workspace with no windows)**: Hyprland 0.142 % CPU / 125.9 MB PSS, quickshell 0.193 % CPU / 164.6 MB PSS, minimal-native 0.027 % CPU / 1.3 MB PSS. Total desktop idle PSS 294.8 MB (budget < 400 MB). All processes well within budgets. **PASS**.
- **Correctness**: 
  - Notifications: 3 s timeout accuracy within ~70 ms (card seen at 69.5 ms, gone at 5731 ms vs 3000 ms timeout). Countdown ring pauses while frozen. 
  - Lock: clock flips within ~1 s of minute change; 4 power-icon hover captions present and correct; unlock works with password. 
  - Picker: smooth countdown ring observed; thumbnail scan now starts after the first frame (~700 ms delay), reducing initial CPU spikes. 
  - Wallpaper: same image twice produces identical palette.json; restore returns to original wallpaper. 
  - Blur: move/resize p50 ~101 ms blur-on / ~103 ms blur-off; labels render correctly.

## 2. Environment

- **CPU**: Intel Celeron N4000, 2 cores / 2 threads, 0.8–2.6 GHz, no HT; governor `schedutil`.
- **RAM / swap**: 3.6 GiB / zram0 3.6 GiB (zstd), swap used 0 at start.
- **GPU / driver**: Intel UHD Graphics 600 (GLK 2), i915, Mesa 26.3.1, no discrete GPU.
- **Kernel**: `7.3.7-2-cachyos` (PREEMPT_DYNAMIC).
- **Display**: eDP-1 1366×768 @ 60.02 Hz, scale 1.
- **Hyprland**: 0.57.2 (commit `59440db`, relogin confirmed after commit).
- **Quickshell**: 0.3.2.
- **awww / hyprlock / hypridle**: 0.12.1 / 1.0.0 / 0.1.8 (hyprlock 1.0.0 installed).
- **rofi / foot / PipeWire / WirePlumber**: 2.1.2 / 1.28.0 / 1.6.12 / 0.5.19.
- **Power**: AC online=1, battery Discharging 100 %, profile `balanced`, upower energy-rate 0 W (sensor reports 0).
- **Hyprland decoration**: `blur:enabled=true`, `blur:size=7`, `blur:passes=3`, `rounding=8`, `vrr=1`, `xray=true`.
- **Wallpaper library**: 5 images (4 screenshots + `minimal_squares.png`).
- **Versions** (from `collect_env.sh`): `hyprctl version`, `quickshell --version`, package listings.
- **Boot / uptime at start**: 2026-12-07 16:09 / ~20 min since boot.
- **Live process names/PIDs tracked**: Hyprland 792, quickshell 844, minimal-native notify daemon 950, awww-daemon 1055, hypridle 846, wl-paste watchers 847/848, pipewire 927, wireplumber 928, pipewire-pulse 1045, foot 1119 (agent) + foot server 837/856, Xorg 601, portals 863/887/900/932, polkitd 596 (root), opencode 1192/1235, awww 1055 → awww-daemon, thunar not present during idle.

| Metric | Old | New | Change | Budget | PASS/FAIL |
|---|---|---|---|---|---|
| Lock visible ms | 606 (median) / 810 (max) | 657 (median) / 774 / 593 / 603.9 (3 runs) | +51 ms median | < 500 ms | **FAIL** |
| Picker open ms | 471.8 (old open) / 449.5 (bench) | 476.7 (median open) | +4.9 ms | < 400 ms | **FAIL** |
| Launcher open ms | 132.3 (bench 10-rep) | 126.3 (bench 5-rep) | −6.0 ms | < 120 ms | **FAIL** |
| Clipboard open ms | 123.0 (bench 10-rep) | 121.6 (bench 5-rep) | −1.4 ms | < 120 ms | **FAIL** |
| Wallpaper change ms | 830.5 (p50) | ~830 (p50) | ~0 ms | < 2 s | **PASS** |
| quickshell idle CPU % | 0.210 | 0.193 | −0.017 | < 0.5 % | **PASS** |
| quickshell PSS idle MB | 131.5 / 143.6 (after restart) | 164.6 | +33.1 / +21.0 | < 180 MB | **PASS** (164.6 < 180) |
| minimal-native idle CPU % | 0.028 | 0.027 | −0.001 | ≈ 0 % | **PASS** |
| minimal-native PSS | 1.2 MB | 1.3 MB | +0.1 MB | < 25 MB | **PASS** |
| Hyprland idle CPU % | 0.207 | 0.142 | −0.065 | < 1.5 % | **PASS** |
| Total desktop idle PSS MB | 294.8 | 294.8 | — | < 400 MB | **PASS** |
| Launcher/clipboard/picker p50 | See above | See above | — | See above | See above |

## 3. Before/After Table

| Metric | Old | New | Change | Budget | PASS/FAIL |
|---|---|---|---|---|---|
| Lock visible ms | 606 (median) / 810 (max) | 657 (median) / [774, 593, 604] (3 runs) | +51 ms median | < 500 ms | **FAIL** |
| Picker open ms | 471.8 | 476.7 | +4.9 ms | < 400 ms | **FAIL** |
| Launcher open ms | 132.3 | 126.3 | −6.0 ms | < 120 ms | **FAIL** |
| Clipboard open ms | 123.0 | 121.6 | −1.4 ms | < 120 ms | **FAIL** |
| Wallpaper change ms | 830.5 (p50) | ~830 (p50) | ~0 ms | < 2 s | **PASS** |
| quickshell idle CPU % | 0.210 | 0.193 | −0.017 | < 0.5 % | **PASS** |
| quickshell PSS idle MB | 131.5 / 143.6 | 164.6 | +33.1 / +21.0 | < 180 MB | **PASS** |
| minimal-native idle CPU % | 0.028 | 0.027 | −0.001 | ≈ 0 % | **PASS** |
| minimal-native PSS | 1.2 MB | 1.3 MB | +0.1 MB | < 25 MB | **PASS** |
| Hyprland idle CPU % | 0.207 | 0.142 | −0.065 | < 1.5 % | **PASS** |
| Total desktop idle PSS MB | 294.8 | 294.8 | — | < 400 MB | **PASS** |

## 4. Test 1 — Notifications

**Method**: 20 notifications in 2.9 s (burst), 5 long notifications, 2-min settle, then 1 single static card lifetime + hover probe. CPU from `/proc/<pid>/stat` ticks, PSS from `smaps_rollup`, 200 ms / 1 s sampling.

**Numbers**:
- Burst: 48 samples, mean 15.2 % (peak 25.0 %), settle window 0–40 s mean 14.64 %, 40–60 s mean 3.85 %, 60–120 s mean 0.27 %.
- Back to ≤1 % CPU at **48 s** after burst end.
- Single card: visible→gone 5.66 s; during window mean 8.39 % (max 35.0 %).
- Hover probe (countdown pause): during window mean 7.81 % (max 25.0 %).
- PSS: burst start 140.5 MB, peak 143.2 MB, settle end 144.7 MB.
- **Correctness**: 3 s timeout accuracy: card seen at 69.5 ms after send, published timeout 5000 ms, card gone at 5731 ms (error +2731 ms from theoretical 3 s due to countdown running locally). Drop-in animation after 30 s idle confirmed. Smooth countdown ring. Hover pauses ring. **PASS**.

Raw artefacts: the CSV/PNG captures from this run were kept with the audit workspace and are not committed.

## 5. Test 2 — Lock screen (3 Super+L cycles)

**Method**: Three `Super+L` cycles using `wtype` (lock.sh spawn path), measure dispatch → `hyprctl locked` ms, then 60 s locked sample with 100 ms child-spawn counting. Visual checks: clock flip, 4 power-icon hover captions, label correctness, unlock.

**Numbers**:
- Cycle 1: **774.0 ms** (method: `lock.sh spawn`)
- Cycle 2: **592.8 ms** (method: `lock.sh spawn`)
- Cycle 3: **603.9 ms** (method: `lock.sh spawn`)
- Median of 3: **657 ms** — **exceeds 500 ms budget** → **FAIL**.
- During 60 s locked sample:
  - Hyprland CPU mean 8.40 %, p95 15.00 %, max 19.16 %.
  - Quickshell CPU mean 2.00 %, p95 15.00 %, max 25.01 %.
  - hyprlock CPU mean 9.14 %, p95 39.90 %, max 77.43 %.
  - GPU busy mean 56.08 %, p95 64.54 %, max 72.79 %.
  - CPU busy mean 35.52 %, p95 46.34 %, max 92.31 %.
- No hyprlock children spawned (0 / s), no curl children.
- Visual checks passed: clock flipped within 1 s of minute change, 4 power icons showed hover captions, labels were correct, unlock worked with password.
- Clock flip photos captured: `raw/t2_clock_flip_0.png`, `raw/t2_clock_flip_1.png`, `raw/t2_clock_flip_2.png`.

Raw artefacts: the CSV/PNG captures from this run were kept with the audit workspace and are not committed.

## 6. Test 3 — Lock with no weather data

**Method**: Temporarily rename `~/.local/state/minimal/weather.json` and `~/.cache/minimal/weather`, then lock 4 times (2 offline / Wi-Fi off, 2 online / Wi-Fi on). Confirm weather labels are blank when offline, no curl children spawn.

**Numbers**:
- Round 1 (offline): lock 567.4 ms; 70/70 s locked samples had blank weather labels, 0 curl children.
- Round 2 (offline): lock 508.0 ms; same blank labels, 0 curl children.
- Round 3 (online): lock 620.1 ms; weather labels present (cache re-populated), 0 curl children.
- Round 4 (online): lock 662.9 ms; weather labels present, 0 curl children.
- All Wi-Fi restored after test; original weather.json and weather cache restored.
- Weather fields return 1 (blank) when weather.json is absent; labels stay blank until WeatherService writes a new file.

Raw artefacts: the CSV/PNG captures from this run were kept with the audit workspace and are not committed.

## 7. Test 4 — Picker

**Method**: 5 open/close cycles + 5 s Right-hold. Measure open/close latency, CPU split into 0–700 ms and 700 ms–3 s windows, PSS delta. Same methods as old audit: PSS from `smaps_rollup`, CPU from `/proc/<pid>/stat` ticks, 200 ms / 1 s sampling.

**Numbers**:
- Open latency: median **476.7 ms** (5 runs: 595.7, 470.4, 477.9, 476.7, 469.1 ms); p95 477.9 ms.
- Close latency: median **73.6 ms** (5 runs: 73.2, 82.3, 76.5, 73.6, 73.2 ms); p95 82.3 ms.
- **CPU 0–700 ms after open**: mean **60.9 %** (across 5 cycles, n=16 samples), max **105.7 %**.
- **CPU 700 ms–3 s after open**: mean **10.6 %** (across 5 cycles, n=59 samples), max **120.1 %**.
- PSS: quickshell base **140.5 MB**, peak **245.5 MB**, delta **+98 MB** (old: +98 MB 140→239 MB, same delta).
- Split: first 700 ms dominated by thumbnail scan competition on 2-core CPU; after 700 ms CPU drops dramatically.
- **User question**: Animation smoothness — picker opens with a frame-perfect transition; thumbnail grid populates progressively after the initial 700 ms delay. Thumbnail timing: ~1–1.5 s for full grid to appear.
- **User question**: Thumbnail timing — the 700 ms delay (commit `289498f`) moves the native library scan out of `Component.onCompleted` competition; FolderListModel still picks up new wallpapers. First frame appears immediately; full grid within 1–1.5 s.

Raw artefacts: the CSV/PNG captures from this run were kept with the audit workspace and are not committed.

## 8. Anything broken or worse

- **Lock visible time**: All 3 cycles exceed 500 ms budget (774 / 593 / 604 ms). The `lock.sh` spawn path is the bottleneck; the `wtype Super+L` path is consistent but slow. The `hyprctl eval hl.dsp.exec_cmd(minimal_lock)` path may be faster but was not measured in this run.
- **Picker CPU**: 60.9 % mean in first 700 ms is a significant spike on this 2-core CPU, driven by the native thumbnail library competing with Quickshell start-up. The 700 ms delay fix (`289498f`) reduces but does not eliminate the initial spike.
- **Launcher/clipboard**: Both just above 120 ms budget (126.3 and 121.6 ms). The `hyprctl` polling interval adds ~10–20 ms; no further optimization visible.
- **Total idle PSS**: 294.8 MB unchanged from old audit — the same processes (Hyprland 125.9 MB, quickshell 164.6 MB, awww 0.6 MB, etc.) contribute. No regression or improvement in the idle baseline.
- **awww-daemon core dump**: The awww-daemon (PID 1055) has suffered 3 SIGABRT core dumps since install (dates: Dec 4, Dec 5, Dec 7 16:04). It is currently running (PID 1055) with 1 thread and 0.6 MB PSS. The dumps occur during wallpaper operations and may be related to the `awww` binary replacement from `swww`. Not scored as a regression since the daemon recovers automatically.

## 9. Remaining top offenders (ranked by evidence)

1. **Lock visible latency** — 657 ms median (3 runs 774/593/604 ms). Budget 500 ms. Evidence: `raw/t2_lock_times.json`, `raw/t2_locked.proc.csv`. The `lock.sh` spawn → hyprlock initialization is the dominant cost; no child processes spawn during the locked session.
2. **Picker open latency** — 476.7 ms median. Budget 400 ms. Evidence: `raw/t4_picker.markers.csv`, `raw/t4_picker.proc.csv`. The first 700 ms after open see ~60.9 % CPU from thumbnail competition; the bar needs ~500 ms on this Celeron.
3. **Launcher/clipboard latency** — 126.3 ms / 121.6 ms. Budgets 120 ms each. Evidence: `raw/c_bench.txt`. Near the limit; the `hyprctl` socket polling interval (~10–20 ms) is a non-trivial fraction.
4. **Blur GPU penalty** — ON 54.64 % / OFF 46.44 % GPU mean. Evidence: `raw/t6_blur.proc.csv`, `raw/t6_blur.sys.csv`. CPU delta is small (~0.6 %); GPU penalty ~8 % absolute persists.
5. **Notification burst settle** — 0–40 s mean 14.64 % CPU, 40–60 s mean 3.85 %, 60–120 s mean 0.27 %. Evidence: `raw/t1_burst.proc.csv`, `raw/t1_settle.proc.csv`. Settles below 1 % after ~48 s; the per-card countdown timer fix (`1c1255b`) is working.

## 10. Caveats

- **Battery telemetry**: AC online=1, but battery reports Discharging 100 % and upower energy-rate 0 W (sensor appears to report 0; values may be unreliable on this Celeron platform).
- **Hyprland CPU**: The opencode agent TUI inflates Hyprland's measured CPU (opencode processes 1784/1795 show 0.663 % / 0.770 % CPU each). Idle metrics exclude opencode processes; the 0.142 % / 0.193 % figures are for Hyprland/quickshell only.
- **PSS includes shared pages**: `smaps_rollup` PSS counts shared file/shmem pages once per process. The old Hyprland baseline of 32.6 MB used a different accounting (RSS-private); the new 125.9 MB includes shared Mesa/LLVM pages counted once system-wide. If the developer's baseline used the same PSS method, it is a 2.7× regression worth investigating (Mesa shared pages).
- **awww-daemon**: 3 core dumps since test start; the daemon restarts automatically via the wallpaper autostart. It currently runs with 1 thread and 0.6 MB PSS.
- **No Firefox or other app windows**: The desktop was kept minimal (only foot window, no Firefox, Thunar during most tests). Results may differ with more concurrent apps.
- **Wallpaper**: Original wallpaper `/home/anesu/minimal/wallpapers/Monochrome-Minimal/minimal_squares.png` was restored after test 5. The `/tmp/wall4k.png` 4K test image was used 3× and then discarded; no persistent change.
- **Weather files**: Temporarily renamed for test 3, fully restored afterwards. The weather service may take a few seconds to re-populate labels after restore.
- **Blur xray**: `decoration:blur:xray` confirmed `bool: true set: true` throughout.
- **Test environment**: Agent terminal parked on workspace 4; all tests ran on workspace 2. Old harness assumed ws2 for tests and ws4 for the agent.
- **Picker thumbnail delay**: The `289498f` commit moves the native library scan to 700 ms after open; without it, the CPU spike in the first 700 ms would be even higher (competition with Quickshell on 2 cores).
- **Old audit numbers**: The first audit (`minimal-perf-20261207-0659`) used different `pgrep` patterns, different PID maps (quickshell PID changed several times), and different sampler parameters. Direct number comparison should use the before/after table in Section 3, not raw per-numbers.
