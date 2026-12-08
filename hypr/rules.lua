-- =============================================================================
--  MINIMAL — WINDOW & LAYER RULES (LUA)
-- =============================================================================

-- =====================================================
-- 1. Window Rules
-- =====================================================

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
        class = "^(pavucontrol|org\\.pulseaudio\\.pavucontrol|blueman-manager|nm-connection-editor|file-roller|org\\.gnome\\.FileRoller|hyprpolkitagent)$",
    },
    float  = true,
    center = true,
    size   = "760 520",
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

-- Rofi: Disable animations for instantaneous VBlank pop-in (<5ms)
hl.layer_rule({
    name  = "rofi_zero_anim",
    match = {
        namespace = "^(rofi)$",
    },
    no_anim      = true,
    blur         = true,
    ignore_alpha = 0.5,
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

-- Quickshell Dynamic Island & Overlays: Frosted Glass. Both Island
-- namespaces are frosted: Solid's translucent parts (the dormant pill is 88 %
-- opaque) are blurred too, so nothing behind the Island is ever readable.
-- `quickshell` is the default namespace of the in-shell picker layouts.
hl.layer_rule({
    name  = "quickshell_island",
    match = {
        namespace = "^(quickshell|minimal:island|minimal:island:glass)$",
    },
    blur         = true,
    ignore_alpha = 0.5,
})