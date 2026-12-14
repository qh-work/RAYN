import { moonAt, solarAt, goldenHours } from './ephemeris.js';
import { bearing, clamp, degrees, duration, noonSeries, number, percent, scaled, valid } from './format.js';
import { chevron, icon, sunrise } from './icons.js';

const PI = Math.PI;
const wave = icon('<path d="M2 9q3-4 7 0t7 0 7 0 7 0M2 16q3-4 7 0t7 0 7 0 7 0M2 23q3-4 7 0t7 0 7 0 7 0"/>');
const ticks = Array.from(
    { length: 41 },
    (_, i) =>
        `<path opacity="${i % 5 === 0 ? 0.72 : 0.32}" d="M${36 + (638 * i) / 40} 237v${i % 5 === 0 ? 13 : 6}"/>`
).join('');
const arc = Array.from(
    { length: 161 },
    (_, i) =>
        `${i ? 'L' : 'M'}${(36 + (638 * i) / 160).toFixed(2)} ${(237 - 181 * Math.sin((PI * i) / 160)).toFixed(2)}`
).join(' ');
const event = (label, text, symbol = '') => `<span class="row">${symbol}<b>${label}</b>${text}</span>`;
const stat = (label, value) => `<span class="stat"><small>${label}</small><strong>${value}</strong></span>`;
const title = (text) => `<span class="sky-title">${text}${chevron}</span>`;
const pair = (a, b, f) => (valid(a) && valid(b) && b > a ? f.time(a) + ' – ' + f.time(b) : '—');

export function solarDial({ days, now, f }) {
    const { sunrise: rise, sunset: set, daylightDuration: light } = days[0] ?? {};
    const length = duration(valid(light) ? light : set > rise && valid(rise) ? set - rise : null);
    // At high latitudes an event can be missing or belong to another day.
    if (!valid(rise) || !valid(set) || set <= rise) {
        const text = light === 0 ? '极夜' : light >= 86399 ? '极昼' : '今日昼长';
        return `<span class="no-crossing">${text} <strong>${length}</strong></span>
          <span class="dialbar">${event('日出', f.time(rise), sunrise(true))}${event('日落', f.time(set), sunrise(false))}</span>`;
    }
    const p = clamp((now - rise) / (set - rise)),
        x = 36 + 638 * p,
        y = 237 - 181 * Math.sin(PI * p);
    const dot =
        now >= rise && now <= set
            ? `<path d="M${x} ${y}V237" stroke="#fff5d6" stroke-opacity=".6" stroke-width="1.4" stroke-dasharray="3 5"/>
        <circle cx="${x}" cy="${y}" r="84" fill="url(#glow)"/><circle cx="${x}" cy="${y}" r="16" fill="#fff6d9"/>`
            : '';
    return `<svg class="path" aria-hidden="true" viewBox="0 0 710 265">
        <defs>
            <linearGradient id="haze" x1="0" x2="0" y1="0" y2="1"><stop stop-color="#ffcf94" stop-opacity=".20"/><stop offset="1" stop-color="#ffcf94" stop-opacity="0"/></linearGradient>
            <clipPath id="elapsed"><rect width="${x}" height="250"/></clipPath>
            <radialGradient id="glow"><stop stop-color="#fff4bc" stop-opacity=".95"/><stop offset=".24" stop-color="#ffe0a6" stop-opacity=".28"/><stop offset="1" stop-color="#ffd289" stop-opacity="0"/></radialGradient>
        </defs>
        <path d="${arc}" fill="none" stroke="#fff" stroke-opacity=".56" stroke-width="2.4" stroke-dasharray="4 8" stroke-linecap="round"/>
        <path d="${arc} Z" fill="url(#haze)" clip-path="url(#elapsed)"/>
        <path d="${arc}" fill="none" stroke="#ffe3a9" stroke-width="3" clip-path="url(#elapsed)"/>
        <path d="M5 237H705" fill="none" stroke="#fff" stroke-opacity=".5" stroke-width="1.4"/>
        <g stroke="#fff" stroke-width="1.8">${ticks}</g>
        <circle cx="36" cy="237" r="4.5" fill="#ffe3a9"/><circle cx="674" cy="237" r="4.5" fill="#e7eaec"/>${dot}
    </svg>
    <span class="dialbar">${event('日出', f.time(rise), sunrise(true))}
        <span class="row">昼长 ${length} ${chevron}</span>${event('日落', f.time(set), sunrise(false))}
    </span>`;
}

// Orthographic projection of the unlit hemisphere. Each edge is an ellipse
// with horizontal radius proportional to the unlit portion of the disk.
function shadow(c, alpha) {
    const d = Math.abs(c) < 0.0001 ? 'L0 100' : `A${Math.abs(c * 100)} 100 0 0 ${c > 0 ? 1 : 0} 0 100`;
    return `<path d="M0 100 A100 100 0 0 1 0 -100 ${d}Z" opacity="${alpha}"/>`;
}

