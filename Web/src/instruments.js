import { airBand, bearing, clamp, number, percent, valid } from './format.js';
import { drop, icon, sunrise, tabIcons, wind } from './icons.js';

const particles = icon(
    Array.from({ length: 5 }, (_, row) => {
        const n = 3 - Math.abs(2 - row);
        return Array.from(
            { length: n },
            (_, i) =>
                `<circle cx="${16 + 11 * (i - (n - 1) / 2)}" cy="${4 + 6 * row}" r="2.35" stroke="none" fill="currentColor"/>`
        ).join('');
    }).join('')
);
const eye = icon('<path d="M1.5 16Q16-4 30.5 16Q16 36 1.5 16Z"/><circle cx="16" cy="16" r="5"/>');
const gauge = icon(
    '<path d="M6 25a13 13 0 1 1 20 0H6M16 18l7-9M6 16h2m16 0h2M16 6v2"/><circle cx="16" cy="18" r="2.5"/>'
);
const rain = icon('<path d="M8 21a6 6 0 0 1-.5-12A8 8 0 0 1 23 11a5 5 0 0 1 1 10M10 22l-2 6m9-6-2 6m9-6-2 6"/>');
const thermometer = icon(
    '<path d="M13 19V6a3 3 0 0 1 6 0v13a6 6 0 1 1-6 0M16 23V13M23 7h3m-3 5h2"/><circle cx="16" cy="24" r="1.7" fill="currentColor"/>'
);
const heading = (symbol, title) => `<span class="tile-head">${symbol}${title}</span>`;
const value = (v) => `<span class="measure">${v}</span>`;
const note = (message) => `<span class="measure-note">${message}</span>`;
const scale = (kind, fraction) =>
    `<span class="color-scale ${kind}" aria-hidden="true"><i style="left:${clamp(fraction) * 100}%"></i></span>`;

function airCard({ d, airState, f, now }) {
    const a = d.airQuality;
    const has = valid(a?.europeanAQI);
    const expired = has && (airState === 'failed' || now - a.updatedAt > 7200);
    const headingText = expired ? '空气质量 · 上次数据 ' + f.time(a.updatedAt) : '空气质量';
    let content;
    if (has) {
        const n = a.europeanAQI;
        const fine = valid(a.pm25) ? `PM₂.₅ 浓度为 ${number(a.pm25, 1)} µg/m³` : '';
        const caption = fine || '欧洲空气质量指数';
        content = `<span class="aq-reading"><strong>${number(n)}</strong>${airBand(n).label}<small>欧洲 AQI</small></span>
            ${note(caption)}${scale('aq-scale', n > 100 ? 11 / 12 : n / 120)}`;
    } else {
        const loading = airState === 'loading';
        content =
            value(loading ? '正在更新' : airState === 'failed' ? '更新失败' : '暂无数据') +
            note(loading ? '欧洲 AQI' : '查看详情或重新加载');
    }
    return `<button class="glass air-link" data-go="air">${heading(particles, headingText)}${content}</button>`;
}

export function uvBand(uvi) {
    if (!valid(uvi)) return '暂无数据';
    const n = Math.round(uvi);
    return n <= 2 ? '低' : n <= 5 ? '中等' : n <= 7 ? '高' : n <= 10 ? '很高' : '极高';
}

function uvCard({ d, days }) {
    const n = d.current.uvIndex;
    const maximum = days[0]?.uvIndex;
    return `<button class="glass uv-link" data-go="conditions" data-key="uv">
        ${heading(tabIcons.home, '紫外线指数')}
        ${value(number(n))}
        <span class="measure-label">${uvBand(n)}</span>
        ${valid(n) ? scale('uv-scale', n / 12) : ''}
        ${note(valid(maximum) ? '今日最高 ' + number(maximum) : '')}
    </button>`;
}

// A schematic daylight curve between real crossings. The marker uses the
// fraction of the local day, so it also moves correctly on 23/25-hour days.
export function dayArc(day, end, now) {
    if (
        ![day?.date, day?.sunrise, day?.sunset, end, now].every(valid) ||
        !(day.date < day.sunrise && day.sunrise < day.sunset && day.sunset < end && now >= day.date && now < end)
    )
        return '';
    const { date, sunrise: rise, sunset: set } = day;
    const x = (t) => (200 * (t - date)) / (end - date);
    const y = (t) =>
        t < rise
            ? 34 + 25 * Math.cos(((Math.PI / 2) * (t - date)) / (rise - date))
            : t > set
              ? 34 + 25 * Math.sin(((Math.PI / 2) * (t - set)) / (end - set))
              : 34 - 26 * Math.sin((Math.PI * (t - rise)) / (set - rise));
    function path(a, b) {
        return Array.from({ length: 49 }, (_, i) => {
            const t = a + ((b - a) * i) / 48;
            return (i ? 'L' : 'M') + x(t).toFixed(2) + ' ' + y(t).toFixed(2);
        }).join('');
    }
    const bright = now >= rise && now <= set;
    return `<svg viewBox="0 0 200 66" class="sun-arc" aria-hidden="true" preserveAspectRatio="none" fill="none">
        <path d="${path(date, rise)}${path(set, end)}" stroke="#071e3e" opacity=".36" stroke-width="4"/>
        <path d="${path(rise, set)}" stroke="white" opacity=".49" stroke-width="4"/>
        <path d="M0 34H200" stroke="white" opacity=".5"/>
        <circle cx="${x(now)}" cy="${y(now)}" r="4.5" fill="${bright ? '#fff9e1' : '#dfebff'}"/>
    </svg>`;
}

