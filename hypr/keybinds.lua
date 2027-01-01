-- =============================================================================
--  MINIMAL — KEYBINDINGS CONFIGURATION (LUA)
-- =============================================================================
--  Strictly conflict-free, deduplicated keybindings derived from Minimal.
-- =============================================================================
local mainMod = "SUPER"
local paths   = require("paths")

local minimal_ctl = paths.quote(paths.root .. "/build/minimal-native") .. " ctl"
local minimal_lock = paths.script("lock.sh")
-- Quickshell runs with `-p <checkout>`, so plain `quickshell ipc` cannot find
-- the instance. This wrapper always passes the same checkout directory.
local qs_ipc = paths.script("qs-ipc.sh")

-- Hyprland's bind parser expects modifier strings without spaces around
-- the plus ("SUPER+SHIFT+Q"). Normalize every combo through here so a
-- spaced form can never silently kill a bind. Must be defined BEFORE the
-- wrappers below (a later local would leave the wrapper calling a nil
-- global — that was the emergency-mode trip).
local function keys(combo)
    if type(combo) ~= "string" then
        return combo
    end
    local ok, out = pcall(function()
        return (combo:gsub("%s*%+%s*", "+"))
    end)
    if ok and type(out) == "string" then
        return out
    end
    return combo
end

local raw_bind = hl.raw_bind or hl.bind
local raw_unbind = hl.unbind
hl.raw_bind = raw_bind
hl.bind = function(combo, action, opts)
    combo = keys(combo)
    if raw_unbind then
        pcall(raw_unbind, combo)
    end

    -- A single invalid/unsupported key must not abort the rest of this module:
    -- Hyprland evaluates the Lua file sequentially, so that used to leave every
    -- binding below the bad entry unregistered with no useful error context.
    local ok, result
    if opts then
        ok, result = pcall(raw_bind, combo, action, opts)
    else
        ok, result = pcall(raw_bind, combo, action)
    end
    if not ok or result == false then
        local reason = ok and "bind API returned false" or tostring(result)
        print("[Minimal] Could not register keybinding " .. tostring(combo)
            .. ": " .. reason)
        return false
    end
    return result
end

-- Run compound commands through bash so pipes, && and || never depend on how
-- the exec dispatcher quotes its argument.
local function shell(command)
    return "bash -c " .. paths.quote(command)
end

-- =====================================================
-- 1. Window Management
-- =====================================================
hl.bind(mainMod .. " + Q", hl.dsp.window.close())
hl.bind(mainMod .. " + M", hl.dsp.window.fullscreen())
hl.bind(mainMod .. " + F11", hl.dsp.window.fullscreen())
hl.bind(mainMod .. " + SHIFT + F", hl.dsp.window.float({ action = "toggle" }))

-- Focus Navigation (Super + Arrows / HJKL)
hl.bind(mainMod .. " + left",  hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + right", hl.dsp.focus({ direction = "right" }))
hl.bind(mainMod .. " + up",    hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + down",  hl.dsp.focus({ direction = "down" }))
hl.bind(mainMod .. " + h",     hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + k",     hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + j",     hl.dsp.focus({ direction = "down" }))

-- Displays: Super + . jumps to the next display (the pointer goes along),
-- Super + Shift + . takes the focused window there.
hl.bind(mainMod .. " + period",         hl.dsp.focus({ monitor = "+1" }))
hl.bind(mainMod .. " + SHIFT + period", hl.dsp.window.move({ monitor = "+1" }))

-- Directional Window Moving (Super + Ctrl + Arrows)
hl.bind(mainMod .. " + CTRL + left",  hl.dsp.window.move({ direction = "left" }))
hl.bind(mainMod .. " + CTRL + right", hl.dsp.window.move({ direction = "right" }))
hl.bind(mainMod .. " + CTRL + up",    hl.dsp.window.move({ direction = "up" }))
hl.bind(mainMod .. " + CTRL + down",  hl.dsp.window.move({ direction = "down" }))

-- Window Resizing (Super + Shift + Arrows)
hl.bind(mainMod .. " + SHIFT + left",  hl.dsp.window.resize({ x = -30, y = 0, relative = true }), { repeating = true })
hl.bind(mainMod .. " + SHIFT + right", hl.dsp.window.resize({ x = 30, y = 0, relative = true }),  { repeating = true })
hl.bind(mainMod .. " + SHIFT + up",    hl.dsp.window.resize({ x = 0, y = -30, relative = true }), { repeating = true })
hl.bind(mainMod .. " + SHIFT + down",  hl.dsp.window.resize({ x = 0, y = 30, relative = true }),  { repeating = true })

-- Workspaces Switching & Moving (Super + [1-9])
for i = 1, 9 do
    hl.bind(mainMod .. " + " .. i,         hl.dsp.focus({ workspace = i }))
    hl.bind(mainMod .. " + SHIFT + " .. i, hl.dsp.window.move({ workspace = i }))
end

-- Pocket Dimension (Special Scratchpad Workspace)
hl.bind(mainMod .. " + BackSpace",         hl.dsp.workspace.toggle_special("pocket"))
hl.bind(mainMod .. " + SHIFT + BackSpace", hl.dsp.window.move({ workspace = "special:pocket" }))

-- Mouse Window Actions
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })
hl.bind(mainMod .. " + mouse_down", hl.dsp.focus({ workspace = "e+1" }))
hl.bind(mainMod .. " + mouse_up",   hl.dsp.focus({ workspace = "e-1" }))

