import { bearing, clamp, number, percent, spokenTimes, valid } from './format.js';
import { cond, down, wx } from './icons.js';
import { uvBand } from './instruments.js';

const hour = 3600;
const station = (value, factor) => (valid(value) ? value * factor : null);
const unitTemp = (value, f) => (!valid(value) ? null : f.unit === '°F' ? value * 1.8 + 32 : value);
const unitLength = (value, f) => station(value, f.speedUnit === 'mph' ? 0.621371 : 1);
const unitPressure = (value, f) => station(value, f.speedUnit === 'mph' ? 0.02953 : 1);

// The plotted values and ticks share the display unit. The original readings
// remain unchanged, including the difference between a missing value and 0.
export const fields = {
    temperature: {
        label: '气温',
        unit: (f) => f.unit,
        field: 'temperature',
        project: unitTemp,
        tint: '#ffdc87',
        format: (p, f) => f.degree(p.temperature),
        note: (p, f) => '体感 ' + f.degree(p.apparentTemperature)
    },
    feels: {
        label: '体感温度',
        unit: (f) => f.unit,
        field: 'apparentTemperature',
        project: unitTemp,
        tint: '#ffc796',
        format: (p, f) => f.degree(p.apparentTemperature),
        note: (p, f) => '气温 ' + f.degree(p.temperature)
    },
    precipitation: {
        label: '降水概率',
        unit: () => '%',
        field: 'precipitationProbability',
        tint: '#85d7ff',
        probability: true,
        bars: true,
        format: (p) => percent(p.precipitationProbability),
        note: (p, f) => '降水量 ' + f.precip(p.precipitation)
    },
    wind: {
        label: '风速',
        unit: (f) => f.speedUnit,
        field: 'windSpeed',
        project: unitLength,
        tint: '#87e3ce',
        floor: 0,
        format: (p, f) => f.velocity(p.windSpeed),
        note: (p, f) =>
            [
                p.windSpeed > 0 && valid(p.windDirection) ? bearing(p.windDirection) + '风' : '',
                valid(p.windGust) ? '阵风 ' + f.velocity(p.windGust) : ''
            ]
                .filter(Boolean)
                .join(' · ')
    },
    uv: {
        label: '紫外线指数',
        unit: () => 'UVI',
        field: 'uvIndex',
        tint: '#ffcd77',
        floor: 0,
        format: (p) => number(p.uvIndex, 1),
        note: (p) => uvBand(p.uvIndex)
    },
    humidity: {
        label: '相对湿度',
        unit: () => '%',
        field: 'relativeHumidity',
        tint: '#88dcfa',
        probability: true,
        format: (p) => percent(p.relativeHumidity),
        note: (p, f) => (valid(p.dewPoint) ? '露点 ' + f.degree(p.dewPoint) : '')
    },
    visibility: {
        label: '能见度',
        unit: (f) => (f.speedUnit === 'mph' ? 'mi' : 'km'),
        field: 'visibility',
        project: unitLength,
        tint: '#addeff',
        floor: 0,
        format: (p, f) => f.distance(p.visibility),
        note: (p) => (p.visibility < 1 ? '能见度很低' : p.visibility < 5 ? '能见度较低' : '水平能见度')
    },
    pressure: {
        label: '气压',
        unit: (f) => (f.speedUnit === 'mph' ? 'inHg' : 'hPa'),
        field: 'pressure',
        project: unitPressure,
        tint: '#afcaff',
        format: (p, f) => f.pressure(p.pressure),
        note: () => '海平面气压'
    }
};

// Find the end of the last day without assuming 24 hours. A grid aligned
// to the nearest UTC hour can start partway into a local hour.
function nextMidnight(start, f) {
    const day = f.short(start);
    let a = start,
        b = start + 36 * hour;
    while (b - a > 1) {
        const mid = Math.floor((a + b) / 2);
        if (f.short(mid) === day) a = mid;
        else b = mid;
    }
    return b;
}
export function dayGrid(day, end, f) {
    const rows = day.hours ?? [];
    if (!rows.length || !valid(day.date) || !valid(rows[0]?.time)) return [];
    const start = day.date;
    const until = valid(end) ? end : nextMidnight(start, f);
    if (!(until > start) || until - start > 27 * hour) return [];
    const offset = (((rows[0].time - start) % hour) + hour) % hour;
    const lookup = new Map(rows.map((p) => [p.time, p]));
    const points = [];
    for (let time = start + offset; time < until; time += hour) {
        points.push({ time, reading: lookup.get(time) ?? null });
    }
    const names = spokenTimes(points, f);
    return points.map((p, i) => ({ ...p, name: names[i] }));
}

