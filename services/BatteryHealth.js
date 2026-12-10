.pragma library

// Battery health as a slow, stable figure.
//
// UPower's health is full-charge capacity / design capacity, read live from
// the battery's fuel gauge. The gauge re-learns its full capacity after
// charges (more so with a charge limit, which never lets it see a full
// charge) and the reading can swing several points between days, or within
// one. Real wear is about a point a month at most, so:
//
//   - readings are averaged per day (one entry per day, 90 days kept);
//   - the figure shown is the median of the days in the last 30 (a few odd
//     days cannot move it);
//   - the shown whole number only changes when the estimate is a clear
//     point away, so it does not flicker between 86 and 87;
//   - a different battery (model/path), or three days in a row far from
//     the old median (a new battery of the same model), starts over.
//
// State: { key, shown, days: [{ d: "YYYY-MM-DD", v: mean, n: samples }] }

var keepDays = 90
var windowDays = 30
var hysteresis = 0.75
var replacedDelta = 12

function dayKey(date) {
    var d = date instanceof Date ? date : new Date(date)
    var m = d.getMonth() + 1
    var day = d.getDate()
    return d.getFullYear() + "-" + (m < 10 ? "0" : "") + m + "-" + (day < 10 ? "0" : "") + day
}

function dayNumber(key) {
    var parts = String(key).split("-")
    return Math.floor(Date.UTC(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2])) / 86400000)
}

function valid(value) {
    return typeof value === "number" && isFinite(value) && value > 1
}

// A design capacity the battery outgrew (new cells) is 100 %, not more.
function clamp(value) {
    return Math.max(1, Math.min(100, value))
}

function median(values) {
    if (values.length === 0)
        return NaN
    var sorted = values.slice().sort(function(a, b) { return a - b })
    var mid = Math.floor(sorted.length / 2)
    return sorted.length % 2 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
}

function normalize(state, key) {
    if (!state || typeof state !== "object" || state.key !== key || !Array.isArray(state.days))
        return { key: key, shown: 0, days: [] }
    var days = state.days.filter(function(entry) {
        return entry && /^\d{4}-\d{2}-\d{2}$/.test(String(entry.d)) && valid(entry.v)
            && Number(entry.n) > 0
    }).map(function(entry) {
        return { d: String(entry.d), v: clamp(Number(entry.v)), n: Math.min(10000, Number(entry.n)) }
    })
    days.sort(function(a, b) { return a.d < b.d ? -1 : a.d > b.d ? 1 : 0 })
    return { key: key, shown: valid(state.shown) ? clamp(Number(state.shown)) : 0, days: days }
}

// Fold one reading into the state; returns a new state.
function record(state, key, value, date) {
    var next = normalize(state, key)
    if (!valid(value))
        return next
    value = clamp(value)
    var today = dayKey(date)
    var last = next.days.length > 0 ? next.days[next.days.length - 1] : null
    if (last && last.d === today) {
        last.v = (last.v * last.n + value) / (last.n + 1)
        last.n += 1
    } else if (!last || last.d < today) {
        next.days.push({ d: today, v: value, n: 1 })
    }
    var oldest = dayNumber(today) - keepDays
    next.days = next.days.filter(function(entry) { return dayNumber(entry.d) > oldest })

    // A new battery of the same model: the last three days agree with each
    // other and sit far from everything before them.
    if (next.days.length >= 6) {
        var recent = next.days.slice(-3).map(function(entry) { return entry.v })
        var before = median(next.days.slice(0, -3).map(function(entry) { return entry.v }))
        var up = recent.every(function(v) { return v - before > replacedDelta })
        var down = recent.every(function(v) { return before - v > replacedDelta })
        if (up || down) {
            next.days = next.days.slice(-3)
            next.shown = 0
        }
    }
    return next
}

// The stable estimate (fractional) from the last 30 days.
function estimate(state, date) {
    if (!state || !Array.isArray(state.days) || state.days.length === 0)
        return NaN
    var since = dayNumber(dayKey(date)) - windowDays
    var values = state.days.filter(function(entry) {
        return dayNumber(entry.d) > since
    }).map(function(entry) { return entry.v })
    if (values.length === 0)
        values = [state.days[state.days.length - 1].v]
    return median(values)
}

// The whole number to show; sticks to the previous one until the estimate
// is clearly elsewhere. Returns { shown, state }.
function present(state, date) {
    var value = estimate(state, date)
    if (!valid(value))
        return { shown: 0, state: state }
    var shown = valid(state.shown) && Math.abs(value - state.shown) < hysteresis
        ? state.shown : Math.round(value)
    var next = { key: state.key, shown: shown, days: state.days }
    return { shown: shown, state: next }
}
