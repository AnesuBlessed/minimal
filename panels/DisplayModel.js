.pragma library

// hyprctl's width/height are physical pixels; x/y are layout coordinates.
// Keep this independent from the visual sizing of the panel.
function read(raw) {
    const parsed = JSON.parse(raw)
    if (!Array.isArray(parsed)) throw new Error("Unexpected display response")
    const result = []
    for (const monitor of parsed) {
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
        const rotated = transform === 1 || transform === 3
            || transform === 5 || transform === 7
        result.push({ name: monitor.name,
            description: typeof monitor.description === "string" ? monitor.description : "",
            width: width, height: height, scale: scale, x: x, y: y,
            logicalWidth: (rotated ? height : width) / scale,
            logicalHeight: (rotated ? width : height) / scale,
            transform: transform,
            refreshRate: Number.isFinite(Number(monitor.refreshRate))
                && Number(monitor.refreshRate) > 0 ? Number(monitor.refreshRate) : 0,
            focused: monitor.focused === true,
            mirrored: typeof monitor.mirrorOf === "string" && monitor.mirrorOf !== "none"
                && monitor.mirrorOf !== "" ? monitor.mirrorOf : "" })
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
