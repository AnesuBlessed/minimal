-- =============================================================================
--  MINIMAL — HYPRLAND MASTER CONFIGURATION (LUA)
-- =============================================================================
--  - Single Responsibility: Each module has exactly one isolated role
--  - Event-driven, zero runtime bloat, VFR enabled (0 FPS when static)
--  - High performance & low-latency compositor settings
-- =============================================================================

local script_dir = debug.getinfo(1, "S").source:sub(2):match("(.*/)") or "./"
local config_hypr = (os.getenv("XDG_CONFIG_HOME") or ((os.getenv("HOME") or "") .. "/.config")) .. "/hypr/"
package.path = script_dir .. "?.lua;" .. config_hypr .. "?.lua;" .. package.path

-- Invalidate component cache so re-evaluating hyprland.lua cleanly reloads all modules
package.loaded["paths"]     = nil
package.loaded["colors"]    = nil
package.loaded["monitors"]  = nil
package.loaded["hardware"]  = nil
package.loaded["autostart"] = nil
package.loaded["looknfeel"] = nil
package.loaded["keybinds"]  = nil
package.loaded["rules"]     = nil
-- Not dead: "shortcuts" is the user/Settings-managed module that
-- keybinds.lua loads with pcall(require, "shortcuts") from
-- ~/.config/hypr/shortcuts.lua. Clearing it here is what makes a config
-- reload re-run that file and re-register its binds; without this line a
-- reload would silently keep the stale cached module.
package.loaded["shortcuts"] = nil

-- Modular Component Inclusions
-- Kept as a local: the lock-env callback below calls paths.quote, and
-- paths.lua returns its table instead of setting a global.
local paths = require("paths")
require("colors")
require("monitors")
require("hardware")
require("autostart")
require("looknfeel")
require("keybinds")
require("rules")

-- lock.sh caches the jq-derived layout env on the lock's critical path.
-- Monitor changes and config reloads are the only ways that cache can go
-- stale, so invalidate it here rather than paying for `hyprctl -j monitors`
-- on every Super+L. The callback only forks `touch` on those rare events.
local lock_env_stamp = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/minimal-lock-env-stamp"
local function invalidate_lock_env()
    hl.exec_cmd("touch " .. paths.quote(lock_env_stamp))
end
for _, event in ipairs({
    "monitor.added", "monitor.removed", "monitor.layout_changed", "config.reloaded",
}) do
    hl.on(event, invalidate_lock_env)
end