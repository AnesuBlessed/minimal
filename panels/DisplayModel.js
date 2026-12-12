.pragma library

// hyprctl's width/height are physical pixels; x/y are layout coordinates.
// Keep this independent from the visual sizing of the panel.
// QML `QList` values are normally surfaced as arrays, but some Qt bindings
// expose them as array-like objects. Normalize both at this boundary instead
// of mistaking a valid monitor snapshot for a failed read.
function monitorList(monitors) {
    if (Array.isArray(monitors)) return monitors
    if (!monitors || typeof monitors === "string")
        throw new Error("Unexpected display response")
    const length = Number(monitors.length)
    if (!Number.isInteger(length) || length < 0 || length > 64)
        throw new Error("Unexpected display response")
    const result = []
    for (let index = 0; index < length; index++)
        result.push(monitors[index])
    return result
}

function fromMonitors(monitors) {
    return transformMonitors(monitorList(monitors))
}

function read(raw) {
    const parsed = JSON.parse(raw)
    if (!Array.isArray(parsed)) throw new Error("Unexpected display response")
    return transformMonitors(parsed)
}

// Hyprland reports mirrorOf as either a connector name or a numeric output
// id, depending on the source/API version. Treat both as a mirror reference;
// otherwise mirrored displays look editable even though displayctl correctly
// refuses mode, scale, rotation and position changes for them.
function mirrorReference(value) {
    if (value === null || value === undefined || value === false) return ""
    const reference = String(value).trim()
    return reference.length > 0 && reference.toLowerCase() !== "none"
        ? reference : ""
}

function transformMonitors(monitors) {
    const result = []
    for (const monitor of monitors) {
        if (!monitor || typeof monitor.name !== "string" || !monitor.name
                || monitor.disabled === true) continue
        const width = Number(monitor.width), height = Number(monitor.height)
        const scale = Number(monitor.scale), x = Number(monitor.x), y = Number(monitor.y)
        const transform = Number(monitor.transform ?? 0)
        if (![width, height, scale, x, y, transform].every(Number.isFinite)
                || width <= 0 || height <= 0 || scale <= 0
                || scale > 10 || width > 32768 || height > 32768
                || Math.abs(x) > 100000 || Math.abs(y) > 100000
                || !Number.isInteger(transform) || transform < 0 || transform > 7)
            continue
        const modes = []
        if (Array.isArray(monitor.availableModes)) {
            for (const value of monitor.availableModes) {
                if (typeof value !== "string") continue
                const match = /^(\d{1,5})x(\d{1,5})@(\d{1,3}(?:\.\d{1,5})?)Hz$/.exec(value)
                if (!match) continue
                const w = Number(match[1]), h = Number(match[2]), rate = Number(match[3])
                if (w < 1 || w > 32768 || h < 1 || h > 32768 || rate <= 0 || rate >= 1000
                        || modes.some(mode => mode.value === value)) continue
                modes.push({ value: value, width: w, height: h, rate: rate,
                    label: w + " × " + h + " · " + rate + " Hz" })
                if (modes.length >= 256) break
            }
            modes.sort((a, b) => b.width - a.width || b.height - a.height || b.rate - a.rate)
        }
        const rotated = transform === 1 || transform === 3
            || transform === 5 || transform === 7
        result.push({ name: monitor.name,
            description: typeof monitor.description === "string" ? monitor.description : "",
            width: width, height: height, scale: scale, x: x, y: y,
            logicalWidth: (rotated ? height : width) / scale,
            logicalHeight: (rotated ? width : height) / scale,
            transform: transform, availableModes: modes,
            modeFormatSupported: typeof monitor.currentFormat === "string" && monitor.currentFormat.includes("8888"),
            refreshRate: Number.isFinite(Number(monitor.refreshRate))
                && Number(monitor.refreshRate) > 0 ? Number(monitor.refreshRate) : 0,
            focused: monitor.focused === true,
            mirrored: mirrorReference(monitor.mirrorOf) })
    }
    return result
}

function bounds(displays) {
    if (!displays.length) return {x: 0, y: 0, width: 1, height: 1}
    const left = Math.min(...displays.map(d => d.x))
    const top = Math.min(...displays.map(d => d.y))
    const right = Math.max(...displays.map(d => d.x + d.logicalWidth))
    const bottom = Math.max(...displays.map(d => d.y + d.logicalHeight))
    return {x: left, y: top, width: Math.max(1, right - left),
        height: Math.max(1, bottom - top)}
}

function orientation(transform) {
    return ["Normal", "90°", "180°", "270°", "Flipped", "Flipped 90°",
        "Flipped 180°", "Flipped 270°"][transform] || "Unknown"
}

function isCurrentMode(mode, display) {
    return !!mode && !!display && mode.width === display.width && mode.height === display.height
        && Math.abs(mode.rate - display.refreshRate) < 0.03
}

// Preserve the reflection bit when selecting a rotation for a flipped output.
function rotationTransform(current, quarterTurn) {
    if (!Number.isInteger(current) || current < 0 || current > 7
            || !Number.isInteger(quarterTurn) || quarterTurn < 0 || quarterTurn > 3)
        return -1
    return quarterTurn + (current >= 4 ? 4 : 0)
}

// Snap a dragged tile to the nearest supported reference edge and alignment.
// This proposes only; the helper revalidates the full topology before IPC.
function nearestPlacement(displays, name, x, y) {
    const selected = displays.find(d => d.name === name)
    if (!selected || selected.mirrored || !Number.isFinite(x) || !Number.isFinite(y)) return null
    let best = null
    for (const anchor of displays) {
        if (!anchor || anchor.name === name || anchor.mirrored) continue
        for (const side of ["left", "right", "above", "below"]) {
            for (const align of ["start", "center", "end"]) {
                const horizontal = side === "left" || side === "right"
                const outer = horizontal ? anchor.logicalHeight : anchor.logicalWidth
                const inner = horizontal ? selected.logicalHeight : selected.logicalWidth
                const offset = align === "start" ? 0 : align === "end" ? outer - inner
                    : Math.floor((outer - inner) / 2)
                const px = side === "left" ? anchor.x - selected.logicalWidth
                    : side === "right" ? anchor.x + anchor.logicalWidth : anchor.x + offset
                const py = side === "above" ? anchor.y - selected.logicalHeight
                    : side === "below" ? anchor.y + anchor.logicalHeight : anchor.y + offset
                if (![px, py].every(Number.isFinite)) continue
                const distance = (px - x) ** 2 + (py - y) ** 2
                if (!best || distance < best.distance)
                    best = { name: name, anchor: anchor.name, side: side, alignment: align,
                        x: px, y: py, distance: distance }
            }
        }
    }
    return best
}
