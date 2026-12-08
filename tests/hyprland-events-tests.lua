-- Load the real hypr/hyprland.lua (and every module it requires) against a
-- fake Hyprland API, then fire the events it subscribes to. A callback that
-- only fails when the event arrives (for example an undefined `paths`) is
-- invisible at config load, so call each one here.
local root = assert(arg[1])
local runtime = "/run/user/4242"
local realGetenv = os.getenv

local function permissive()
    return setmetatable({}, { __index = function() return permissive() end,
        __call = function() return permissive() end })
end

local handlers, commands = {}, {}
hl = setmetatable({
    on = function(event, fn)
        assert(type(fn) == "function", "hl.on(" .. tostring(event) .. ") needs a function")
        handlers[event] = handlers[event] or {}
        table.insert(handlers[event], fn)
    end,
    exec_cmd = function(cmd) table.insert(commands, cmd) end,
}, { __index = function() return permissive() end })
os.getenv = function(key)
    if key == "XDG_RUNTIME_DIR" then return runtime end
    return realGetenv(key)
end

local chunk = assert(loadfile(root .. "/hypr/hyprland.lua"))
local ok, err = pcall(chunk)
os.getenv = realGetenv
assert(ok, "hyprland.lua failed to load: " .. tostring(err))

local stamp = "touch '" .. runtime .. "/minimal-lock-env-stamp'"
for _, event in ipairs({ "monitor.added", "monitor.removed", "monitor.layout_changed",
        "config.reloaded" }) do
    assert(handlers[event], "no hl.on handler for " .. event)
    for _, fn in ipairs(handlers[event]) do
        commands = {}
        local called, failure = pcall(fn, permissive())
        assert(called, event .. " handler failed: " .. tostring(failure))
        assert(commands[1] == stamp, event .. " handler ran " .. tostring(commands[1])
            .. ", expected " .. stamp)
    end
end
print("hyprland.lua event handlers run and touch the lock env stamp")
