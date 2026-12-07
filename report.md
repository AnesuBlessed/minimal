# Minimal — real-hardware performance audit

**Host:** CachyOS, Lenovo laptop, Intel Celeron N4000, 3.6 GiB RAM, Intel UHD 600
**Session:** Hyprland 0.57.2 + Quickshell 0.3.2 + minimal-native + awww 0.12.1
**Date:** 2026-12-07, 07:08–14:42 (UTC+02:00) · **Audit data:** `~/minimal-perf-20261207-0659/`
**Method:** read-only; PSS from `/proc/<pid>/smaps_rollup`; CPU from `/proc/<pid>/stat` ticks; 1 s sampling for idle, 200 ms for interactions. Nothing under `~/minimal` or `~/.config` was modified.

---

## 1. Verdict

- **Idle cost is genuinely fixed.** quickshell idles at **0.21 % CPU / 131.5 MB PSS** (old baseline 0.4 % / 193.4 MB) and Hyprland at **0.21 % CPU** (old 1.0 %). Total desktop idle is **294.8 MB PSS**, well under 400 MB.
- **All three latency budgets fail.** Launcher 132 ms, clipboard 123 ms (budget 120), picker 450 ms (budget 400); an independent 10-rep run measured 153/144/472 ms. The picker also costs +98 MB PSS while open.
- **The lock screen is the worst offender.** Visible in **560 / 606 / 810 ms** (budget 500), and hyprlock then burns **20 % CPU and 45 % GPU while sitting idle** for the 66 s sample.
- **Notification bursts are expensive.** 20 notifications in 2.9 s drive quickshell to **35 % CPU peak / 16.6 % mean**, and the visible stack keeps it at **~17 % for the next 40 s** before falling to 0.2 %.
- **No leaks and no product errors.** Worst growth is quickshell **+2.5 MB/h** over 45 min and it levels off (+0.36 MB/h in the last 30 min); minimal-native and awww are flat. Zero warnings/errors from Minimal in the journal.
- **Blur has a measurable GPU price:** during move/resize, blur-on vs blur-off is **55.9 % vs 37.3 % GPU** and **15.2 % vs 13.1 % Hyprland CPU** (+50 % GPU, +16 % CPU).

---

## 2. Environment

| Item | Value |
|---|---|
| CPU | Intel Celeron N4000, 2 cores / 2 threads, 0.8–2.6 GHz, no HT |
| Governor / driver | `schedutil` / `intel_cpufreq` (both CPUs) |
| RAM / swap | 3.6 GiB / zram0 3.6 GiB (zstd), swap used 0 at start |
| GPU / driver | Intel UHD Graphics 600 (GLK 2), i915, Mesa 26.3.1, no discrete GPU |
| Kernel | `7.3.7-2-cachyos` (PREEMPT_DYNAMIC) |
| Display | eDP-1 1366×768 @ 60.02 Hz, scale 1 |
| Hyprland | 0.57.2 (commit 11cbc6c, Lua config) |
| Quickshell | 0.3.2 |
| awww / hyprlock / hypridle | 0.12.1 / 0.9.7 / 0.1.8 |
| rofi / foot / PipeWire / WirePlumber | 2.1.2 / 1.28.0 / 1.6.12 / 0.5.19 |
| Checkout | `~/minimal` @ `d00b915` (2 modified scripts, not touched) |
| Wallpaper library | 5 images (4 screenshots + `minimal_squares.png`) |
| Power | AC online=1, battery **Discharging 100 %**, profile `balanced`, upower `energy-rate 0 W` (sensor reports 0; see caveats) |
| Hyprland decoration | `blur:enabled=true`, `blur:size=7`, `blur:passes=3`, `rounding=8`, `vrr=1` |
| Boot / uptime at start | 2026-12-07 06:54 / 14 min |

Live process names/PIDs tracked: Hyprland 786, quickshell 838 (later 7364 after D8), minimal-native `notify daemon` 945 (later 7394), awww-daemon 1052, hypridle 840, wl-paste watchers 841/843, pipewire 922, wireplumber 923, pipewire-pulse 1034, foot 1102 (harness terminal) + foot server 837/856, Thunar 1187, Xorg 599 (root-owned), portals 857/886/896/927, polkitd 596 (root-owned), opencode 1784/1795 (agent harness).

`hyprpolkitagent` and `cliphist` were **not running** during the audit (the two `wl-paste … cliphist store` watchers are the clipboard side).

