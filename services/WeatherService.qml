pragma Singleton
import QtCore
import QtQuick
import Quickshell.Io
import "../core"

QtObject {
    id: root

    property bool loading: false
    property bool geocoding: false
    property bool available: false
    property string errorMessage: ""
    property string responseBuffer: ""
    property string requestError: ""
    // Capture the location that produced the response. Settings can change
    // while curl is in flight; its result must never replace newer weather.
    property string requestLocationKey: ""
    property real requestLatitude: 0
    property real requestLongitude: 0
    property bool pendingLocationRefresh: false
    property bool responseDiscarded: false
    property date lastUpdated: new Date(0)
    property real temperature: 0
    property real apparentTemperature: 0
    property int weatherCode: -1
    property bool isDay: true
    property real highTemperature: 0
    property real lowTemperature: 0
    property int humidity: 0
    property real precipitation: 0
    property real windSpeed: 0
    property int windDirection: 0
    property real pressure: 0
    property real visibilityDistance: 0
    property int uvIndex: 0
    property int precipitationChance: 0
    property string sunrise: ""
    property string sunset: ""
    // Lowest hourly forecast between 19:00 and 07:00 in the next 24 hours,
    // for the lock screen's "tonight" line. NaN until a forecast arrives.
    property real tonightLowTemperature: NaN
    property var hourlyForecast: []
    property var forecast: []

    readonly property bool configured: Config.weather.enabled
        && Config.weather.locationName.length > 0
        && Number.isFinite(Config.weather.latitude)
        && Number.isFinite(Config.weather.longitude)
    readonly property string locationKey: Config.weather.locationName + "|"
        + Config.weather.latitude + "|" + Config.weather.longitude
    readonly property string unitSymbol:
        Config.weather.temperatureUnit === "fahrenheit" ? "°F" : "°C"
    readonly property int temperatureInt: Math.round(temperature)
    readonly property string temperatureLabel: temperatureInt + "°"
    readonly property string condition: conditionForCode(weatherCode)
    readonly property string icon: iconForCode(weatherCode, isDay)
    readonly property string highLowLabel: available
        ? "H " + Math.round(highTemperature) + "°  L "
            + Math.round(lowTemperature) + "°" : ""
    readonly property string feelsLikeLabel: available
        ? "Feels like " + Math.round(apparentTemperature) + "°" : ""
    readonly property string windLabel: Math.round(windSpeed) + " km/h "
        + compassDirection(windDirection)
    readonly property string pressureLabel: Math.round(pressure) + " hPa"
    readonly property string visibilityLabel: visibilityDistance > 0
        ? (visibilityDistance / 1000).toFixed(1) + " km" : "Unavailable"
    readonly property string statusLabel: !configured
        ? "Weather location is not configured"
        : loading ? "Updating forecast…"
        : errorMessage.length > 0 ? errorMessage : condition

    // A one-line outlook for the next hours, read from the hourly forecast:
    // "Rain likely around 20:00", "Dry, warming to 29° by 14:00".
    readonly property string outlook: outlookFor(hourlyForecast, temperatureInt)

    function outlookFor(hours: var, now: int): string {
        const ahead = (hours || []).slice(0, 12)
        if (ahead.length === 0)
            return feelsLikeLabel
        const wet = ahead.find(hour => hour.precipitation >= 50)
        if (wet)
            return wet === ahead[0] ? "Rain likely now" : "Rain likely around " + wet.time
        const showers = ahead.find(hour => hour.precipitation >= 25)
        if (showers)
            return showers === ahead[0] ? "A chance of rain now"
                : "A chance of rain around " + showers.time
        const peak = ahead.reduce((best, hour) => hour.temperature > best.temperature ? hour : best)
        if (peak.temperature >= now + 2)
            return "Dry, warming to " + peak.temperature + "° by " + peak.time
        const dip = ahead.reduce((best, hour) => hour.temperature < best.temperature ? hour : best)
        if (dip.temperature <= now - 3)
            return "Dry, cooling to " + dip.temperature + "° by " + dip.time
        return "Dry for the next " + ahead.length + " hours"
    }

    function handleLocationChanged(): void {
        available = false
        loading = false
        errorMessage = ""
        if (!configured) {
            pendingLocationRefresh = false
        } else if (weatherRequest.running) {
            // Keep a queued refresh if this response was already discarded,
            // even if the user changes back to its originating location.
            pendingLocationRefresh = responseDiscarded
                || !requestMatchesCurrentLocation()
        } else {
            pendingLocationRefresh = false
            Qt.callLater(refresh)
        }
    }
    onLocationKeyChanged: handleLocationChanged()

    function persistCache(): void {
        if (!available)
            return
        cacheFile.setText(JSON.stringify({
            location: Config.weather.locationName,
            latitude: Config.weather.latitude,
            longitude: Config.weather.longitude,
            temperatureUnit: Config.weather.temperatureUnit,
            temperature: temperature,
            apparentTemperature: apparentTemperature,
            weatherCode: weatherCode,
            highTemperature: highTemperature,
            lowTemperature: lowTemperature,
            temperatureLabel: temperatureLabel,
            condition: condition,
            icon: icon,
            isDay: isDay,
            // Read by the lock screen (scripts/lock-status.sh).
            sunrise: sunrise,
            sunset: sunset,
            tonightLowTemperature: Number.isFinite(tonightLowTemperature)
                ? tonightLowTemperature : lowTemperature,
            windSpeed: Math.round(windSpeed),
            windDegrees: windDirection,
            windDirection: compassDirection(windDirection),
            precipitationChance: precipitationChance,
            updatedAt: lastUpdated.toISOString()
        }, null, 2))
    }

    function loadCache(raw): void {
        try {
            const cached = JSON.parse(raw)
            if (!configured || cached.location !== Config.weather.locationName
                    || Number(cached.latitude) !== Config.weather.latitude
                    || Number(cached.longitude) !== Config.weather.longitude
                    || (cached.temperatureUnit || "celsius") !== Config.weather.temperatureUnit)
                return
            const cachedTemperature = Number(cached.temperature)
            const cachedWeatherCode = Number(cached.weatherCode)
            const cachedHigh = Number(cached.highTemperature)
            const cachedLow = Number(cached.lowTemperature)
            if (!Number.isFinite(cachedTemperature)
                    || !Number.isFinite(cachedWeatherCode)
                    || !Number.isFinite(cachedHigh)
                    || !Number.isFinite(cachedLow))
                return
            temperature = cachedTemperature
            apparentTemperature = Number.isFinite(Number(cached.apparentTemperature))
                ? Number(cached.apparentTemperature) : cachedTemperature
            weatherCode = cachedWeatherCode
            isDay = cached.isDay !== false
            highTemperature = cachedHigh
            lowTemperature = cachedLow
            // Details added for the lock screen; older caches lack them.
            if (typeof cached.sunrise === "string") sunrise = cached.sunrise
            if (typeof cached.sunset === "string") sunset = cached.sunset
            if (Number.isFinite(Number(cached.windSpeed))) windSpeed = Number(cached.windSpeed)
            if (Number.isFinite(Number(cached.windDegrees))) windDirection = Number(cached.windDegrees)
            if (Number.isFinite(Number(cached.tonightLowTemperature)))
                tonightLowTemperature = Number(cached.tonightLowTemperature)
            if (Number.isFinite(Number(cached.precipitationChance)))
                precipitationChance = Number(cached.precipitationChance)
            if (typeof cached.updatedAt === "string") {
                const cachedDate = new Date(cached.updatedAt)
                if (!isNaN(cachedDate.getTime()))
                    lastUpdated = cachedDate
            }
            available = true
        } catch (error) {
            console.warn("Minimal WeatherService cache:", error)
        }
    }

    function requestMatchesCurrentLocation(): bool {
        return requestLocationKey === locationKey
            && requestLatitude === Config.weather.latitude
            && requestLongitude === Config.weather.longitude
    }

    function requestUrl(latitude: real, longitude: real): string {
        const current = "temperature_2m,apparent_temperature,relative_humidity_2m,"
            + "precipitation,is_day,weather_code,wind_speed_10m,wind_direction_10m,"
            + "surface_pressure,visibility"
        const hourly = "temperature_2m,precipitation_probability,weather_code,is_day"
        const daily = "weather_code,temperature_2m_max,temperature_2m_min,"
            + "precipitation_probability_max,sunrise,sunset,uv_index_max"
        return "https://api.open-meteo.com/v1/forecast?latitude="
            + latitude + "&longitude=" + longitude
            + "&current=" + current + "&hourly=" + hourly + "&daily=" + daily
            + "&temperature_unit=" + Config.weather.temperatureUnit
            + "&timezone=auto&forecast_days=7&forecast_hours=24"
    }

    // Save a location by city name alone: Open-Meteo's geocoder (the same
    // provider as the forecast) resolves the first match to coordinates and
    // the saved label becomes "City, Country".
    function saveLocation(city: string): string {
        const name = String(city || "").trim()
        if (name.length === 0)
            return "WEATHER_EMPTY"
        if (name.length > 100)
            return "WEATHER_TOO_LONG"
        if (geocoding)
            return "WEATHER_BUSY"
        geocoding = true
        errorMessage = ""
        geocodeRequest.command = ["curl", "--fail", "--silent", "--show-error",
            "--max-time", "10",
            "https://geocoding-api.open-meteo.com/v1/search?name="
                + encodeURIComponent(name) + "&count=1&language=en&format=json"]
        geocodeRequest.running = true
        return "WEATHER_GEOCODING"
    }

    function handleGeocode(text): void {
        const payload = JSON.parse(text)
        const hit = payload?.results?.[0]
        if (!hit || !Number.isFinite(Number(hit.latitude))
                || !Number.isFinite(Number(hit.longitude)))
            throw new Error("City not found")
        const label = String(hit.name || "").slice(0, 100)
            + (hit.country ? ", " + String(hit.country).slice(0, 60) : "")
        if (!SettingsStore.setWeatherLocation(label,
                Number(hit.latitude), Number(hit.longitude)))
            throw new Error("Location could not be saved")
        return label
    }

    function refresh(): void {
        if (!configured) {
            pendingLocationRefresh = false
            available = false
            loading = false
            return
        }
        if (weatherRequest.running) {
            pendingLocationRefresh = responseDiscarded
                || !requestMatchesCurrentLocation()
            return
        }
        pendingLocationRefresh = false
        responseDiscarded = false
        requestLocationKey = locationKey
        requestLatitude = Config.weather.latitude
        requestLongitude = Config.weather.longitude
        loading = true
        errorMessage = ""
        requestError = ""
        responseBuffer = ""
        weatherRequest.command = ["curl", "--fail", "--silent", "--show-error",
            "--max-time", Config.weather.requestTimeout.toString(),
            requestUrl(requestLatitude, requestLongitude)]
        weatherRequest.running = true
    }

    function handleResponse(text): void {
        if (!requestMatchesCurrentLocation()) {
            responseDiscarded = true
            pendingLocationRefresh = configured
            return
        }
        try {
            const payload = JSON.parse(text)
            if (payload.error || !payload.current || !payload.daily)
                throw new Error(payload.reason || "Incomplete weather response")

            const current = payload.current
            const daily = payload.daily
            temperature = Number(current.temperature_2m)
            apparentTemperature = Number(current.apparent_temperature)
            weatherCode = Number(current.weather_code)
            isDay = Number(current.is_day) === 1
            humidity = Math.round(Number(current.relative_humidity_2m))
            precipitation = Number(current.precipitation)
            windSpeed = Number(current.wind_speed_10m)
            windDirection = Math.round(Number(current.wind_direction_10m))
            pressure = Number(current.surface_pressure)
            visibilityDistance = Number(current.visibility)
            highTemperature = Number(daily.temperature_2m_max?.[0])
            lowTemperature = Number(daily.temperature_2m_min?.[0])
            precipitationChance = Math.round(Number(
                daily.precipitation_probability_max?.[0]))
            uvIndex = Math.round(Number(daily.uv_index_max?.[0]))
            sunrise = formatClock(daily.sunrise?.[0])
            sunset = formatClock(daily.sunset?.[0])

            const hourly = payload.hourly || {}
            const hours = []
            const hourTimes = hourly.time || []
            tonightLowTemperature = tonightLow(hourTimes, hourly.temperature_2m || [])
            for (let index = 0; index < Math.min(hourTimes.length, 24); index++) {
                const date = new Date(hourTimes[index])
                hours.push({
                    time: index === 0 ? "Now" : Qt.formatTime(date, "HH:mm"),
                    temperature: Math.round(Number(hourly.temperature_2m?.[index])),
                    precipitation: Math.round(Number(
                        hourly.precipitation_probability?.[index]) || 0),
                    code: Number(hourly.weather_code?.[index]),
                    icon: iconForCode(Number(hourly.weather_code?.[index]),
                        Number(hourly.is_day?.[index]) === 1)
                })
            }
            hourlyForecast = hours

            const dates = daily.time || []
            const codes = daily.weather_code || []
            const highs = daily.temperature_2m_max || []
            const lows = daily.temperature_2m_min || []
            const days = []
            for (let index = 0; index < Math.min(dates.length, 7); index++) {
                const date = new Date(dates[index] + "T12:00:00")
                days.push({
                    date: dates[index],
                    day: index === 0 ? "Today" : Qt.formatDate(date, "ddd"),
                    code: Number(codes[index]),
                    icon: iconForCode(Number(codes[index]), true),
                    high: Math.round(Number(highs[index])),
                    low: Math.round(Number(lows[index])),
                    precipitation: Math.round(Number(
                        daily.precipitation_probability_max?.[index]) || 0)
                })
            }
            forecast = days
            available = Number.isFinite(temperature)
                && Number.isFinite(highTemperature) && Number.isFinite(lowTemperature)
            if (!available)
                throw new Error("Weather values were unavailable")
            lastUpdated = new Date()
            errorMessage = ""
            persistCache()
        } catch (error) {
            console.warn("Minimal WeatherService:", error)
            errorMessage = "Forecast unavailable"
        }
        loading = false
    }

    function requestFailed(detail): void {
        loading = false
        errorMessage = detail && detail.length > 0
            ? "Weather service unavailable" : "Forecast unavailable"
    }

    function finishWeatherRequest(exitCode): void {
        const requestIsCurrent = requestMatchesCurrentLocation()
        if (!requestIsCurrent) {
            loading = false
            pendingLocationRefresh = configured
        } else if (exitCode !== 0) {
            requestFailed(requestError)
        } else if (loading && responseBuffer.length === 0) {
            requestFailed("")
        }

        const refreshCurrentLocation = pendingLocationRefresh && configured
            && (!requestIsCurrent || responseDiscarded)
        pendingLocationRefresh = false
        responseDiscarded = false
        if (refreshCurrentLocation)
            Qt.callLater(refresh)
    }

    function tonightLow(times, temperatures): real {
        let low = NaN
        for (let index = 0; index < Math.min(times.length, 24); index++) {
            // Open-Meteo returns local wall-clock times ("2026-12-05T21:00").
            const hour = Number(String(times[index]).substring(11, 13))
            const value = Number(temperatures[index])
            if (!Number.isFinite(hour) || !Number.isFinite(value) || (hour >= 7 && hour < 19))
                continue
            low = Number.isFinite(low) ? Math.min(low, value) : value
        }
        return low
    }

    function formatClock(value): string {
        if (!value)
            return "Unavailable"
        return Qt.formatTime(new Date(value), "HH:mm")
    }

    function compassDirection(degrees): string {
        if (!Number.isFinite(degrees))
            return ""
        const directions = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return directions[Math.round(degrees / 45) % 8]
    }

    function conditionForCode(code): string {
        if (code === 0) return "Clear"
        if (code === 1) return "Mostly clear"
        if (code === 2) return "Partly cloudy"
        if (code === 3) return "Overcast"
        if (code === 45 || code === 48) return "Fog"
        if (code >= 51 && code <= 57) return "Drizzle"
        if (code >= 61 && code <= 67) return "Rain"
        if (code >= 71 && code <= 77) return "Snow"
        if (code >= 80 && code <= 82) return "Showers"
        if (code === 85 || code === 86) return "Snow showers"
        if (code >= 95) return "Thunderstorm"
        return "Conditions unavailable"
    }

    function iconForCode(code, daylight): string {
        if (code === 0) return daylight ? Icons.sun : Icons.moon
        if (code === 1) return daylight ? Icons.cloudSun : Icons.cloudMoon
        if (code === 2) return daylight ? Icons.cloudSun : Icons.cloudMoon
        if (code === 3) return Icons.cloud
        if (code === 45 || code === 48) return Icons.cloudFog
        if (code >= 51 && code <= 57) return Icons.cloudDrizzle
        if (code >= 61 && code <= 67) return Icons.cloudRain
        if (code >= 71 && code <= 77) return Icons.cloudSnow
        if (code >= 80 && code <= 82) return Icons.cloudRainWind
        if (code === 85 || code === 86) return Icons.cloudSnow
        if (code >= 95) return Icons.cloudLightning
        return Icons.cloud
    }

    property Process geocodeRequest: Process {
        id: geocodeRequest
        running: false
        property string buffer: ""

        stdout: StdioCollector {
            onStreamFinished: geocodeRequest.buffer = text
        }
        stderr: StdioCollector {
            onStreamFinished: root.errorMessage = text.trim()
        }
        onExited: exitCode => {
            root.geocoding = false
            if (exitCode !== 0 || geocodeRequest.buffer.length === 0) {
                root.errorMessage = root.errorMessage.length > 0
                    ? root.errorMessage : "City lookup failed"
                return
            }
            try {
                root.handleGeocode(geocodeRequest.buffer)
            } catch (error) {
                root.errorMessage = String(error?.message || error)
                    .replace(/^Error:\s*/, "")
            }
        }
    }

    property Process weatherRequest: Process {
        id: weatherRequest
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                root.responseBuffer = text
                if (text.length > 0)
                    root.handleResponse(text)
            }
        }
        stderr: StdioCollector {
            onStreamFinished: root.requestError = text.trim()
        }
        onExited: (exitCode, exitStatus) => root.finishWeatherRequest(exitCode)
    }

    property FileView cacheFile: FileView {
        path: StandardPaths.writableLocation(StandardPaths.GenericStateLocation)
            + "/minimal/weather.json"
        blockLoading: true
        // A forecast refresh must not wait for a disk write on the UI thread.
        blockWrites: false
        atomicWrites: true
        printErrors: false
        onLoaded: root.loadCache(text())
    }

    property Timer startupRefresh: Timer {
        interval: 1200
        running: root.configured
        onTriggered: root.refresh()
    }

    property Timer refreshTimer: Timer {
        interval: Config.weather.refreshInterval
        running: root.configured
        repeat: true
        onTriggered: root.refresh()
    }
}