function sunlight({ days, now, f }) {
    const today = days[0];
    const events = days
        .slice(0, 2)
        .flatMap((d) => [
            { stamp: d.sunrise, up: true },
            { stamp: d.sunset, up: false }
        ])
        .filter((e) => valid(e.stamp) && e.stamp > now)
        .sort((a, b) => a.stamp - b.stamp);
    let title = '日照',
        stamp = '—',
        caption = '今日无日出日落';
    const [a, b] = events;
    if (a) {
        const label = (e) => (f.short(e.stamp) !== f.short(now) ? '明日' : '') + (e.up ? '日出' : '日落');
        title = label(a);
        stamp = f.time(a.stamp);
        caption = b ? label(b) + ' ' + f.time(b.stamp) : '太阳轨迹';
    } else {
        const light = today?.daylightDuration;
        if (valid(light)) stamp = number(light / 3600, 1) + ' h';
        caption = light === 0 ? '极夜' : light >= 86399 ? '极昼' : '今日昼长';
    }
    return `<button class="glass sun-link" data-go="sky" data-key="daylight">
        ${heading(sunrise(a?.up), title)}${value(stamp)}
        ${dayArc(today, days[1]?.date, now)}
        ${note(caption)}
    </button>`;
}

const ticks = Array.from(
    { length: 72 },
    (_, i) =>
        `<path transform="rotate(${5 * i} 60 60)" d="M60 2v${i % 3 ? 4 : 8}" opacity="${i % 3 ? 0.38 : 0.76}"/>`
).join('');
const compass = (direction) => `<svg class="wind-dial" viewBox="0 0 120 120" aria-hidden="true">
    <g stroke="currentColor" stroke-width="1.2">${ticks}</g>
    <g fill="currentColor" font-size="11.5" font-weight="550" text-anchor="middle">
        <text x="60" y="24">北</text><text x="60" y="104">南</text>
        <text x="20" y="64">西</text><text x="100" y="64">东</text>
    </g>
    ${
        valid(direction)
            ? `<g transform="rotate(${direction} 60 60)" stroke="none" fill="#fff">
        <circle cx="60" cy="5" r="3.5" stroke="#285279" stroke-width="1.5"/>
        <path d="M59 6h2v5h-2ZM59 89h2v17l5-2-6 12-6-12 5 2Z"/></g>`
            : ''
    }
</svg>`;

function windCard({ d, f }) {
    const c = d.current;
    const label = valid(c.windDirection) ? bearing(c.windDirection) + '风' : '风向不详';
    return `<button class="glass wind-link" data-go="conditions" data-key="wind">
        ${heading(wind, '风')}
        <span class="wind-rose">${compass(c.windDirection)}<strong>${f.speed(c.windSpeed)}</strong><small>${f.speedUnit}</small></span>
        ${note(label + (valid(c.windGust) ? ' · 阵风 ' + f.velocity(c.windGust) : ''))}
    </button>`;
}

function withUnit(text) {
    const [n, unit] = text.split(' ');
    return value(unit ? `${n}<small>${unit}</small>` : n);
}

function measurement(symbol, title, key, display, caption, detail = '') {
    return `<button class="glass reading-card ${key}-link" data-go="conditions" data-key="${key}">
        ${heading(symbol, title)}${display}
        ${detail ? `<span class="measure-label">${detail}</span>` : ''}
        ${note(caption)}
    </button>`;
}

export function readings(ctx) {
    const {
        d: { current: c },
        f,
        days
    } = ctx;
    const today = days[0];
    const chance = today?.precipitationProbability;
    const delta =
        valid(c.temperature) && valid(c.feelsLike)
            ? Number(f.temp(c.feelsLike).replace('−', '-')) - Number(f.temp(c.temperature).replace('−', '-'))
            : null;
    const relative = !valid(delta)
        ? ''
        : delta === 0
          ? '与实际气温相同'
          : `比实际气温${delta < 0 ? '低' : '高'} ${Math.abs(delta)}°`;
    return (
        airCard(ctx) +
        uvCard(ctx) +
        sunlight(ctx) +
        windCard(ctx) +
        measurement(
            rain,
            '降水量',
            'precipitation',
            withUnit(f.precip(today?.precipitation)),
            valid(chance) ? '降水概率 ' + percent(chance) : '暂无预报',
            '今日预计'
        ) +
        measurement(thermometer, '体感温度', 'feels', value(f.degree(c.feelsLike)), relative) +
        measurement(drop, '湿度', 'humidity', value(percent(c.relativeHumidity)), '露点 ' + f.degree(c.dewPoint)) +
        measurement(
            eye,
            '能见度',
            'visibility',
            withUnit(f.distance(c.visibility)),
            valid(c.visibility)
                ? c.visibility < 1
                    ? '能见度很低'
                    : c.visibility < 5
                      ? '能见度较低'
                      : '水平能见度'
                : '暂无数据'
        ) +
        measurement(gauge, '气压', 'pressure', withUnit(f.pressure(c.pressure)), '海平面气压')
    );
}
