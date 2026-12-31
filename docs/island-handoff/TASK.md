# Finish Minimal’s low-end optimization and redesign the entire Island

**Repository** [AnesuBlessed/minimal](https://github.com/AnesuBlessed/minimal) · **Working branch** `perf/island-finish` · **Report** [REPORT.md](REPORT.md)

Work from the repository root. Everything needed to start is in this branch. You have repository access only. The owner's desktop, earlier local checkout and lab wrappers are unavailable.

You own this as **one continuous engineering and design assignment**. Work through every phase below, implement the changes, test them, inspect the rendered UI, fix regressions, commit and push the verified work, and leave a reviewable report. A plan, isolated mockups or a single finished page are intermediate milestones. Keep going through all remaining work you can safely perform. If one test needs unavailable hardware, document exactly what is missing and continue the other phases. Make routine engineering and design decisions yourself.

The goal is a distinctive, cohesive, responsive Island on my Intel HD Graphics 4400 laptop. Keep every useful feature, the normal visual quality and the normal motion profile. Each page should immediately communicate its purpose. Keep the rest of Minimal fast, especially idle memory, page opening, input response and recovery after use. Judge the complete build against the starting build.

## Phase 0 — Start from the actual checkpoint

Codex recently committed and pushed seven changes on `perf/extreme-isolation` in `https://github.com/AnesuBlessed/minimal.git`. The handoff revision on 31 December 2026 is **`288c342e9f8f7bbfe4360b3f68183e0aca0ff1e2`**. See [the commit](https://github.com/AnesuBlessed/minimal/commit/288c342e9f8f7bbfe4360b3f68183e0aca0ff1e2) and [PR #154](https://github.com/AnesuBlessed/minimal/pull/154). The new branch already contains that code and this handoff. The final code commit stabilizes a launcher test. The four Island and clipboard changes end at `a096c38`. The two lock changes end at `e316ace`.

- `1ce2b44` pauses six hidden busy indicators and resets their rotation.
- `4c0fa38` constructs hover, notification head, capture feedback, reveal and preview surfaces on demand. Preserve the volume and brightness glyphs.
- `7d9ed5a` avoids unnecessary clipboard preview timers after close and in text-only histories.
- `a096c38` reveals content earlier on expansion and shortens open-to-open resizes. Preserve the user's duration scale, closing and reduced motion.
- `b60a05d` combines cached lock date checking and linking. `e316ace` preserves nanosecond settings changes on GNU and Ubuntu coreutils.
- `288c342` makes the launcher cache test deterministic and distinguishes desktop entries from unrelated assets.

Select `perf/island-finish` in the GitHub workspace before editing. If the platform creates a separate task branch, use this branch as its base. Preserve any existing changes. In a workspace with Git, check the branch and code history from the root.

```bash
git status --short --branch
git log -10 --oneline --decorate
git merge-base --is-ancestor "$(cat docs/island-handoff/BASELINE.sha)" HEAD
(cd docs/island-handoff && sha256sum -c BASE.sha256)
```

If the checkout only contains `main`, fetch `perf/island-finish` from the repository and switch to its tracking branch in a clean workspace. If history is shallow, retrieve enough history for the ancestry check or verify the branch and baseline through GitHub. With repository APIs only, read the same files at that branch and record which commands you could not execute. Keep all newer changes on the branch. Never force-push, reset other work, merge into `main` or modify `perf/extreme-isolation` or PR #154.

Read [CONTRIBUTING.md](../../CONTRIBUTING.md), [the optimization tracker](../../OPTIMIZATION.md), [development notes](../DEVELOPMENT.md), [the README](../../README.md), [smoke limits](../../tests/smoke/budget.sh) and the relevant source. Use the implementation and tests to resolve stale notes. Start with the following measurements.

| Material | What it establishes |
| --- | --- |
| [Latest report](optimization-phase5.md) and [1,508 samples](optimization-phase5.csv) | Recent memory tours, page timings, picker experiments, mock lock and Foot. Experimental revisions are labelled separately. |
| [Previous review](REVIEW.md) and [phase 3 data](optimization-phase3.csv) | Picker comparisons, idle counter, diagnostic overhead, timer and audio findings. Phase 3 also contains several earlier experiments. |
| [Settings comparison](settings-comparison.md) and [phase 4 data](optimization-phase4.csv) | Offscreen construction costs, two GPU sets and the effects of host load and shared memory. |

Update [REPORT.md](REPORT.md) in `docs/island-handoff/` as you go and commit the report alongside the work. Store small sanitized measurements and synthetic screenshots under `docs/island-handoff/evidence/` or link to accessible CI artifacts. Keep scratch logs and temporary builds outside Git. Preserve the original baseline samples. Record decisions and a resumable checklist. Give brief updates at meaningful milestones.

## Working rules for the entire job

1. **New helpers use only Rust or C compiled with `cc`.** Prefer Rust in `native/src/` for state, I/O, parsing, caches, monitoring, IPC and longer-lived business logic. Use small C helpers for measured low-latency dispatch and low-level OS integration. Reuse the existing multicall binary and protocols. Keep the existing Qt C++ bridge for Qt-specific integration only. No new standalone C++ services, Python, Node, Bash or JavaScript runtime helpers. No added interpreter dependency. Existing build, installer, test and compatibility scripts can stay in their established roles. Developer-only tests and fixtures may use the repo’s existing tools.
2. Keep Quickshell, Qt Quick and QML for presentation, interaction, bindings and light UI state. Keep Hyprland Lua for compositor configuration. Register every new QML type and singleton in its local `qmldir`. Keep file scanning, subprocess loops, image decoding and blocking probes off the UI thread. Prefer event-driven work, lazy requests and existing services over new always-on processes.
3. Preserve the current Super+A route, working app search, focus behavior, recents and original Rofi fallback. Keep clipboard, wallpaper picker and power menu available as independent surfaces. Preserve shortcuts, settings, modes, display routing, IPC and fallbacks. Do not add a second resident launcher, an Omarchy dependency or new clipboard and wallpaper pages in the Island.
4. Use private HOME and XDG directories, a private D-Bus, test apps, synthetic media metadata and controlled services. The [CI workflow](../../.github/workflows/checks.yml) shows how to run the strict suites and a headless real-shell smoke test. Use the tracked [smoke harness](../../tests/smoke/run.sh) for software rendering where supported. Prove that tests run the correct QML and matching binaries for each revision. Separate builds and caches.
5. Leave my live desktop, login session, personal files, Git credentials, installed config and system services alone. No live redeploy, desktop reload, real lock, auth prompt, power action, display change, package replacement or merge without separate explicit permission and a recovery route. Use disposable copies and mocks wherever possible. Protect private clipboard, notification and location data. Never put private logs, tokens, device IDs, real messages or passwords in reports or Git.
6. Keep atomic writes, rollback, timeout and failure behavior. Never overwrite unreadable settings. Preserve previous data and unknown fields. Limit caches by bytes or lifetime. Respect user-supplied configuration, including allocator and render-loop overrides. No global environment changes, CPU-specific hacks, hidden quality cuts, artificial preload daemons, relaxed thresholds or deleted tests to make results look good.
7. Make small, reviewable commits and push each verified milestone to `perf/island-finish` or the platform's dedicated task branch. Verify the remote SHA if available. When the platform publishes changes through a pull request, include the report and evidence in that change. If publishing fails, keep the commits and return a retrievable patch through the workspace with the exact error. Never depend on a file on the owner's PC.

## Phase 1 — Establish a repeatable baseline and measurable goals

First reproduce the existing shell and take consistent before screenshots. Inventory actual page IDs, component lifetimes, input masks, settings, helper processes, timers and expensive paths. Build reusable measurements into the project's test or benchmark tooling for page openings, repeat switches, returns after eviction, notifications and post-reload behavior. Keep instrumentation off production hot paths.

**Work within the available environment.** Target a 1366 × 768 display, 120 test applications and 12 synthetic wallpapers. Measure the starting code and candidate on the same runner. Label hardware, software-rendered headless and offscreen results separately. Record commit, OS, Qt, Quickshell, renderer, resolution, refresh rate, scales, app load, CPU and any available I/O, power and thermal information. Avoid competing workloads during measurements.

The supplied Intel HD Graphics 4400 numbers are historical. A GitHub runner cannot certify the laptop's 80 MiB goal or its physical latency and power behavior. For each hardware-only check, supply a repeatable command or procedure with expected evidence and mark it **unverified**. Implement and run the portable tests, use synthetic fixtures and existing GitHub checks where available, and finish the remaining work. If your environment cannot execute anything, report that restriction clearly, provide tests and exact commands, and never report guessed measurements.

| Acceptance target | Last useful evidence and the job left |
| --- | --- |
| Fresh idle Quickshell PSS ≤80 MiB consistently | The two latest readings were 81.01 and 80.41 MiB. Earlier sets moved above and below 80. Repeat in both orders, at different times, and under comparable application loads. |
| Lower settled memory and no sustained growth | The recent median was 111.50 MiB after three tours. An earlier set saw 104.1 MiB under different conditions. Compare matched before/after runs and profile what remains after eviction. |
| Settings request to first visible content <200 ms | Median improved from 233 to 206.5 ms. Only 2 of 6 final runs passed. One separate tour measured 280 ms. Close the remaining gap and control the tail. |
| Repeat Island switches <80 ms | 30 of 30 passed on one route with a 68 ms maximum. Test additional orders, direct links, busy conditions and every redesigned page. |
| Launcher, clipboard and picker layer map <50 ms each | Verify first and repeat launches separately. The normal picker median was 55.95 ms first and 25.45 ms warm. First focused image took 149 ms. Record first usable content separately. |
| Foot usable in <100 ms | First prompt output took 719.6 ms and first test input 775.3 ms. Repeat medians were 85.1 and 102.2 ms. Check the full configured startup including Fish. |
| Visible lock screen <500 ms | The latest mock handoff dropped from 37 to 26 task starts. A mock cannot prove visible lock time. Measure actual visibility only in an authorized disposable login. |
| Whole-host idle task starts ≤50/min | Keep the full 60-second budget and all other smoke limits unchanged. Attribute starts to the relevant process tree. Separate host activity from the managed shell and its helpers. |
| Smooth motion, low idle cost and reliable input | Record first usable input, median, p95 where sample size supports it, worst frame gaps, dropped frames and CPU/GPU use during interaction. Home’s median longest gap rose from 44.5 to 49 ms in the last set despite faster opening. Investigate it. |

For key timing comparisons, use at least six matched pairs with alternating order and rotate which page goes first. Keep cold, warm and post-eviction samples separate. Report every miss, the sample count and distribution. Measure request, IPC arrival, layer map, first frame with real visible content, animation completion and input readiness as separate events. A loaded component, empty frame or placeholder cannot count as usable content.

For memory, sample after startup settles and a 20-second idle window. Repeat the existing Home → Weather → System → Calendar → Settings → Alerts → Controls → picker tour three times, opening and closing each surface. Wait 20 seconds after each tour and another 20 seconds after the third. Record fresh, peaks, settled and long-run results. Run a separate all-page tour and a multi-hour reopen, notification and reload test. Collect total, anonymous, file-backed, shared and swap PSS, anonymous huge pages, RSS, graphics buffer residency, page counts, helper costs and shell CPU time. Keep session and compositor totals separate. A second Qt session changes file sharing. A baseline with 4 MiB of huge pages inflated one recent difference. Never count that entire difference as a code saving.

## Phase 2 — Recover memory and eliminate avoidable background work

Profile before editing. Start with `shell.qml`, `island/Island.qml`, `IslandExpanded.qml`, `IslandDormant.qml`, `IslandHost.qml`, `services/`, `native/` and the image providers.

- Break down the idle cost by mapping, heap, QML objects, per-output duplication, fonts, textures, artwork, caches and helper processes. Identify which pages, loaders, bindings, models, timers or image resources survive a close and why. Distinguish allocator retention from growing live objects. Compare after evictions, bursts and reloads. Test existing jemalloc and Qt render-loop choices in isolated runs. Honor existing overrides.
- Make heavy content demand-driven. Release artwork, graphs, secondary editors, closed overlays, detached listeners, temporary models and unused per-screen data at the appropriate lifecycle boundary. Avoid an unload/reload penalty on rapid reopening. Preserve the existing 15-second eviction policy and reduced-motion behavior unless an alternative wins a measured comparison. Save only minimal non-sensitive state across eviction.
- Request images near their actual rendered size including scale. Bound source dimensions, decode memory, cache size, entry count and concurrency. Cancel or discard stale callbacks. Reuse a single decoded source where practical. Test enormous, corrupt, missing and rapidly changing files. Avoid unnecessary per-frame QML allocation, layout churn and offscreen textures.
- Count real wakeups, processes, threads and timer callbacks separately. Exercise normal, fallback, error, busy, hidden, parked, multi-monitor and reduced-motion states. Preserve required work for weather on the resting Island, automatic Night Light, wallpaper recovery and graph history. Avoid duplicate System sensor and disk probes when several pages request data. Test closing one output while another still needs the service.
- Trace what triggers repeated `audioctl.sh state` invocations. A previous sample attributed at least 399 of 496 whole-host starts to the installed shell’s audio checks. The lab’s event watcher already improved the private PipeWire case. Verify that it stays subscribed, recovers after disconnect and handles missing native support, Bluetooth, sink changes, routing and device hotplug. Fix unnecessary fallback storms at their source. Keep the working fallback. Separate your private session from the installed desktop when attributing starts.
- Recheck the old experiment in which removing the launcher, clipboard, power menu and picker together saved only about 4 MiB at idle. Treat that as a clue about priorities. Preserve all four features. Accept changes on measured value and explain any latency tradeoff.

## Phase 3 — Make openings and input reliably fast

- Trace Settings and the Island from the initial request to actual content, focus and readiness. Separate component compilation, instantiation, binding work, layout, margin fit, image decoding, animation and compositor presentation. Let the requested section do useful work during expansion. Avoid rendering the wrong default page first. Test a direct section request, sidebar navigation, a second IPC request, Escape mid-open, rapid reversal and opening after eviction.
- Profile distinct page orders and sizes. Measure even the slowest first load. Keep page switches under 80 ms with no blank intermediate state. Preserve spatial continuity and keyboard focus. Investigate the first-open Home frame gap. Keep a comparison of normal and reduced motion. Do not meet the target by fading in an empty container or disabling animations.
- Separate launcher, picker and clipboard startup into dispatch, mapping, focus, first useful content, last icon or preview and first input. Test application discovery, live installs and removals, missing icons and paths with spaces, # and %. Exercise large and empty wallpaper libraries, video-only libraries, current items far down the list, immediate user input, replacements at the same path, missing thumbnails and software rendering. Keep the first selection stable. Previous picker precompilation added about 0.8 MiB at idle and slowed repeat opens with little first-open benefit. Avoid repeating that tradeoff.
- Test text-only and mixed clipboard histories, large original images, late preview replies, keyboard search, paste, deletion, empty results and rapid close/reopen. Preserve the original payload and privacy. Keep the existing bounded preview path. Check power-menu rearming and capture cancellation.
- Separate Foot process startup, font and configuration work, Fish initialization, first emitted prompt, first display and the first accepted keystroke. Optimize costly synchronous startup while keeping the configured prompt, colors, completion, shell features and first-key behavior. Include fresh and repeat launches.
- Check lock startup with real date helpers, primed and missing caches, same-second edits, symlinks, scale and monitor changes, hung helpers and failed layout recovery. Preserve launch guards, permissions, lock fallback, privacy and notification replay. Never weaken authentication. Measure request to compositor lock event and to screen visible separately where authorized.

## Phase 4 — Give the Island one visual language and one motion model

Build on Minimal’s existing Quiet direction. Review the running UI and real source before drawing conclusions from old screenshots. Produce one deliberate visual system, then apply it consistently. Document the tokens and a before/after contact sheet.

- **Form.** Keep the dormant pill recognizable. Expanded surfaces should use subtle rounded rectangles, shared edge alignment, a clear reading order, calm negative space and one dominant element per view. Avoid turning all pages into the same grid of bordered tiles. Use asymmetry and density intentionally.
- **Tokens.** Consolidate spacing, insets, corner radii, border widths, icon sizes, optical alignment, typography levels and motion timings in existing `core/Theme.qml`, `Config.qml`, `Animations.qml`, `Typefaces.qml`, `Icons.qml` and shared `components/`. Respect user font, corner, scale, placement and appearance settings. Prefer Inter, tabular numerals for changing readings, purposeful type hierarchy, sentence case and a consistent Lucide stroke. Add named icons through `Icons` and rebuild the subset with `scripts/subset-icons.sh` when needed.
- **Color and depth.** Use the wallpaper palette, readable light and dark fallbacks, restrained neutral layers, a fine hairline and a small meaningful accent. Use existing fill, hover, selected and track roles. Album art, weather illustrations and app-specific accents can set local mood within the shared system. Keep warning colors meaningful and verify contrast on difficult wallpapers. Avoid a universal blur, repeated full-surface shadows, color noise and excessive capsule controls.
- **Interaction.** Give every actionable control clear rest, hover, keyboard focus, pressed, selected, disabled, pending, success and error states where relevant. Support pointer, keyboard, scroll wheel, dragging, Escape, accessible names and roles, visible focus, usable hit areas and screen-reader actions. Do not convey critical information by color or motion alone.
- **Motion.** Start at the actual dormant pill geometry and respect attachment, alignment and user scale. Interpolate to the target dimensions with stable anchors. Keep navigation, content and focus aligned during resizing. Use short directional transitions for related pages and return paths. Use restrained stagger on secondary content only. Maintain smooth reversals, rapid requests and interruption by alerts and OSDs. Reduced motion should present a complete usable frame immediately.
- **State.** Save the active tab, selected month or list item, non-sensitive scroll position and relevant keyboard focus on return, even after eviction when appropriate. Explicit deep links override remembered state. Never retain secrets, password fields, notification replies or armed destructive actions. Avoid keeping whole pages alive to remember a number.
- **Cost.** Favor GPU-friendly transforms and opacity, static gradients, shared cached artwork and small bounded drawing areas. No animation should run just because a hidden loader still exists. Stop timers, graphs, pulses, spinners and visualizers when hidden, parked, paused or reduced motion requires it. Keep necessary service data alive independently. Preserve click-through regions, workspace clearance, exclusive zones, auto-hide, multi-screen routing, preview and editor behavior.

## Phase 5 — Redesign all nine views with distinct purposes

Implement each design in its **existing** route. Reuse shared components where appropriate. Test and inspect each page before proceeding. For each, provide a normal screenshot, a difficult or empty case, a light/dark comparison and the memory and timing results from the same stage. Iterate on anything that looks generic, crowded, clipped or visually unfinished.

### 5A · Home

Use `panels/Dashboard*.qml` to create an elegant asymmetric dashboard. Make the clock the visual anchor with useful date context, a deliberate mix of large and small cards, concise system readings, media and a quick action strip. The layout must rebalance when cards are disabled or data is absent. Keep the current editor, ordering, shortcuts and configuration. Avoid a wall of identical metrics.

### 5B · Weather

Use `WeatherPage.qml`, its hourly, metric and daylight components and `WeatherService.qml`. Create an atmospheric illustration and a subtle background selected by real conditions and time of day. Draw a flowing, legible temperature curve with aligned hourly values, clear units, precipitation and daylight cues. Preserve forecast accuracy, location controls and readable offline, stale, loading, denied and unconfigured states. Recompute artwork only when the inputs change. Keep weather useful without animated particles or a video loop.

### 5C · Music

Make `MediaPage.qml` feel centered on the playing album. Use large, crisp artwork, restrained album-derived local colors, clear track hierarchy, playback controls, progress and an animated waveform. Reuse `ArtworkPalette`, `MediaArtwork`, `AudioSpectrum` and the media services. The existing spectrum is decorative. Keep it honest, avoid an extra recording service, and stop motion when hidden, paused or reduced motion is active. Handle long titles, multiple players, missing covers, consecutive changes, seeking and an interruption by a notification. Release old artwork.

### 5D · System

Use `SystemPage.qml`, `HistoryGraph`, `UsageRing` and the existing service consumers. Give it the precision of a small instrument panel. Align live CPU, memory, disk and network data, circular dials, hardware status and thermals with tabular numbers, units, readable scales and thresholds. Show what the machine actually exposes and make unavailable data clear. Keep histories bounded, avoid redundant work per output, pause unneeded probes and never draw invented live readings.

### 5E · Calendar

Give `CalendarPage.qml` an editorial layout with a large date, a clean month grid, distinct markers, a useful selected-day timeline and a clear way back to today. Preserve keyboard navigation, the user's displayed month and date selection. Handle month boundaries, leap years, six-row months, long labels and multiple events. The current events model can be empty. Connect real available data and make the empty state useful. Use fixtures only in tests. Do not invent appointments or add an account dependency.

### 5F · Control Center

Give `ControlCenter.qml` a tactile system of switches, expressive sliders, compact status summaries and expandable detail sections. Make the primary action distinct from opening details. Support dragging, wheel and keyboard increments, accessible value labels and immediate feedback with rollback on failure. Keep audio, Wi-Fi, Bluetooth, brightness, Night Light, power profiles and existing optional controls intact. Test moving focus, device changes, reconnects, disabled devices, rapid expansion and closing while a scan is running. Release device lists after the exit transition and clear Wi-Fi passwords on dismissal.

### 5G · Notifications

Use `NotificationCenter.qml`, `NotificationCard.qml`, `island/NotifyStack.qml`, `NotifyCard.qml` and the existing notification service. Create a readable stacked hierarchy grouped by app, with quiet app-specific accents, group counts, time, urgency and clear expand, dismiss and clear actions. Preserve replacement IDs, actions, replies, images, DND, expiry, history, lock hold and replay, privacy and multi-screen behavior. Keep the short-lived Island heads-up card distinct from history. Test malformed and oversized content, real bursts on private D-Bus, replacement during a fade, focus after dismissal and recovery after closing. Time from D-Bus request to the first visible frame and measure memory after the burst.

### 5H · Battery and Power

Make a large battery illustration with accurate proportional fill the focus of `BatteryPage.qml`. Add a restrained charging animation, real energy history, time estimate, health and power context, with clear plugged-in, discharging, held-at-limit, full, low and critical states. Keep charge-limit controls safe. Distinguish absent telemetry from zero. Keep `PowerPage.qml` useful on desktops and UPS systems. Stop charging motion when irrelevant and avoid keeping a hidden high-frequency history sampler alive.

### 5I · Settings

Clean up `SettingsPage.qml` and every `Settings*.qml` section around fast navigation, logical groups, useful visual previews and clear current values. Make advanced preferences discoverable without making every editor resident. Keep the direct-section path, search, existing configuration, save behavior, control and Island order editors, live preview, focus and scroll restoration. Test opening every section first, searching hidden options, jumping between sections, removing and restoring hover slots, editing previews and reopening after eviction. Preserve the independent display watchdog, pending changes, Keep, Revert, timeout, crash recovery and safe rollback when leaving Displays.

## Phase 6 — Complete the experience between pages

- Give the resting clock and status slot distinctive but quiet expressions for playback, charging, recording, screenshot countdown, notifications and battery warnings. Preserve the priority rules, mute, DND and keep-awake indicators, weather and alert timing. Define how states enter, interrupt, queue, expire and return. Test notification versus track change, recording versus countdown, charging versus critical warning and hover during auto-hide. No widening jumps, stale icons or stuck input masks.
- Bring Capture, session and power surfaces, quick controls, hover strip, OSDs, notification previews, screen selection and live editor previews into the same visual system without moving independent tools into the Island. Retain exact volume and brightness icon rendering. Exercise repeated selections, Escape, dual-monitor cancellation and reopening during a fade. Check that a previous power confirmation is disarmed.
- Test abrupt track or wallpaper changes, theme switches, missing covers, delayed replies, failed requests, duplicate events, interrupted animations, shell reload and reopening on another output. Verify each route for active and parked outputs. Make sure focus, geometry and selected state follow the correct output and remain recoverable.
- Review screenshots together as a family. Fix inconsistent margins, radii, text baselines, icon alignment, excessive outlines, cramped controls, clipping, truncated essential text and inaccessible contrast. Check the smallest supported logical size and scaled screens. Record motion clips or ordered frame captures for key transitions. A screenshot alone cannot verify motion.

## Phase 7 — Measure the cost of the finished design and close remaining gaps

Repeat the same measurements after **every redesigned view** and again for the complete integration. Use a consistent short check after each change and the full matched comparison before accepting a milestone. When a page regresses, isolate the cause, revise or revert your own unsuccessful experiment and remeasure. Budget memory across the complete shell. Never hide a regression by moving work into another process, delaying a sample or reporting only favorable runs.

1. Repeat the fresh idle, three-tour and long-run tests. Check idle CPU, helper counts, executable starts, memory after eviction, redraws on stationary screens and graphics buffer residency. Record the largest retained components and why. Verify that repeated shell reloads do not leak watchers, helpers or textures and that externally launched applications survive.
2. Capture frame gaps and input response at native resolution during expand, close, scrolling, media playback, seeking, rapid page switching, notifications and concurrent activity. Compare quiet and busy runs with CPU, I/O and thermal readings. Repeat at a higher refresh rate when available. Check Qt basic and threaded render loops locally without exporting a global default.
3. Compare GPU use and energy with blur enabled and disabled, glass and solid surfaces, and static and video wallpaper. Keep brightness, duration, power mode and workload fixed. Use actual energy or power counters where available. Context switches, CPU percentage and hardware wakeups measure different things. Mark unavailable energy readings explicitly.
4. Exercise single and multiple displays, mixed scales, fractional sizing, rotated outputs, hotplug, primary changes and focus routing. Use virtual outputs for safe coverage. Separate physical display evidence from simulation. Check that operations on one output do not evict resources still used by another.
5. Test wallpaper and palette publication, backend loss and recovery, greeter poster and video fallback, stale and missing previews, launcher freshness, clipboard caching and routing. Use disposable copies for greeter, install, update and restore regressions when touched. Keep display changes, login, real hardware, Bluetooth, authentication, suspend/resume and accessibility checks clearly marked if unavailable or unauthorized.
6. Follow the full checklist in `OPTIMIZATION.md` and relevant sections of `docs/DEVELOPMENT.md`. Reconcile the DONE and OPEN items with current measurements. Keep historical evidence intelligible. If a goal still misses, pursue another measured approach, explain any known cause and record the smallest next experiment. Distinguish an observed miss from an untested goal.

## Phase 8 — Verify, ship the branch and leave evidence

Run focused tests as you work. Extend the existing regression suites for new behavior, including timers, loader lifetime, model retention, bounded images, timestamp invalidation, direct navigation, reduced motion, screen routing, emergency exits, disabled states and failure recovery. Use explicit timestamps or event synchronization in tests that depend on ordering.

Run these checks from your working branch with isolated test directories and the repo’s dependencies. Read the scripts to confirm their behavior on this machine.

```bash
git diff --check
bash scripts/check.sh --source
cargo fmt --manifest-path native/Cargo.toml --check
cargo clippy --locked --manifest-path native/Cargo.toml --all-targets -- -D warnings
MINIMAL_TEST_STRICT=1 MINIMAL_REQUIRE_LUA=1 QT_QPA_PLATFORM=offscreen bash scripts/test.sh
```

Also run the separate real-shell headless smoke suite through `bash scripts/test.sh smoke` in a disposable environment with Quickshell, Sway and its dependencies. Use `scripts/bench.sh`, `scripts/perf-snapshot.sh`, `tools/picker-memory.sh`, `tools/blur-bench.sh` and `tools/lock-bench.sh` only after reviewing their side effects and pointing them at an appropriate test session. Do not run interactive benchmarks against my installed desktop. Keep the whole-host 50/min limit and all other smoke budgets unchanged. Check the full runtime log for binding loops, missing types, failed imports, stale signals and repeated errors. Run applicable shellcheck, icon subset and developer test lint checks. Review the actual visual results.

Update `OPTIMIZATION.md` and relevant project docs with accepted changes, exact revisions, measured outcomes, remaining work and any tradeoffs. Keep private captures, raw local data, large binaries, transient logs and dependencies out of Git. Inspect the cumulative diff against the verified starting revision. Check the final remote SHA against HEAD and inspect CI for that exact revision if available. Fix failures you cause and retest. If no workflow ran on your branch, say so. Leave PR #154 and main alone.

### Required final report

Commit the completed [REPORT.md](REPORT.md) at `docs/island-handoff/REPORT.md` on the same branch as the implementation. Include the following.

- Starting and last tested code SHAs, branch, GitHub link, commits in order, changed areas, reproduction steps and deployment status. Return the final report commit SHA in your reply after pushing.
- A table for every performance target showing baseline, final, sample counts, slowest cases, measurement endpoints and status. Use **met**, **missed**, **blocked** or **unverified** with reasons. Include all individual samples in CSV. Identify confounders and separate physical, virtual and software-rendered results.
- A nine-view design review with links to before/after screenshots, edge cases, transition captures, input behavior, accessibility and per-page performance changes. Document changes to the dormant Island and supporting surfaces separately.
- Exact commands, pass/fail/skip counts, tests added, CI links, failed experiments and their reversions, remaining risks, rollback by commit and the next experiment for each unresolved target. Preserve enough detail for Codex to audit the work independently.
- A short final message to me with the report path, branch and latest commit, what improved, what still misses, what could not be verified and any specific decision that genuinely requires my input.

Finish the implementation and verification across all phases you can run. Do not stop after writing a plan, creating screenshots or completing one page. Keep the evidence honest even if the hardware cannot meet every target. Leave a clean, reviewable branch and my live desktop untouched.
