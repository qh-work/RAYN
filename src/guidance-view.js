import { chevron, down, icon, wx } from './icons.js';
import { escape, spokenTimes, valid } from './format.js';
import { officialStatus } from './alerts.js';
import { nearTerm, clothingAdvice, outfit, weatherRisks } from './guidance.js';

const shirt = icon('<path d="M10.5 4a5.7 5.7 0 0 0 11 0l8 4.5-3.7 7-2.9-1.6V28H9.1V13.9l-2.9 1.6-3.7-7Z"/>');
const bell = icon(
    '<path d="M8 14a8 8 0 0 1 16 0c0 4 1 6 3.5 8.5v1H4.5v-1C7 20 8 18 8 14ZM14 28q2 2.3 4 0M16 3v2"/>'
);
const warning = icon('<path d="m16 3 14 25H2L16 3Z"/><path d="M16 12v7m0 4v.2" stroke-width="3"/>');
const localStamp = (f, t) => f.month(t) + ' ' + f.time(t);
const degrees = (f, t) => f.temp(t) + f.unit;

function summary(official, risk) {
    const { kind, items, site } = official;
    if (kind === 'active') return items.length + ' 条官方预警';
    if (risk) return risk.title + '风险';
    if (kind === 'recent' && items.length) return items.length + ' 条近期通报';
    if (kind === 'recent' || kind === 'manual') return '查看近期通报';
    if (kind === 'failed') return '官方查询失败';
    if (kind === 'stale') return '预警待复核';
    if (kind === 'loading') return '正在核对';
    if (kind === 'clear') return '暂无生效预警';
    if (kind === 'sample') return '离线样张';
    return site ? '查询' + site.name : '查看风险提醒';
}

export function guidanceBar(ctx) {
    const window = nearTerm(ctx);
    const wear = clothingAdvice(window);
    const official = ctx.official ?? officialStatus(ctx);
    const risk = weatherRisks(window)?.items[0];
    const attention = risk || official.kind === 'active';
    const forecast = risk && !risk.active ? '预计 ' + ctx.f.time(risk.runs[0].start) : '实况';
    const label = summary(official, risk);
    const reportTime = official.kind === 'active' || !risk ? '' : '<small>' + forecast + '</small>';
    const temperature = wear ? '<small>' + reading(ctx.f, wear) + '</small>' : '';
    const detail = risk ? forecast + '有' + risk.title + '，' + risk.action : '';
    return `<section class="glass guidance-bar" aria-label="出行建议">
        <button class="clothing-link" data-go="clothing">
            <span class="guide-title">${shirt}穿衣指数${chevron}</span>
            <strong>${wear?.what ?? '暂无穿衣建议'}${temperature}</strong>
        </button>
        <button class="alerts-link${attention ? ' attention' : ''}" data-go="alerts" data-key="guide"
            aria-label="天气预警，${label}。${detail}查看官方预警和天气风险提醒">
            <span class="guide-title">${attention ? warning : bell}天气预警${chevron}</span>
            <strong>${label}${reportTime}</strong>
        </button>
    </section>`;
}

function reading(f, item) {
    return (item.apparent ? '体感 ' : '气温 ') + degrees(f, item.value);
}

function timeLabel(ctx, window) {
    const { f, now } = ctx;
    const times = spokenTimes(window.future, f);
    const labels = new Map(
        window.future.map(({ time }, i) => [time, (f.short(time) === f.short(now) ? '' : '明天 ') + times[i]])
    );
    return (t) => labels.get(t);
}

