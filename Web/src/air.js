import { airBand, escape } from './format.js';

const palette = [10, 30, 50, 70, 90, 110].map((x) => airBand(x).color);
const grade = (n) => airBand(n).label;
const valid = (n) => Number.isFinite(n) && n >= 0;
const unit = 'μg/m³';
const hour = 3600;

// Advance the provider's absolute grid, including empty hours. The app uses
// the same start to keep the selected instant in view when the chart rolls.
export function airStart(quality, now) {
    const anchor = quality?.updatedAt ?? quality?.hourly?.[0]?.time;
    if (!valid(anchor)) return null;
    if (!valid(now) || now < anchor) return anchor;
    return anchor + Math.floor((now - anchor) / hour) * hour;
}

// When clocks move back, two consecutive observations can have the same
// local time. Include the UTC offset only on those ambiguous readings.
function localTimes(slots, zone, time) {
    const day = new Intl.DateTimeFormat('zh-CN', { timeZone: zone, weekday: 'short' });
    const labels = slots.map(({ time: t }) => escape(time(t)));
    const stamps = slots.map(({ time: t }, i) => day.format(t * 1000) + ' ' + labels[i]);
    if (new Set(stamps).size === stamps.length) return { labels, stamps };
    const offset = new Intl.DateTimeFormat('en-US', { timeZone: zone, timeZoneName: 'shortOffset' });
    const unique = stamps.map((stamp, i) => {
        if (stamps.indexOf(stamp) === stamps.lastIndexOf(stamp)) return stamp;
        const parts = offset.formatToParts(slots[i].time * 1000);
        return stamp + ' ' + parts.find((part) => part.type === 'timeZoneName').value;
    });
    return { labels, stamps: unique };
}

