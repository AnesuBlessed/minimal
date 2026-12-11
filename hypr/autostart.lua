-- =============================================================================
--  MINIMAL — AUTOSTART DAEMONS & SERVICES (LUA)
-- =============================================================================
local paths = require("paths")

hl.on("hyprland.start", function()
    -- Apply the XCursor to the compositor; sync_gsettings_theme also updates GTK.
    hl.exec_cmd("hyprctl setcursor Bibata-Modern-Ice 24")

    -- 1. No foot server: Super+T opens a standalone foot so every new
    --    terminal reads the current wallpaper colours (a server keeps the
    --    ones it started with), and nothing sits in memory unused.

    -- 2. Quickshell Dynamic Island (using repo path for clean relative imports).
    --    shell-run.sh brings it back if it ever stops on its own.
    hl.exec_cmd("bash " .. paths.script("shell-run.sh"))

    -- 3. Wallpaper + palette transaction (awww, Hyprland colors, foot, rofi)
    --    `ensure` re-applies the last wallpaper or picks the first one, and
    --    fills in the palette on a fresh install.
    local ensure = "sleep 1.5 && " .. paths.quote(paths.root .. "/build/minimal-native") .. " wallpaper ensure"
    hl.exec_cmd("bash -c " .. paths.quote(ensure))

    -- 4. Idle management (lock, DPMS, suspend)
    hl.exec_cmd("hypridle")

    -- 5. Session helpers: password prompts (build/minimal-native polkit, whose
    --    dialog is the shell), USB drives (build/minimal-native usbd) and the
    --    clipboard history watchers. They run as systemd user services under
    --    minimal-session.target, so one that crashes is back within seconds
    --    and its messages are in the journal; `start` hands this login's
    --    environment to the user manager and restarts them fresh. Without a
    --    user manager it starts them directly. scripts/session-services.sh
    --    has the details and each helper's fallback.
    hl.exec_cmd("bash " .. paths.script("session-services.sh") .. " start")
end)