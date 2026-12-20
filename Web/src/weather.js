import { chinaSearch } from './china-places.js';
import { isSchool, needsSuggestions, relatedCities } from './related-places.js';

// Open-Meteo adapters. All public times are Unix seconds. Temperatures are °C,
// speeds km/h, visibility km, precipitation mm, snowfall cm, humidity % and
// mean sea-level pressure hPa.
const HOUR = 3600;
const DAY = 24 * HOUR;
const forecastURL = 'https://api.open-meteo.com/v1/forecast';
const airURL = 'https://air-quality-api.open-meteo.com/v1/air-quality';
const marineURL = 'https://marine-api.open-meteo.com/v1/marine';
const geocodingURL = 'https://geocoding-api.open-meteo.com/v1/search';

function validate(condition) {
    if (!condition) throw new Error('天气服务返回的数据不完整或无效');
}

function optional(value, min = -Infinity, max = Infinity) {
    return Number.isFinite(value) && Math.abs(value) <= Number.MAX_SAFE_INTEGER && value >= min && value <= max
        ? value
        : null;
}

function required(value, min, max) {
    validate(optional(value, min, max) !== null);
    return value;
}

function instant(value) {
    return Number.isSafeInteger(value) && value > 0 && value < 253402300800 ? value : null;
}

function coordinates(place) {
    return optional(place?.latitude, -90, 90) !== null && optional(place?.longitude, -180, 180) !== null;
}

// One deadline covers a complete lookup, including reading the response body
// and any spelling fallback. Older Safari lacks AbortSignal.any/timeout.
export async function requestJSON({ signal, fetcher = globalThis.fetch, timeoutMs = 12000 }, operation) {
    const controller = new AbortController();
    const abort = () => new DOMException('已取消请求', 'AbortError');
    if (signal?.aborted) throw abort();
    let timer, onAbort;
    const cancelled = new Promise((_, reject) => {
        function stop(error) {
            reject(error);
            controller.abort();
        }
        onAbort = () => stop(abort());
        signal?.addEventListener('abort', onAbort, { once: true });
        timer = setTimeout(() => stop(new DOMException('请求超时', 'TimeoutError')), timeoutMs);
    });
    async function get(url, params, init = {}) {
        if (controller.signal.aborted) throw abort();
        const target = url + '?' + new URLSearchParams(params);
        const response = await fetcher(target, { ...init, signal: controller.signal });
        if (controller.signal.aborted) throw abort();
        if (!response?.ok) throw new Error('天气服务 HTTP ' + response?.status);
        const data = await response.json();
        validate(data && typeof data === 'object' && !Array.isArray(data) && !data.error);
        return data;
    }
    try {
        return await Promise.race([cancelled, operation(get)]);
    } finally {
        clearTimeout(timer);
        signal?.removeEventListener('abort', onAbort);
    }
}

function weatherRequest(url, place, params, options) {
    if (!coordinates(place)) throw new RangeError('经纬度无效');
    return requestJSON(options, (get) =>
        get(url, {
            latitude: place.latitude,
            longitude: place.longitude,
            timeformat: 'unixtime',
            ...params
        })
    );
}

// Missing values keep their index. A shortened column cannot be safely
// aligned to the timeline, so drop only that channel.
function rows(table) {
    if (!Array.isArray(table?.time)) return [];
    const columns = Object.entries(table).filter(
        ([, values]) => Array.isArray(values) && values.length === table.time.length
    );
    return table.time.map((_, i) => Object.fromEntries(columns.map(([key, values]) => [key, values[i]])));
}

const forecastFields = {
    timezone: 'auto',
    forecast_days: 10,
    temperature_unit: 'celsius',
    wind_speed_unit: 'kmh',
    precipitation_unit: 'mm',
    current:
        'temperature_2m,relative_humidity_2m,apparent_temperature,dew_point_2m,is_day,precipitation,rain,snowfall,weather_code,cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high,pressure_msl,wind_speed_10m,wind_direction_10m,wind_gusts_10m,visibility,uv_index',
    hourly: 'temperature_2m,apparent_temperature,precipitation_probability,precipitation,snowfall,weather_code,wind_speed_10m,wind_direction_10m,wind_gusts_10m,visibility,uv_index,is_day,relative_humidity_2m,pressure_msl,dew_point_2m',
    daily: 'temperature_2m_max,temperature_2m_min,weather_code,precipitation_probability_max,precipitation_sum,wind_speed_10m_max,wind_gusts_10m_max,sunrise,sunset,moonrise,moonset,uv_index_max,daylight_duration'
};

