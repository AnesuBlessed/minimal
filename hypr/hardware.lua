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

return {
    vfr  = true,
    blur = true,
}