---

## 3. Budget table

| Metric | median | p95 | max | Budget | Verdict |
|---|---|---|---|---|---|
| quickshell idle CPU | 0.210 % | 1.00 % | 2.00 % | < 0.5 % | **PASS** |
| quickshell PSS (idle / after cold restart) | 131.5 / 143.6 MB | — | 146.1 MB | < 180 MB | **PASS** |
| minimal-native idle CPU | 0.028 % | 0.00 % | 1.00 % | ≈ 0 % | **PASS** |
| minimal-native PSS | 1.2 MB | — | 1.4 MB | < 25 MB | **PASS** |
| Hyprland idle CPU | 0.207 % | 1.00 % | 10.0 %* | < 1.5 % | **PASS** |
| Total desktop idle PSS | 294.8 MB | — | — | < 400 MB | **PASS** |
| Launcher open (bench / 10-rep) | 132.3 / 152.8 ms | 164.3 ms | 185.1 ms | < 120 ms | **FAIL** |
| Clipboard open (bench / 10-rep) | 123.0 / 143.6 ms | 149.6 ms | 210.3 ms | < 120 ms | **FAIL** |
| Picker open (bench / 5-rep) | 449.5 / 471.8 ms | 487.1 ms | 818.9 ms | < 400 ms | **FAIL** |
| Wallpaper change incl. palette | 830.5 ms | 972.6 ms | 972.6 ms | < 2 s | **PASS** |
| Lock screen visible | 606 ms | 810 ms | 810 ms | < 500 ms | **FAIL** |
| Memory growth (quickshell) | +2.50 MB/h | — | — | < 5 MB/h | **PASS** |
| Memory growth (Hyprland) | +0.62 MB/h | — | — | < 5 MB/h | **PASS** |
| Fastest periodic wakeup | 1.00 /s (minimal-native) | — | — | ≤ 1 /s | **PASS (borderline)** |

\*Hyprland max 10 % is one 1 s sample at the moment the harness/agent produced output; the mean (0.207 %) is the budget metric. Launcher/clipboard/picker p50 use the project benchmark; the 10-rep numbers are an independent check that also includes the `hyprctl` polling interval (+~10–20 ms).

---

## 4. Idle per-process table (10 min, 1 s, workspace with no windows)

| Process (PID) | CPU mean / p95 / max | PSS | Threads | ctx-sw/s (vol+invol) | Disk write/min |
|---|---|---|---|---|---|
| Hyprland (786) | 0.207 / 1.00 / 10.00 % | 87.3 MB | 16 | 7.69 + 0.00 | 0.0 KiB |
| quickshell (838) | 0.210 / 1.00 / 2.00 % | 131.5 MB | 13 | 2.77 + 0.07 | 0.0 KiB |
| minimal-native notify (945) | 0.028 / 0.00 / 1.00 % | 1.2 MB | 2 | 1.00 + 0.00 | 0.0 KiB |
| awww-daemon (1052) | 0.000 / 0.00 / 0.00 % | 0.6 MB | 1 | 0.00 + 0.00 | 0.0 KiB |
| hypridle (840) | 0.003 / 0.00 / 1.00 % | 1.4 MB | 2 | 0.21 + 0.00 | 0.0 KiB |
| wl-paste text (841) | 0.000 / 0.00 / 0.00 % | 0.2 MB | 1 | 0.00 + 0.00 | 0.0 KiB |
| wl-paste image (843) | 0.000 / 0.00 / 0.00 % | 0.2 MB | 1 | 0.00 + 0.00 | 0.0 KiB |
| pipewire (922) | 0.000 / 0.00 / 0.00 % | 4.8 MB | 2 | 0.00 + 0.00 | 0.0 KiB |
| wireplumber (923) | 0.000 / 0.00 / 0.00 % | 19.8 MB | 7 | 0.00 + 0.00 | 0.0 KiB |
| pipewire-pulse (1034) | 0.000 / 0.00 / 0.00 % | 2.5 MB | 2 | 0.00 + 0.00 | 0.0 KiB |
| foot server (837 + 856) | 0.000 / 0.00 / 0.00 % | 7.8 MB | 1+1 | 0.00 + 0.00 | 0.0 KiB |
| Thunar (1187) | 0.058 / 0.00 / 15.00 % | 29.5 MB | 9 | 0.87 + 0.37 | 1.6 KiB |
| xdg-desktop-portal (857) | 0.000 %* | 2.0 MB | 5 | — | — |
| xdg-document-portal (886) | 0.000 %* | 0.7 MB | 7 | — | — |
| xdg-desktop-portal-gtk (896) | 0.000 %* | 4.7 MB | 6 | — | — |
| xdg-desktop-portal-hyprland (927) | 0.000 %* | 0.9 MB | 5 | — | — |
| **Minimal total** | — | **294.8 MB** | — | — | — |
| *harness:* opencode (1784) | 1.050 / 3.00 / 47.00 % | 226.6 MB | 8 | 5.78 + 1.26 | 0.4 KiB |
| *harness:* opencode (1795) | 0.566 / 2.00 / 31.00 % | 261.6 MB | 9 | 2.99 + 0.44 | 6.0 KiB |
| *harness:* foot 1102 | 0.055 / 0.00 / 8.00 % | 12.8 MB | 3 | 2.59 + 0.02 | 0.0 KiB |