// Render the air page. All dates are seconds since 1970. The shell owns focus,
// data-go navigation and the footer's CAMS ENSEMBLE / Open-Meteo attribution.
export function air(d, selected, metric, time, now) {
    const a = d?.airQuality;
    if (!valid(a?.europeanAQI)) return '<div class="air-empty" role="status">当前无法获得空气质量数据。</div>';
    const columns = [
        ['pm25', 'PM2.5', '细颗粒物', a.pm25],
        ['pm10', 'PM10', '可吸入颗粒物', a.pm10],
        ['o3', 'O₃', '臭氧', a.ozone],
        ['no2', 'NO₂', '二氧化氮', a.nitrogenDioxide],
        ['so2', 'SO₂', '二氧化硫', a.sulphurDioxide],
        ['co', 'CO', '一氧化碳', a.carbonMonoxide]
    ];
    const column = columns.find((c) => c[0] === metric);
    if (!column) metric = 'aqi';
    const reading = (n, key = metric) => (valid(n) ? n.toFixed(key === 'aqi' ? 0 : 1) : '—');
    const accent = (n) => (!column && valid(n) ? airBand(n).color : '#a9e2ff');
    const value = a.europeanAQI;
    const advice =
        value <= 40
            ? '空气质量适合户外活动，敏感人群可根据自身情况调整。'
            : value <= 80
              ? '敏感人群应减少长时间或剧烈的户外活动。'
              : '减少户外时间，必要时采取预防措施。';

    // A missing timestamp creates a hole, not a one-hour shift of all later values.
    const source = Array.isArray(a.hourly) ? a.hourly : [];
    const start = airStart(a, now);
    const slots = Array.from({ length: start === null ? 0 : 24 }, (_, i) => {
        const t = start + hour * i,
            item = source.find((p) => p?.time === t);
        return { time: t, point: item };
    });
    const series = (key) =>
        slots.map(({ point }) => (key === 'aqi' ? point?.value : point?.concentrations?.[key]));
    const samples = series(metric);
    const index = Number.isInteger(+selected) && selected >= 0 && selected < slots.length ? +selected : 0;

    function dial() {
        const color = airBand(value).color,
            label = reading(value, 'aqi');
        const polar = (f, r) =>
            [295 - r * Math.cos(f * Math.PI), 267 - r * Math.sin(f * Math.PI)].map((n) => n.toFixed(2));
        const arc = palette
            .map((ink, i) => {
                const from = polar(i / 6 + (i ? 0.0105 : 0), 218);
                const to = polar((i + 1) / 6 - (i === 5 ? 0 : 0.0105), 218);
                return `<path d="M${from} A218 218 0 0 1 ${to}" stroke="${ink}" stroke-opacity="${ink === color ? 1 : 0.82}" stroke-width="8" stroke-linecap="round"/>`;
            })
            .join('');
        const ticks = Array.from({ length: 61 }, (_, i) => {
            const major = i % 10 === 0;
            if (!major && i > 50) return '';
            const mark = `<path d="M${polar(i / 60, 203)} L${polar(i / 60, major ? 189 : 196)}" stroke="#fff" stroke-opacity="${major ? 0.72 : 0.36}" stroke-width="${major ? 2 : 1.5}"/>`;
            const [x, y] = polar(i / 60, 251);
            return (
                mark +
                (major
                    ? `<text x="${x}" y="${y}" text-anchor="middle" dy=".35em" fill="#fff" opacity=".84" font-size="22">${i === 60 ? '+' : i * 2}</text>`
                    : '')
            );
        }).join('');
        // The final band is open-ended. There is no invented upper threshold.
        const [x, y] = polar(value <= 100 ? value / 120 : 11 / 12, 218);
        const figure = `<svg class="air-dial" viewBox="0 0 590 288" fill="none" aria-hidden="true">
            ${arc}${ticks}
            <circle cx="${x}" cy="${y}" r="21" fill="${color}" opacity=".2"/>
            <circle cx="${x}" cy="${y}" r="12" stroke="white" stroke-width="4.5" fill="#172d42"/>
            <circle cx="${x}" cy="${y}" r="6" fill="${color}"/>
        </svg>`;
        return `<button class="air-index" data-go="pollutant" data-key="aqi" aria-controls="air-trend" aria-pressed="${!column}" aria-label="欧洲空气质量指数 ${label}，${grade(value)}。${advice}查看逐小时变化">
            <span class="air-heading">欧洲空气质量指数</span>
            <span class="air-gauge">${figure}<span class="air-index-value">${label}</span><span class="air-grade" style="color:${color}">${grade(value)}</span></span>
            <span class="air-advice">${advice}</span>
        </button>`;
    }

    // Individual contiguous runs only. A single observation gets its own dot.
    function plot(values, mini = false) {
        const real = values.filter(valid);
        if (!real.length) return { svg: '', y: [] };
        const width = mini ? 96 : 1712,
            height = mini ? 44 : 180;
        const min = Math.min(...real),
            max = Math.max(...real);
        const span = Math.max(max - min, mini || column ? Math.max(1, max * 0.25) : 40);
        const low = Math.max(0, min - (span - (max - min)) / 2);
        const x = (i) => (((i + (mini ? 0 : 0.5)) * width) / (mini ? 23 : 24)).toFixed(2);
        const y = values.map((n) =>
            valid(n) ? ((mini ? 40 : 163) - ((n - low) / span) * (mini ? 36 : 122)).toFixed(2) : null
        );
        let lines = '',
            fill = '';
        for (let i = 0; i < y.length; i++) {
            if (y[i] === null) continue;
            const first = i;
            let path = `M${x(i)} ${y[i]}`;
            while (i + 1 < y.length && y[i + 1] !== null) {
                i++;
                path += ` L${x(i)} ${y[i]}`;
            }
            if (i > first) {
                lines += `<path d="${path}"/>`;
                if (!mini) fill += `<path d="${path} V${height} H${x(first)} Z" fill="url(#air-mist)"/>`;
            } else if (mini) lines += `<circle cx="${x(i)}" cy="${y[i]}" r="1.5"/>`;
        }
        const defs = mini
            ? ''
            : `<defs>
            <linearGradient id="air-mist" x1="0" y1="0" x2="0" y2="1">
                <stop stop-color="#d7eeff" stop-opacity=".14"/><stop offset="1" stop-color="#cce8ff" stop-opacity="0"/>
            </linearGradient>
            <linearGradient id="air-ink" gradientUnits="userSpaceOnUse" x1="0" x2="1712">
                ${values.map((n, i) => (valid(n) ? `<stop offset="${(i + 0.5) / 24}" stop-color="${accent(n)}"/>` : '')).join('')}
            </linearGradient>
        </defs>`;
        return {
            y,
            svg: `<svg class="${mini ? 'air-mini' : 'air-trace'}" viewBox="0 0 ${width} ${height}" preserveAspectRatio="none" fill="none" aria-hidden="true">
            ${defs}${fill}<g stroke-linecap="round" stroke-linejoin="round" stroke="${mini ? 'currentColor' : 'url(#air-ink)'}" stroke-width="${mini ? 2.5 : 3.8}">${lines}</g>
        </svg>`
        };
    }

    function pollutants() {
        const cells = columns
            .map(([key, formula, name, n]) => {
                const label = reading(n, key),
                    spark = plot(series(key), true).svg;
                return `<button class="air-pollutant" data-go="pollutant" data-key="${key}" aria-controls="air-trend" aria-pressed="${key === metric}" aria-label="${formula} ${name}，${valid(n) ? label + ' ' + unit : '暂无读数'}，查看逐小时变化">
                <span class="air-label">${formula}<span>${name}</span></span>
                <span class="air-concentration">${label}${spark}</span>
            </button>`;
            })
            .join('');
        return `<section class="air-pollutants"><h2 class="air-heading">污染物<span>${unit}</span></h2><div class="air-cells">${cells}</div></section>`;
    }

    function trend() {
        const name = column ? column[1] : 'AQI';
        const title = `<h2 class="air-heading">未来 24 小时<span>${name}${column ? '　' + unit : ''}</span></h2>`;
        if (!samples.some(valid))
            return `<section id="air-trend" class="air-trend">${title}<div class="air-empty" role="status">暂无逐小时数据</div></section>`;
        const zone = d.timezoneIdentifier || d.location?.timezoneIdentifier || 'UTC';
        const { labels, stamps } = localTimes(slots, zone, time);
        const n = samples[index];
        const detail = valid(n)
            ? `<strong>${reading(n)}</strong> <span style="color:${accent(n)}">${column ? unit : grade(n)}</span>`
            : '<span>暂无读数</span>';
        const info = `<span class="air-detail" role="status" aria-atomic="true">${stamps[index]} ${detail}</span>`;
        const { svg, y } = plot(samples);
        const marks = slots
            .map((_, i) => {
                const showLabel = i % 3 === 0 || i === 23,
                    v = samples[i];
                const label = showLabel ? `<span class="air-value">${reading(v)}</span>` : '';
                return `<span class="air-mark${i === index ? ' air-pick' : ''}${showLabel ? ' air-tick' : ''}" style="left:${((i + 0.5) / 24) * 100}%;--point-y:${y[i] === null ? 92 : (y[i] / 180) * 100}%;--point-color:${accent(v)}">${valid(v) ? '<i></i>' : ''}${label}</span>`;
            })
            .join('');
        const buttons = slots
            .map((_, i) => {
                const v = samples[i];
                const suffix = valid(v) ? (column ? unit : grade(v)) : '';
                const description = suffix ? reading(v) + ' ' + suffix : '暂无读数';
                return `<button class="air-point" data-go="aqpoint" data-instant="${slots[i].time}" data-index="${i}" style="--air-slot:${i}"
                data-stamp="${stamps[i]}" data-suffix="${suffix}" aria-pressed="${i === index}"
                aria-label="${stamps[i]}，${name} ${description}"><span>${labels[i]}</span><strong>${reading(v)}</strong></button>`;
            })
            .join('');
        return `<section id="air-trend" class="air-trend"><div class="air-trend-title">${title}${info}</div>
            <div class="air-plot"><div class="air-graph" aria-hidden="true">${svg}${marks}</div><div class="air-hours">${buttons}</div></div></section>`;
    }
    return `<div class="air-page"><div class="air-layout"><div class="air-upper">${dial()}${pollutants()}</div>${trend()}</div></div>`;
}

// Keep the focused node alive as the remote moves over the plot. The app
// sets aria-pressed and persists the selected hour alongside other charts.
export function previewAirPoint(button) {
    const trend = button.closest('.air-trend');
    const point = trend?.querySelectorAll('.air-mark')[Number(button.dataset.index)];
    const detail = trend?.querySelector('.air-detail');
    if (!point || !detail) return;
    trend.querySelector('.air-pick')?.classList.remove('air-pick');
    point.classList.add('air-pick');

    const { stamp, suffix } = button.dataset;
    const label = document.createElement('span');
    label.textContent = suffix || '暂无读数';
    if (!suffix) {
        detail.replaceChildren(stamp + ' ', label);
        return;
    }
    const value = document.createElement('strong');
    value.textContent = button.querySelector('strong').textContent;
    label.style.color = point.style.getPropertyValue('--point-color');
    detail.replaceChildren(stamp + ' ', value, ' ', label);
}
