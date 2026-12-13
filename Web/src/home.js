import { airBand, bearing, clamp, escape, number, percent, scaled, spokenTimes, valid } from './format.js';
import { chevron, cond, drop, icon, sunrise, tabIcons, wind, wx } from './icons.js';

const warning = icon('<path d="m16 3 14 25H2L16 3Z"/><path d="M16 12v7m0 4v.2" stroke-width="3"/>');
const particles = icon(
    Array.from({ length: 5 }, (_, row) => {
        const count = 3 - Math.abs(2 - row);
        return Array.from(
            { length: count },
            (_, i) =>
                `<circle cx="${16 + 11 * (i - (count - 1) / 2)}" cy="${4 + 6 * row}" r="2.35" stroke="none" fill="currentColor"/>`
        ).join('');
    }).join('')
);

const tints = [
    [-20, 0xb2a2ff],
    [-5, 0x7db5ff],
    [3, 0x70d6ff],
    [9, 0x65e2ce],
    [16, 0xd5ec8f],
    [22, 0xffdb71],
    [30, 0xffa465],
    [39, 0xff736e]
];
// Celsius anchors mirror the television. Units never change the shape or tint.
export function temperatureTint(celsius) {
    if (!valid(celsius)) return '#ffffff';
    for (let i = 1; i < tints.length; i++) {
        const [a, from] = tints[i - 1],
            [b, to] = tints[i];
        if (celsius > b) continue;
        const mix = clamp((celsius - a) / (b - a));
        return (
            '#' +
            [16, 8, 0]
                .map((shift) => {
                    const x = (from >> shift) & 255,
                        y = (to >> shift) & 255;
                    return Math.round(x + (y - x) * mix)
                        .toString(16)
                        .padStart(2, '0');
                })
                .join('')
        );
    }
    return '#ff736e';
}
export function rangeBar(day, scale, temperature) {
    const { low, high } = day;
    const a = scale(low) * 100,
        b = scale(high) * 100;
    const marker = valid(temperature) ? `<b style="left:${scale(clamp(temperature, low, high)) * 100}%"></b>` : '';
    const bar = `left:${a}%;width:${b - a}%;background:linear-gradient(90deg,${temperatureTint(low)},${temperatureTint(high)})`;
    return `<span aria-hidden="true" class="temperature-range"><i style="${bar}"></i>${marker}</span>`;
}

const hourlyTitle = '逐小时预报';
// Require a full six-point run. One dry reading between showers or one code
// change between two clear hours is too little evidence for a headline.
export function trend(current, forecast, now, f) {
    const hours = forecast.slice(0, 6);
    if (
        hours.length !== 6 ||
        hours[0].time <= now ||
        hours[0].time - now > 3600 ||
        hours.some((h, i) => i && h.time - hours[i - 1].time !== 3600)
    )
        return hourlyTitle;
    const dry = (h) =>
        h.weatherCode < 50 && h.precipitation === 0 && h.snowfall === 0 && h.precipitationProbability < 30;
    if (current.weatherCode >= 50 || current.precipitation > 0 || current.snowfall > 0) {
        const index = hours.findIndex((_, i) => i < hours.length - 1 && hours.slice(i).every(dry));
        if (index >= 0) return `预计 ${f.time(hours[index].time)} 前后降水减弱。`;
        if (
            hours.every(
                (h) =>
                    h.precipitationProbability >= 50 &&
                    (h.weatherCode >= 50 || h.precipitation > 0 || h.snowfall > 0)
            )
        ) {
            if (hours.every((h) => [51, 53, 55].includes(h.weatherCode))) return '预计未来 6 小时仍有毛毛雨。';
            if (hours.every((h) => [71, 73, 75, 77, 85, 86].includes(h.weatherCode)))
                return '预计未来 6 小时仍有雪。';
            return '预计未来 6 小时仍有降水。';
        }
        return hourlyTitle;
    }
    const wet = hours.find((h) => h.precipitationProbability >= 60);
    if (wet) return `${f.time(wet.time)} 降水概率为 ${percent(wet.precipitationProbability)}。`;
    if (
        !hours.every(dry) ||
        (valid(current.visibility) && current.visibility < 5) ||
        hours.some((h) => valid(h.visibility) && h.visibility < 5)
    )
        return hourlyTitle;
    const clear = (h) => h.weatherCode <= 1,
        cloudy = (h) => h.weatherCode === 2 || h.weatherCode === 3;
    for (let i = 0; i < hours.length - 1; i++) {
        const h = hours[i],
            next = hours[i + 1];
        if (clear(current) && cloudy(h) && cloudy(next)) return `预计 ${f.time(h.time)} 前后云量增多。`;
        if (cloudy(current) && clear(h) && clear(next)) return `预计 ${f.time(h.time)} 前后转晴。`;
    }
    if (clear(current) && hours.every(clear)) return '未来 6 小时大致晴朗。';
    if (current.weatherCode === 3 && hours.every((h) => h.weatherCode === 3)) return '未来 6 小时以阴天为主。';
    return hourlyTitle;
}

