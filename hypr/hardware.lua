-- =============================================================================
--  MINIMAL — HARDWARE & ENVIRONMENT (LUA)
-- =============================================================================

-- Wayland & XDG Integration
hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")

-- User commands (minimal-update, minimal-fetch, minimal-login-preview) live in ~/.local/bin.
-- Put it on PATH for everything the session starts, so it works in any shell
-- (fish, zsh, bash) without editing the user's shell configuration.
local home = os.getenv("HOME") or ""
-- An empty PATH would leave a trailing ":" (the current directory), so fall
-- back to the standard system directories instead.
local path = os.getenv("PATH") or ""
if path == "" then path = "/usr/local/bin:/usr/bin" end
local user_bin = home .. "/.local/bin"
if home ~= "" and not (":" .. path .. ":"):find(":" .. user_bin .. ":", 1, true) then
    hl.env("PATH", user_bin .. ":" .. path)
end

-- Toolkit Wayland Enforcement
hl.env("GDK_BACKEND", "wayland,x11,*")
hl.env("CLUTTER_BACKEND", "wayland")
hl.env("SDL_VIDEODRIVER", "wayland")
hl.env("MOZ_ENABLE_WAYLAND", "1")

-- Prefer a dark Qt palette for apps without replacing an existing user choice.
-- qt6ct supports the qt5ct alias so one value covers both Qt generations.
local theme_state = (os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "") .. "/.local/state")) .. "/minimal/app-theme/disabled"
local disabled = io.open(theme_state, "r")
if disabled then disabled:close() end
if not disabled and (os.getenv("QT_QPA_PLATFORMTHEME") or "") == "" then
    hl.env("QT_QPA_PLATFORMTHEME", "qt5ct")
end

-- Qt Wayland Optimization
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1")
hl.env("QT_AUTO_SCREEN_SCALE_FACTOR", "1")

-- Cursor defaults: Bibata Modern Ice provides the usual XCursor shapes.
hl.env("XCURSOR_THEME", "Bibata-Modern-Ice")
hl.env("XCURSOR_SIZE", "24")

-- Input Devices (Touchpad, Gestures, Mouse)
hl.config({
    input = {
        kb_layout = "us",
        repeat_delay = 300,
        repeat_rate = 35,
        follow_mouse = 1,
        sensitivity = 0,

        touchpad = {
            natural_scroll = true,
            tap_to_click   = true,
            drag_lock      = false,
        },
    },
})

-- Touchpad 3-finger swipe gesture for workspace switching (Hyprland modern syntax)
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })

-- Keep compositor blur off on renderers and older integrated GPUs that are
-- known to struggle with it. Unknown hardware keeps the polished default; a
-- user can always force either choice with MINIMAL_BLUR=on|off.
local function read_text(path)
    local file = io.open(path, "r")
    if not file then return "" end
    local value = file:read("*a") or ""
    file:close()
    return value:match("^%s*(.-)%s*$") or ""
end

-- True when a DRM card is an Intel GPU whose device id is in `devices`.
-- Bounded sysfs probe only: no helper process at login.
local function intel_gpu(devices)
    for index = 0, 15 do
        local base = "/sys/class/drm/card" .. index .. "/device/"
        local vendor = read_text(base .. "vendor"):lower()
        local device = read_text(base .. "device"):lower()
        if vendor == "0x8086" and devices[device] then
            return true
        end
    end
    return false
end

local function blur_enabled()
    local override = (os.getenv("MINIMAL_BLUR") or ""):lower()
    if override == "off" or override == "false" or override == "0" then return false end
    if override == "on" or override == "true" or override == "1" then return true end

    local renderer = (os.getenv("WLR_RENDERER") or ""):lower()
    if renderer == "pixman" or renderer == "software"
            or os.getenv("LIBGL_ALWAYS_SOFTWARE") == "1"
            or (os.getenv("GALLIUM_DRIVER") or ""):lower() == "llvmpipe" then
        return false
    end

    -- Gemini Lake (UHD 600/605) and Apollo Lake (HD 500/505) are the
    -- low-end Intel parts called out in the blur profiling notes.
    local weak_intel = {
        ["0x3184"] = true, ["0x3185"] = true,
        ["0x5a84"] = true, ["0x5a85"] = true,
    }
    return not intel_gpu(weak_intel)
end

-- Adaptive sync is a per-display capability. Hyprland's value 1 only applies
-- it where supported, but leaving the request on globally made the debug log
-- noisy on this eDP panel (which reports no VRR support). Default off; a VRR
-- monitor owner can set MINIMAL_VRR=on.
local function vrr_enabled()
    local override = (os.getenv("MINIMAL_VRR") or ""):lower()
    if override == "off" or override == "false" or override == "0" then return false end
    return override == "on" or override == "true" or override == "1"
end

-- Haswell's KMS cursor plane repeatedly failed to import its buffer here.
-- Software cursors avoid the error and the stale cursor it leaves behind.
-- MINIMAL_HW_CURSORS=off forces hardware cursors again.
local function software_cursors()
    local override = (os.getenv("MINIMAL_HW_CURSORS") or ""):lower()
    if override == "off" or override == "false" or override == "0" then return false end
    if override == "on" or override == "true" or override == "1" then return true end
    local haswell_ult = {
        ["0x0a02"] = true, ["0x0a06"] = true, ["0x0a0e"] = true,
        ["0x0a12"] = true, ["0x0a16"] = true, ["0x0a1e"] = true,
        ["0x0a22"] = true, ["0x0a26"] = true, ["0x0a2e"] = true,
        ["0x0a36"] = true,
    }
    return intel_gpu(haswell_ult)
end

return {
    vfr  = true,
    blur = blur_enabled(),
    vrr  = vrr_enabled(),
    software_cursors = software_cursors(),
}