\*Portals were missed by the main sampler because `/proc/<pid>/comm` truncates `xdg-desktop-portal` to 15 chars; they were re-sampled for 60 s afterwards (`raw/b_portals.csv`). All four are exactly 0.000 % and event-driven.

System during idle: load1 0.07, CPU busy 4.27 % mean (includes the agent harness), RAM used 1.41 GiB, swap flat at 137 MiB, package temp 41.2 °C mean / 53 °C max, GPU busy 0.53 % mean, CPU 1.43 GHz mean.

**Wakeup cadence (90 s at 100 ms, `raw/wakeup_probe.csv`):** awww 0/s; hypridle 0.20/s exactly every 5.0 s; minimal-native **1.00/s exactly every 1.0 s** (its metrics tick); quickshell 2.16/s with a 2 s dominant component; Hyprland 3.58/s. No Minimal process exceeds 1 wakeup/s; minimal-native sits exactly on the limit.

---

## 5. Interaction scenarios

### D1 — Launcher / clipboard (10 open-close each)

| Metric | Launcher | Clipboard |
|---|---|---|
| Open latency p50 / p95 / max | 152.8 / 164.3 / 164.3 ms | 143.6 / 149.6 / 149.6 ms |
| Close latency p50 / max | 16.5 / 24.0 ms | 14.4 / 19.9 ms |
| quickshell CPU peak / mean | 5.0 % / 0.29 % | 5.0 % / 0.29 % |
| rofi CPU peak / mean | 110 % / 14.8 % | 110 % / 14.8 % |
| Hyprland CPU peak / mean | 20.0 % / 2.65 % | — |
| PSS before → peak → after | rofi 13.6 → 17.6 → 14.3 MB; quickshell 139.7 → 140.3 → 140.3 MB | — |
| Back to ≤1 % CPU | 0.2 s after close (rofi 4.2 s after its startup peak, then exits) | — |
| GPU mean / max | 13.6 / 65.0 % | — |

### D2 — Wallpaper picker (5 open-close + 5 s Right-hold)

| Metric | Value |
|---|---|
| Open p50 / p95 / max | 471.8 / 487.1 / 487.1 ms |
| Close p50 / p95 / max | 74.8 / 77.5 / 77.5 ms |
| Hold-open / hold-close | 477.7 / 77.8 ms |
| quickshell CPU peak / mean | 129.7 % / 27.0 % |
| quickshell PSS before → peak → after | 140.3 → **238.6** → 140.2 MB (picker is a second process, +98 MB) |
| Hyprland CPU peak / mean | 15.0 % / 6.3 % |
| GPU during 5 s Right-hold | mean 72.2 %, peak 76.0 % |
| Back to ≤1 % | 0.73 s after close |

### D3 — Wallpaper change (5 images)

| Metric | Value |
|---|---|
| Total operation p50 / p95 / max | 830.5 / 972.6 / 972.6 ms |
| Palette updated | 5/5, at the same timestamp as the image (palette is the tail of the operation) |
| minimal-native CPU peak / mean | 100 % / 16.6 % (one core saturated) |
| minimal-native PSS before → peak → after | 1.2 → 36.5 → 1.2 MB (transient helper) |
| awww CPU peak / mean, PSS | 35 % / 11.0 %, 0.6 → 8.6 → 0.6 MB |
| Hyprland CPU peak / mean | 30.0 % / 11.9 % |
| GPU mean / max | 32.1 / 73.0 % |
| Back to ≤1 % | 1.26 s |