function minutesIn(zone) {
    const formatter = new Intl.DateTimeFormat('en-GB', {
        timeZone: zone,
        hour: '2-digit',
        minute: '2-digit',
        hourCycle: 'h23'
    });
    return (seconds) => {
        const [h, m] = formatter.format(seconds * 1000).split(':');
        return Number(h) * 60 + Number(m);
    };
}

// A day change preserves the selected wall-clock time. The timestamp wins
// when two occurrences of an hour share the same label on a fall-back day.
export function pickTime(points, instant, now, f) {
    if (!points.length) return -1;
    const near = valid(instant) ? instant : now;
    if (valid(near) && f.short(near) === f.short(points[0].time)) {
        let i = points.findIndex((p) => p.time > near);
        return i < 0 ? points.length - 1 : Math.max(0, i - 1);
    }
    const minute = minutesIn(f.zone);
    const target = valid(instant) ? minute(instant) : 720;
    let best = 0,
        distance = Infinity;
    points.forEach(({ time }, i) => {
        const diff = Math.abs(minute(time) - target);
        if (diff < distance) {
            best = i;
            distance = diff;
        }
    });
    return best;
}

function bounds(values, field, unit) {
    if (field.probability) return { lo: 0, step: 25 };
    const min = field.floor ?? Math.min(...values);
    const max = Math.max(...values);
    const raw = Math.max(unit === 'inHg' ? 0.02 : 1, (max - min) / 4);
    const order = 10 ** Math.floor(Math.log10(raw));
    let step = Math.ceil(raw / order) * order;
    let lo = field.floor ?? Math.floor(min / step) * step;
    while (lo + 4 * step + 1e-9 < max) {
        step += order;
        lo = field.floor ?? Math.floor(min / step) * step;
    }
    if (max === min && field.floor == null) lo -= 2 * step;
    return { lo, step };
}

export function projection(ctx, key) {
    const { days, index, f, now, dayInstant } = ctx;
    const day = days[index];
    if (!day) return null;
    const grid = dayGrid(day, days[index + 1]?.date, f);
    if (!grid.length) return null;
    const field = Object.hasOwn(fields, key) ? fields[key] : fields.temperature;
    const unit = field.unit(f);
    const values = grid.map(({ reading }) => {
        const raw = reading?.[field.field];
        if (!valid(raw)) return null;
        return field.project ? field.project(raw, f) : raw;
    });
    const finite = values.filter(valid);
    const { lo, step } = bounds(finite.length ? finite : [0], field, unit);
    const ticks = Array.from({ length: 5 }, (_, i) => number(lo + step * i, unit === 'inHg' ? 2 : 0));
    const points = grid.map((p, i) => ({
        ...p,
        value: values[i],
        x: ((i + 0.5) * 100) / grid.length,
        y: valid(values[i]) ? clamp(1 - (values[i] - lo) / (4 * step)) * 100 : null
    }));
    const cursor = pickTime(points, dayInstant, now, f);
    return {
        points,
        field,
        unit,
        ticks,
        cursor,
        key,
        complete: finite.length === grid.length,
        empty: finite.length === 0
    };
}

export function traces(points) {
    const segments = [];
    let segment = [];
    for (const p of points) {
        if (valid(p.y)) {
            segment.push(p);
            continue;
        }
        if (segment.length) segments.push(segment);
        segment = [];
    }
    if (segment.length) segments.push(segment);
    return segments;
}
function paths({ points, field }) {
    if (field.bars) {
        const width = 56 / points.length;
        return points
            .filter((p) => valid(p.y) && p.y < 100)
            .map(
                (p) => `<rect x="${p.x - width / 2}" y="${p.y}" width="${width}" height="${100 - p.y}" rx=".39"/>`
            )
            .join('');
    }
    return traces(points)
        .map((segment) => {
            const path = 'M' + segment.map((p) => p.x.toFixed(3) + ',' + p.y.toFixed(3)).join('L');
            return `<path d="${path}V100H${segment[0].x}Z" fill="url(#trace-fill)"/>
        <path d="${path}" class="trace-line" fill="none" stroke="currentColor" vector-effect="non-scaling-stroke"/>`;
        })
        .join('');
}
function readout({ field, points }, i, f) {
    const { reading: h, value, name } = points[i];
    const available = valid(value);
    const valueText = available ? field.format(h, f) : '—';
    const summary = available ? field.note(h, f) : '该时段暂无读数';
    const weather = h ? cond(h.weatherCode, h.isDay, h.visibility) : '';
    const accessible = [name, field.label, valueText, weather, summary].filter(Boolean).join('，');
    const markup = `<div class="probe-value">${valueText}</div>
        <div class="probe-caption">${h ? wx(h.weatherCode, h.isDay, h.visibility) : ''}
        <div><strong>${name}${weather ? '　' + weather : ''}</strong><small>${summary}</small></div></div>`;
    return { markup, accessible };
}

