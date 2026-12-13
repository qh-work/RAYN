import { bearing, clamp, escape, percent, scaled, spokenTimes, valid } from './format.js';
import { chevron, cond, drop, icon, sunrise, tabIcons, wind, wx } from './icons.js';
import { readings } from './instruments.js';

const warning = icon('<path d="m16 3 14 25H2L16 3Z"/><path d="M16 12v7m0 4v.2" stroke-width="3"/>');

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

function weatherHeadline(ctx) {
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
    const title =
        alertState === 'failed'
            ? alert
                ? '上次预警暂未核实，请查询最新信息'
                : '美国国家气象局预警暂时无法更新'
            : alert
              ? escape(alert.title)
              : danger ||
                trend(
                    c,
                    hours.filter((h) => h.time > now),
                    now,
                    f
                );
    const action = alertLink ? 'alerts' : danger ? 'conditions' : 'hourly';
    return { action, title };
}

const conditionsSymbol = icon(
    '<g stroke="none" fill="currentColor"><circle cx="21" cy="10" r="5"/><path d="M8 27a6 6 0 0 1-.45-12 7 7 0 0 1 13.9 1.7A5.2 5.2 0 1 1 22 27Z"/></g><path d="M21 1v1m9 8h-1M14 3l1 1m13-1-1 1m1 12 1 1"/>'
);
const modes = [
    ['temperature', '气温', conditionsSymbol],
    ['rain', '降水概率', drop],
    ['wind', '风速', wind]
];

function windArrow(direction) {
    // Observations name where wind comes from. The arrow follows its path.
    if (!valid(direction)) return wind;
    return icon(
        `<g transform="rotate(${direction} 16 16)"><path d="M16 3v25M8 20l8 8 8-8" stroke-width="2.7"/></g>`,
        'wind-arrow'
    );
}

function hourStrip(ctx) {
    const { f } = ctx;
    const { title, action } = weatherHeadline(ctx);
    const mode = modes.find(([key]) => key === ctx.hourMetric) ?? modes[0];
    const [metric, name] = mode;
    const desc =
        metric === 'wind'
            ? name + ' (' + f.speedUnit + ')'
            : metric === 'rain'
              ? name
              : name + ' (' + f.unit + ')';
    const normal = action === 'hourly';
    const headline = normal && metric !== 'temperature' ? desc : title;
    const titleCompact = normal
        ? '天气状况'
        : action === 'alerts'
          ? ctx.alertState === 'failed'
              ? '预警待核实'
              : '官方预警'
          : '天气提醒';
    const picker = modes
        .map(
            ([id, label, graphic]) => `<button data-go="hour-metric" data-key="${id}"
        aria-label="${label}" title="${label}" aria-pressed="${id === metric}">${graphic}</button>`
        )
        .join('');
    const slots = homeSlots(ctx);
    const spoken = spokenTimes(slots, f);
    const labels = slots.map((h, i) => (i ? f.weekday(h.time) + ' ' + spoken[i] : '现在'));
    const list = slots
        .map(({ time, index, reading: h, rise, day }, i) => {
            if (!h) {
                const event = rise ? '日出' : '日落';
                return `<button class="hour solar-hour" data-instant="${time}" data-go="${day ? 'day' : 'sun'}" data-index="${day}" aria-label="${labels[i]} ${event}">
                <span class="time">${f.time(time)}</span>${sunrise(rise)}
                <span class="value">${event}</span></button>`;
            }
            const hour = i ? f.hourLabel(time) : '现在';
            const chance = percent(h.precipitationProbability);
            const label = `${labels[i]} ${cond(h.weatherCode, h.isDay, h.visibility)} ${f.degree(h.temperature)}，降水概率 ${chance}，风速 ${f.velocity(h.windSpeed)}`;
            const value =
                metric === 'rain' ? chance : metric === 'wind' ? f.speed(h.windSpeed) : f.degree(h.temperature);
            const accessory =
                metric === 'temperature' && h.precipitationProbability >= 20
                    ? chance
                    : metric === 'wind' && valid(h.windDirection)
                      ? bearing(h.windDirection)
                      : '';
            const graphic =
                metric === 'wind' ? windArrow(h.windDirection) : wx(h.weatherCode, h.isDay, h.visibility);
            return `<button data-go="hourly" data-index="${index}" data-instant="${i ? time : 'now'}" class="hour" aria-label="${label}">
            <span class="time">${hour}</span>${graphic}<span class="pop">${accessory}</span>
            <span class="value">${value}</span></button>`;
        })
        .join('');
    return `<section class="glass next-hours" data-metric="${metric}">
        <div class="hours-head">
            <button class="tile-head${normal ? '' : ' warning'}" data-go="${action}" title="${title}" aria-label="${title} ${normal ? '查看 24 小时预报' : '查看详情'}">
                <span class="forecast-lead">${normal ? tabIcons.hourly : warning}
                    <span class="forecast-text">${headline}</span>
                    <span class="forecast-label">${titleCompact}</span>
                </span>
                <span class="forecast-metric">${desc}</span>
            </button>
            <div class="hour-picker" role="group" aria-label="预报类型">${picker}</div>
        </div>
        <div class="hours-track">
            <div class="hours" role="group" aria-label="逐小时预报 · ${desc}">${list}</div>
            <button class="hours-step prev" data-go="hour-scroll" data-key="prev" tabindex="-1" aria-label="前几个小时">${chevron}</button>
            <button class="hours-step next" data-go="hour-scroll" data-key="next" tabindex="-1" aria-label="后几个小时">${chevron}</button>
        </div>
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
        <button class="tile-head" data-go="daily">${tabIcons.daily}<span>${title}</span></button>
        <div class="outlook" style="--days:${preview.length || 1}">${rows || '<button class="refresh-days" data-go="refresh">刷新每日预报</button>'}</div>
    </section>`;
}

