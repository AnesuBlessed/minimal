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
command("SUPER+S", "capturectl.sh' screenshot full '' copy")
command("SUPER+SHIFT+S", "qs-ipc.sh")
command("SUPER+SHIFT+S", "capture screenshot region copy")
command("SUPER+SHIFT+R", "qs-ipc.sh")
command("SUPER+SHIFT+R", "capture record region")
-- Plain `quickshell ipc` cannot find a shell started with `-p <checkout>`.
for combo, binding in pairs(binds) do
    if binding.action.type == "exec" then
        assert(not binding.action.value:find("quickshell ipc", 1, true),
            combo .. " must route IPC through qs-ipc.sh")
    end
end
command("Print", "capturectl.sh' screenshot region '' copy")
command("SUPER+Print", "capturectl.sh' screenshot full '' copy")
command("SUPER+L", "lock.sh")
local lid = assert(binds["switch:off:Lid Switch"], "missing lid wake binding")
assert(lid.action.type == "dpms" and lid.action.value.action == "on",
    "lid wake must turn DPMS on, not toggle it")
for i = 1, 9 do
    assert(binds["SUPER+" .. i] and binds["SUPER+SHIFT+" .. i], "workspace " .. i)
end
assert(binds["XF86AudioMute"].options.locked)
assert(binds["XF86MonBrightnessUp"].options.repeating)
print("Hyprland default and managed shortcut wiring passed (mock API).")