### D4 — Notification burst (20 × 100 ms, then 5 long)

| Metric | Value |
|---|---|
| Burst duration / long-text duration | 2.89 s / 1.22 s |
| quickshell CPU peak / mean (6.5 s) | 35.0 % / 16.6 % |
| quickshell CPU, 2-min settle | **16.8 % mean for the first 40 s**, 5.7 % for 40–60 s, **0.2 %** from 60 s |
| Hyprland CPU (burst / settle mean) | 5.3 % / 2.2 % |
| quickshell PSS before → peak → after | 131.5 → 134.1 → 132.8 MB |
| PSS at settle start → end | 132.78 → **132.64 MB** (fully returns) |
| notify-send → state file written | p50 46 ms, p95 83 ms (under Firefox load) |
| Back to ≤1 % | **40–60 s** (stack repaints until it collapses) |

### D5 — Workspace switching (30 switches, 3 foot windows)

| Metric | Value |
|---|---|
| Switch latency p50 / p95 / max | 17.0 / 23.3 / 32.6 ms |
| Opening 3 foot windows | 1.52 s |
| Hyprland CPU peak / mean | 25.0 % / 9.3 % |
| quickshell CPU peak / mean | 15.0 % / 4.5 % |
| GPU mean / max | 32.4 / 75.5 % |
| Back to ≤1 % | 0.92 s after last switch |

### D6 — 3 foot + Thunar, move/resize with blur A/B

| Metric | Blur ON | Blur OFF |
|---|---|---|
| hyprctl move+resize round-trip p50 / p95 | 101.1 / 122.5 ms | 102.8 / 115.0 ms |
| Hyprland CPU mean | **15.2 %** | **13.1 %** |
| GPU mean / max | **55.9 / 83.5 %** | **37.3 / 63.5 %** |
| Thunar CPU peak / PSS before→peak→after | 50.0 %; 32.0 → 32.1 → 30.8 MB | — |
| Hyprland PSS before→peak→after | 90.6 → 91.3 → 87.1 MB | — |
| Back to ≤1 % after restore | 0.1–0.4 s | — |

The hyprctl round-trip is dominated by the IPC call itself (~100 ms), so it is not a frame-time metric; the CPU/GPU A/B is the meaningful blur result.

### D7 — Lock screen (3 real lock cycles)

| Metric | Value |
|---|---|
| Lock visible | **560 / 606 / 810 ms** (median 606, max 810) |
| hyprlock CPU mean / p95 / max (66 s) | **20.2 / 29.9 / 89.9 %** (steady ~18.4 % after the transition) |
| hyprlock PSS before → peak → after | 30.3 → 34.8 → 33.5 MB |
| Hyprland CPU mean / peak | 7.0 / 26.5 % |
| quickshell CPU mean / peak | 6.5 / 45.0 % |
| quickshell PSS during lock | 174.9 → 193.9 → 190.2 MB (returns to 139.5 MB after unlock) |
| GPU mean / max | 44.6 / 84.0 % |
| Back to idle | never while locked — hyprlock holds ~18 % CPU / ~44 % GPU |

Runs 1–2 at 09:09; run 3 at 14:39 after VSCodium/kilo/mpv had been opened (still >500 ms, so load is not the cause of the failure). "Visible" = `hyprctl locked` turned true; Hyprland exposes the lock as a session lock, not a layer, so `hyprctl layers` cannot see it.

### D8 — Quickshell cold start (3 restarts, 50 ms poll)

| Run | Process appears | Layer surfaces visible | PSS @10 s | PSS @60 s | CPU peak | Back to ≤1 % |
|---|---|---|---|---|---|---|
| 1 | 67 ms | 1919 ms | 131.4 MB | 133.8 MB | 105 % | 2.2 s |
| 2 | 37 ms | 1686 ms | 142.2 MB | 140.5 MB | — | — |
| 3 | 42 ms | 1618 ms | 144.7 MB | 146.1 MB | — | — |

Startup is one-core-bound (105 % peak) and the bar needs 1.6–1.9 s on this Celeron; process spawn itself is 37–67 ms.

---

## 6. Memory soak (45.5 min, 10 s sampling, 22 actions)

File: `raw/e_soak.proc.csv` (271 sweeps), markers `raw/e_soak.markers.csv`.

