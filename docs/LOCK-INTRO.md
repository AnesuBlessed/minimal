# Lock intro: a short animation before the lock screen

Status: **proposal, not built yet.** This document explains the animation we
want to borrow, what it is made of, and how Minimal would rebuild it so it fits
the shell. Nothing here has been implemented or tested yet.

- Source: [Horizon0427/Arch-Config](https://github.com/Horizon0427/Arch-Config),
  folder `prelock/` ("Hypr-Prelock"), together with `hypr/scripts/smart_lock.sh`.
- Licence: MIT, © Horizon0427. Minimal can reuse the ideas and code if the
  copyright notice is kept. The plan below reimplements the ideas, and the
  credit stays in this document and in the new component's header.

---

## 1. What the user sees

You press the lock key. The desktop dims for about a second while a short
animation plays in the middle of the screen. The animation ends on the lock
screen, which then fades in. The password box appears on top.

Their pool has five animations. The launcher picks one at random unless you
name one:

| Name | What it looks like | Length |
| --- | --- | --- |
| **classic** | The screen dims to 60%. Two thin lines shoot out to the left and right of the centre. Two rings draw around the middle in opposite directions (a thick one, radius 120, and a thin one, radius 145). A padlock spins in half a turn and its shackle snaps shut near the end. | 1.2 s |
| **swift** | Two tall bars, 100 px wide, slide past each other in opposite directions, with thin "detail" bars beside them. The lock and its rings shrink into the centre as the screen dims. | 1.0 s |
| **diagonal** | Translucent coloured strips sweep across the screen at 45°, one after another (staggered by about 0.16 s each), until they cover it. | 1.05 s |
| **meteor** | 220 small meteors fly in from the edges and swirl around two vortices before settling. | 1.45 s |
| **liquid** | A screenshot of the desktop is warped by a "liquid glass" refraction shader, as if the screen were melting into glass. | 2.0 s |

Each animation colours itself from a palette with seven roles: `background`,
`foreground`, `primary`, `secondary`, `tertiary`, `accent` and `contrast`. In
classic, for example, the dim layer uses background, the lines use secondary,
the thick ring primary, the thin ring accent, the padlock tertiary and its
keyhole contrast.

## 2. What it is made of

### 2.1 The program (`prelock`)

- About 1,500 lines of **C11** using **Raylib**, a small game and graphics
  library. It is built with `make install`, which puts the program in
  `~/.local/bin/prelock` and the liquid shader in `~/.local/share/prelock/`.
- When it runs, it opens a **transparent, borderless, full-screen window**
  (titled `Smooth_Prelock`) on the focused monitor and draws at 60 fps.
- Each animation is one C file with a `draw(frame)` function. The function
  gets the screen size, progress from 0 to 1, an eased version of the
  progress, a global alpha and the palette. Drawing uses simple Raylib calls
  such as `DrawRectangle`, `DrawLineEx` and `DrawRing`, plus a hand-drawn
  padlock (`components/lock_icon.c`).
- **liquid** also captures the screen with `grim` and runs a GLSL fragment
  shader (`liquid_glass.fs`) on it.
- The palette is read from `~/.config/prelock/palette.conf`, a file of
  `role=rrggbb` lines. If it is missing, everything is monochrome. Their
  wallpaper colour tool (Matugen, with a custom `contrary` palette that stock
  Matugen does not have) writes this file.

### 2.2 The launcher (`smart_lock.sh`, bound to Super+Alt+L)

The order of events is:

```
Super+Alt+L
  └─ smart_lock.sh
       1. start prelock on the focused monitor, with a "ready" pipe
       2. wait (up to 4 s) until prelock writes to the pipe; it does this
          once it has drawn its last frame and is holding it on screen
       3. start hyprlock; hyprlock's fade-in takes a screenshot, which
          is now prelock's last frame, so the lock screen grows out of it
       4. you type your password; hyprlock exits
       5. touch /tmp/prelock_unlocked so prelock fades itself out (0.3 s)
```

If the ready signal never arrives, it waits 2.5 s and locks anyway.

### 2.3 The patched hyprlock (optional)

Stock hyprlock takes **one** screenshot when it starts and uses it for both
the fade-in and the fade-out. Because that screenshot is prelock's last
frame, unlocking briefly shows the animation's last frame again before the
desktop appears.

Their fix is a patch to hyprlock 0.9.6 that adds a second, "clean" screenshot
for the fade-out:

- The launcher takes that screenshot with `grim` before the animation starts.
- It builds a separate copy of hyprlock, `~/.local/libexec/prelock/hyprlock-prelock`.
- That copy uses the clean screenshot when you unlock.

If anything is missing, it falls back to the stock flow.

## 3. Why we would not copy it as it is

| Issue | Why it matters for Minimal |
| --- | --- |
| C plus Raylib build step | It adds a compiler dependency and an extra package to the installer. Another binary to rebuild and to break after updates. |
| A separate window drawn by its own toolkit | It cannot use Minimal's fonts, Lucide icons, palette, reduced-motion setting or motion speed. |
| Patched copy of hyprlock | It means maintaining a modified build of the program that guards the password, pinned to 0.9.6, and rebasing it on every hyprlock release. Not worth the risk. |
| Its own palette file and Matugen `contrary` palette | Minimal already publishes one palette (`$XDG_STATE_HOME/minimal/palette.json`). A second copy would drift. |
| Fixed `/tmp/prelock_unlocked` path | It is shared by every user on the machine and isn't private. Minimal keeps runtime files in `$XDG_RUNTIME_DIR`. |
| It delays the lock by 1–2 s | That is fine for a key press, but **dangerous on lid close or sleep**: logind gives the locker only a short time before suspending. Minimal's rule is "nothing may delay locking" (see `scripts/lock.sh`). |
| Random choice and generic padlock | It doesn't follow the "Quiet" look: near-monochrome, one accent per view, thin Lucide icons. |

## 4. How Minimal would do it

### 4.1 Name and look (rebranding)

- **Name:** "Lock intro" in Settings, `LockIntro` in code. The Prelock name is
  not used.
- **Colours** come from Minimal's own palette. Their seven roles map to Minimal
  roles like this:

  | Prelock role | Minimal role |
  | --- | --- |
  | background | black at 55–60%, the same as the lock screen's dim |
  | foreground | `onSurface` |
  | primary | `primary` (the wallpaper accent, used **once**: the main ring) |
  | secondary | `onSurface` at 55% (lines) |
  | tertiary | `onSurface` (padlock) |
  | accent | `outline` (second, thin ring) |
  | contrast | `surface` (keyhole) |

  This keeps the "accent once per view" rule. Classic becomes mostly white and
  grey with a single ring in the wallpaper colour, which matches the faded day
  number on the lock screen.
- **Padlock:** the Lucide `lock` and `lock-open` outline, drawn at 2 px, so it
  matches the icon style used everywhere else. The shackle closing becomes
  the change from lock-open to lock.
- **Motion:** Minimal's `minimal` curve (`0.16, 1, 0.3, 1`, already used by
  hyprlock's fade-in) instead of their quint and cubic curves, plus
  `Theme.motionScale` (Quick ×0.76, Normal ×1, Calm ×1.28). With **reduced
  motion** turned on, the intro is skipped.
- **Length:** each style should take 0.8–1.0 s at Normal speed, so locking
  never feels slow.

### 4.2 Building blocks

The intro is drawn by **Quickshell**, which is already running and already has
the palette, fonts and settings:

- **`island/LockIntro.qml`** (new): one full-screen overlay window per monitor
  on the top layer, which grabs keyboard and mouse while it plays. Typing
  during the intro goes nowhere instead of into your apps. It draws with
  `Canvas` and plain QML items, with no shader effects, so it also works with
  the software renderer and in our preview tool. The styles are small
  components (`LockIntroClassic.qml`, `LockIntroSwift.qml`, …) that share one
  `progress` value.
- **IPC:** a new `lockIntro` handler in `ShellActions` (`play <style>` and
  `clear`). It replies once the last frame is on screen.
- **`scripts/lock.sh --intro`:**
  - Asks Quickshell to play the intro.
  - Waits for the reply, **at most 1.6 s**.
  - Then starts hyprlock as it does today.
  - If Quickshell is not running, crashes or is slow, the timeout means the
    lock still happens. The intro can never stop the screen from locking.
- **Keybinds:**
  - Only **Super+L** passes `--intro`.
  - Idle (`hypridle` `lock_cmd`), lid close and `before_sleep_cmd` keep
    calling `lock.sh` with no flag, so they lock **instantly**, exactly as
    now.

### 4.3 The handoff (no patched hyprlock)

The unlock problem from section 2.3 is solved by design instead of by
patching:

- The intro's **last frame is the lock screen's background.** It ends by
  cross-fading into `~/.cache/minimal/wall.lock.png`, the same tinted
  wallpaper hyprlock shows.
- Hyprlock's fade-in screenshot is therefore the lock background, so the lock
  screen appears without any jump.
- When you unlock, stock hyprlock fades out that same screenshot, which is
  the tinted wallpaper and **not** a frozen animation frame. The unlock looks
  like the glass lifting off the desktop, which is natural.
- After hyprlock reports the session as locked, Quickshell removes the
  overlay, so the desktop is clean underneath when you unlock. A
  `clear` call from `lock.sh` after unlocking is a second safety net.

### 4.4 Which styles, and how hard each is

| Style | Port to QML | Note |
| --- | --- | --- |
| classic | Easy | Lines, two arcs, an icon. The best fit for the Quiet look; recommended default. |
| swift | Easy | Rectangles moving on the curve. |
| diagonal | Easy–medium | Rotated rectangles with staggered delays. The colours need taming to avoid a rainbow: use shades of one accent. |
| meteor | Medium | 220 particles on a Canvas is fine at 60 fps, but must be checked on weak GPUs. |
| liquid | Hard / skip | It needs a screenshot plus a real shader, and shaders don't render in our preview or test tooling. Leave it out at first. |

### 4.5 Settings

Under **Settings → Island & Motion**, next to the existing motion options:

- **Lock intro:** Off / Classic / Swift / Diagonal / Random. The default is
  **Classic**.
- The intro follows the existing *Reduce motion* and motion speed
  options. It does not get separate speed controls.

### 4.6 Tests

- Shell test: `lock.sh` without `--intro` never calls the intro IPC.
  `lock.sh --intro` starts hyprlock within 1.6 s even when the IPC hangs (use a
  stub `qs` that sleeps).
- Shell test: `hypridle.conf` and the lid and sleep bindings never pass
  `--intro`.
- QML test: each style reaches `progress == 1` and reports "done". Reduced
  motion reports done immediately without drawing.
- Preview renders of the first, middle and last frames of each style, for
  review before merge.

## 5. Decisions still open

1. Which styles to ship: classic only, or classic + swift + diagonal?
2. Default to a fixed style (recommended: Classic) or Random?
3. Should the intro also play on the **focused monitor only** (like theirs) or
   on every monitor? The recommendation is every monitor, so no screen shows
   a plain desktop while another animates.

## 6. Credits

Animation ideas, timings and the launcher handshake come from
**Hypr-Prelock** by Horizon0427 (MIT). Minimal's version is a reimplementation
in QML. No C code, shader or hyprlock patch is copied.