function weatherCode(value) {
    validate(Number.isInteger(value));
    return required(value, 0, 99);
}

// Open-Meteo requires a complete set of core measurements. QWeather may
// omit individual metrics, which must stay unknown rather than become zero.
function conditions(row, measure) {
    validate(row.is_day === 0 || row.is_day === 1);
    return {
        temperature: required(row.temperature_2m),
        precipitation: measure(row.precipitation, 0),
        windSpeed: measure(row.wind_speed_10m, 0),
        windDirection: measure(row.wind_direction_10m, 0, 360),
        weatherCode: weatherCode(row.weather_code),
        isDay: row.is_day === 1
    };
}

function hourlyPoint(row, measure = required) {
    const distance = optional(row.visibility, 0);
    const pressure = optional(row.pressure_msl);
    return {
        ...conditions(row, measure),
        time: row.time,
        apparentTemperature: optional(row.apparent_temperature),
        precipitationProbability: measure(row.precipitation_probability, 0, 100),
        snowfall: measure(row.snowfall, 0),
        windGust: optional(row.wind_gusts_10m, 0),
        visibility: distance === null ? null : distance / 1000,
        uvIndex: optional(row.uv_index, 0),
        relativeHumidity: optional(row.relative_humidity_2m, 0, 100),
        pressure: pressure > 0 ? pressure : null,
        dewPoint: optional(row.dew_point_2m)
    };
}

function hourlyForecast(table, observed) {
    const series = rows(table);
    const start = series.findIndex(
        (row) => instant(row.time) && row.time > observed - HOUR && row.time <= observed
    );
    validate(start >= 0 && series.length - start >= 24);
    const anchor = series[start].time;
    // Preserve the rolling forecast's strict, contiguous window and the
    // observed hour used to supply the current precipitation probability.
    const hourly = series.slice(start, start + 48).map((row, i) => {
        validate(row.time === anchor + i * HOUR);
        return hourlyPoint(row);
    });
    // Day charts can also use earlier hours today and the rest of the
    // response. A bad optional row leaves a gap at its actual instant.
    const points = new Map(hourly.map((point) => [point.time, point]));
    for (const row of series) {
        if (!instant(row.time) || (row.time - anchor) % HOUR || points.has(row.time)) continue;
        try {
            points.set(row.time, hourlyPoint(row));
        } catch {
            // Incomplete measurements outside the required forecast window.
        }
    }
    return { hourly, timeline: [...points.values()].sort((a, b) => a.time - b.time) };
}

