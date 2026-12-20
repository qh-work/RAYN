import {
    bearing,
    clamp,
    duration,
    noonSeries,
    number,
    percent,
    scaled,
    spokenTimes,
    valid
} from './format.js';
import { chevron, cond, drop, sunrise, wind, wx } from './icons.js';
import { moonDisk } from './sky.js';
import { moonAt } from './ephemeris.js';
import { dayChart } from './day-chart.js';

import { rangeBar } from './home.js';
import { nearTerm, clothingAdvice } from './guidance.js';
export { alertSections, alerts, clothing } from './guidance-view.js';
export { home } from './home.js';
const stat = (title, value, symbol = '') =>
    `<span class="stat"><small>${symbol}${title}</small><strong>${value}</strong></span>`;
const blank = (text) =>
    `<div class="empty"><p>${text}</p><button class="action" data-go="home">返回此刻</button></div>`;
const weather = (p) => p.missing ? '暂无预报' : cond(p.weatherCode, p.isDay, p.visibility);
const glyph = (p) => p.missing ? '' : wx(p.weatherCode, p.isDay, p.visibility);

export function conditions(ctx) {
    const { d, f, days } = ctx;
    const c = d.current;
    const advice = clothingAdvice(nearTerm(ctx));
    return `<section class="conditions">
        <div class="now-summary">
            <div class="condition-temp">${glyph(c)} ${f.degree(c.temperature)}</div>
            <p>${weather(c)}　体感 ${f.degree(c.feelsLike)}</p>
            <div class="tips">
                <h2><button data-go="clothing">穿衣指数 ${chevron}</button></h2>
                <p>${advice ? advice.what + '。' + advice.why : '缺少可用的温度数据。'}</p>
            </div>
            <button class="action" data-go="alerts">天气预警与风险提醒 ${chevron}</button>
        </div>
        <div class="details-grid">
            ${stat('降水概率', percent(c.precipitationProbability), drop)}
            ${stat('降水量', f.precip(c.precipitation))}
            ${stat('相对湿度', percent(c.relativeHumidity))}
            ${stat('风速', f.velocity(c.windSpeed), wind)}${stat('阵风', f.velocity(c.windGust))}
            ${stat('风向', valid(c.windDirection) ? bearing(c.windDirection) + ' ' + number(c.windDirection) + '°' : '—')}
            ${stat('能见度', f.distance(c.visibility))}${stat('云量', percent(c.cloudCover))}
            ${stat('紫外线指数', number(c.uvIndex, 1))}${stat('气压', f.pressure(c.pressure))}
            ${stat('露点', f.degree(c.dewPoint))}${stat('昼长', duration(days?.[0]?.daylightDuration))}
        </div></section>`;
}

export function hourReadout(h, f) {
    return `<div class="hour-stamp"><span>${f.month(h.time)}　${f.weekday(h.time)}</span><strong>${f.time(h.time)}</strong></div>
        <div class="hour-conditions">${glyph(h)}<span>${f.degree(h.temperature)}</span>
            <div><strong>${weather(h)}</strong><small>体感 ${f.degree(h.apparentTemperature)}</small></div></div>
        <div class="hour-stats">${stat('降水概率', percent(h.precipitationProbability), drop)}
        ${stat('降水量', f.precip(h.precipitation))}${stat('风速', f.velocity(h.windSpeed), wind)}</div>`;
}

// Use one column per forecast instant. Labels, bars, SVG vertices and focus
// targets all share this grid, including repeated hours at the end of DST.
export function hourly({ hours, index, f }) {
    const n = hours.length;
    if (!n) return blank('逐小时预报已过期，请刷新天气。');
    const choice = clamp(index, 0, n - 1);
    const temp = scaled(
        hours.flatMap((p) => [p.temperature, p.apparentTemperature]),
        5
    );
    const gust = scaled(
        hours.map((h) => h.windSpeed),
        20,
        true
    );
    const y = (v) => 88 - temp(v) * 66;
    const x = (i) => ((i + 0.5) * 1000) / n;
    const path = (key) =>
        hours
            .map((h, i) => {
                if (!valid(h[key])) return '';
                const command = valid(hours[i - 1]?.[key]) ? 'L' : 'M';
                return `${command}${x(i).toFixed(2)} ${y(h[key]).toFixed(2)}`;
            })
            .filter(Boolean)
            .join(' ');
    const lines = `<svg class="temp-lines" viewBox="0 0 1000 100" fill="none" preserveAspectRatio="none" aria-hidden="true">
        <path d="${path('apparentTemperature')}" stroke="#ffdc99" stroke-dasharray="7 7" stroke-width="2.5" stroke-linejoin="round" vector-effect="non-scaling-stroke"/>
        <path d="${path('temperature')}" stroke="#f9fcff" stroke-width="3.5" stroke-linejoin="round" vector-effect="non-scaling-stroke"/></svg>`;
    const spoken = spokenTimes(hours, f);
    const buttons = hours
        .map((h, i) => {
            const label = `${f.date(h.time)} ${spoken[i]}，${weather(h)} ${f.degree(h.temperature)}，体感 ${f.degree(h.apparentTemperature)}，降水概率 ${percent(h.precipitationProbability)}，风速 ${f.velocity(h.windSpeed)}`;
            const newDay = i > 0 && f.short(h.time) !== f.short(hours[i - 1].time);
            return `<button data-go="point" data-index="${i}" data-instant="${h.time}" class="plot-hour${newDay ? ' midnight' : ''}" aria-label="${label}" aria-pressed="${i === choice}">
            <span class="trace">${h.missing ? '—' : `<span class="temp-dot" style="top:${y(h.temperature)}%"><b>${f.degree(h.temperature)}</b></span>`}</span>
            <span class="plot-symbol">${glyph(h)}</span>
            <span class="bars"><i style="height:${h.precipitationProbability ?? 0}%"></i><i style="height:${valid(h.windSpeed) ? gust(h.windSpeed) * 100 : 0}%"></i></span>
            <span class="plot-time">${f.compactTime(h.time)}</span>
        </button>`;
        })
        .join('');
    return `<section class="hourly"><div class="hour-readout" aria-live="polite">${hourReadout(hours[choice], f)}</div>
        <div class="legend"><span>气温</span><span>体感</span><span>降水概率</span><span>风速</span></div>
        <div class="plot-scroll"><div class="hour-plot" style="--columns:${n}">${lines}${buttons}</div></div></section>`;
}