export function homeSlots({ hours, days, d, now }) {
    const events = days
        .slice(0, 2)
        .flatMap((day, index) => [
            { time: day.sunrise, rise: true, day: index },
            { time: day.sunset, rise: false, day: index }
        ])
        .filter((e) => valid(e.time) && e.time > now && e.time <= hours.at(-1)?.time);
    const future = hours
        .map((reading, index) => ({ time: reading.time, index, reading }))
        .filter((h) => h.time > now);
    return [
        { time: now, index: 0, reading: d.current },
        ...[...future, ...events].sort((a, b) => a.time - b.time)
    ];
}

function hourStrip(ctx) {
    const { d, now, hours, alertState, f } = ctx;
    const alert = d.alerts?.find((a) => a.endDate > now && a.startDate <= now);
    const alertLink = !!alert || alertState === 'failed';
    const c = d.current;
    const danger = [95, 96, 99].includes(c.weatherCode)
        ? '有雷暴，留意天气变化。'
        : [56, 57, 66, 67].includes(c.weatherCode)
          ? '有冻雨，路面可能结冰。'
          : valid(c.visibility) && c.visibility < 1
            ? '能见度低于 ' + f.distance(1) + '，出行请当心。'
            : c.windGust >= 60
              ? `阵风可达 ${f.velocity(c.windGust)}，外出请留意。`
              : '';
    const title = alert
        ? escape(alert.title)
        : alertLink
          ? '美国国家气象局预警暂时无法更新'
          : danger ||
            trend(
                c,
                hours.filter((h) => h.time > now),
                now,
                f
            );
    const action = alertLink ? 'alerts' : danger ? 'conditions' : 'hourly';
    const slots = homeSlots(ctx);
    const spoken = spokenTimes(slots, f);
    const labels = slots.map((h, i) => (i ? f.weekday(h.time) + ' ' + spoken[i] : '现在'));
    const list = slots
        .map(({ time, index, reading: h, rise, day }, i) => {
            if (!h) {
                const event = rise ? '日出' : '日落';
                return `<button class="hour solar-hour" data-instant="${time}" data-go="${day ? 'day' : 'sun'}" data-index="${day}" aria-label="${labels[i]} ${event}">
                <span class="time">${f.time(time)}</span>${sunrise(rise)}
                <span class="pop" aria-hidden="true"></span><span class="value">${event}</span></button>`;
            }
            const stamp = labels[i];
            const label = `${stamp} ${cond(h.weatherCode, h.isDay, h.visibility)} ${f.degree(h.temperature)}，降水概率 ${percent(h.precipitationProbability)}`;
            const hour = i ? f.hourLabel(time) : '现在';
            const chance = h.precipitationProbability >= 20 ? percent(h.precipitationProbability) : '';
            return `<button data-go="hourly" data-index="${index}" data-instant="${i ? time : 'now'}" class="hour" aria-label="${label}">
            <span class="time">${hour}</span>${wx(h.weatherCode, h.isDay, h.visibility)}
            <span class="pop">${chance}</span><span class="value">${f.degree(h.temperature)}</span></button>`;
        })
        .join('');
    return `<section class="glass next-hours">
        <button class="tile-head${action !== 'hourly' ? ' warning' : ''}" data-go="${action}" aria-label="${title} ${action === 'hourly' ? '查看 24 小时预报' : '查看详情'}">
            ${action === 'hourly' ? tabIcons.hourly : warning}<span>${title}</span>${chevron}</button>
        <div class="hours" role="group" aria-label="逐小时预报">${list}</div>
    </section>`;
}

function nextDays({ days, d, f, now }) {
    const preview = days.slice(0, 10);
    const scale = scaled(
        preview.flatMap((day) => [day.low, day.high]),
        4
    );
    const title = days.length > 1 ? `${days.length} 日天气预报` : '每日天气预报';
    const rows = preview
        .map((day, i) => {
            const name = i === 0 ? '今天' : i === 1 ? '明天' : f.weekday(day.date);
            const label = `${f.date(day.date)}，${cond(day.weatherCode)}，最低 ${f.degree(day.low)}，最高 ${f.degree(day.high)}，降水概率 ${percent(day.precipitationProbability)}，查看详情`;
            return `<button class="outlook-row" data-instant="${day.date}" aria-label="${label}" data-go="day" data-index="${i}">
            <span>${name}</span>
            <span class="day-icon">${wx(day.weatherCode)}<span class="pop">${day.precipitationProbability >= 20 ? percent(day.precipitationProbability) : ''}</span></span>
            <span class="range-low">${f.degree(day.low)}</span>
            ${rangeBar(day, scale, i === 0 && f.short(d.updatedAt) === f.short(now) ? d.current.temperature : null)}
            <span class="range-high">${f.degree(day.high)}</span>
        </button>`;
        })
        .join('');
    return `<section class="glass next-days">
        <button class="tile-head" data-go="daily">${tabIcons.daily}<span>${title}</span>${chevron}</button>
        <div class="outlook" style="--days:${preview.length || 1}">${rows || '<button class="refresh-days" data-go="refresh">刷新每日预报</button>'}</div>
    </section>`;
}