function dailyForecast(table, observed, timeZone, timeline, measure = required) {
    validate(typeof timeZone === 'string' && timeZone);
    const date = new Intl.DateTimeFormat('en-US', { timeZone, year: 'numeric', month: 'numeric', day: 'numeric' });
    // A sortable civil-day key only. Never apply the current UTC offset to
    // future days, or derive tomorrow's local midnight by adding 24 hours.
    function dayKey(seconds) {
        const parts = Object.fromEntries(date.formatToParts(seconds * 1000).map((p) => [p.type, p.value]));
        return Date.UTC(+parts.year, +parts.month - 1, +parts.day) / 1000;
    }
    function midnight(epoch, day) {
        // The service can give daily epochs on a fixed-offset grid across
        // DST. The middle of each day identifies it unambiguously.
        validate(instant(epoch) && dayKey(epoch + DAY / 2) === day);
        if (dayKey(epoch) === day && dayKey(epoch - 1) < day) return epoch;
        let low = epoch - DAY / 2,
            high = epoch + DAY / 2;
        while (high - low > 1) {
            const mid = Math.floor((low + high) / 2);
            if (dayKey(mid) < day) low = mid;
            else high = mid;
        }
        return high;
    }
    const today = dayKey(observed);
    const series = rows(table);
    validate(series.length >= 10);
    const days = series.slice(0, 10).map((row, i) => {
        const low = required(row.temperature_2m_min);
        const daylightDuration = optional(row.daylight_duration, 0, DAY);
        // At the poles Open-Meteo also uses midnight / midnight+24h as
        // placeholders. Neither is an actual crossing of the horizon.
        const polar = daylightDuration === 0 || daylightDuration === DAY;
        return {
            date: midnight(row.time, today + i * DAY),
            hours: [],
            low,
            high: required(row.temperature_2m_max, low),
            weatherCode: weatherCode(row.weather_code),
            precipitationProbability: measure(row.precipitation_probability_max, 0, 100),
            precipitation: measure(row.precipitation_sum, 0),
            windSpeed: measure(row.wind_speed_10m_max, 0),
            windGust: measure(row.wind_gusts_10m_max, 0),
            sunrise: polar ? null : instant(row.sunrise),
            sunset: polar ? null : instant(row.sunset),
            moonrise: instant(row.moonrise),
            moonset: instant(row.moonset),
            uvIndex: optional(row.uv_index_max, 0),
            daylightDuration
        };
    });
    // Group by civil date in the provider's zone. An autumn clock change
    // can put two distinct instants under the same local hour label.
    for (const point of timeline) {
        const index = (dayKey(point.time) - today) / DAY;
        days[index]?.hours.push(point);
    }
    return days;
}

function currentConditions(row, today, hour, measure = required) {
    const { high, low, sunrise, sunset, moonrise, moonset, daylightDuration } = today;
    validate(row.pressure_msl > 0);
    const distance = measure(row.visibility, 0);
    return {
        ...conditions(row, measure),
        high,
        low,
        sunrise,
        sunset,
        moonrise,
        moonset,
        daylightDuration,
        precipitationProbability: hour.precipitationProbability,
        feelsLike: optional(row.apparent_temperature),
        dewPoint: required(row.dew_point_2m),
        relativeHumidity: required(row.relative_humidity_2m, 0, 100),
        pressure: required(row.pressure_msl),
        visibility: distance === null ? null : distance / 1000,
        cloudCover: required(row.cloud_cover, 0, 100),
        windGust: measure(row.wind_gusts_10m, 0),
        uvIndex: optional(row.uv_index, 0),
        rain: optional(row.rain, 0),
        snowfall: optional(row.snowfall, 0),
        cloudCoverLow: optional(row.cloud_cover_low, 0, 100),
        cloudCoverMid: optional(row.cloud_cover_mid, 0, 100),
        cloudCoverHigh: optional(row.cloud_cover_high, 0, 100)
    };
}

function weatherTheme({ weatherCode: code, precipitation, visibility, isDay }) {
    if ([96, 99].includes(code)) return 'hail';
    if (code === 95) return 'storm';
    if ([56, 57, 66, 67].includes(code)) return 'freezingRain';
    if ([51, 53, 55].includes(code)) return 'drizzle';
    if ([80, 81, 82].includes(code)) return 'showers';
    if ([71, 73, 75, 77, 85, 86].includes(code)) return 'snow';
    if ((code >= 61 && code <= 65) || precipitation > 0.5) return 'rain';
    if ([45, 48].includes(code)) return 'fog';
    if (Number.isFinite(visibility) && visibility < 5 && code < 45) return 'haze';
    if (code === 3) return 'overcast';
    if (code === 1 || code === 2) return 'cloudy';
    return isDay ? 'clearDay' : 'clearNight';
}

function summary(current, hourly, theme) {
    const nextDay = hourly.slice(0, 24);
    const probability = Math.max(...nextDay.map((hour) => hour.precipitationProbability).filter(Number.isFinite));
    const gust = Math.max(...[current, ...nextDay].map((hour) => hour.windGust).filter(Number.isFinite));
    const insights = [];
    if (probability >= 60) insights.push('未来 24 小时最高降水概率 ' + Math.round(probability) + '%。');
    if (gust >= 30) insights.push('阵风可达 ' + Math.round(gust) + ' km/h。');
    if (current.uvIndex >= 6) insights.push('紫外线较强，外出注意防晒。');
    return {
        headline: '今天最低 ' + Math.round(current.low) + '℃，最高 ' + Math.round(current.high) + '℃。',
        detail: '当前 ' + Math.round(current.temperature) + '℃' +
            (Number.isFinite(current.feelsLike) ? '，体感 ' + Math.round(current.feelsLike) + '℃。' : '。'),
        insights,
        hasAlert:
            ['storm', 'hail', 'freezingRain', 'snow'].includes(theme) ||
            gust >= 60 ||
            probability >= 80 ||
            (Number.isFinite(current.visibility) && current.visibility < 1)
    };
}