export function overview(day, f) {
    return `<p>${f.date(day.date)}</p><div class="day-description">${glyph(day)}${weather(day)}</div>
        <div class="day-temperatures">${f.degree(day.high)} <span>${f.degree(day.low)}</span></div>
        <div class="two-stats">${stat('降水概率', percent(day.precipitationProbability), drop)}${stat('最大风速', f.velocity(day.windSpeed), wind)}
        ${stat('日出', f.time(day.sunrise), sunrise(true))}${stat('日落', f.time(day.sunset), sunrise(false))}</div>`;
}

export function daily({ days, f, index, d, now }) {
    if (!days.length) return blank('每日预报已过期，请刷新天气。');
    const pick = clamp(index, 0, days.length - 1);
    const scale = scaled(
        days.flatMap((day) => [day.low, day.high]),
        4
    );
    const rows = days
        .map((day, i) => {
            const label = `${f.date(day.date)}，${weather(day)}，${f.degree(day.low)} 至 ${f.degree(day.high)}，降水概率 ${percent(day.precipitationProbability)}，查看详情`;
            return `<button class="day-row" data-instant="${day.date}" data-go="day" data-index="${i}" aria-label="${label}" aria-pressed="${pick === i}">
            <strong>${i === 0 ? '今天' : i === 1 ? '明天' : f.weekday(day.date)}</strong><time>${f.md(day.date)}</time>${glyph(day)}
            <span class="day-rain">${day.precipitationProbability >= 10 ? percent(day.precipitationProbability) : ''}</span>
            <span class="day-low">${f.degree(day.low)}</span>
            ${rangeBar(day, scale, i === 0 && valid(now) && f.short(d?.updatedAt) === f.short(now) ? d?.current?.temperature : null)}
            <span>${f.degree(day.high)}</span>${chevron}</button>`;
        })
        .join('');
    return `<section class="daily"><div class="day-list">${rows}</div>
        <div class="day-overview" aria-live="polite">${overview(days[pick], f)}</div></section>`;
}

function dateStrip(days, selected, f) {
    const cells = days
        .map((day, i) => {
            const weekday = i === 0 ? '今天' : f.weekday(day.date);
            const date = f.md(day.date).split('/').pop();
            return `<button data-go="calendar-day" data-index="${i}" data-instant="${day.date}" aria-pressed="${selected === i}"
            aria-label="${f.date(day.date)}，${weather(day)}，${f.degree(day.low)} 至 ${f.degree(day.high)}">
            <small>${weekday}</small><b>${date}</b></button>`;
        })
        .join('');
    return `<div class="day-actions">
        <button data-go="day-step" data-key="previous" aria-label="前一天" data-index="${selected - 1}" ${selected === 0 ? 'disabled' : ''}>${chevron}</button>
        <div class="date-strip" role="group" aria-label="选择预报日期">${cells}</div>
        <span class="sr-only">${selected + 1} / ${days.length}</span>
        <button data-go="day-step" data-key="next" aria-label="后一天" data-index="${selected + 1}" ${selected === days.length - 1 ? 'disabled' : ''}>${chevron}</button>
    </div>`;
}

export function dayDetail(ctx) {
    const { days, index, f } = ctx;
    if (!days.length) return blank('每日预报已过期，请刷新天气。');
    const i = clamp(index, 0, days.length - 1);
    const p = days[i];
    const moon = moonAt(noonSeries(p.date, f.zone, 1)[0]);
    const timeline = dayChart({ ...ctx, index: i });
    return `<section class="day-detail${timeline ? '' : ' summary-only'}">
        ${dateStrip(days, i, f)}
        <div class="selected-day">
            <div class="day-reading">
                <p>${f.month(p.date)}　${f.day(p.date)}</p>
                <div class="day-line">${glyph(p)}<strong>${f.degree(p.high)} <em>${f.degree(p.low)}</em></strong><span>${weather(p)}</span></div>
            </div>
            ${timeline}
            <div class="day-data">
                ${stat('降水概率', percent(p.precipitationProbability))}${stat('降水量', f.precip(p.precipitation))}
                ${stat('最大风速', f.velocity(p.windSpeed))}${stat('最大阵风', f.velocity(p.windGust))}
                ${stat('紫外线指数', number(p.uvIndex, 1))}${stat('昼长', duration(p.daylightDuration))}
                ${stat('日出', f.time(p.sunrise), sunrise(true))}${stat('日落', f.time(p.sunset), sunrise(false))}
            </div>
            <button class="day-moon" data-go="moon" data-index="${i}">
                ${moonDisk(moon, false)}
                <span>${moon.title} · ${percent(moon.illumination * 100)}
                <small>月出 ${f.time(p.moonrise)}　月落 ${f.time(p.moonset)}</small></span>${chevron}
            </button>
        </div>
    </section>`;
}