function extrema(chart, f) {
    const { points, field, empty, complete } = chart;
    if (empty) return '该日期暂无' + field.label + '预报';
    const data = points.filter((p) => valid(p.y));
    const min = data.reduce((p, q) => (p.value <= q.value ? p : q));
    const max = data.reduce((p, q) => (p.value >= q.value ? p : q));
    const text = (p) => `<b>${field.format(p.reading, f)}</b> <time>${p.name}</time>`;
    if (!complete) return '缺失时段留空';
    if (min.value === max.value) return '全天 ' + field.format(min.reading, f);
    return `<span>最低 ${text(min)}</span><span>最高 ${text(max)}</span>`;
}

export function dayChart(ctx) {
    const chart = ctx.dayChart ?? projection(ctx, ctx.dayMetric);
    if (!chart) return '';
    const { points, field, unit, ticks, cursor } = chart;
    const { f, dayMetric } = ctx;
    const selected = points[cursor];
    const { markup, accessible } = readout(chart, cursor, f);
    const options = Object.entries(fields)
        .map(
            ([key, { label }]) => `<option value="${key}" ${key === dayMetric ? 'selected' : ''}>${label}</option>`
        )
        .join('');
    const dot = (p) => `<i style="left:${p.x}%;top:${p.y}%"></i>`;
    const labels = points
        .map((p, i) =>
            i % 6 === 0 && i < points.length - 2
                ? `<span class="plot-clock" style="left:${p.x}%">${f.compactTime(p.time)}</span>`
                : ''
        )
        .join('');
    const grid = ticks
        .map((tick, i) => `<div class="probe-rule" style="top:${100 - i * 25}%"><span>${tick}</span></div>`)
        .join('');
    const icons = points
        .map((p, i) =>
            i % 3 === 0 && p.reading
                ? `<span style="left:${p.x}%">${wx(p.reading.weatherCode, p.reading.isDay, p.reading.visibility)}</span>`
                : ''
        )
        .join('');
    return `<section class="timeline" style="--accent:${field.tint};--steps:${points.length}">
        <div class="timeline-head">
            <div class="live-probe">${markup}</div>
            <label class="metric-select">${field.label} ${down}
                <select aria-label="预报项目" data-go="chart-field">${options}</select>
            </label>
        </div>
        <div class="plot-area">
            <div class="time-symbols" aria-hidden="true">${icons}</div>
            <span class="plot-unit">${unit}</span>
            <div class="plot-drawing" aria-hidden="true">
                ${grid}
                <svg viewBox="0 0 100 100" preserveAspectRatio="none" fill="currentColor">
                    <defs><linearGradient id="trace-fill" x1="0" y1="0" x2="0" y2="1">
                        <stop stop-color="currentColor" stop-opacity=".24"/><stop offset="1" stop-color="currentColor" stop-opacity=".018"/>
                    </linearGradient></defs>
                    ${paths(chart)}
                </svg>
                <div class="plot-dots">${
                    field.bars
                        ? ''
                        : points
                              .filter((p) => valid(p.y))
                              .map(dot)
                              .join('')
                }</div>
                <div class="plot-ruler" style="left:${selected.x}%">
                    <i style="top:${selected.y ?? 0}%" ${selected.y === null ? 'hidden' : ''}></i>
                </div>
                ${labels}
            </div>
            <input type="range" class="probe-input" data-go="day-hour" min="0" max="${points.length - 1}" value="${cursor}"
                aria-label="${field.label}逐小时预报" aria-valuetext="${accessible}">
        </div>
        <div class="extrema">${extrema(chart, f)}</div>
    </section>`;
}

// Preserve the range control during a drag. The readout and ruler move,
// while the original chart, native keyboard controls and focus stay put.
export function moveProbe(root, chart, index, f) {
    const input = root.querySelector('.probe-input');
    const p = chart?.points[index];
    if (!input || !p) return;
    const { markup, accessible } = readout(chart, index, f);
    const ruler = root.querySelector('.plot-ruler');
    ruler.style.left = p.x + '%';
    ruler.firstElementChild.hidden = p.y === null;
    ruler.firstElementChild.style.top = (p.y ?? 0) + '%';
    root.querySelector('.live-probe').innerHTML = markup;
    input.value = index;
    input.setAttribute('aria-valuetext', accessible);
    return p.time;
}