// QWeather icon code → WMO code（RAYN 的界面和 theme 都按 WMO 判断）。
const QW_WMO = {
    100: 0, 150: 0, 101: 2, 151: 2, 102: 1, 152: 1, 103: 1, 153: 1, 104: 3, 154: 3,
    200: 2, 201: 2, 202: 2, 203: 2, 204: 2, 205: 2, 206: 2, 207: 2, 208: 2, 209: 2, 210: 2, 211: 2, 212: 2, 213: 2,
    300: 80, 350: 80, 301: 81, 351: 81, 302: 95, 303: 95, 304: 96,
    305: 61, 306: 63, 307: 65, 308: 65, 309: 51, 310: 65, 311: 65, 312: 65, 313: 66,
    314: 63, 315: 65, 316: 65, 317: 65, 318: 65, 399: 61,
    400: 71, 401: 73, 402: 75, 403: 75, 404: 66, 405: 66, 406: 66, 407: 85, 408: 73, 409: 75, 410: 75,
    456: 66, 457: 85, 499: 71,
    500: 45, 501: 45, 509: 45, 510: 45, 514: 45, 515: 45,
    502: 2, 511: 2, 512: 2, 513: 2, 503: 2, 504: 2, 507: 2, 508: 2,
    900: 0, 901: 0, 999: 3
};

function qwWmo(code) {
    const n = Number(code);
    return Number.isInteger(QW_WMO[n]) ? QW_WMO[n] : 3;
}
function qwSec(value) {
    const ms = Date.parse(value);
    return Number.isFinite(ms) ? Math.floor(ms / 1000) : null;
}
function qwSpeed(speed) {
    const v = optional(speed?.value, 0);
    return v === null ? null : v * 3.6;
}
function qwProb(p) {
    return optional(p, 0, 1) === null ? null : Math.round(p * 100);
}
function qwSnow(p) {
    if (!p?.type) return null;
    return p.type === 'snow' ? optional(p.amount?.value, 0) : 0;
}
function qwDaily(a, b, combine = Math.max) {
    return optional(a, 0) === null || optional(b, 0) === null ? null : combine(a, b);
}
function qwTable(rows) {
    const keys = Object.keys(rows[0]).filter((k) => k !== 'time');
    const table = { time: rows.map((r) => r.time) };
    for (const k of keys) table[k] = rows.map((r) => r[k]);
    return table;
}