export function moonDisk(m, tickRing = true) {
    const c = 1 - 2 * m.illumination,
        theta = Math.asin(c);
    const shade = Array.from({ length: 13 }, (_, i) => {
        const t = (i + 1) / 13;
        return shadow(Math.sin(Math.min(PI / 2, theta + 0.5 * t * t)), 0.078 * (1 - 0.88 * t) * Math.cos(theta));
    }).join('');
    const marks = tickRing
        ? `<svg class="moon-ring" viewBox="-125 -125 250 250" fill="none" aria-hidden="true">
        <circle r="115" stroke="#fff" stroke-opacity=".18" stroke-width="1"/>
        <circle r="115" stroke="#ffdfac" stroke-opacity=".82" stroke-width="1.6" stroke-linecap="round"
            stroke-dasharray="${2 * PI * 115 * m.fraction} 725" transform="rotate(-90)"/>
        ${Array.from(
            { length: 32 },
            (_, i) => `<path d="M0 -115v-${i % 8 === 0 ? 7 : 3.5}" transform="rotate(${11.25 * i})" stroke="white"
            stroke-width="1.5" opacity="${i % 8 === 0 ? 0.84 : 0.32}"/>`
        ).join('')}
        <circle cy="-115" r="4.4" transform="rotate(${360 * m.fraction})" fill="#ffde9f"/>
    </svg>`
        : '';
    return `<span class="moon-disk${tickRing ? ' large' : ''}" aria-hidden="true">
        <span class="moon-face"><svg viewBox="-100 -100 200 200" fill="#0a1729">
            <g transform="rotate(${(m.angle * 180) / PI})">${shadow(c, 0.8)}${shade}</g></svg></span>${marks}</span>`;
}

export function lunarDial({ days, now, f }) {
    const m = moonAt(now),
        today = days[0] ?? {};
    return `<span class="phase-hero">${moonDisk(m)}
        <span class="phase-text">${m.title}<small>亮面占比 ${percent(m.illumination * 100)} ${chevron}</small></span></span>
        <span class="dialbar lunar-bar">${event('月出', f.time(today.moonrise))}
            <span class="row">月龄 ${number(m.age, 1)} 天</span>${event('月落', f.time(today.moonset))}</span>`;
}

export function sky(ctx) {
    const { d, now, f, marineState } = ctx;
    const sun = solarAt(now, d.location),
        m = moonAt(now),
        sea = d.marine;
    let marine = '';
    if (sea) {
        const stamp = valid(sea.updatedAt)
            ? (f.short(sea.updatedAt) === f.short(now) ? '' : f.md(sea.updatedAt) + ' ') + f.time(sea.updatedAt)
            : '';
        const label = marineState === 'failed' ? '上次海况 ' + stamp : '近海状况';
        marine = `<button class="sea-link" data-go="marine">${wave}<span>${label}</span>
             <span>浪高 ${f.height(sea.waveHeight)}</span><span>海温 ${f.degree(sea.seaSurfaceTemperature)}</span>${chevron}</button>`;
    } else if (marineState === 'failed') {
        marine = `<button class="sea-link" data-go="retry-marine">${wave} 海况暂时不可用 · 重试 ${chevron}</button>`;
    }
    return `<div class="sky-summary">
        <div class="sky-pair">
            <button class="sky-column" data-go="sun">${title('太阳')}
                <span class="dial">${solarDial(ctx)}</span>
                <span class="sky-footer">${stat('太阳高度角', number(sun.altitude, 1) + '°')}${stat('方位角', degrees(sun.azimuth) + ' ' + bearing(sun.azimuth))}</span>
            </button>
            <button class="sky-column" data-go="moon">${title('月相')}
                <span class="dial">${lunarDial(ctx)}</span>
                <span class="sky-footer">${stat('下一月相', m.nextTitle)}${stat('预计时间', f.month(m.next) + ' ' + f.time(m.next))}</span>
            </button>
        </div>${marine}</div>`;
}

export function solarDetail(ctx) {
    const { d, days, f, now } = ctx;
    const start = days[0]?.date,
        end = days[1]?.date;
    const [a, b, c, e] = goldenHours(start, end, d.location);
    const sun = solarAt(now, d.location);
    const values = days.map((x) => x.daylightDuration);
    const trend = days
        .map((day, i) => {
            const v = values[i];
            return `<div class="sun-row">
            <span>${f.md(day.date)}</span><span>${f.time(day.sunrise)}</span>
            <span class="sun-progress">${valid(v) ? `<i style="width:${100 * clamp(v / 86400)}%"></i>` : ''}</span>
            <span>${f.time(day.sunset)}</span><strong>${duration(v)}</strong></div>`;
        })
        .join('');
    return `<section class="astro-detail"><div class="sun-info"><span class="dial">${solarDial(ctx)}</span>
        <div class="two-stats">${stat('高度角', number(sun.altitude, 1) + '°')}${stat('方位角', degrees(sun.azimuth) + ' ' + bearing(sun.azimuth))}
        ${stat('清晨黄金时刻', pair(a, b, f))}${stat('傍晚黄金时刻', pair(c, e, f))}</div>
        <p>黄金时刻按太阳高度角在 −4° 至 6° 之间估算。云量和地形也会影响实际光线。</p></div>
        <div class="sun-trend"><div class="sun-row heading"><span>日期</span><span>日出</span><span>昼长变化</span><span>日落</span><span>昼长</span></div>${trend}</div>
    </section>`;
}