export function clothing(ctx) {
    const { f } = ctx;
    const window = nearTerm(ctx);
    const wear = clothingAdvice(window);
    if (!wear)
        return '<div class="empty"><p>暂无可用的温度数据</p><button class="action" data-go="refresh">刷新天气</button></div>';
    const label = timeLabel(ctx, window);
    const tips = wear.tips
        .map(({ time, range, text }) => {
            const marker = range
                ? f.degree(range.low) + ' 至 ' + f.degree(range.high)
                : time
                  ? label(time)
                  : '实况';
            return `<li><span>${marker}</span>${text}</li>`;
        })
        .join('');
    const rows = window.future
        .map((h) => {
            const suggestion = outfit(h.apparentTemperature, h.temperature);
            return `<li class="wear-hour"><time>${label(h.time)}</time>${wx(h.weatherCode, h.isDay, h.visibility)}
            <span>${suggestion ? reading(f, suggestion) : '—'}</span>
            <strong>${suggestion?.what ?? '暂无数据'}</strong></li>`;
        })
        .join('');
    const note = !window.whole ? '<p>部分时段缺少预报，仅展示可用数据。</p>' : '';
    return `<div class="guidance-detail clothing-detail" role="region" aria-label="穿衣建议详情" data-go="guide-reading" tabindex="0">
        <section>
            <h2>${shirt}当前建议</h2>
            <h3>${wear.what}</h3>
            <p>${reading(f, wear)} · ${localStamp(f, window.observed)}</p>
            <p>${wear.why}</p>
            ${tips ? '<ul class="wear-tips">' + tips + '</ul>' : ''}
        </section>
        <section>
            <h2>未来 6 小时</h2>
            ${rows ? '<ul class="wear-hours">' + rows + '</ul>' : ''}
            ${note}
            <p class="guide-source">按当地体感温度选择衣物，缺少体感时采用气温。建议由 RAYN 根据${ctx.d.source === '和风天气' ? '和风天气' : ' Open-Meteo '}数据在本机生成。</p>
        </section>
    </div>`;
}

function officialPanel(ctx, status) {
    const { f } = ctx;
    const { kind, site, items, checked, pending, recent, partial } = status;
    const failed = kind === 'failed' || kind === 'stale';
    const link =
        !ctx.sampleMode && site
            ? `<a class="official-site" data-go="guide-source" href="${site.url}" target="_blank" rel="noopener noreferrer">${site.label}${chevron}</a>`
            : '';
    const message = {
        sample: '离线样张不查询官方预警，请查看当地气象部门的最新发布。',
        loading: recent ? '正在查询近期通报…' : '正在核对官方预警…',
        manual: '正在准备查询近期通报…',
        recent: items.length
            ? '当地及所属地区共有 ' + items.length + ' 条匹配通报。'
            : '未查到匹配通报，不代表当地没有预警。',
        failed: pending ? '上次预警暂未核实，请查询最新信息。' : '官方查询失败，当前预警情况未知。',
        stale: '上次查询已过期，当前预警待复核。',
        unsupported: site
            ? '未接入当地实时官方预警。请前往官方网站，按省市查询。'
            : '暂未接入该地区的官方预警，请查询当地气象部门的最新发布。',
        clear: '查询时没有生效中的官方预警。',
        active: items.length + ' 条预警生效中'
    }[kind];
    const stamp = (t) => localStamp(f, t);
    const dates = (item) => {
        if (!recent) return stamp(item.startDate) + ' – ' + stamp(item.endDate);
        const until = item.endDate === null ? '未注明截止时间' : '截止 ' + stamp(item.endDate);
        return stamp(item.publishedAt ?? item.startDate) + ' 发布 · ' + (item.cancelled ? '解除通报' : until);
    };
    const attribution = (item) => {
        if (!item.issuer) return recent ? '来源 · 中国气象局' : '来源 · 美国国家气象局';
        return `发布机构 · <span lang="${recent ? 'zh-CN' : 'en'}">${escape(item.issuer)}</span>`;
    };
    const body = items
        .map(
            (item) => `<article class="official-notice" lang="${recent ? 'zh-CN' : 'en'}">
        <h3>${escape(item.title)}</h3>
        <p lang="zh-CN" class="guide-source">${attribution(item)}</p>
        ${recent && item.area ? '<p>适用区域 · ' + escape(item.area) + '</p>' : ''}
        <p lang="zh-CN">${dates(item)}</p>
        ${item.detail ? '<p>' + escape(item.detail) + '</p>' : ''}
        ${item.instruction ? '<p>' + escape(item.instruction) + '</p>' : ''}
    </article>`
        )
        .join('');
    return `<section class="official-reports">
        <h2 data-go="guide-official" tabindex="-1">${bell}${recent ? '中国气象局 · 近期官方通报' : '官方预警'}</h2>
        <p role="status" class="${kind === 'active' ? 'guide-accent' : ''}">${message}</p>
        ${recent ? '<p>仅收录近 24 小时的部分通报，不反映当前生效状态。请核对当地最新发布。</p>' : ''}
        ${partial ? '<p>部分通报未能核实，当前列表不完整。</p>' : ''}
        ${valid(checked) && !ctx.sampleMode ? '<p class="guide-source">' + (recent ? '' : '美国国家气象局 · ') + stamp(checked) + ' 查询</p>' : ''}
        ${failed ? `<button class="action" data-go="${recent ? 'retry-china' : 'retry-alerts'}">重新查询</button>` : ''}
        ${link}
        ${body}
    </section>`;
}