export function qweatherSnapshot(place, cur, hour, day) {
    const days = day.days;
    validate(Array.isArray(days) && days.length >= 10);
    const astro = days.map((d) => ({ sunrise: qwSec(d.astro?.sunrise), sunset: qwSec(d.astro?.sunset) }));
    const isDayAt = (t) => (astro.some((a) => a.sunrise !== null && a.sunset !== null && t >= a.sunrise && t < a.sunset) ? 1 : 0);
    const observed = qwSec(cur.validTime);
    validate(instant(observed));
    const makeHour = (h, time) => ({
        time,
        temperature_2m: h.temperature?.value,
        apparent_temperature: h.feelsLike?.value ?? null,
        precipitation_probability: qwProb(h.precipitation?.probability),
        precipitation: h.precipitation?.amount?.value,
        snowfall: qwSnow(h.precipitation),
        weather_code: qwWmo(h.condition?.code),
        wind_speed_10m: qwSpeed(h.wind?.speed),
        wind_direction_10m: h.wind?.direction?.degree,
        wind_gusts_10m: qwSpeed(h.windGust),
        visibility: h.visibility?.value, // metres, converted once in the shared model
        uv_index: h.uvIndex ?? null,
        is_day: isDayAt(time),
        relative_humidity_2m: h.humidity != null ? h.humidity * 100 : null,
        pressure_msl: h.pressure?.value ?? null,
        dew_point_2m: h.dewPoint?.value ?? null
    });
    validate(Array.isArray(hour.hours));
    const byTime = new Map();
    for (const h of hour.hours) {
        const time = qwSec(h?.forecastTime);
        if (instant(time) && Number.isFinite(h.temperature?.value) && h.condition?.code != null)
            byTime.set(time, h);
    }
    // Keep the provider's hourly grid separate from the observation clock.
    // A missing forecast occupies its own slot, never a copy of current weather.
    // Select the dominant hourly grid. One malformed timestamp must not
    // shift all 48 slots. Ignore stale responses and allow half-hour zones.
    const phases = new Map();
    let phase = 0, matches = 0;
    for (const time of byTime.keys()) {
        if (time <= observed || time > observed + 48 * HOUR) continue;
        const offset = time % HOUR;
        const count = (phases.get(offset) || 0) + 1;
        phases.set(offset, count);
        if (count > matches) {
            matches = count;
            phase = offset;
        }
    }
    validate(matches >= 24);
    const anchorTime = phase + Math.floor((observed - phase) / HOUR) * HOUR;
    const currentRow = {
        ...makeHour(cur, observed),
        cloud_cover: cur.cloudCover != null ? cur.cloudCover * 100 : null,
        rain: cur.precipitation?.type === 'rain' ? cur.precipitation.amount?.value : null
    };
    const hourly = [hourlyPoint({ ...currentRow, time: anchorTime }, optional)];
    for (let i = 1; i < 48; i++) {
        const time = anchorTime + i * HOUR;
        const h = byTime.get(time);
        hourly.push(h ? hourlyPoint(makeHour(h, time), optional) : { time, missing: true, precipitationProbability: null });
    }
    const timeline = hourly.filter((point) => !point.missing);
    validate(timeline.length > 1);
    const dayRows = days.map((d) => {
        const sunrise = qwSec(d.astro?.sunrise);
        const sunset = qwSec(d.astro?.sunset);
        const precipitation = d.daytime?.precipitation ?? {};
        const nightPrecipitation = d.nighttime?.precipitation ?? {};
        const windSpeed = qwDaily(qwSpeed(d.daytime?.wind?.speed), qwSpeed(d.nighttime?.wind?.speed));
        const windGust = qwDaily(qwSpeed(d.daytime?.windGustMax), qwSpeed(d.nighttime?.windGustMax));
        return {
            time: qwSec(d.forecastStartTime),
            temperature_2m_max: d.temperatureMax?.value,
            temperature_2m_min: d.temperatureMin?.value,
            weather_code: qwWmo(d.daytime?.condition?.code),
            precipitation_probability_max: qwDaily(qwProb(precipitation.probability), qwProb(nightPrecipitation.probability)),
            precipitation_sum: qwDaily(precipitation.amount?.value, nightPrecipitation.amount?.value, (a, b) => a + b),
            wind_speed_10m_max: windSpeed,
            wind_gusts_10m_max: windGust,
            sunrise,
            sunset,
            moonrise: qwSec(d.astro?.moonrise),
            moonset: qwSec(d.astro?.moonset),
            uv_index_max: d.uvIndexMax ?? null,
            daylight_duration: sunrise !== null && sunset !== null ? Math.max(0, sunset - sunrise) : 0
        };
    });
    const fetchedAt = Date.now() / 1000;
    const timezone = place.timezoneIdentifier || 'Asia/Shanghai';
    const daily = dailyForecast(qwTable(dayRows), observed, timezone, timeline, optional);
    const current = currentConditions(currentRow, daily[0], hourly[0], optional);
    const theme = weatherTheme(current);
    return {
        location: { ...place, timezoneIdentifier: timezone },
        timezoneIdentifier: timezone,
        updatedAt: observed,
        fetchedAt,
        current,
        hourly,
        daily,
        theme,
        summary: summary(current, hourly, theme),
        isOffline: false,
        alerts: [],
        source: '和风天气',
        forecastCredits: [...new Set([cur, hour, day].flatMap((data) =>
            Array.isArray(data.metadata?.attributions)
                ? data.metadata.attributions.filter((s) => typeof s === 'string' && s.trim())
                : []
        ))],
        sourceAttributions: [
            {
                id: 'qweather',
                title: '和风天气',
                urlString: 'https://www.qweather.com/',
                detail: '天气预报数据来自和风天气（QWeather）'
            }
        ]
    };
}