| Process (PID) | Start | Min / max | End | Full-window fit | Last 30 min | Levels off? |
|---|---|---|---|---|---|---|
| quickshell (7364) | 140.36 MB | 138.76 / 143.66 MB | 143.63 MB | **+2.50 MB/h** | **+0.36 MB/h** | **Yes** — steps ~2 MB after a wallpaper/notification action, then flat |
| Hyprland (786) | 85.20 MB | 85.20 / 87.15 MB | 87.15 MB | +0.62 MB/h | — | Yes (no monotonic rise) |
| minimal-native notify (7394) | 1.187 MB | 1.186 / 1.199 MB | 1.199 MB | +0.013 MB/h | — | Flat |
| awww-daemon (1052) | 0.627 MB | 0.625 / 0.628 MB | 0.628 MB | +0.001 MB/h | — | Flat |

No unbounded growth; quickshell's total growth over 45 min is +3.27 MB and is action-driven caching, not a leak.

---

## 7. Comparison with the earlier baseline

| Metric | Earlier baseline | This audit | Change |
|---|---|---|---|
| quickshell idle CPU | 0.4 % | **0.210 %** | −48 % |
| quickshell PSS | 193.4 MB | **131.5 MB** (143.6 MB after restart) | −62 MB (−32 %) |
| Hyprland idle CPU | 1.0 % | **0.207 %** | −79 % |
| Hyprland PSS | 32.6 MB | **87.3 MB** | **+54.7 MB (2.7×)** |

CPU is a clear improvement on both components. The Hyprland memory comparison needs a caveat: this audit reports full `smaps_rollup` PSS (shared file/shmem pages included), Hyprland RSS is 133 MB and Pss_Anon 45.6 MB. A 32.6 MB baseline is consistent with private-dirty/RSS-private accounting; the two numbers are probably not the same metric. Even so, if the developer's baseline used the same PSS method, it is a 2.7× regression worth checking (Mesa/LLVM shared pages count only once system-wide).

---

## 8. Top offenders, ranked by impact

1. **Notification stack repaint (quickshell).** 20 notifications in 2.9 s → 35 % CPU peak, 16.6 % mean; after the burst the *visible* stack keeps quickshell at **16.8 % mean for 40 s** and 5.7 % for the next 20 s, only reaching 0.2 % after ~60 s. Evidence: `raw/d4_notify_burst.proc.csv`, `raw/d4_notify_settle.proc.csv`, timestamps 07:33:24–07:35:34. Trigger: any burst; long-text notifications amplify it.
2. **Picker cold start (quickshell).** 450–487 ms to open (budget 400) and **+98 MB PSS** while open, 129.7 % CPU peak. It spawns a second Quickshell process per invocation. Evidence: `raw/d2_picker.*`, `raw/c_bench.txt` (picker 449.5 ms, max 818.9).
3. **Lock screen (hyprlock).** 560/606/810 ms to lock (budget 500) and **~18–20 % CPU + ~45 % GPU while idle on a static lock screen** for the full 66 s. quickshell also rises from ~140 to 194 MB during lock. Evidence: `raw/d7_lock_start.json`, `raw/d7_locked.proc.csv`, `raw/d7_locked.sys.csv`.
4. **Launcher / clipboard latency (rofi).** 123–153 ms vs the 120 ms budget; one rofi start costs a 110 % CPU spike and 4 MB. Under Firefox load the medians stay ~124 ms, so this is startup cost, not contention. Evidence: `raw/c_bench.txt`, `raw/d1_launcher_clipboard.markers.csv`, `raw/f_bench_latency.txt`.
5. **Blur while moving/resizing (Hyprland).** GPU 55.9 % vs 37.3 % mean (peak 83.5 % vs 63.5 %) and CPU 15.2 % vs 13.1 % with blur on. Evidence: `raw/d6_blur.markers.csv` + matching windows in `raw/d6_blur.proc.csv` / `.sys.csv`.
6. **Wallpaper change (minimal-native + awww).** ~0.83 s median, but one core is pinned at 100 % for the palette/encode step and the helper balloons to 36.5 MB PSS; awww adds 8 MB. Passes the 2 s budget, but it is the heaviest single-core burst in the desktop.
7. **minimal-native 1 Hz timer.** Exactly 1.00 wakeup/s, 0.028 % CPU — on the "no wakeups faster than 1/s" limit. Designed metrics poll (10 × 100 ms buckets), but on battery it is the only always-on timer besides hypridle's 5 s.
8. **Hyprland idle context switching.** 7.7 voluntary switches/s at 0.21 % CPU. Harmless for CPU, but it prevents deep C-states; no single periodicity was dominant (mode gap 0.5 s, best fold at 6 s, weak).