-- =====================================================
-- 2. Applications & Shell Controls
-- =====================================================
-- Terminal (Foot)
hl.bind(mainMod .. " + T", hl.dsp.exec_cmd("foot"))

-- Original dual-pane Rofi launcher.
hl.bind(mainMod .. " + A", hl.dsp.exec_cmd(minimal_ctl .. " toggle launcher"))
hl.bind(mainMod .. " + Tab", hl.dsp.exec_cmd(minimal_ctl .. " toggle window"))

-- Clipboard (0ms Anchored Rofi via minimal-native ctl)
hl.bind(mainMod .. " + V", hl.dsp.exec_cmd(minimal_ctl .. " toggle clipboard"))
-- Clearing the history cannot be undone, so it asks first.
hl.bind(mainMod .. " + SHIFT + C", hl.dsp.exec_cmd(paths.script("clipboard-wipe.sh")))

-- File Manager (Thunar with Phone Cable Sharing Stack)
hl.bind(mainMod .. " + E", hl.dsp.exec_cmd("thunar"))

-- Web Browser (Brave)
hl.bind(mainMod .. " + B", hl.dsp.exec_cmd("brave"))

-- Code Editor (Codium - Dedicated Conflict-Free Keybind)
hl.bind(mainMod .. " + O", hl.dsp.exec_cmd(shell("codium || code")))

-- Island Control Center (WiFi, Bluetooth, Settings)
hl.bind(mainMod .. " + N", hl.dsp.exec_cmd(shell(qs_ipc .. " call control-center toggle")))
hl.bind(mainMod .. " + SPACE", hl.dsp.exec_cmd(shell(qs_ipc .. " call control-center toggle")))
hl.bind(mainMod .. " + comma", hl.dsp.exec_cmd(shell(qs_ipc .. " call settings open")))
hl.bind(mainMod .. " + SHIFT + N", hl.dsp.exec_cmd(shell(qs_ipc .. " call notifications toggle")))

-- Wallpaper picker (hosted by the desktop shell; minimal-native ctl uses its socket)
hl.bind(mainMod .. " + W", hl.dsp.exec_cmd(minimal_ctl .. " toggle picker"))
hl.bind(mainMod .. " + SHIFT + W", hl.dsp.exec_cmd(paths.bin("minimal-native") .. " wallpaper random"))

-- System & Session (full-screen power menu)
-- Super+L is the only lock shortcut (so L is not used for focus).
hl.bind(mainMod .. " + L", hl.dsp.exec_cmd(minimal_lock))
hl.bind(mainMod .. " + Escape", hl.dsp.exec_cmd(shell(qs_ipc .. " call session-page toggle")))
-- Restart the whole shell (supervisor + Quickshell) in place.
hl.bind(mainMod .. " + R", hl.dsp.exec_cmd(paths.script("restart-shell.sh")))
-- Reloading the Hyprland config and re-aligning windows (was Super+R).
hl.bind(mainMod .. " + CTRL + R", hl.dsp.exec_cmd(shell(
    "hyprctl reload && " .. paths.quote(paths.root .. "/build/minimal-native") .. " align")))