export async function fetchForecast(place, options = {}) {
    // A ten-day response can take 20–30 seconds on a cold provider grid.
    // City changes still abort at once. Keep shorter lookups on their own deadline.
    const data = await weatherRequest(forecastURL, place, forecastFields, { timeoutMs: 40000, ...options });
    const fetchedAt = Date.now() / 1000;
    const updatedAt = instant(data.current?.time);
    validate(updatedAt);
    const { hourly, timeline } = hourlyForecast(data.hourly, updatedAt);
    const daily = dailyForecast(data.daily, updatedAt, data.timezone, timeline);
    const current = currentConditions(data.current, daily[0], hourly[0]);
    const theme = weatherTheme(current);
    return {
        location: { ...place, timezoneIdentifier: data.timezone },
        timezoneIdentifier: data.timezone,
        updatedAt,
        fetchedAt,
        current,
        hourly,
        daily,
        theme,
        summary: summary(current, hourly, theme),
        isOffline: false,
        alerts: [],
        source: 'Open-Meteo',
        sourceAttributions: [
            {
                id: 'open-meteo',
                title: 'Open-Meteo',
                urlString: 'https://open-meteo.com/',
                detail: 'Weather, air quality, marine conditions, and location search · CC BY 4.0'
            }
        ]
    };
}

const pollutants = {
    pm25: 'pm2_5',
    pm10: 'pm10',
    o3: 'ozone',
    no2: 'nitrogen_dioxide',
    so2: 'sulphur_dioxide',
    co: 'carbon_monoxide'
};

// Two spare hours keep a 24-slot chart available while a refresh is pending.
const airHours = 26;

export async function fetchAir(place, options = {}) {
    const fields = ['european_aqi', ...Object.values(pollutants)].join(',');
    const data = await weatherRequest(
        airURL,
        place,
        { forecast_hours: airHours, current: fields, hourly: fields },
        options
    );
    const fetchedAt = Date.now() / 1000;
    const current = data.current;
    const updatedAt = instant(current?.time);
    validate(updatedAt);
    const seen = new Set();
    const hourly = [];
    for (const row of rows(data.hourly)) {
        if (!instant(row.time) || seen.has(row.time)) continue;
        const offset = row.time - updatedAt;
        if (offset < 0 || offset >= airHours * HOUR || offset % HOUR) continue;
        seen.add(row.time);
        // A missing AQI needn't remove valid pollutant readings in this slot.
        const concentrations = {};
        for (const [key, field] of Object.entries(pollutants)) {
            concentrations[key] = optional(row[field], 0);
        }
        hourly.push({ time: row.time, value: optional(row.european_aqi, 0), concentrations });
    }
    hourly.sort((a, b) => a.time - b.time);
    return {
        europeanAQI: required(current.european_aqi, 0),
        pm25: optional(current.pm2_5, 0),
        pm10: optional(current.pm10, 0),
        ozone: optional(current.ozone, 0),
        nitrogenDioxide: optional(current.nitrogen_dioxide, 0),
        sulphurDioxide: optional(current.sulphur_dioxide, 0),
        carbonMonoxide: optional(current.carbon_monoxide, 0),
        updatedAt,
        fetchedAt,
        hourly
    };
}

const marineFields =
    'wave_height,wave_direction,wave_period,wind_wave_height,swell_wave_height,sea_surface_temperature,ocean_current_velocity,ocean_current_direction,sea_level_height_msl';

function marinePoint(row) {
    return {
        time: row.time,
        waveHeight: row.wave_height,
        waveDirection: optional(row.wave_direction, 0, 360),
        wavePeriod: optional(row.wave_period, 0),
        windWaveHeight: optional(row.wind_wave_height, 0),
        swellWaveHeight: optional(row.swell_wave_height, 0),
        seaSurfaceTemperature: optional(row.sea_surface_temperature),
        oceanCurrentVelocity: optional(row.ocean_current_velocity, 0),
        oceanCurrentDirection: optional(row.ocean_current_direction, 0, 360),
        seaLevelHeight: optional(row.sea_level_height_msl)
    };
}