---

## 9. Log findings

Command: `journalctl --user -b` (174 lines), `-p warning` (13 lines), Hyprland log (2 887 lines), all Quickshell logs.

| Source | Count | Message |
|---|---|---|
| xdg-desktop-portal | 3 | `Failed to load RealtimeKit property: … ServiceUnknown: The name is not activatable` (boot only, 06:55:11) |
| tumblerd | 2 | `Failed to load plugin "tumbler-gepub-thumbnailer.so": libgepub-0.7.so.0: cannot open shared object file` (07:14:57 during the Thunar/D6 test; second at boot) |
| foot | 2 | `wayland: compositor does not implement the xdg-toplevel-icon protocol` |
| dbus-broker-launch | 4 | Xfce/Thunar/tumbler service files "not named after the D-Bus name" (warning severity) |
| wireplumber | 1 | `Failed to get percentage from UPower: … NameHasNoOwner` |
| systemd (user) | 1 | `sound.target` start/stop transaction ignored |
| Hyprland (aquamarine) | 9 ERR / 0 WARN | 5 startup backend probes (`No CRTC 0`, wayland backend probe, no adaptive sync), 2 `Cannot commit when a page-flip is awaiting`, 2 touchpad `kernel bug: Touch jump detected and discarded` |
| Minimal (quickshell, minimal-native, awww, hypridle) | **0** | no errors, warnings, crashes or OOM kills in any log |

No crash, OOM or killed process. The only test-window match is the tumblerd plugin error at 07:14:57 (Thunar thumbnailer, unrelated to Minimal). Hyprland's log has no timestamps, so the 2 page-flip errors cannot be pinned to a scenario; they did not repeat during the 45 min soak or the 10 min idle run.

---

## 10. Reproduce

```bash
cd ~/minimal-perf-20261207-0659

# Environment (A)
bash scripts/collect_env.sh                 # → raw/env.txt

# Idle soak (B): 2 min settle, 10 min @1 s, top scan
bash scripts/idle_run.sh                    # → raw/b_idle.{proc,sys}.csv, raw/b_top.csv

# Built-in benchmark (C)
bash scripts/bench_run.sh                   # RUNS=5 IDLE=30 bash ~/minimal/scripts/bench.sh
                                            # → raw/c_bench.txt

# Interactions D1-D6, D8 (detached; parks the agent terminal on ws4)
bash scripts/run_scenarios.sh               # → raw/d*.{markers,proc,sys}.csv

# D7 lock timing + 60 s locked sampling (needs a human to unlock)
PYTHONPATH=scripts python3 scripts/lock.py
python3 scripts/lock_sh_measure.py          # real Super+L path
python3 scripts/lock_once.py

# Memory soak (E), 45 min
PYTHONPATH=scripts python3 scripts/soak.py  # → raw/e_soak.*

# Firefox pressure (F)
PYTHONPATH=scripts python3 scripts/pressure.py

# Logs (H)
bash scripts/collect_logs.sh

# Wakeup probe (B/I)
PYTHONPATH=scripts python3 scripts/wakeup_probe.py
python3 scripts/wakeup_analyze.py

# Portals missed by comm truncation
PYTHONPATH=scripts python3 scripts/portals_sample.py

# Everything → tables
python3 scripts/analyze.py                  # → raw/analysis.json, logs/analysis.txt
```

Raw data (all under `raw/`): `env.txt`; `b_idle.{proc,sys}.csv`, `b_idle.{start,end}.txt`, `b_idle.workspace.json`, `b_top.csv`, `b_portals.csv`; `c_bench.txt`, `c_bench.meta.txt`; `d1_launcher_clipboard.*`, `d2_picker.*`, `d3_wallpaper.*`, `d4_notify_burst.*`, `d4_notify_settle.*`, `d5_workspaces.*`, `d6_blur.*`, `d8_coldstart_{1,2,3}.*`, `d8_summary.json`; `d7_lock_start.json`, `d7_locked.{proc,sys}.csv`, `d7b_lock_sh.json`, `d7c_lock_sh.json`; `e_soak.{proc,sys}.csv`, `e_soak.markers.csv`, `e_soak.meta.json`; `f_pressure.{proc,sys}.csv`, `f_pressure.markers.csv`, `f_bench_latency.txt`; `wakeup_probe.csv`; `journal_user_boot.log`, `journal_user_warning.log`, `quickshell-logs/*.qslog`, `hyprland-logs/hyprland.log`, `h_log_summary.txt`; `analysis.json`; `logs/analysis.txt`.