export function lunarDetail({ now, d, days, f, index }) {
    const instants = noonSeries(now, d.timezoneIdentifier);
    const i = clamp(index, 0, 13),
        selected = i === 0 ? now : instants[i];
    const m = moonAt(selected),
        day = days[i];
    const dates = instants
        .map((t, j) => {
            const phase = moonAt(j === 0 ? now : t);
            return `<button class="phase-date" data-go="phase-date" data-index="${j}" aria-pressed="${i === j}"
            aria-label="${f.month(t)} ${phase.title}，亮面占比 ${percent(100 * phase.illumination)}">
            <span>${j ? f.md(t) : '今天'}</span>${moonDisk(phase, false)}
            <small>${percent(phase.illumination * 100)}</small></button>`;
        })
        .join('');
    return `<section class="astro-detail lunar-detail">
        <div class="lunar-focus"><div class="moon-summary">${moonDisk(m)}
          <div><p>${f.month(selected)} · ${i === 0 ? '此刻' : '当地正午'}</p><h2>${m.title}</h2>
          <p>亮面占比 ${percent(100 * m.illumination)}　月龄 ${number(m.age, 1)} 天</p></div></div>
          <div class="two-stats">${stat('月出', f.time(day?.moonrise))}${stat('月落', f.time(day?.moonset))}
          ${stat('下一月相', m.nextTitle)}${stat('预计时间', f.month(m.next) + ' ' + f.time(m.next))}</div>
        </div><div class="lunar-fortnight"><h2>未来两周</h2><div class="lunar-grid">${dates}</div>
            <p>月面以天球北方朝上显示。横线表示当天没有该事件或预报尚未覆盖。</p></div>
    </section>`;
}

export function marineDetail({ d, f, index = 0, marineState }) {
    const sea = d.marine;
    // The provider includes a past hour as a fallback. Start on the same
    // observation as the summary, which may fall between whole hours.
    const hourly = sea?.hourly || [];
    const points =
        valid(sea?.updatedAt) && valid(sea.waveHeight)
            ? [{ ...sea, time: sea.updatedAt }, ...hourly.filter((p) => p.time > sea.updatedAt)].slice(0, 24)
            : hourly.slice(0, 24);
    if (!points.length) {
        if (marineState === 'idle' || marineState === 'loading')
            return '<section class="empty" role="status"><h1>正在获取海况</h1><div class="loading-bar"></div></section>';
        const failed = marineState === 'failed';
        return `<section class="empty" role="status"><h1>${failed ? '海况暂时无法更新' : '附近暂无海况数据'}</h1>
            <div class="row"><button class="action primary" data-go="${failed ? 'retry-marine' : 'sky'}">${failed ? '重试' : '返回天文'}</button>
            <button class="action" data-go="city">切换城市</button></div></section>`;
    }
    const i = clamp(index, 0, points.length - 1),
        point = points[i];
    const scale = scaled(
        points.map((p) => p.waveHeight),
        0.3,
        true
    );
    const bars = points
        .map(
            (p, j) => `<button class="wave-mark" data-go="wave-hour" data-index="${j}" aria-pressed="${i === j}"
        aria-label="${f.time(p.time)}，浪高 ${f.height(p.waveHeight)}"><i style="height:${valid(p.waveHeight) ? 100 * scale(p.waveHeight) : 0}%"></i>
        <small>${j % 2 === 0 ? f.compactTime(p.time) : ''}</small></button>`
        )
        .join('');
    return `<section class="marine">
        <div class="marine-hero"><div><p>${f.month(point.time)}　${f.time(point.time)} · 浪高</p>
        <h2>${wave} ${f.height(point.waveHeight)}</h2></div>
        <div class="sea-stats">${stat('波向', degrees(point.waveDirection))}${stat('周期', valid(point.wavePeriod) ? number(point.wavePeriod, 1) + ' s' : '—')}
        ${stat('海温', f.degree(point.seaSurfaceTemperature))}${stat('风浪', f.height(point.windWaveHeight))}
        ${stat('涌浪', f.height(point.swellWaveHeight))}${stat('海流', f.velocity(point.oceanCurrentVelocity))}</div></div>
        ${points.length > 1 ? `<div class="wave-scroll"><div class="wave-chart">${bars}</div></div>` : ''}
        <p>数据来自附近海域的模型网格，仅供了解海况。航行请查阅当地官方海事预报。</p>
    </section>`;
}