export async function fetchMarine(place, options = {}) {
    const data = await weatherRequest(
        marineURL,
        place,
        {
            cell_selection: 'sea',
            past_hours: 1,
            forecast_hours: 25,
            wind_speed_unit: 'kmh',
            current: marineFields,
            hourly: marineFields
        },
        options
    );
    const fetchedAt = Date.now() / 1000;
    validate(data.current || Array.isArray(data.hourly?.time));
    const seen = new Set();
    const hourly = [];
    for (const row of rows(data.hourly)) {
        if (!instant(row.time) || optional(row.wave_height, 0) === null || seen.has(row.time)) continue;
        seen.add(row.time);
        hourly.push(marinePoint(row));
    }
    hourly.sort((a, b) => a.time - b.time);
    let latest;
    if (optional(data.current?.wave_height, 0) !== null) {
        validate(instant(data.current.time));
        latest = marinePoint(data.current);
    } else {
        // Inland cells usually have no waves. Never label a future wave as current.
        for (const point of hourly) {
            if (point.time <= fetchedAt && point.time >= fetchedAt - HOUR) latest = point;
        }
    }
    if (!latest) return null;
    const { time: updatedAt, ...conditions } = latest;
    return { ...conditions, updatedAt, fetchedAt, hourly };
}

// The index omits a few common Chinese exonyms (or resolves them to a
// smaller namesake). These are query spellings only, never stored locations.
const aliases = new Map();
for (const [name, countryCode, spellings] of [
    ['Beijing', 'CN', '北京'],
    ['Shanghai', 'CN', '上海'],
    ['Shenzhen', 'CN', '深圳'],
    ['New York City', 'US', '纽约|紐約|new york|nyc'],
    ['London', 'GB', '伦敦|倫敦'],
    ['Vancouver', null, '温哥华|溫哥華'],
    ['Tokyo', 'JP', '东京|東京'],
    ['Osaka', 'JP', '大阪'],
    ['Sapporo', 'JP', '札幌'],
    ['Seoul', 'KR', '首尔|首爾'],
    ['Taipei', 'TW', '台北|臺北'],
    ['Taichung', 'TW', '台中|臺中'],
    ['Kaohsiung', 'TW', '高雄'],
    ['Hong Kong', 'HK', '香港'],
    ['Macau', 'MO', '澳门|澳門']
]) {
    const variants = spellings.split('|');
    for (const key of [name.toLowerCase(), ...variants])
        aliases.set(key, { name, countryCode, label: variants[0] });
}

const provincePrefix =
    /^(北京|天津|上海|重庆|河北|山西|内蒙古|辽宁|吉林|黑龙江|江苏|浙江|安徽|福建|江西|山东|河南|湖北|湖南|广东|广西|海南|四川|贵州|云南|西藏|陕西|甘肃|青海|宁夏|新疆)(?:省|市|(?:壮族|回族|维吾尔)?自治区)?(.{2,})$/;
const simplified = new Map([
    ['紐約市', '纽约市'],
    ['倫敦', '伦敦'],
    ['溫哥華', '温哥华'],
    ['東京', '东京']
]);
const text = (value) => (typeof value === 'string' ? value.trim() : '');
const cityName = (value) => text(value).replace(/(?:特别)?市$/, '');

function searchPlan(query) {
    const compact = query.replace(/[\s,，·]/g, '');
    const chinese = /^[\u3400-\u9fff]+$/.test(compact);
    const local = chinese ? compact.replace(/^中国/, '').replace(/特别行政区$/, '') : query;
    const region = chinese && local.match(provincePrefix);
    const area = region ? region[2] : local;
    const district = chinese && area.match(/^(.{2,}?)市(.{2,}[区县旗镇])$/);
    const name = district ? district[2] : area;
    const alias = aliases.get(cityName(name).toLowerCase());
    const plan = {
        name,
        province: region?.[1],
        city: district?.[1],
        countryCode: region || district || compact.startsWith('中国') ? 'CN' : null
    };
    if (alias) return { ...plan, ...alias };
    if (chinese && name.length >= 2 && !/[省州区县镇乡旗村]$/.test(name)) {
        plan.alternate = name.endsWith('市') ? cityName(name) : name + '市';
    }
    return plan;
}

