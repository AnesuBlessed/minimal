-- Run hypr/hardware.lua with a fake Hyprland API and a fake environment, and
-- check that ~/.local/bin lands on the session PATH exactly once and safely.
local root = assert(arg[1])
local source = assert(io.open(root .. "/hypr/hardware.lua")):read("*a")
local realGetenv = os.getenv

-- Any hl.* call other than env is accepted and ignored.
local function permissive()
    return setmetatable({}, { __index = function() return permissive() end,
        __call = function() return permissive() end })
end

local function run(environment)
    local envs = {}
    hl = setmetatable({ env = function(key, value) envs[key] = value end },
        { __index = function() return permissive() end })
    os.getenv = function(key) return environment[key] end
    local chunk = assert(load(source, "hardware.lua"))
    local ok, err = pcall(chunk)
    os.getenv = realGetenv
    assert(ok, err)
    return envs.PATH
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

print("Session PATH tests passed.")
