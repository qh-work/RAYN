// Display units only change at the edge. All calculations use the original data.
export const valid = Number.isFinite;
export const escape = (value) =>
    String(value ?? '').replace(
        /[&<>"']/g,
        (ch) =>
            ({
                '&': '&amp;',
                '<': '&lt;',
                '>': '&gt;',
                '"': '&quot;',
                "'": '&#39;'
            })[ch]
    );
export const clamp = (v, min = 0, max = 1) => Math.max(min, Math.min(max, v));
export const number = (value, precision = 0) =>
    valid(value) ? (+value.toFixed(precision) || 0).toFixed(precision).replace('-', '−') : '—';
export const percent = (value) => (valid(value) ? number(value) + '%' : '—');
export const degrees = (value) => (valid(value) ? number(value) + '°' : '—');
export const bearing = (direction) =>
    valid(direction)
        ? ['北', '东北', '东', '东南', '南', '西南', '西', '西北'][Math.round(((direction % 360) + 360) / 45) % 8]
        : '—';
export const duration = (seconds) => {
    if (!valid(seconds) || seconds < 0) return '—';
    const min = Math.round(seconds / 60);
    return Math.floor(min / 60) + ' 小时 ' + (min % 60) + ' 分';
};
export function airBand(value) {
    const i = clamp(Math.ceil(value / 20) - 1, 0, 5);
    return {
        label: ['优', '良', '中等', '较差', '很差', '极差'][i],
        color: ['#8cddbc', '#b9df95', '#ffd28f', '#ffb687', '#f6877e', '#cb9fe5'][i]
    };
}

// Formatters are expensive to construct on older phones. A view reuses
// the same instance for all samples on each axis.
export function makeFormat(zone, { fahrenheit = false, imperial = false, twelve = false } = {}) {
    const formatter = (spec, language = 'zh-CN') => {
        const instance = new Intl.DateTimeFormat(language, { timeZone: zone, ...spec });
        return (t) => (valid(t) ? instance.format(new Date(t * 1000)) : '—');
    };
    const clock = formatter(
        { hour: '2-digit', minute: '2-digit', hourCycle: twelve ? 'h12' : 'h23' },
        twelve ? 'en-US' : 'en-GB'
    );
    const time = (t) => {
        if (!valid(t)) return '—';
        const stamp = clock(t);
        if (!twelve) return stamp;
        return (stamp.endsWith('AM') ? '上午' : '下午') + stamp.slice(0, 5).replace(/^0/, '');
    };
    const hourLabel = (t) => {
        const stamp = time(t);
        if (!stamp.endsWith(':00')) return stamp;
        return (twelve ? stamp.slice(0, -3) : parseInt(stamp, 10)) + '时';
    };
    const compactTime = (t) => (twelve ? hourLabel(t).replace('时', '') : time(t));
    const month = formatter({ month: 'long', day: 'numeric' });
    const day = formatter({ weekday: 'long' });
    const weekday = formatter({ weekday: 'short' });
    const md = formatter({ month: 'numeric', day: 'numeric' }, 'en-US');
    const short = formatter({ year: 'numeric', month: 'numeric', day: 'numeric' }, 'en-CA');
    const date = (t) => month(t) + '　' + day(t);
    const temp = (v) => (valid(v) ? number(fahrenheit ? v * 1.8 + 32 : v) : '—');
    const degree = (v) => (valid(v) ? temp(v) + '°' : '—');
    const speed = (v) => (valid(v) ? number(imperial ? v * 0.621371 : v) : '—');
    const speedUnit = imperial ? 'mph' : 'km/h';
    const velocity = (v) => (valid(v) ? speed(v) + ' ' + speedUnit : '—');
    const distance = (v) => (valid(v) ? number(imperial ? v * 0.621371 : v, 1) + (imperial ? ' mi' : ' km') : '—');
    const height = (v) => (valid(v) ? number(imperial ? v * 3.28084 : v, 1) + (imperial ? ' ft' : ' m') : '—');
    const precip = (v) => {
        if (!valid(v)) return '—';
        const amount = imperial ? v / 25.4 : v;
        const precision = imperial ? 2 : 1;
        const display = number(amount, precision);
        const measurement = amount > 0 && Number(display) === 0 ? (imperial ? '＜0.01' : '＜0.1') : display;
        return measurement + (imperial ? ' in' : ' mm');
    };
    const pressure = (v) =>
        valid(v) ? number(imperial ? v * 0.02953 : v, imperial ? 2 : 0) + (imperial ? ' inHg' : ' hPa') : '—';
    return {
        time,
        compactTime,
        hourLabel,
        month,
        day,
        weekday,
        md,
        short,
        date,
        temp,
        degree,
        speed,
        speedUnit,
        velocity,
        distance,
        height,
        precip,
        pressure,
        unit: fahrenheit ? '°F' : '°C',
        zone,
        twelve
    };
}

// Local civil noon rather than a series of 86400-second increments. The
// offset on the target day can differ from the starting offset (DST).
export function noonSeries(epoch, zone, count = 14) {
    const fmt = new Intl.DateTimeFormat('en-GB', {
        timeZone: zone,
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
        hour: '2-digit',
        minute: '2-digit',
        second: '2-digit',
        hourCycle: 'h23'
    });
    const wall = (t) => {
        const p = Object.fromEntries(
            fmt.formatToParts(new Date(t * 1000)).map((part) => [part.type, +part.value])
        );
        return Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second) / 1000;
    };
    const first = Math.floor(wall(epoch) / 86400) * 86400 + 43200;
    return Array.from({ length: count }, (_, i) => {
        const civil = first + i * 86400;
        let utc = civil;
        for (let j = 0; j < 3; j++) utc += civil - wall(utc);
        return utc;
    });
}

export function scaled(values, span = 1, includeZero = false) {
    const validValues = values.filter(valid);
    if (includeZero || !validValues.length) validValues.push(0);
    const min = Math.min(...validValues),
        max = Math.max(...validValues);
    const range = Math.max(span, max - min);
    const floor = includeZero ? Math.min(min, 0) : (min + max - range) / 2;
    return (value) => clamp((value - floor) / range);
}

export function outlook(data, now) {
    const f = makeFormat(data.timezoneIdentifier);
    const today = f.short(now);
    const index = data.daily.findIndex((d) => f.short(d.date) === today);
    const days = index < 0 ? [] : data.daily.slice(index);
    const hours = data.hourly.filter((h) => h.time > now - 3600).slice(0, 24);
    const rise = days[0]?.sunrise,
        set = days[0]?.sunset;
    const daylight = valid(rise) && valid(set) && set > rise ? now >= rise && now < set : data.current.isDay;
    return { days, hours, daylight };
}

// During a DST fold there can be two visually identical hours on the same
// day. Add the offset to their spoken labels only, leaving the axis compact.
export function spokenTimes(entries, f) {
    const seen = new Map(),
        repeated = new Set();
    const keys = entries.map(({ time }) => {
        const key = f.short(time) + ' ' + f.time(time);
        if (seen.has(key) && seen.get(key) !== time) repeated.add(key);
        seen.set(key, time);
        return key;
    });
    let offset;
    return entries.map(({ time }, i) => {
        const label = f.time(time);
        if (!repeated.has(keys[i])) return label;
        offset ??= new Intl.DateTimeFormat('en-US', { timeZone: f.zone, timeZoneName: 'shortOffset' });
        const part = offset.formatToParts(time * 1000).find((p) => p.type === 'timeZoneName');
        return part ? label + ' ' + part.value : label;
    });
}
