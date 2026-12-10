.pragma library

// The greeting on the power menu (panels/SessionPage.qml) and the lock
// screen (scripts/lock-status.sh hello, which keeps a copy of these lines;
// tests/shell-tests.sh checks both pick the same line for the same moment).
//
// One line per part of the day, chosen from the date, so it holds still for
// the whole morning (or evening) and is a different one tomorrow; both
// screens agree. A few lines join on particular weekdays, and a handful of
// dates have their own. "{name}" is the user's first name.
//
// Parts of the day: late (0-4), morning (5-11), afternoon (12-16),
// evening (17-20), night (21-23).

var pools = [
    // late
    [
        "Still up, {name}",
        "Burning the midnight oil, {name}",
        "The night is yours, {name}",
        "Quiet hours, {name}",
        "Night owl mode, {name}",
        "The stars are out, {name}",
        "Just you and the moon, {name}",
        "Don't forget to sleep, {name}",
        "The world's asleep, {name}"
    ],
    // morning
    [
        "Good morning, {name}",
        "Rise and shine, {name}",
        "Up with the sun, {name}",
        "A fresh page, {name}",
        "Coffee first, {name}",
        "The day is young, {name}",
        "Make it a good one, {name}",
        "Top of the morning, {name}",
        "Bright and early, {name}",
        "Morning light suits you, {name}"
    ],
    // afternoon
    [
        "Good afternoon, {name}",
        "Keep it rolling, {name}",
        "Halfway there, {name}",
        "Steady does it, {name}",
        "Hope the day is kind, {name}",
        "Time for a stretch, {name}",
        "Still going strong, {name}",
        "Stay in the flow, {name}",
        "A good time for tea, {name}"
    ],
    // evening
    [
        "Good evening, {name}",
        "Winding down, {name}",
        "Golden hour, {name}",
        "Slow it down, {name}",
        "Well played today, {name}",
        "Lights low, {name}",
        "Easy evening, {name}",
        "The day is done, {name}",
        "Time to unwind, {name}"
    ],
    // night
    [
        "Good night, {name}",
        "Sweet dreams soon, {name}",
        "Time to rest, {name}",
        "Moonlit hours, {name}",
        "Almost bedtime, {name}",
        "A calm night, {name}",
        "Rest easy, {name}",
        "Tomorrow can wait, {name}",
        "Stars on, screens off, {name}"
    ]
]

function partOfDay(hour) {
    return hour < 5 ? 0 : hour < 12 ? 1 : hour < 17 ? 2 : hour < 21 ? 3 : 4
}

// 1 = Monday ... 7 = Sunday.
function weekdayExtras(part, weekday) {
    if (weekday === 1 && part === 1)
        return ["Fresh week, {name}", "New week, clean slate, {name}"]
    if (weekday === 5 && (part === 2 || part === 3))
        return ["Happy Friday, {name}", "The weekend is close, {name}"]
    if ((weekday === 6 || weekday === 7) && part === 1)
        return ["Slow weekend morning, {name}", "Happy weekend, {name}"]
    if (weekday === 7 && part === 3)
        return ["Sunday wind-down, {name}"]
    return []
}

// Dates with a line of their own; "MMDD".
function dateLine(part, monthDay) {
    if (monthDay === "0101")
        return "Happy New Year, {name}"
    if (monthDay === "1225")
        return "Merry Christmas, {name}"
    if (monthDay === "1231" && part >= 3)
        return "Last night of the year, {name}"
    return ""
}

// The line for a moment, with "{name}" still in it.
// dayOfYear: 1..366, weekday: 1 (Monday)..7, monthDay: "MMDD".
function pick(hour, dayOfYear, weekday, monthDay) {
    var part = partOfDay(hour)
    var special = dateLine(part, monthDay)
    if (special.length > 0)
        return special
    var pool = pools[part].concat(weekdayExtras(part, weekday))
    return pool[(dayOfYear + 7 * part) % pool.length]
}

function pickForDate(date) {
    var start = new Date(date.getFullYear(), 0, 1)
    var day = new Date(date.getFullYear(), date.getMonth(), date.getDate())
    var dayOfYear = Math.round((day - start) / 86400000) + 1
    var weekday = date.getDay() === 0 ? 7 : date.getDay()
    var month = date.getMonth() + 1
    var monthDay = (month < 10 ? "0" : "") + month + (date.getDate() < 10 ? "0" : "") + date.getDate()
    return pick(date.getHours(), dayOfYear, weekday, monthDay)
}

// The full greeting; without a name the comma and placeholder go too.
function greet(date, name) {
    var line = pickForDate(date)
    if (!name || name.length === 0)
        return line.replace(/,? ?\{name\}/, "")
    return line.replace("{name}", name)
}
