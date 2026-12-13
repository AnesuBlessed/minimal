-- Exercise the real keybind module with a fake Hyprland API; no compositor.
local root, managed = assert(arg[1]), arg[2]
local binds, registrations = {}, {}
local phase = "defaults"
local managedLoaded = false
local function action(name)
    return function(value) return { type = name, value = value } end
end
hl = {
    bind = function(combo, value, opts)
        assert(not combo:match("%s+%+") and not combo:match("%+%s+"),
            "unnormalized combo: " .. combo)
        if arg[3] == "simulate-bind-error" and combo == "SUPER+F11" then
            error("synthetic unsupported key for failure-isolation test")
        end
        if phase == "defaults" then
            assert(not registrations[combo], "duplicate default binding: " .. combo)
            registrations[combo] = true
        end
        binds[combo] = { action = value, options = opts }
    end,
    unbind = function(combo) binds[combo] = nil end,
    dsp = {
        exec_cmd = action("exec"), focus = action("focus"), dpms = action("dpms"),
        window = { close = action("close"), fullscreen = action("fullscreen"),
            float = action("float"), move = action("move"), resize = action("resize"),
            drag = action("drag") },
        workspace = { toggle_special = action("toggle_special") }
    }
}
package.preload.paths = function()
    local p = { root = root }
    p.quote = function(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
    p.bin = function(s) return p.quote(root .. "/build/" .. s) end
    p.script = function(s) return p.quote(root .. "/scripts/" .. s) end
    return p
end
package.preload.shortcuts = function()
    phase = "managed"
    if managed then assert(loadfile(managed))() end
    managedLoaded = true
    return true
end
assert(loadfile(root .. "/hypr/keybinds.lua"))()
assert(managedLoaded, "managed shortcut module failed to load")
local function command(combo, fragment)
    local binding = assert(binds[combo], "missing " .. combo)
    assert(binding.action.type == "exec" and binding.action.value:find(fragment, 1, true),
        combo .. " has wrong command")
end
command("SUPER+Escape", "qs-ipc.sh")
command("SUPER+Escape", "session-page toggle")
-- The screen in use: an empty monitor means the focused one.
command("SUPER+S", "capturectl.sh' screenshot monitor '' both")
command("SUPER+Print", "capturectl.sh' screenshot monitor '' copy")
command("CTRL+Print", "capturectl.sh' screenshot full '' copy")
-- Area keys open the shell's selector at once through minimal-native ctl (which
-- runs capturectl.sh itself when the shell is down).
for combo, request in pairs({
    ["Print"] = "capture region copy", ["SUPER+SHIFT+S"] = "capture region copy",
    ["SHIFT+Print"] = "capture annotate", ["SUPER+SHIFT+O"] = "capture ocr",
    ["SUPER+SHIFT+R"] = "capture record",
}) do
    command(combo, "build/minimal-native' ctl " .. request)
end
-- Plain `quickshell ipc` cannot find a shell started with `-p <checkout>`.
for combo, binding in pairs(binds) do
    if binding.action.type == "exec" then
        assert(not binding.action.value:find("quickshell ipc", 1, true),
            combo .. " must route IPC through qs-ipc.sh")
    end
end
command("SUPER+L", "lock.sh")
-- Next display, and the window to it.
assert(binds["SUPER+period"].action.type == "focus" and binds["SUPER+period"].action.value.monitor == "+1")
assert(binds["SUPER+SHIFT+period"].action.type == "move" and binds["SUPER+SHIFT+period"].action.value.monitor == "+1")
-- The lid goes through awayctl.sh: closing locks (or, docked, turns only the
-- built-in panel off); opening restores the panel and turns DPMS on.
command("switch:on:Lid Switch", "awayctl.sh' lid close")
command("switch:off:Lid Switch", "awayctl.sh' lid open")
assert(binds["switch:on:Lid Switch"].options.locked and binds["switch:off:Lid Switch"].options.locked,
    "the lid must work on the lock screen")
command("SUPER+SHIFT+C", "clipboard-wipe.sh")
for i = 1, 9 do
    assert(binds["SUPER+" .. i] and binds["SUPER+SHIFT+" .. i], "workspace " .. i)
end
assert(binds["XF86AudioMute"].options.locked)
assert(binds["XF86MonBrightnessUp"].options.repeating)
-- Brightness down never reaches 0 (a dark, seemingly dead panel).
command("XF86MonBrightnessDown", "--min-value=")
assert(binds["XF86MonBrightnessDown"].options.locked and binds["XF86MonBrightnessDown"].options.repeating)
command("XF86AudioPause", "playerctl pause")
-- The managed file runs after keybinds.lua: a combo switched off in Settings
-- must be unbound, and every one that is on must really be bound.
if managed then
    local on, off = {}, {}
    local function norm(combo)
        -- "SUPER + SHIFT + N" and "SUPER+SHIFT+N" are the same combo.
        return (combo:gsub("%s*%+%s*", "+"))
    end
    for line in io.lines(managed) do
        local combo = line:match('^bind%("([^"]+)",')
        if combo then on[norm(combo)] = true end
        local unbound = line:match('^pcall%(hl%.unbind, "([^"]+)"%)$')
        if unbound then off[norm(unbound)] = true end
    end
    for combo in pairs(off) do
        assert(not on[combo], "shortcut " .. combo .. " is both unbound and bound")
    end
    for combo in pairs(on) do
        local binding = assert(binds[combo], "enabled shortcut " .. combo .. " did not register")
        assert(not binding.options, combo .. " must replace, not merge with, the default binding")
    end
    if arg[3] == "simulate-disabled" then
        assert(not binds["SUPER+A"], "a shortcut switched off must unbind Super+A")
        print("Disabled managed launcher shortcut stayed unbound")
    end
end
if arg[3] == "simulate-bind-error" then
    assert(not binds["SUPER+F11"], "the simulated invalid binding should be isolated")
    assert(binds["SUPER+SHIFT+F"], "a failure must not prevent later defaults")
    assert(binds["XF86AudioPrev"], "later hardware bindings must still register")
    print("Hyprland binding failure isolation passed (mock API).")
end
print("Hyprland default and managed shortcut wiring passed (mock API).")
