-- Run hypr/hardware.lua with a fake Hyprland API and a fake environment, and
-- check that ~/.local/bin lands on the session PATH exactly once and safely.
local root = assert(arg[1])
local source = assert(io.open(root .. "/hypr/hardware.lua")):read("*a")
local realGetenv = os.getenv
local realOpen = io.open

-- Any hl.* call other than env is accepted and ignored.
local function permissive()
    return setmetatable({}, { __index = function() return permissive() end,
        __call = function() return permissive() end })
end

local function run(environment, files)
    local envs = {}
    hl = setmetatable({ env = function(key, value) envs[key] = value end },
        { __index = function() return permissive() end })
    os.getenv = function(key) return environment[key] end
    io.open = function(path, mode)
        local content = files and files[path]
        if content ~= nil then
            return {
                read = function() return content end,
                close = function() end,
            }
        end
        -- Do not let the host machine's GPU affect this profile test.
        if path:match("^/sys/class/drm/card%d+/device/") then return nil end
        return realOpen(path, mode)
    end
    local chunk = assert(load(source, "hardware.lua"))
    local ok, result = pcall(chunk)
    os.getenv = realGetenv
    io.open = realOpen
    assert(ok, result)
    return envs.PATH, result
end

local home = "/home/minimal"
local bin = home .. "/.local/bin"

assert(run({ HOME = home, PATH = "/usr/local/bin:/usr/bin" })
    == bin .. ":/usr/local/bin:/usr/bin", "missing ~/.local/bin is prepended")
assert(run({ HOME = home, PATH = "/usr/bin:" .. bin }) == nil,
    "an existing ~/.local/bin is left alone")
assert(run({ HOME = home, PATH = bin }) == nil, "a sole ~/.local/bin is left alone")
assert(run({ HOME = home, PATH = "" }) == bin .. ":/usr/local/bin:/usr/bin",
    "an empty PATH never becomes a trailing colon")
assert(run({ HOME = home }) == bin .. ":/usr/local/bin:/usr/bin",
    "an unset PATH falls back to the system directories")
assert(run({ PATH = "/usr/bin" }) == nil, "no HOME, no change")
assert(run({ HOME = home, PATH = "/usr/bin:" .. bin .. "-old" })
    == bin .. ":/usr/bin:" .. bin .. "-old", "a prefix match is not mistaken for the directory")

local _, defaultProfile = run({ HOME = home, PATH = "/usr/bin" })
assert(defaultProfile.blur == true, "unknown GPUs keep the default glass appearance")
local weakGpu = {
    ["/sys/class/drm/card0/device/vendor"] = "0x8086\n",
    ["/sys/class/drm/card0/device/device"] = "0x3185\n",
}
local _, lowProfile = run({ HOME = home, PATH = "/usr/bin" }, weakGpu)
assert(lowProfile.blur == false, "known low-end Intel graphics disable expensive blur")
local _, softwareProfile = run({ HOME = home, PATH = "/usr/bin", WLR_RENDERER = "pixman" })
assert(softwareProfile.blur == false, "software rendering disables blur")
local _, forcedOn = run({ HOME = home, PATH = "/usr/bin", WLR_RENDERER = "pixman", MINIMAL_BLUR = "on" })
assert(forcedOn.blur == true, "the user can force blur on")
local _, forcedOff = run({ HOME = home, PATH = "/usr/bin", MINIMAL_BLUR = "off" })
assert(forcedOff.blur == false, "the user can force blur off")

print("Session PATH and graphics profile tests passed.")
