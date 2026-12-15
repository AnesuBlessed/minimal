-- =============================================================================
--  MINIMAL — LOOK & FEEL AND PERFORMANCE COMPOSITION (LUA)
-- =============================================================================
local colors   = require("colors")
local hardware = require("hardware")

hl.config({
    general = {
        gaps_in          = 4,
        gaps_out         = 8,
        border_size      = 1,

        col = {
            active_border   = { colors = { colors.accent, colors.surface }, angle = 45 },
            inactive_border = colors.border_dark,
        },

        layout           = "dwindle",
        resize_on_border = true,
        allow_tearing    = false,
    },

    decoration = {
        -- Matches Minimal's default softly rounded, rectangular surfaces.
        rounding         = 8,
        active_opacity   = 1.0,
        inactive_opacity = 1.0,

        shadow = {
            enabled      = false,
        },

        -- Frosted glass: a wider three-pass Kawase blur, lifted a touch with
        -- vibrancy so colour survives the frosting, and a whisper of noise
        -- that keeps large soft areas from banding. Still dual-filter (not
        -- Gaussian) and only redrawn when something behind changes.
        -- hardware.lua turns it off on weak GPUs.
        --
        -- xray: glass shows the blurred wallpaper rather than re-blurring
        -- whatever window sits behind it. Tiled windows rarely overlap, so it
        -- looks the same, but the blur is computed once and cached instead of
        -- every frame while windows move or animate (the audit measured blur
        -- at +50% GPU on an Intel UHD 600). The third pass runs at 1/8
        -- resolution and costs little, so the frosting stays as it is.
        blur = {
            enabled           = (hardware.blur ~= false),
            size              = 7,
            passes            = 3,
            vibrancy          = 0.18,
            noise             = 0.012,
            contrast          = 0.95,
            brightness        = 0.92,
            new_optimizations = true,
            ignore_opacity    = true,
            xray              = true,
        },
    },

    debug = {
        vfr = (hardware.vfr ~= false), -- Variable Frame Rate (0 FPS when static)
    },

    dwindle = {
        preserve_split = true,
        smart_split    = false,
        smart_resizing = true,
    },

    misc = {
        -- Only request Adaptive Sync when enabled explicitly (MINIMAL_VRR=on);
        -- this panel has no VRR support, so the global request only logged.
        vrr                      = hardware.vrr and 1 or 0,
        disable_hyprland_logo    = true,
        disable_splash_rendering = true,
        mouse_move_enables_dpms  = true,
        key_press_enables_dpms   = true,
        focus_on_activate        = true,
        allow_session_lock_restore = true,
    },

    render = {
        direct_scanout = 1, -- 0ms bypass for fullscreen video and games
    },

    cursor = {
        -- Haswell ULT KMS cursor imports fail here; software cursors avoid
        -- the repeated renderer errors. MINIMAL_HW_CURSORS=off overrides it.
        no_hardware_cursors  = hardware.software_cursors,
        -- Bibata is an XCursor theme; use it for compositor and clients alike.
        enable_hyprcursor    = false,
        sync_gsettings_theme = true,
    },
})

-- Snappy, low-latency kinetic spring curve (~120ms)
hl.curve("microSnap", { type = "bezier", points = { {0.05, 0.9}, {0.1, 1.05} } })

hl.animation({ leaf = "windows",    enabled = true, speed = 1.4, bezier = "microSnap", style = "popin 85%" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 1.2, bezier = "microSnap", style = "popin 85%" })
hl.animation({ leaf = "border",     enabled = true, speed = 1.0, bezier = "default" })
hl.animation({ leaf = "fade",       enabled = true, speed = 1.0, bezier = "default" })
hl.animation({ leaf = "workspaces", enabled = true, speed = 1.4, bezier = "microSnap", style = "slide" })
hl.animation({ leaf = "layers",     enabled = true, speed = 1.2, bezier = "microSnap", style = "fade" })