---

## 11. Suggestions for the developer

1. **Notifications (island bar / notification presenter).** Stop repainting the whole stack after it has settled. A static visible stack should cost ~0 %, not 16.8 % for 40 s. Cap the number of simultaneously rendered cards (e.g. show 3 + "17 more"), freeze blur/animation for off-screen cards, and consider dismissing the burst summary automatically. Evidence: D4 settle CPU blocks (16.8 % → 5.7 % → 0.2 %).
2. **Picker.** Avoid spawning a second Quickshell per invocation: pre-warm one hidden picker instance on idle, or reuse the main shell's process/scene. The 450 ms is Quickshell cold start (~300 ms of it), and the +98 MB PSS is a second full shell. Evidence: D2 PSS 140 → 239 MB, D8 layer 1.6–1.9 s.
3. **Lock screen (hyprlock config).** 18–20 % CPU / 44 % GPU on a *static* lock screen is the single biggest battery cost measured. Disable or reduce the animated/blurred background, lower the clock/label refresh, and avoid per-frame repaints. Also trim work before `hyprlock` exec in `lock.sh` (four helper scripts + fontconfig check) and consider a pre-rendered config to cut the 560–810 ms to <500 ms. Evidence: `d7_locked.proc.csv`, `d7_locked.sys.csv`, 560/606/810 ms.
4. **Launcher / clipboard (rofi theme).** 123–153 ms is 3–33 ms over budget; rofi's startup spike is 110 % CPU. A lighter theme (fewer blur/shadow layers, no icon-theme scan) or `rofi -no-lazy-grab` tuning should recover it. Evidence: bench + D1.
5. **Blur (Hyprland config).** `blur:size=7, passes=3` costs +50 % GPU and +16 % CPU while moving windows. `passes=2` and/or `size=5` would likely halve that with little visual difference at 1366×768. Evidence: D6 A/B.
6. **Wallpaper / palette (minimal-native + awww).** Move palette extraction/encoding to a worker thread or cache the palette keyed by image hash; today one core is pinned at 100 % and the helper reaches 36.5 MB. Operations already pass the 2 s budget, but this is the worst single-core burst. Evidence: D3.
7. **minimal-native timers.** The 1 Hz metrics tick is exactly at the wakeup limit. Consider 2 s when idle/on battery, and skip the tick when no consumer (island hidden) is reading metrics.
8. **Hyprland memory.** CPU is excellent, but full PSS is 87 MB. If the 32.6 MB baseline used the same method, profile `smaps_rollup` categories (Pss_Anon is only 45.6 MB; the rest is shared Mesa/LLVM). Not an action item until the metric is confirmed.

---

## Caveats

- The opencode TUI is a 60 fps terminal: while the agent streamed, Hyprland read 13–20 % CPU. All long tests were run detached with the agent terminal moved to workspace 4; the idle soak ran on workspace 1 with no windows.
- The 200 ms interaction sampler itself cost 9.5–12.3 % of the 2-core machine (`meta.json` `sampler_self_cpu_pct`); per-process CPU is still read from `/proc` ticks, but scheduler contention may add a few ms to latencies.
- `perf`, `powertop`, `pidstat`, `intel_gpu_top`, `nvtop` are not installed; no installation was requested. Wakeups are inferred from voluntary context switches at 100 ms plus timer inspection, not from powertop.
- Battery telemetry is inconsistent on this firmware: AC `online=1` while the battery reports `Discharging 100 %`, upower `energy-rate 0 W`, `CURRENT_NOW` nonsensical. Power figures therefore come from CPU/GPU utilisation, not watts.
- Portals were sampled after the main window (VSCodium/mpv open) but are event-driven and showed exactly 0.000 % CPU.
- D7 run 3 happened ~5 h after runs 1–2 and with VSCodium/kilo/mpv open; it is included for the median, and the FAIL holds for all three samples.