export function mapCard(ctx) {
    if (ctx.drawAtlas) {
        try {
            return ctx.drawAtlas(ctx);
        } catch {
            // A bad vector archive must not take down the forecast.
        }
    }
    const prompt = ctx.atlasFailed || ctx.drawAtlas ? '地图暂不可用，查看降水雷达' : '正在载入地图…';
    return `<button class="glass map-link" data-go="radar" aria-label="查看降水雷达">
        <span class="tile-head">${tabIcons.radar}天气地图${chevron}</span>
        <span class="atlas-missing">${prompt}</span></button>`;
}

function observation({ d, f, place, now, days }) {
    const c = d.current;
    const temp = f.temp(c.temperature);
    const condition = cond(c.weatherCode, c.isDay, c.visibility);
    const range = days[0] ?? (f.short(d.updatedAt) === f.short(now) ? c : null);
    const name = escape((place ?? d.location)?.name);
    const highLow =
        range && valid(range.high) && valid(range.low)
            ? `<span>最高 ${f.degree(range.high)}</span><span>最低 ${f.degree(range.low)}</span>`
            : '';
    const myLocation =
        place?.id === 'device' && !['我的位置', '当前位置'].includes(name)
            ? '<span class="my-location">我的位置</span>'
            : '';
    return `<div class="hero">
        <h1><button class="current-city" data-go="city" aria-label="${name}，切换城市">
            ${myLocation}<span class="current-name">${name}</span></button></h1>
        <button class="reading" data-go="conditions" aria-label="查看实况详情，${condition} ${temp}${f.unit}，体感 ${f.degree(c.feelsLike)}${highLow ? '，最高 ' + f.degree(range.high) + '，最低 ' + f.degree(range.low) : ''}">
            <span class="degree" aria-hidden="true">${temp}<sup>°</sup></span>
            <span class="condition">${condition}</span>
            <span class="condition-meta">${highLow}</span>
        </button>
    </div>`;
}

// On wide displays the map and readings share the space beside the
// forecast. Narrow screens keep this forecast-first reading order.
export function home(ctx) {
    return (
        observation(ctx) +
        `<div class="forecast-panels">
        ${hourStrip(ctx)}${nextDays(ctx)}${readings(ctx)}${mapCard(ctx)}
    </div>`
    );
}