function validPlace(row) {
    if (!coordinates(row) || !text(row.name) || !text(row.timezone)) return false;
    try {
        new Intl.DateTimeFormat('en', { timeZone: row.timezone });
        return true;
    } catch {
        return false;
    }
}

function placeFor(row) {
    const key = Number.isSafeInteger(row.id) ? row.id : row.latitude + ',' + row.longitude;
    const name = text(row.name);
    return {
        id: 'geo-' + key,
        name: simplified.get(name) || name,
        administrativeArea: text(row.admin1).split(' or ').pop(),
        country: text(row.country),
        ...(/^[A-Z]{2}$/.test(row.country_code) ? { countryCode: row.country_code } : {}),
        latitude: row.latitude,
        longitude: row.longitude,
        timezoneIdentifier: row.timezone
    };
}

export async function searchCities(query, options = {}) {
    const local = chinaSearch(query);
    return local ? [...local.matches, ...local.children] : searchRemoteCities(query, options);
}

export async function searchRemoteCities(query, options = {}) {
    const term = text(query).normalize('NFKC').replace(/\s+/g, ' ');
    if (term.length < 2) return [];
    const plan = searchPlan(term);
    if (plan.name.length < 2) return [];
    let primary = [];
    return requestJSON(options, async (get) => {
        async function lookup(name) {
            const params = { name, count: 8, language: 'zh', format: 'json' };
            if (plan.countryCode) params.countryCode = plan.countryCode;
            const data = await get(geocodingURL, params, {
                credentials: 'omit', referrerPolicy: 'no-referrer', redirect: 'error'
            });
            // A successful no-match response omits "results".
            if (data.results === undefined && Number.isFinite(data.generationtime_ms)) return [];
            validate(Array.isArray(data.results));
            const places = data.results.filter(validPlace);
            validate(!data.results.length || places.length);
            // Airports, hospitals, countries and whole states are not towns.
            return places.filter(
                (row) =>
                    (!row.feature_code || /^(?:PPL[A-Z0-9]*|ADM[2-5])$/.test(row.feature_code)) &&
                    (!plan.countryCode || !row.country_code || row.country_code === plan.countryCode) &&
                    (!plan.province || text(row.admin1).startsWith(plan.province)) &&
                    (!plan.city || cityName(row.admin2) === plan.city)
            );
        }
        if (isSchool(term) && needsSuggestions(term)) return relatedCities(term, get, placeFor, validPlace);
        let results = await lookup(plan.name);
        // 杭州 is indexed without 市. 长沙, by contrast, finds small towns
        // and its provincial capital is indexed under 长沙市. Respect both.
        if (plan.alternate) {
            const match = (row) => cityName(row.name) === cityName(plan.name);
            const city = (row) =>
                !row.feature_code ||
                /^PPL(C|A2?)$/.test(row.feature_code) ||
                cityName(row.admin2) === cityName(plan.name);
            if ((results.length || plan.province || plan.name.endsWith('市')) && !results.some((row) => match(row) && city(row))) {
                results = [...(await lookup(plan.alternate)), ...results];
            }
            if (results.some(match)) results = results.filter(match);
            results.sort((a, b) => Number(city(b)) - Number(city(a)));
        }
        let places = results.map(placeFor);
        if (plan.label) {
            const exact = places.filter((place) => cityName(place.name) === plan.label);
            if (exact.length) places = exact;
        }
        primary = [...new Map(places.map((place) => [place.id, place])).values()].slice(0, 8);
        if (plan.countryCode || !needsSuggestions(term, results[0])) return primary;
        const suggested = await relatedCities(term, get, placeFor, validPlace);
        const seen = new Set(suggested.map((p) => p.id));
        return [...suggested, ...primary.filter((p) => !seen.has(p.id))].slice(0, 8);
    }).catch((error) => {
        if (primary.length && error.name !== 'AbortError') return primary;
        throw error;
    });
}
