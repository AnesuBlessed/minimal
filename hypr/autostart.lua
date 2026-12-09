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

    -- 5. Wayland Clipboard History Daemons
    hl.exec_cmd("wl-paste --type text --watch cliphist store")
    hl.exec_cmd("wl-paste --type image --watch cliphist store")

    -- 6. Polkit Authentication Agent (password prompts for pkexec and the
    --    like). hyprpolkitagent installs into the distribution's libexec
    --    directory, which differs between builds, so try each known location
    --    and fall back to the package's own systemd user service.
    local polkit = [[for agent in /usr/lib/polkit-kde-authentication-agent-1 \
        /usr/lib/hyprpolkitagent/hyprpolkitagent /usr/lib/hyprpolkitagent \
        /usr/libexec/hyprpolkitagent; do
    [ -f "$agent" ] && [ -x "$agent" ] && exec "$agent"
done
exec systemctl --user start hyprpolkitagent.service]]
    hl.exec_cmd("bash -c " .. paths.quote(polkit))

    -- 7. Removable drives: USB sticks and SD cards mount when plugged in,
    --    with a notification whose Browse button opens them in Thunar.
    local drives = "command -v udiskie >/dev/null && exec udiskie --automount --notify --no-tray --file-manager thunar"
    hl.exec_cmd("bash -c " .. paths.quote(drives))
end)