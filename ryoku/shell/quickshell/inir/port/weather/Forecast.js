.pragma library

// UTC arithmetic here is on civil clock labels, not on forecast instants.
// A skipped DST label stays blank; if a provider repeats a label without an
// offset, keep its first reading. The same wall-clock slot keeps the same key.
const hourMs = 3600000

function number(value) {
    if (typeof value === "string" && value.trim() !== "") value = Number(value)
    return Number.isFinite(value) ? value : null
}

function nonnegative(value) {
    const n = number(value)
    return n !== null && n >= 0 ? n : null
}

function percent(value) {
    const n = nonnegative(value)
    return n !== null && n <= 100 ? n : null
}

function chance(value) {
    const n = percent(value)
    return n === null ? null : Math.round(n)
}

function direction(value) {
    const n = nonnegative(value)
    return n !== null && n <= 360 ? n % 360 : null
}

function civilClock(value) {
    if (typeof value !== "string") return null
    const parts = /^(\d{4}-\d{2}-\d{2})(?:T([01]\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?)?$/.exec(value)
    if (!parts) return null
    const ms = Date.parse(parts[1] + "T00:00:00Z")
    if (!Number.isFinite(ms) || new Date(ms).toISOString().slice(0, 10) !== parts[1]) return null
    return { date: parts[1], ms: ms, minute: parts[2] === undefined ? null : Number(parts[2]) * 60 + Number(parts[3]) }
}

function localMinute(value) {
    if (typeof value !== "string") return null
    const parts = /^\s*(\d{1,2}):([0-5]\d)\s*(AM|PM)\s*$/i.exec(value)
    if (!parts || Number(parts[1]) < 1 || Number(parts[1]) > 12) return null
    return (Number(parts[1]) % 12 + (parts[3].toUpperCase() === "PM" ? 12 : 0)) * 60 + Number(parts[2])
}

function wttrObservation(value) {
    if (typeof value !== "string") return null
    const observation = civilClock(value.slice(0, 10))
    if (!observation || value[10] !== " ") return null
    observation.minute = localMinute(value.slice(11))
    return observation.minute === null ? null : observation
}

function wttrHour(value) {
    if (!/^\d{1,4}$/.test(String(value))) return null
    const hhmm = Number(value)
    return hhmm < 2400 && hhmm % 100 === 0 ? hhmm / 100 * 60 : null
}

function reportedDaylight(value) {
    return value === 1 ? true : value === 0 ? false : null
}

function solarDaylight(minute, sunrise, sunset) {
    return minute === null || sunrise === null || sunset === null || sunrise >= sunset
        ? null : minute >= sunrise && minute < sunset
}

function codeText(value) {
    return typeof value === "string" || Number.isFinite(value) ? String(value) : ""
}

function hourKey(ms) {
    return new Date(ms).toISOString().slice(0, 16)
}

function nextHours(now, byKey, dayName, interval = 1) {
    if (!now || now.minute === null) return []
    const start = now.ms + (interval === 1 ? Math.floor(now.minute / 60)
        : Math.ceil(now.minute / (60 * interval)) * interval) * hourMs
    const rows = []
    let date = ""
    let label = ""
    let available = false
    for (let i = 0; i < 24; i += interval) {
        const key = hourKey(start + i * hourMs)
        const day = key.slice(0, 10)
        if (date !== day) {
            date = day
            label = dayName(day)
        }
        const h = byKey[key]
        available = available || Boolean(h && (h.temp !== null || h.feels !== null || h.chance !== null || h.code || h.wind || h.humidity))
        rows.push({ key: key, minuteOfDay: Number(key.slice(11, 13)) * 60, dayName: label,
            temp: h?.temp ?? null, feels: h?.feels ?? null, chance: h?.chance ?? null,
            code: h?.code ?? "", isNight: h?.isNight ?? null, wind: h?.wind ?? "", humidity: h?.humidity ?? "" })
    }
    return available ? rows : []
}

function dailyRow(key, dayName, code, hi, lo, chance, precip, wind, humidity, uv, units, format) {
    return { key: key, dayName: dayName(key), code: code,
        hi: format(hi === null ? null : Math.round(hi), units.temp),
        lo: format(lo === null ? null : Math.round(lo), units.temp), hiVal: hi, loVal: lo,
        chance: chance, precip: format(precip, units.precip), wind: format(wind, units.wind),
        humidity: format(humidity, "%"), uv: format(uv, "") }
}

function extrema(today, byKey) {
    for (let minute = 0; minute < 1440; minute += 60) {
        const hour = String(minute / 60).padStart(2, "0")
        const temp = byKey[today.key + "T" + hour + ":00"]?.temp
        if (temp === null || temp === undefined) continue
        if (today.lowAt === null && today.loVal !== null && Math.abs(temp - today.loVal) < 1e-6) today.lowAt = minute
        if (today.highAt === null && today.hiVal !== null && Math.abs(temp - today.hiVal) < 1e-6) today.highAt = minute
    }
}

function forecastDays(rows, date, byKey) {
    const days = []
    let today = null
    for (const row of rows) {
        if (row.hiVal === null && row.loVal === null && row.chance === null
                && !row.code && !row.precip && !row.wind && !row.humidity && !row.uv) continue
        if (row.key === date) {
            today = Object.assign({ lowAt: null, highAt: null }, row)
            extrema(today, byKey)
        } else if (row.key > date && days.length < 7) {
            days.push(row)
        }
    }
    return { days: days, today: today }
}

function daylightForDay(daily, i, field, date) {
    const value = civilClock(daily[field]?.[i])
    return value?.date === date ? value.minute : null
}

function pressureTrend(samples, now) {
    if (!now || now.minute === null) return ""
    const start = now.ms + Math.floor(now.minute / 60) * hourMs
    const latest = samples[hourKey(start)]
    const old = samples[hourKey(start - 3 * hourMs)]
    if (latest === undefined || old === undefined) return ""
    const delta = latest - old
    return delta >= 1 ? "rising" : delta <= -1 ? "falling" : ""
}

function openMeteo(api, imperial, format, dayName, weatherCode) {
    const current = api.current
    const hourly = api.hourly ?? {}
    const daily = api.daily ?? {}
    const now = civilClock(current.time)
    const date = now?.date ?? ""
    const index = daily.time?.indexOf(date) ?? -1
    const sunrise = daylightForDay(daily, index, "sunrise", date)
    const sunset = daylightForDay(daily, index, "sunset", date)
    const units = { temp: imperial ? "°F" : "°C", wind: imperial ? " mph" : " km/h", precip: imperial ? " in" : " mm" }
    const byKey = Object.create(null)
    const pressures = Object.create(null)
    const humidities = Object.create(null)
    for (let i = 0; i < (hourly.time?.length ?? 0); i++) {
        const time = civilClock(hourly.time[i])
        if (!time || time.minute === null || time.minute % 60 !== 0) continue
        const key = hourKey(time.ms + time.minute / 60 * hourMs)
        if (byKey[key]) continue
        const humidity = percent(hourly.relative_humidity_2m?.[i])
        if (humidity !== null) {
            const aggregate = humidities[time.date] ?? (humidities[time.date] = { sum: 0, count: 0 })
            aggregate.sum += humidity
            aggregate.count++
        }
        const pressure = nonnegative(hourly.pressure_msl?.[i])
        if (pressure !== null && pressure > 0) pressures[key] = pressure
        byKey[key] = { temp: number(hourly.temperature_2m?.[i]), feels: number(hourly.apparent_temperature?.[i]),
            chance: chance(hourly.precipitation_probability?.[i]), code: weatherCode(hourly.weather_code?.[i]),
            isNight: reportedDaylight(hourly.is_day?.[i]) === null ? null : hourly.is_day[i] === 0,
            wind: format(nonnegative(hourly.wind_speed_10m?.[i]), units.wind),
            humidity: format(humidity, "%") }
    }
    const rows = []
    for (let i = 0; i < (daily.time?.length ?? 0); i++) {
        const key = civilClock(daily.time[i])?.date
        if (!key) continue
        const humidity = humidities[key]
        rows.push(dailyRow(key, dayName, weatherCode(daily.weather_code?.[i]), number(daily.temperature_2m_max?.[i]),
            number(daily.temperature_2m_min?.[i]), chance(daily.precipitation_probability_max?.[i]),
            nonnegative(daily.precipitation_sum?.[i]), nonnegative(daily.wind_speed_10m_max?.[i]),
            humidity?.count === 24 ? Math.round(humidity.sum / humidity.count) : null,
            nonnegative(daily.uv_index_max?.[i]), units, format))
    }
    const selected = forecastDays(rows, date, byKey)
    const currentHour = now?.minute === null || !now ? -1
        : hourly.time?.indexOf(hourKey(now.ms + Math.floor(now.minute / 60) * hourMs)) ?? -1
    const wind = nonnegative(current.wind_speed_10m)
    const temp = number(current.temperature_2m)
    return { provider: "Open-Meteo", available: temp !== null, hours: nextHours(now, byKey, dayName), days: selected.days,
        today: selected.today, chance: selected.today?.chance ?? null,
        time: { date: date, offset: number(api.utc_offset_seconds), sunrise: sunrise, sunset: sunset },
        daylight: reportedDaylight(current.is_day), windDegrees: direction(current.wind_direction_10m),
        humidity: percent(current.relative_humidity_2m), uv: nonnegative(hourly.uv_index?.[currentHour]),
        pressureTrend: pressureTrend(pressures, now), temp: temp,
        windKmh: wind === null ? null : wind * (imperial ? 1.609344 : 1) }
}

function wttr(api, imperial, format, dayName) {
    const current = api.current
    const now = wttrObservation(current.localObsDateTime)
    const date = now?.date ?? civilClock(api.weather?.[0]?.date)?.date ?? ""
    const units = { temp: imperial ? "°F" : "°C", wind: imperial ? " mph" : " km/h", precip: imperial ? " in" : " mm" }
    const byKey = Object.create(null)
    const rows = []
    let sunrise = localMinute(api.astronomy?.sunrise)
    let sunset = localMinute(api.astronomy?.sunset)
    for (const day of api.weather ?? []) {
        const civil = civilClock(day?.date)
        if (!civil) continue
        const astro = day.astronomy?.[0]
        const rise = localMinute(astro?.sunrise) ?? (date === civil.date ? sunrise : null)
        const set = localMinute(astro?.sunset) ?? (date === civil.date ? sunset : null)
        if (civil.date === date) { sunrise = rise; sunset = set }
        let maxChance = null
        let maxWind = null
        let humiditySum = 0
        let humidityCount = 0
        let hourCount = 0
        for (const h of day.hourly ?? []) {
            const minute = wttrHour(h?.time)
            if (minute === null) continue
            const key = hourKey(civil.ms + minute / 60 * hourMs)
            if (byKey[key]) continue
            hourCount++
            const probability = chance(h.chanceofrain)
            const wind = nonnegative(imperial ? h.windspeedMiles : h.windspeedKmph)
            const humidity = percent(h.humidity)
            if (probability !== null) maxChance = maxChance === null ? probability : Math.max(maxChance, probability)
            if (wind !== null) maxWind = maxWind === null ? wind : Math.max(maxWind, wind)
            if (humidity !== null) { humiditySum += humidity; humidityCount++ }
            byKey[key] = { temp: number(imperial ? h.tempF : h.tempC), feels: number(imperial ? h.FeelsLikeF : h.FeelsLikeC),
                chance: probability, code: codeText(h.weatherCode),
                isNight: rise === null || set === null || rise >= set ? null : solarDaylight(minute, rise, set) === false,
                wind: format(wind, units.wind), humidity: format(humidity, "%") }
        }
        rows.push(dailyRow(civil.date, dayName, codeText(day.hourly?.[4]?.weatherCode ?? day.hourly?.[0]?.weatherCode),
            number(imperial ? day.maxtempF : day.maxtempC), number(imperial ? day.mintempF : day.mintempC),
            maxChance, null, maxWind, hourCount >= 8 && humidityCount === hourCount ? Math.round(humiditySum / humidityCount) : null,
            nonnegative(day.uvIndex), units, format))
    }
    const selected = forecastDays(rows, date, byKey)
    const temp = number(imperial ? current.temp_F : current.temp_C)
    return { provider: "wttr.in", available: temp !== null, rainOnly: true, hours: nextHours(now, byKey, dayName, 3), days: selected.days,
        today: selected.today, chance: selected.today?.chance ?? null,
        time: { date: date, offset: null, sunrise: sunrise, sunset: sunset, observedMinute: now?.minute ?? null },
        daylight: solarDaylight(now?.minute ?? null, sunrise, sunset), windDegrees: direction(current.winddirDegree),
        humidity: percent(current.humidity), uv: nonnegative(current.uvIndex), pressureTrend: "", temp: temp,
        windKmh: nonnegative(current.windspeedKmph) }
}