-- Laptop lid. Closing locks (through lock.sh, so media pauses and the SDDM
-- snapshot exists); with another display in use it only switches the
-- built-in panel off. Opening brings the panel back and wakes the screen.
local awayctl = paths.script("awayctl.sh")
hl.bind("switch:on:Lid Switch", hl.dsp.exec_cmd(awayctl .. " lid close"), { locked = true })
hl.bind("switch:off:Lid Switch", hl.dsp.exec_cmd(awayctl .. " lid open"), { locked = true })

-- =====================================================
-- 3. Media, Audio & Hardware Controls
-- =====================================================
-- Screenshots, recordings, mark-up and copy-text
-- Area keys open the shell's own selector (panels/RegionSelect.qml) through
-- its socket: it is already loaded, so it shows on the next frame. Drag an
-- area, click a window (or the screen), Enter for what is under the
-- pointer, Esc to cancel. When the shell is not running, minimal-native ctl runs
-- capturectl.sh itself and slurp asks for the area.
local capture = paths.script("capturectl.sh")
local function area(request)
    return hl.dsp.exec_cmd(minimal_ctl .. " capture " .. request)
end
hl.bind("Print",               area("region copy"))
hl.bind(mainMod .. " + SHIFT + S", area("region copy"))
hl.bind("SHIFT + Print",       area("annotate"))
hl.bind(mainMod .. " + SHIFT + O", area("ocr"))
hl.bind(mainMod .. " + SHIFT + R", area("record"))
-- The screen in use (the focused display, where the pointer is), straight
-- to the helper: no selection, works even without the shell.
hl.bind(mainMod .. " + S",     hl.dsp.exec_cmd(capture .. " screenshot monitor '' both"))
hl.bind(mainMod .. " + Print", hl.dsp.exec_cmd(capture .. " screenshot monitor '' copy"))
-- Every display at once.
hl.bind("CTRL + Print",        hl.dsp.exec_cmd(capture .. " screenshot full '' copy"))

-- Audio Hardware Controls
-- `-l 1.0` caps raising at 100%: past that PipeWire amplifies in software and
-- laptop speakers clip and distort. (AudioService enforces the same limit.)
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+"),  { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"),  { locked = true, repeating = true })
hl.bind("XF86AudioMute",        hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), { locked = true })
hl.bind("XF86AudioMicMute",     hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"), { locked = true })

-- Fallback volume controls (without Fn key)
hl.bind(mainMod .. " + equal",     hl.dsp.exec_cmd("wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+"), { repeating = true })
hl.bind(mainMod .. " + minus",     hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"), { repeating = true })
hl.bind(mainMod .. " + backslash", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"))

-- Screen Brightness
-- Down stops at 1%, like the Island slider: at 0 many panels switch the
-- backlight off and the screen looks dead. (brightnessctl 0.5.1 takes the
-- minimum as a raw value, so work it out from the maximum.)
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("brightnessctl set 5%+"), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(shell(
    "max=$(brightnessctl max) || exit; brightnessctl --min-value=$(( max >= 100 ? max / 100 : 1 )) set 5%-")),
    { locked = true, repeating = true })

-- Media Playback
hl.bind(mainMod .. " + ALT + Space", hl.dsp.exec_cmd("playerctl play-pause"))
hl.bind("XF86AudioPlay",       hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
-- Some keyboards send a separate Pause key, or Pause and Stop.
hl.bind("XF86AudioPause",      hl.dsp.exec_cmd("playerctl pause"),      { locked = true })
hl.bind("XF86AudioStop",       hl.dsp.exec_cmd("playerctl stop"),       { locked = true })
hl.bind("XF86AudioNext",       hl.dsp.exec_cmd("playerctl next"),       { locked = true })
hl.bind("XF86AudioPrev",       hl.dsp.exec_cmd("playerctl previous"),   { locked = true })
-- Managed by Settings > Shortcuts (scripts/shortcutctl.sh). Missing file is fine.
pcall(require, "shortcuts")
