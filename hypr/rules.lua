-- =============================================================================
--  MINIMAL — WINDOW & LAYER RULES (LUA)
-- =============================================================================

-- =====================================================
-- 1. Window Rules
-- =====================================================

-- No blur, no see-through windows. Without blur, a translucent window (foot's
-- 70 % background) would show the text of the windows behind it, so every
-- window is drawn opaque instead. On when hardware.lua turns blur off;
-- scripts/blur-saver.sh switches it on and off with the battery saver.
local hardware = require("hardware")
hl.window_rule({
    name    = "minimal_unblurred_opaque",
    match   = {
        class = ".*",
    },
    opaque  = true,
    enabled = hardware.blur == false,
})

-- Show the terminal at its final size as soon as the first frame arrives.
hl.window_rule({
    name = "minimal_foot_instant",
    match = { class = "^(foot|footclient)$" },
    no_anim = true,
})

-- Mobile Phone File Sharing & Volume Mount Dialogs
hl.window_rule({
    name  = "mobile_transfer_dialogs",
    match = {
        class = "^(thunar|org\\.xfce\\.thunar)$",
        title = "^(File Operation Progress|Device.*|Confirm.*|Properties)$",
    },
    float  = true,
    center = true,
})

-- Picture-in-Picture Video
hl.window_rule({
    name  = "picture_in_picture",
    match = {
        title = "^(Picture-in-Picture)$",
    },
    float = true,
    pin   = true,
})

-- Settings & System Utilities
hl.window_rule({
    name  = "floating_utilities",
    match = {
        class = "^(pavucontrol|org\\.pulseaudio\\.pavucontrol|blueman-manager|nm-connection-editor|file-roller|org\\.gnome\\.FileRoller|hyprpolkitagent|xarchiver|[Xx]archiver)$",
    },
    float  = true,
    center = true,
    size   = "760 520",
})

-- Scripts run from Thunar (scripts/run-file.sh): a terminal over the
-- folder they came from, not a new tile.
hl.window_rule({
    name  = "script_runner",
    match = {
        class = "^(minimal-run)$",
    },
    float  = true,
    center = true,
    size   = "860 540",
})

-- File Pickers
hl.window_rule({
    name  = "file_pickers",
    match = {
        title = "^(Open File|Open Folder|Save As|Choose Files|File Upload.*)$",
    },
    float  = true,
    center = true,
})

-- =====================================================
-- 2. Layer Shell Rules (0ms Pop-In & Frosted Glass Blur)
-- =====================================================

-- Rofi repaints on each keystroke. Its near-opaque palette keeps text
-- readable without asking the compositor to blur the whole launcher.
hl.layer_rule({
    name  = "rofi_zero_anim",
    match = {
        namespace = "^(rofi|minimal:launcher)$",
    },
    no_anim      = true,
    blur         = false,
})

-- The clipboard uses the same material and blur cutoff as the Island.
hl.layer_rule({
    name = "minimal_clipboard",
    match = { namespace = "^minimal:clipboard$" },
    no_anim = true,
    blur = true,
    ignore_alpha = 0.5,
})

-- slurp (region selection for screenshots and recordings): appear at once,
-- and vanish at once so its dimming never lands in the capture taken right
-- after the selection.
hl.layer_rule({
    name  = "slurp_selection_no_anim",
    match = {
        namespace = "^(selection)$",
    },
    no_anim = true,
})

-- Capture area selector (panels/RegionSelect.qml): no fade either way, so
-- it is there at once and already gone when the capture is taken. Not
-- blurred: you select from the real screen under it.
hl.layer_rule({
    name  = "minimal_select_no_anim",
    match = {
        namespace = "^(minimal:select)$",
    },
    no_anim = true,
})

-- Power menu: the whole screen frosts behind the keys. ignore_alpha 0 blurs
-- under the faint tint too, so the desktop melts rather than just dims.
hl.layer_rule({
    name  = "minimal_power_menu",
    match = {
        namespace = "^(minimal:power)$",
    },
    blur         = true,
    ignore_alpha = 0,
})

-- Password dialog (polkit): frosted like the power menu.
hl.layer_rule({
    name  = "minimal_polkit_dialog",
    match = {
        namespace = "^(minimal:polkit)$",
    },
    blur         = true,
    ignore_alpha = 0,
})

-- Quickshell Dynamic Island & Overlays: Frosted Glass. Both Island
-- namespaces are frosted: Solid's translucent parts (the dormant pill is 88 %
-- opaque) are blurred too, so nothing behind the Island is ever readable.
-- `quickshell` is the default namespace of the in-shell picker layouts.
-- The Island is mapped once per shell start and animates itself in QML.
-- Hyprland's layer fade only ever showed as a ghost: on every restart the
-- old shell's Island faded out over the new one (and a Solid/Glass switch
-- cross-faded two Islands).
hl.layer_rule({
    name  = "minimal_island_no_fade",
    match = {
        namespace = "^(minimal:island|minimal:island:glass|minimal:island:load-error)$",
    },
    no_anim      = true,
})

hl.layer_rule({
    name  = "quickshell_island",
    match = {
        namespace = "^(quickshell|minimal:island|minimal:island:glass)$",
    },
    blur         = true,
    ignore_alpha = 0.5,
})