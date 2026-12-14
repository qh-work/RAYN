import {
    bearing,
    clamp,
    duration,
    escape,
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
export { home } from './home.js';
const stat = (title, value, symbol = '') =>
    `<span class="stat"><small>${symbol}${title}</small><strong>${value}</strong></span>`;
const blank = (text) =>
    `<div class="empty"><p>${text}</p><button class="action" data-go="home">返回此刻</button></div>`;
const weather = (p) => cond(p.weatherCode, p.isDay, p.visibility);
const glyph = (p) => wx(p.weatherCode, p.isDay, p.visibility);

function caution(c, hours, f) {
    const code = c.weatherCode;
    if ([95, 96, 99].includes(code)) return '有雷暴或冰雹，注意躲避，远离空旷地带。';
    if ([56, 57, 66, 67].includes(code)) return '有冻雨，路面可能结冰，注意防滑。';
    if (valid(c.visibility) && c.visibility < 1)
        return '能见度降至 ' + f.distance(c.visibility) + '，出行请留意路况。';
    const gust = Math.max(c.windGust, ...hours.map((h) => h.windGust).filter(valid));
    if (gust >= 60) return '阵风可达 ' + f.velocity(gust) + '，外出时留意高空坠物。';
    if (c.uvIndex >= 6) return '紫外线较强，长时间在户外请做好防晒。';
    if (c.snowfall > 0 || [71, 73, 75, 77, 85, 86].includes(code)) return '正在下雪，出行注意保暖和防滑。';
    if (c.precipitation > 0 || c.precipitationProbability >= 60)
        return c.temperature <= 1 ? '有降水的可能，出行请留意路面是否湿滑。' : '出门带上雨具，路面湿滑时请小心。';
    const wet = hours.find((h) => h.time > hours[0].time && h.precipitationProbability >= 60);
    if (wet)
        return '预计 ' + f.time(wet.time) + ' 前后降水概率升至 ' + percent(wet.precipitationProbability) + '。';
    return c.feelsLike >= 29
        ? '白天较热，户外活动时及时补水。'
        : c.high - c.low >= 8
          ? '今天昼夜温差较大，早晚出门带件外套。'
          : '体感温度综合考虑了风速、湿度与太阳辐射。';
}

export function conditions({ d, f, hours, days, alertState }) {
    const c = d.current,
        t = c.feelsLike;
    const outfit =
        t < 8
            ? '厚外套或羽绒服'
            : t < 16
              ? '夹克或薄外套'
              : t < 24
                ? '长袖或轻薄外套'
                : t < 29
                  ? '短袖或透气长袖'
                  : '轻薄透气的夏装';
    return `<section class="conditions">
        <div class="now-summary">
            <div class="condition-temp">${glyph(c)} ${f.degree(c.temperature)}</div>
            <p>${weather(c)}　体感 ${f.degree(c.feelsLike)}</p>
            <div class="tips"><h2>${outfit}</h2><p>${caution(c, hours, f)}</p></div>
            ${alertState && alertState !== 'unsupported' ? `<button class="action" data-go="alerts">美国国家气象局预警 ${chevron}</button>` : ''}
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

export function alerts({ d, f, now, alertState }) {
    if (alertState === 'failed')
        return '<div class="empty"><p>暂时无法核实当前预警</p><button class="action" data-go="retry-alerts">重新查询</button></div>';
    if (alertState === 'loading') return '<div class="empty" role="status">正在核对美国国家气象局预警…</div>';
    if (alertState !== 'ready') return '<div class="empty">该地区暂未接入官方预警。</div>';
    const items = (d.alerts || []).filter((a) => a.startDate <= now && a.endDate > now);
    if (!items.length) return '<div class="empty">查询时没有生效中的美国国家气象局预警。</div>';
    const stamp = (t) => f.month(t) + ' ' + f.time(t);
    return `<div class="alerts" tabindex="0">${items
        .map(
            (a) => `<article lang="en"><h2>${escape(a.title)}</h2>
        <p>${stamp(a.startDate)} – ${stamp(a.endDate)}</p><p>${escape(a.detail)}</p><p>${escape(a.instruction)}</p></article>`
        )
        .join('')}</div>`;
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
        hours.map((h, i) => `${i === 0 ? 'M' : 'L'}${x(i).toFixed(2)} ${y(h[key]).toFixed(2)}`).join(' ');
    const lines = `<svg class="temp-lines" viewBox="0 0 1000 100" fill="none" preserveAspectRatio="none" aria-hidden="true">
        <path d="${path('apparentTemperature')}" stroke="#ffdc99" stroke-dasharray="7 7" stroke-width="2.5" stroke-linejoin="round" vector-effect="non-scaling-stroke"/>
        <path d="${path('temperature')}" stroke="#f9fcff" stroke-width="3.5" stroke-linejoin="round" vector-effect="non-scaling-stroke"/></svg>`;
    const spoken = spokenTimes(hours, f);
    const buttons = hours
        .map((h, i) => {
            const label = `${f.date(h.time)} ${spoken[i]}，${weather(h)} ${f.degree(h.temperature)}，体感 ${f.degree(h.apparentTemperature)}，降水概率 ${percent(h.precipitationProbability)}，风速 ${f.velocity(h.windSpeed)}`;
            const newDay = i > 0 && f.short(h.time) !== f.short(hours[i - 1].time);
            return `<button data-go="point" data-index="${i}" data-instant="${h.time}" class="plot-hour${newDay ? ' midnight' : ''}" aria-label="${label}" aria-pressed="${i === choice}">
            <span class="trace"><span class="temp-dot" style="top:${y(h.temperature)}%"><b>${f.degree(h.temperature)}</b></span></span>
            <span class="plot-symbol">${glyph(h)}</span>
            <span class="bars"><i style="height:${h.precipitationProbability}%"></i><i style="height:${gust(h.windSpeed) * 100}%"></i></span>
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
