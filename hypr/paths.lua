-- =============================================================================
--  MINIMAL — PATH RESOLUTION (LUA)
-- =============================================================================
local M = {}

function M.quote(value)
    return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function env(name, fallback)
    local value = os.getenv(name)
    if value == nil or value == "" then return fallback end
    return value
end

local home = env("HOME", "")

-- Primary: read the root path written by install.sh (always correct)
local root_file = env("XDG_CONFIG_HOME", home .. "/.config") .. "/minimal/root"
local rf = io.open(root_file, "r")
if rf then
    M.root = (rf:read("*l") or ""):gsub("%s+$", "")
    rf:close()
    if M.root == "" then M.root = home .. "/minimal" end
else
    -- Fallback: derive from this file's resolved path
    local file = debug.getinfo(1, "S").source:sub(2)
    local p = io.popen("readlink -f -- " .. M.quote(file))
    local resolved = p and p:read("*l")
    if p then p:close() end
    M.root = resolved and resolved:match("^(.*)/hypr/[^/]+$") or (home .. "/minimal")
end

M.cache   = env("XDG_CACHE_HOME", home .. "/.cache") .. "/minimal"
M.state   = env("XDG_STATE_HOME", home .. "/.local/state") .. "/minimal"
M.runtime = env("XDG_RUNTIME_DIR", M.cache .. "/runtime") .. "/minimal"

function M.bin(name)
    return M.quote(M.root .. "/build/" .. name)
end

function M.script(name)
    return M.quote(M.root .. "/scripts/" .. name)
end

hl.env("MINIMAL_ROOT", M.root)
hl.env("MINIMAL_CACHE", M.cache)
hl.env("MINIMAL_STATE", M.state)
hl.env("MINIMAL_RUNTIME", M.runtime)

return M