function riskMeasure(f, item) {
    const peak = (key, fn = Math.max) => fn(...item.points.map((r) => r[key]).filter(valid));
    if (item.title === '高温') return '气温最高 ' + degrees(f, peak('temperature'));
    if (item.title === '低温') return '气温最低 ' + degrees(f, peak('temperature', Math.min));
    if (item.title === '低能见度') {
        const minimum = peak('visibility', Math.min);
        const shortDistance = minimum < 0.1 || minimum >= 0.95;
        return '最低能见度 ' + (shortDistance ? f.height(minimum * 1000) : f.distance(minimum));
    }
    if (item.title === '大风') {
        const gust = peak('windGust');
        return gust >= 60 ? '阵风可达 ' + f.velocity(gust) : '风速可达 ' + f.velocity(peak('windSpeed'));
    }
    return '';
}

function riskPanel(ctx, window, report) {
    const { f, now } = ctx;
    const head = `<h2 data-go="guide-risk" tabindex="-1">${warning}天气风险提醒</h2>`;
    if (!report) {
        const pending = ctx.forecastState === 'loading';
        const reason = ctx.expired ? '天气数据已过期' : pending ? '正在获取天气数据' : '缺少实况或预报数据';
        return `<section class="risk-reports">${head}<p role="status">${reason}，暂时无法评估风险。</p>
            ${pending ? '' : '<button class="action primary" data-go="refresh">重试</button>'}
        </section>`;
    }
    const label = timeLabel(ctx, window);
    const articles = report.items
        .map((item) => {
            const times = item.runs.map(({ start, end }) =>
                start === end ? label(start) : label(start) + ' – ' + label(end)
            );
            const periods = [
                item.active ? '实况 ' + localStamp(f, item.observed) : '',
                times.length ? '预报 ' + times.join('、') : ''
            ]
                .filter(Boolean)
                .join(' · ');
            const metric = riskMeasure(f, item);
            return `<article class="weather-risk"><h3>${item.title}${metric ? '<small>' + metric + '</small>' : ''}</h3>
            <p class="risk-time">${periods}</p><p>${item.action}</p></article>`;
        })
        .join('');
    const missing = report.complete ? '' : '<p>部分时段或指标缺少数据，无法完整评估。</p>';
    return `<section class="risk-reports">${head}
        <p class="guide-source">实况和未来 6 小时 · 当地时间 ${f.time(now)} 起</p>
        <p>${ctx.sampleMode ? '离线样张。' : ''}RAYN 根据${ctx.d.source === '和风天气' ? '和风天气' : ' Open-Meteo '}数据判断，提醒不代表官方预警。</p>
        ${articles || (report.complete ? '<p>当前实况和未来 6 小时预报未触发提醒。</p>' : '')}
        ${missing}
    </section>`;
}

export function alertSections(ctx) {
    const status = ctx.official ?? officialStatus(ctx);
    const window = nearTerm(ctx);
    const report = weatherRisks(window);
    const priority = status.kind === 'active' || !report?.items.length;
    const label = priority ? '风险提醒' : status.recent ? '官方通报' : '官方预警';
    const target = priority ? 'risk' : 'official';
    const jump = `<button class="report-jump" data-go="report-jump" data-key="${target}">${label}${down}</button>`;
    return { status, window, report, priority, jump };
}

export function alerts(ctx, sections = alertSections(ctx)) {
    const { status, window, report, priority } = sections;
    const official = officialPanel(ctx, status);
    const risks = riskPanel(ctx, window, report);
    return `<div class="guidance-detail alerts" role="region" aria-label="预警和天气风险详情" data-go="guide-reading" tabindex="0">
        ${priority ? official + risks : risks + official}
    </div>`;
}