function compass(direction) {
    if (!valid(direction)) return '';
    // A weather direction names the origin. The dot marks that bearing and
    // the arrow points downwind, e.g. south when the reading is a north wind.
    const marks = Array.from(
        { length: 48 },
        (_, i) =>
            `<path transform="rotate(${i * 7.5} 50 50)" d="M50 3v${i % 6 === 0 ? 8 : 4}" stroke-width="${i % 6 === 0 ? 2 : 1.5}"/>`
    ).join('');
    return icon(
        `<g opacity=".63">${marks}</g>
        <g transform="rotate(${direction} 50 50)" fill="currentColor" stroke="none">
        <circle cx="50" cy="13" r="4"/><path d="M48 13h4v49h-4zM50 90 40 58l10 5 10-5Z"/></g>`,
        'compass',
        '0 0 100 100'
    );
}

function conditionsCards({ d, f, airState }) {
    const c = d.current,
        a = d.airQuality?.europeanAQI;
    const band = valid(a) ? airBand(a) : null;
    const head = (symbol, title) => `<span class="tile-head">${symbol}${title}${chevron}</span>`;
    const bar = band
        ? `<span class="aq-scale" aria-hidden="true"><i style="left:${(a > 100 ? 11 / 12 : clamp(a / 120)) * 100}%"></i></span>`
        : '';
    const unavailable = airState === 'failed';
    const quality = band
        ? `<strong>${number(a)}</strong> ${band.label}`
        : airState === 'loading'
          ? '正在更新'
          : unavailable
            ? '更新失败'
            : '暂无数据';
    const windText = valid(c.windDirection) ? bearing(c.windDirection) + '风' : '风向不详';
    const gusts = valid(c.windGust) ? '阵风 ' + f.velocity(c.windGust) : '';
    return `<button class="glass measure-tile air-link" data-go="air">
        ${head(particles, '空气质量')}
        <span class="measure">${quality}</span>${bar}
        <span class="measure-note">${band && unavailable ? '上次 AQI · ' + f.time(d.airQuality.updatedAt) : '欧洲 AQI'}</span>
    </button>
    <button class="glass measure-tile wind-link" data-go="conditions" data-key="wind">
        ${head(wind, '风速')}
        <span class="measure"><strong>${f.speed(c.windSpeed)}</strong> <small>${f.speedUnit}</small></span>
        ${compass(c.windDirection)}
        <span class="measure-note">${windText}${gusts ? ' · ' + gusts : ''}</span>
    </button>
    <button class="glass measure-tile humidity-link" data-go="conditions" data-key="humidity">
        ${head(drop, '相对湿度')}
        <span class="measure"><strong>${number(c.relativeHumidity)}</strong>%</span>
        <span class="measure-note">露点 ${f.degree(c.dewPoint)}</span>
    </button>`;
}

export function home(ctx) {
    const { d, f, days, now } = ctx;
    const c = d.current,
        big = f.temp(c.temperature);
    const actual = cond(c.weatherCode, c.isDay, c.visibility);
    const range = days[0] ?? (f.short(d.updatedAt) === f.short(now) ? c : null);
    const highLow = range
        ? `<span>最高 ${f.degree(range.high)}</span><span>最低 ${f.degree(range.low)}</span>`
        : '';
    const length = big.length >= 4 ? ' extra' : big.length >= 3 ? ' wide' : '';
    const detail = actual.length >= 5 ? ' long-condition' : '';
    return `<div class="forecast-panels">
        <div class="hero">
            <button class="reading${length}${detail}" data-go="conditions"
                aria-label="查看实况详情，${actual} ${big}${f.unit}，体感 ${f.degree(c.feelsLike)}${range ? '，最高 ' + f.degree(range.high) + '，最低 ' + f.degree(range.low) : ''}">
                ${wx(c.weatherCode, c.isDay, c.visibility)}
                <span class="degree">${big}<sup>°</sup></span>
                <span class="description"><span class="condition">${actual}</span>
                    <span class="feels">体感 ${f.degree(c.feelsLike)}</span>
                </span>
                <span class="condition-meta">${highLow}</span>
            </button>
        </div>
        ${hourStrip(ctx)}${nextDays(ctx)}${conditionsCards(ctx)}
    </div>`;
}
