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

    -- 6. Polkit authentication agent (password prompts for pkexec, mounting
    --    and the like): build/minimal-polkit, a small C agent whose dialog
    --    is the shell (panels/PolkitDialog.qml), with rofi asking while the
    --    shell restarts. A build that failed falls back to hyprpolkitagent,
    --    which installs into a libexec directory that differs between builds.
    --    polkitd takes one agent per session and refuses the rest, so any
    --    other agent (a hyprpolkitagent or Plasma unit a package enabled, an
    --    XDG autostart one) is stopped first; minimal-polkit retries its
    --    registration until the other is gone.
    local polkit = [[agent=]] .. paths.quote(paths.root .. "/build/minimal-polkit") .. [[

if [ -x "$agent" ]; then
    systemctl --user stop hyprpolkitagent.service plasma-polkit-agent.service \
        polkit-gnome-authentication-agent-1.service >/dev/null 2>&1
    # Process names (cut at 15 characters), never command lines: this
    # script's own command line names the fallback agents below.
    pkill -x 'hyprpolkitagent|polkit-kde-auth|polkit-gnome-au|lxpolkit|mate-polkit'
    exec "$agent"
fi
for agent in /usr/lib/hyprpolkitagent/hyprpolkitagent /usr/lib/hyprpolkitagent \
    /usr/libexec/hyprpolkitagent /usr/lib/polkit-kde-authentication-agent-1; do
    [ -f "$agent" ] && [ -x "$agent" ] && exec "$agent"
done
exec systemctl --user start hyprpolkitagent.service]]
    hl.exec_cmd("bash -c " .. paths.quote(polkit))

    -- 7. Removable drives: build/minimal-usbd mounts USB sticks and SD cards
    --    when they are plugged in and shows one card with Open (Thunar) and
    --    Eject. udiskie is only the fallback for a failed build.
    local drives = [[usbd=]] .. paths.quote(paths.root .. "/build/minimal-usbd") .. [[

[ -x "$usbd" ] && exec "$usbd" --file-manager thunar
command -v udiskie >/dev/null && exec udiskie --automount --notify --no-tray --file-manager thunar]]
    hl.exec_cmd("bash -c " .. paths.quote(drives))
end)