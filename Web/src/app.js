import { skyWash, installWeather } from './atmosphere.js';
import { solarAt } from './ephemeris.js';
import { escape, makeFormat, valid } from './format.js';
import { snapshotAt } from './snapshot.js';
import { down, gear, icon, refresh, chevron, tabIcons, cond } from './icons.js';
import { home, hourly, hourReadout, daily, overview, dayDetail, conditions, alertSections, alerts, clothing } from './forecast.js';
import { lunarDetail, marineDetail, sky, solarDetail } from './sky.js';
import { air, airStart, previewAirPoint } from './air.js';
import { mapCard } from './home.js';
import { fields, projection, moveProbe } from './day-chart.js';
import { mountRadar } from './radar.js';
import { defaults, presets, readStored, persist, samePlace } from './preferences.js';
import { supportsChina } from './cma.js';
import { officialStatus, nextOfficialChange } from './alerts.js';
import { chinaLink } from './china-places.js';
import { createPanels } from './panels.js';
import { WeatherSession } from './session.js';
import { enableArrows } from './navigation.js';

const $ = (selector) => document.querySelector(selector);
const stage = $('#frame'),
    main = $('main'),
    footer = $('footer'),
    nav = $('nav');
const mark = $('.logo svg').outerHTML;
const aboutIcon = icon(
    '<circle cx="16" cy="16" r="12.5"/><path d="M16 14v9M14 14h2m-2 9h4M16 9h.1" stroke-width="2.5"/>'
);
const tabs = { home: '此刻', hourly: '24 小时', daily: '未来 10 天', radar: '降水雷达', sky: '天文' };
const titles = {
    ...tabs,
    air: '空气质量',
    sun: '太阳轨迹与昼长',
    moon: '月相日历',
    marine: '近海状况',
    day: '每日详情',
    conditions: '实况详情',
    clothing: '穿衣指数',
    alerts: '天气预警'
};
const parent = {
    day: 'daily',
    conditions: 'home',
    clothing: 'home',
    alerts: 'home',
    air: 'home',
    sun: 'sky',
    moon: 'sky',
    marine: 'sky'
};
const views = {
    home,
    hourly,
    daily,
    sky,
    conditions,
    clothing,
    day: dayDetail,
    moon: lunarDetail,
    sun: solarDetail,
    marine: marineDetail
};
const sample = window.__RAYN_REVIEW__ || null;
const initial = sample ? { prefs: { ...defaults }, saved: [] } : readStored();
const source = sample ? Object.values(sample.cities).map((d) => d.location) : presets;
// Resolve a link once. Neither a selected place nor a search query belongs in
// copied URLs or later navigation entries, including when the lookup misses.
function readLinkedPlace() {
    const url = new URL(location.href);
    const key = url.searchParams.get('city');
    if (key !== null) {
        url.searchParams.delete('city');
        try {
            history.replaceState(history.state, '', url.href);
        } catch {
            // A local file viewer may forbid changes to the document URL.
        }
    }
    return key;
}
const startKey = readLinkedPlace();
const start =
    source.find((p) => p.id === startKey) ||
    (!sample && chinaLink(startKey)) ||
    initial.last ||
    source.find((p) => p.id === 'shanghai') ||
    source[0];
const route = () => (Object.hasOwn(titles, location.hash.slice(1)) ? location.hash.slice(1) : 'home');
const session = new WeatherSession({ sample, changed: schedule });
const state = Object.assign(session, {
    ...initial,
    page: route(),
    index: 0,
    metric: 'aqi',
    hourMetric: 'temperature',
    dayMetric: 'temperature',
    dayInstant: null
});
const sidebar = icon(
    '<rect x="2.5" y="5.5" width="27" height="21" rx="4"/><path d="M12 6v20M6 11h2m-2 5h2m-2 5h2"/>',
    'sidebar-mark'
);
const cityList = icon(
    '<path d="M4 8h1m-1 8h1m-1 8h1m6-16h17m-17 8h17m-17 8h17" stroke-width="2.6"/>',
    'city-list'
);
const mapIcon = icon('<path d="M3 8l9-4 8 4 9-4v20l-9 4-8-4-9 4ZM12 4v20m8-16v20"/>', 'map-mark');
const compact = matchMedia('(max-width:960px), (max-aspect-ratio:6/5)');
let current,
    weatherStop,
    radarStop,
    lastSky = '',
    lastRadar = '',
    timer,
    expiryTimer,
    frame = 0;
let skipFocus = false,
    pendingFocus = '',
    panelTrigger,
    navigating = false,
    pendingInstant,
    pendingReturn;
// Each scene controls its own scroll containers. Letting the browser
// auto-restore the document before the scene is mounted jumps to the top.
try {
    history.scrollRestoration = 'manual';
} catch {
    /* Optional in file viewers. */
}
const save = () => !!sample || persist(state.prefs, state.saved, state.place);

function resize() {
    document.body.classList.toggle('compact', compact.matches);
    const canvas = $('#atmosphere');
    const ratio = Math.min(window.devicePixelRatio || 1, 2304 / Math.max(innerWidth, innerHeight, 1));
    const width = Math.max(1, Math.round(innerWidth * ratio)),
        height = Math.max(1, Math.round(innerHeight * ratio));
    if (canvas.width !== width) canvas.width = width;
    if (canvas.height !== height) canvas.height = height;
    if (!compact.matches) stage.style.setProperty('--zoom', Math.min(innerWidth / 1920, innerHeight / 1080));
    if (current) renderSky(current);
}
resize();
window.addEventListener('resize', resize);
compact.addEventListener('change', resize);
const panels = createPanels({
    state,
    save: () => {
        if (current?.page === 'home') renderPages(current);
        return save();
    },
    show: showPanel,
    dismiss: dismissPanel,
    choose: (place) => dismissPanel(true, place),
    change: (key, value) => {
        state.prefs[key] = value;
        schedule('settings');
        return save();
    },
    afterClose: () => {
        if (!panels.active && panelTrigger && !navigating) restoreFocus(panelTrigger);
        panelTrigger = null;
    }
});

// Dialog entries share the scene URL. Browser Back, Escape and the panel
// controls all use the same stack. A city is applied after closing its stack.
let pendingPlace,
    waitingForHistory = false,
    cityFocus = false;
function showPanel(name) {
    const depth = history.state?.depth || 0;
    if (!depth) rememberPosition();
    try {
        history.pushState({ ...history.state, overlay: name, depth: depth + 1 }, '');
    } catch {
        /* History is optional for file viewers. */
    }
    panels.open(name, depth > 0);
}
function dismissPanel(all = false, place = null) {
    if (waitingForHistory) return;
    const depth = history.state?.depth;
    if (depth) {
        waitingForHistory = true;
        pendingPlace = place;
        history.go(all ? -depth : -1);
    } else {
        panels.close();
        if (place) select(place);
    }
}
function signature(b) {
    const { go, index, key, instant } = b.dataset;
    return [go, go === 'day-step' ? '' : (instant ?? index), key].join('/');
}
function focusToken(node) {
    if (!node?.dataset.go) return null;
    const pool = [...stage.querySelectorAll('[data-go]')];
    const matches = pool.filter((b) => signature(b) === signature(node));
    return { key: signature(node), number: matches.indexOf(node) };
}
function restoreFocus(token) {
    if (!token) return;
    const pool = [...stage.querySelectorAll('[data-go]')];
    let node = pool.filter((b) => signature(b) === token.key)[token.number];
    if (!node && /^(point|day|aqpoint)\//.test(token.key))
        node = main.querySelector('button[data-go="' + token.key.split('/')[0] + '"][aria-pressed=true]');
    if (node?.disabled && node.dataset.go === 'day-step')
        node = main.querySelector('[data-go="day-step"]:not(:disabled)');
    if (!node?.getClientRects().length) return false;
    node.focus({ preventScroll: true });
    return document.activeElement === node;
}
function clock() {
    return sample && state.d ? state.d.fetchedAt : Date.now() / 1000;
}
// Load the local geography independently of the forecast. A slow
// connection or a missing optional asset still leaves every scene usable.
// The standalone HTML build inlines this import, including the vector data.
let drawAtlas,
    atlasPending = false,
    atlasFailed = false;
function prepareAtlas() {
    if (drawAtlas || atlasPending || atlasFailed) return;
    atlasPending = true;
    import('./atlas.js')
        .then((module) => {
            drawAtlas = module.atlas;
        })
        .catch(() => {
            atlasFailed = true;
        })
        .finally(() => {
            atlasPending = false;
            // Only patch the map. Re-rendering every forecast button here
            // would discard an in-progress gesture or a live focus target.
            const card = main.querySelector('.map-link');
            if (card && state.page === 'home' && current?.generation === state.generation) {
                const template = document.createElement('template');
                template.innerHTML = mapCard({ ...current, drawAtlas, atlasFailed });
                const resolved = template.content.firstElementChild;
                card.setAttribute('aria-label', resolved.getAttribute('aria-label'));
                card.replaceChildren(...resolved.childNodes);
            }
        });
}

function context() {
    const { d, place, prefs, page, index, metric, airState, alertState, marineState } = state;
    const f = makeFormat(d?.timezoneIdentifier || place.timezoneIdentifier, prefs);
    const now = clock();
    if (page === 'home') prepareAtlas();
    const ctx = {
        drawAtlas,
        atlasFailed,
        generation: state.generation,
        f,
        now,
        place,
        page,
        index,
        metric,
        airState,
        hourMetric: state.hourMetric,
        dayMetric: state.dayMetric,
        dayInstant: state.dayInstant,
        sampleRadar: sample?.radar,
        sampleMode: !!sample,
        forecastState: state.forecastState,
        notices: state.extra,
        chinaState: state.chinaState,
        alertState,
        marineState,
        ...snapshotAt(d, now)
    };
    if (page === 'home' || page === 'alerts') ctx.official = officialStatus(ctx);
    return ctx;
}
// The city page control only traverses places the user already chose.
// It never polls other cities in the background.
function cityPages() {
    const items = sample ? source : state.saved;
    return items.some((p) => samePlace(p, state.place)) ? items : [state.place, ...items];
}
// Bind controls to the exact entries that produced their visible labels.
// Avoid copying coordinates or location history into DOM attributes.
const cityTargets = new WeakMap();
let pageButtons = '';
function renderPages(ctx) {
    const pages = $('#city-pages');
    if (ctx.page !== 'home') {
        if (pageButtons) pages.replaceChildren();
        pageButtons = '';
        return;
    }
    const list = cityPages();
    const index = Math.max(
        0,
        list.findIndex((p) => samePlace(p, ctx.place))
    );
    const first = Math.max(0, Math.min(list.length - 6, index - 2));
    const buttons =
        list.length < 2
            ? `<button class="next-sun" data-go="sky" data-key="toolbar">${tabIcons.sky}天文</button>`
            : list
                  .slice(first, first + 6)
                  .map(
                      (p, i) =>
                          `<button data-go="city-page" data-index="${first + i}" aria-label="切换至${escape(p.name)}" aria-pressed="${index === first + i}"><i></i></button>`
                  )
                  .join('');
    if (buttons !== pageButtons) {
        pages.innerHTML = buttons;
        pageButtons = buttons;
    }
    for (const button of pages.querySelectorAll('[data-go=city-page]'))
        cityTargets.set(button, list[Number(button.dataset.index)]);
}
function renderHeader(ctx) {
    const { page, place, f, now } = ctx,
        logo = $('.logo');
    const home = page === 'home';
    if (
        logo.classList.contains('city') !== home ||
        logo.dataset.id !== place.id ||
        logo.dataset.name !== place.name
    ) {
        logo.innerHTML = home
            ? sidebar + cityList + `<span class="sr-only">${escape(place.name)}</span>`
            : mark + `<span class="place-name">${escape(place.name)}</span>${down}`;
        logo.title = '切换城市';
        logo.classList.toggle('city', home);
        logo.dataset.id = place.id;
        logo.dataset.name = place.name;
        logo.setAttribute('aria-label', '切换城市，当前' + place.name);
    }
    let active = page;
    while (parent[active]) active = parent[active];
    for (const btn of nav.querySelectorAll('button')) {
        const selected = btn.dataset.go === active;
        btn.classList.toggle('selected', selected);
        if (selected) btn.setAttribute('aria-current', 'page');
        else btn.removeAttribute('aria-current');
    }
    stage.dataset.light = ctx.daylight ? 'day' : 'night';
    stage.dataset.clock = f.twelve ? '12' : '24';
    $('.place-date').textContent = f.month(now) + ' ' + f.day(now);
    $('.clock time').textContent = f.time(now);
    $('.clock time').dateTime = new Date(now * 1000).toISOString();
    document.title = `${place.name} · ${titles[page]} · RAYN 天气`;
    main.setAttribute('aria-label', titles[page]);
    stage.dataset.page = page;
    document.body.classList.toggle('weather-home', home);
    stage.classList.toggle('has-weather', !!ctx.d);
    stage.dataset.sample = sample ? 'true' : 'false';
    renderPages(ctx);
    const c = ctx.expired ? null : ctx.d?.current;
    const compactLabel = $('#collapsed');
    compactLabel.innerHTML =
        home && c
            ? `<span>${escape(place.name)}</span><span>${f.degree(c.temperature)}<i></i>${cond(c.weatherCode, c.isDay, c.visibility)}</span>`
            : '';
    compactLabel.hidden = !home || !c;
    const stamp = $('.freshness');
    const stale = ctx.d && (state.forecastState === 'failed' || now - ctx.d.fetchedAt > 1800);
    const last = ctx.d?.updatedAt;
    const time = valid(last) && f.short(last) !== f.short(now) ? f.md(last) + ' ' + f.time(last) : f.time(last);
    stamp.textContent = sample ? '离线样张' : ctx.expired ? '数据已过期' : stale ? '数据时间 ' + time : '';
    stamp.hidden = !home || !stamp.textContent;
}
function updateHourArrows() {
    const strip = $('.hours');
    if (!strip) return;
    strip.parentElement.classList.toggle('has-prev', strip.scrollLeft > 2);
    strip.parentElement.classList.toggle('has-next', strip.scrollLeft + strip.clientWidth < strip.scrollWidth - 2);
}

function scrollHours(forward) {
    const strip = $('.hours');
    if (!strip) return;
    const step = strip.querySelector('.hour')?.clientWidth || 0;
    const distance = strip.clientWidth - step;
    strip.scrollBy({
        left: Math.max(step, distance) * (forward ? 1 : -1),
        behavior: state.prefs.motion && !matchMedia('(prefers-reduced-motion:reduce)').matches ? 'smooth' : 'auto'
    });
}

function compactHeader() {
    const hero = $('.hero');
    const scrolled = !!hero && hero.getBoundingClientRect().bottom < 84;
    if (stage.classList.contains('scrolled') !== scrolled) stage.classList.toggle('scrolled', scrolled);
}
window.addEventListener('scroll', compactHeader, { passive: true });
window.addEventListener('resize', compactHeader);
window.addEventListener('resize', updateHourArrows);
main.addEventListener(
    'scroll',
    (event) => {
        if (event.target.matches('.hours')) updateHourArrows();
    },
    { capture: true, passive: true }
);

function renderSky({ d: source, now, page, expired }) {
    const d = expired ? null : source;
    const { prefs } = state;
    const signature = d
        ? [
              d.location.id,
              d.location.latitude,
              d.location.longitude,
              d.fetchedAt,
              Math.floor(now / 300),
              page !== 'home',
              compact.matches,
              prefs.motion,
              prefs.intensity,
              prefs.lightning
          ].join('-')
        : '';
    if (signature === lastSky) return;
    lastSky = signature;
    weatherStop?.();
    if (!d) {
        $('#sky').style.background = '';
        return;
    }
    const scene = { ...d, ...solarAt(now, d.location) };
    $('#sky').style.background = skyWash(scene, { detailMode: page !== 'home', portrait: compact.matches });
    weatherStop = installWeather($('#atmosphere'), scene, {
        motion: prefs.motion,
        intensity: prefs.intensity,
        lightningEnabled: prefs.lightning
    });
}
function renderFooter({ d, f, now, page: scene, expired, airExpired, marineExpired }) {
    // A direct link can fail before the first forecast arrives. The footer
    // and Retry must both describe that request, even inside a detail route.
    const page = d || scene === 'radar' ? scene : 'forecast';
    const radar = page === 'radar';
    const qweather = state.qweather && !radar && page !== 'air' && page !== 'marine';
    let data = d,
        status = state.forecastState,
        source = qweather ? '和风天气' : 'Open-Meteo · CC BY 4.0';
    if (page === 'air') {
        data = d?.airQuality;
        status = state.airState;
        source = 'CAMS ENSEMBLE · Open-Meteo · CC BY 4.0';
    }
    if (page === 'marine') {
        data = d?.marine;
        status = state.marineState;
        source = 'Marine · Open-Meteo · CC BY 4.0';
    }
    if (page === 'home' && d?.airQuality)
        source = (qweather ? '和风天气 · ' : '') + 'CAMS · Open-Meteo · CC BY 4.0';
    if (['sky', 'moon'].includes(page)) source = 'NASA / LRO · ' + source;
    if (radar) source = '雷达数据来源与说明';
    const stamp = (t) => (f.short(t) === f.short(now) ? f.time(t) : f.md(t) + ' ' + f.time(t));
    const historical =
        page === 'air' ? airExpired : page === 'marine' ? marineExpired : expired;
    const outdated =
        historical ||
        status === 'failed' ||
        (valid(data?.fetchedAt) && now - data.fetchedAt > (page === 'air' ? 7200 : 1800));
    const color = sample ? 'sample' : outdated ? 'stale' : status === 'loading' ? 'loading' : '';
    const label = sample
        ? '离线样张'
        : status === 'loading'
          ? '更新中'
          : historical
            ? '数据已过期'
            : outdated
              ? '更新失败'
              : status === 'unsupported'
                ? '暂无数据'
                : data
                  ? '已更新'
                  : '正在连接';
    const statusLine = `<span class="status row ${color}"><i></i>${scene === 'alerts' && !sample ? '天气' : ''}${label}</span>`;
    let info = valid(data?.fetchedAt)
        ? `<span>${sample && (page !== 'home' || compact.matches) ? f.month(data.fetchedAt) + ' ' : outdated ? '上次成功 ' : ''}${stamp(data.fetchedAt)}</span>`
        : '';
    if (valid(data?.updatedAt)) info += `<i></i><span>数据时间 ${stamp(data.updatedAt)}</span>`;
    const button =
        sample || radar
            ? ''
            : `<button class="refresh" data-go="refresh" aria-label="刷新数据" title="刷新数据" ${status === 'loading' ? 'disabled' : ''}>${refresh}</button>`;
    const left = radar
        ? `<span class="row status ${sample ? 'sample' : ''}"><i></i>${sample ? '离线样张' : '历史回波'} · ${escape(state.place.name)}</span>`
        : statusLine + info + button;
    const brand = page === 'home' ? `<span class="row brand" aria-hidden="true">${mark} RAYN</span>` : '';
    const attribution = source.replace('和风天气', '<a href="https://www.qweather.com/" target="_blank" rel="noopener noreferrer">和风天气</a>').replace(
        'Open-Meteo',
        '<a href="https://open-meteo.com/" target="_blank" rel="noopener noreferrer">Open-Meteo</a>'
    );
    const credits = qweather ? (d?.forecastCredits ?? []).map((text) =>
        text === 'https://developer.qweather.com/attribution.html'
            ? '<a href="https://developer.qweather.com/attribution.html" target="_blank" rel="noopener noreferrer">数据归属</a>'
            : escape(text)
    ) : [];
    footer.innerHTML = `<div class="row">${brand}${left}</div><div class="row meta">
      ${radar ? '' : `<span class="credits">${[attribution, ...credits].join(' · ')}</span>`}
      <button class="source" data-go="about" aria-label="数据来源与隐私，${source}" title="数据来源与隐私">${radar ? source : aboutIcon}</button>
      <button class="unit" data-go="unit" aria-label="切换温度单位，当前${f.unit}">${f.unit}</button></div>`;
}

function empty(title, message = '', retry = '', button = '重试') {
    return `<section class="empty" role="status"><h1>${escape(title)}</h1>
        ${message ? `<p>${escape(message)}</p>` : ''}
        ${
            retry
                ? `<div class="row"><button class="action primary" data-go="${retry}">${button}</button>
            <button class="action" data-go="city">切换城市</button></div>`
                : '<div class="loading-bar"></div><button class="action" data-go="city">切换城市</button>'
        }
    </section>`;
}

function renderView(ctx) {
    const { d, page, f, index, metric, place } = ctx;
    const alertEntry = page === 'home' ? '<button class="action alerts-link" data-go="alerts">查看天气预警</button>' : '';
    if (!d && page !== 'alerts') {
        const failed = state.forecastState === 'failed';
        const message = failed
            ? empty('暂时无法获取' + place.name + '的天气', state.qweather
                ? '请检查网络、和风凭据、服务额度及浏览器跨域权限，或在设置中切回 Open-Meteo。'
                : '请检查网络连接后重试，或选择其他城市。', 'refresh')
            : empty('正在获取' + place.name + '的天气');
        return message + (failed ? alertEntry : '');
    }
    const reports = page === 'alerts' ? alertSections(ctx) : null;
    const head = parent[page]
        ? `<div class="subhead ${page === 'air' ? 'air-top' : ''}">
        <button class="back" data-go="back" aria-label="返回">${chevron}</button><h1>${titles[page]}</h1>${reports?.jump ?? ''}</div>`
        : '';
    if (reports) return head + alerts(ctx, reports);
    const dated = (t) => f.month(t) + ' ' + f.time(t);
    if (ctx.expired && ['home', 'hourly', 'daily', 'day', 'conditions', 'clothing'].includes(page)) {
        const c = d.current;
        const summary =
            dated(d.updatedAt) +
            '　' +
            f.degree(c.temperature) +
            '　' +
            cond(c.weatherCode, c.isDay, c.visibility);
        return (
            head +
            empty(
                place.name + ' · 上次天气记录',
                summary,
                state.forecastState === 'loading' ? null : 'refresh',
                '刷新天气'
            ) + alertEntry
        );
    }
    if (page === 'air') {
        if (ctx.airExpired && state.airState !== 'loading')
            return (
                head +
                empty('空气质量数据已过期', '上次数据时间 ' + dated(state.d.airQuality.updatedAt), 'retry-air')
            );
        if (!d.airQuality)
            return (
                head +
                (state.airState === 'loading'
                    ? empty('正在读取空气质量')
                    : empty('暂无空气质量数据', '', 'retry-air'))
            );
        return head + air(d, index, metric, f.time, ctx.now);
    }
    return head + views[page](ctx);
}

const scrollAreas = ['.hours', '.date-strip', '.plot-scroll', '.wave-scroll', '.air-hours', '.guidance-detail'];
// Keep unchanged cards in the document during a clock tick or a late
// supplement. Replacing them mid-gesture drops pointer capture and focus.
function renderContent(ctx) {
    const markup = renderView(ctx);
    if (navigating || ctx.page !== 'home' || !main.querySelector('.forecast-panels')) {
        main.innerHTML = markup;
        return;
    }
    const fragment = document.createElement('template');
    fragment.innerHTML = markup;
    const currentCards = main.querySelectorAll('.hero,.forecast-panels > *');
    const nextCards = fragment.content.querySelectorAll('.hero,.forecast-panels > *');
    if (!nextCards.length || currentCards.length !== nextCards.length) {
        main.replaceChildren(fragment.content);
        return;
    }
    const track = main.querySelector('.hours-track');
    const nextTrack = fragment.content.querySelector('.hours-track');
    if (track && nextTrack) nextTrack.className = track.className;
    nextCards.forEach((card, i) => {
        if (!card.isEqualNode(currentCards[i])) currentCards[i].replaceWith(card);
    });
}

// Both live refreshes and Back/Forward can move the forecast window. Keep
// absolute instants so a clock change cannot silently change the selection.
function selectionTime(ctx, page, index) {
    if (!ctx?.d || ctx.generation !== state.generation) return;
    if (page === 'hourly') return ctx.hours[index]?.time;
    if (page === 'daily' || page === 'day') return ctx.days[index]?.date;
    if (page === 'air') {
        const first = airStart(ctx.d.airQuality, ctx.now);
        if (valid(first)) return first + index * 3600;
    }
}
function selectionIndex(ctx, instant) {
    if (ctx.page === 'air') {
        const first = airStart(ctx.d.airQuality, ctx.now);
        const index = (instant - first) / 3600;
        return valid(first) && Number.isInteger(index) ? Math.min(23, Math.max(0, index)) : 0;
    }
    const index =
        ctx.page === 'hourly'
            ? ctx.hours.findIndex((h) => h.time === instant)
            : ctx.days.findIndex((day) => day.date === instant);
    return Math.max(0, index);
}

function render(reason) {
    const previous = focusToken(document.activeElement);
    const offsets = scrollAreas.map((k) => [$(k)?.scrollLeft || 0, $(k)?.scrollTop || 0]);
    const prior = current;
    current = context();
    clearTimeout(expiryTimer);
    const cutoff = nextOfficialChange(current.official);
    if (valid(cutoff) && !document.hidden)
        expiryTimer = setTimeout(() => schedule('clock'), Math.max(1, Math.ceil(cutoff * 1000 - Date.now())));
    const { page, d, f } = current;
    const instant = navigating ? pendingInstant : selectionTime(prior, page, state.index);
    if (d && valid(instant)) state.index = current.index = selectionIndex(current, instant);
    if (page === 'day' && current.days.length) {
        state.index = current.index = Math.min(state.index, current.days.length - 1);
        current.dayChart = projection(current, state.dayMetric);
    }
    renderHeader(current);
    if (panels.active && panels.page === 'city') panels.updateCurrent();
    renderSky(current);
    renderFooter(current);
    const radar =
        page === 'radar' ? [state.generation, f.zone, state.prefs.twelve, state.prefs.motion].join(':') : '';
    if (lastRadar !== radar) {
        radarStop?.();
        radarStop = null;
        lastRadar = radar;
    }
    if (radar) {
        if (!radarStop)
            radarStop = mountRadar(main, d ?? { location: state.place }, {
                time: f.time,
                motion: state.prefs.motion,
                sample: sample?.radar
            });
    } else {
        // The daily slider uses native pointer capture. Late air, alert and
        // clock events cannot change a dated curve, so leave it mounted.
        const stableDay =
            page === 'day' &&
            !navigating &&
            prior?.page === page &&
            prior.d?.daily === d?.daily &&
            prior.days[prior.index]?.date === current.days[current.index]?.date &&
            current.dayChart?.cursor === prior.dayChart?.cursor &&
            current.expired === prior.expired &&
            [...reason].every((key) => ['air', 'marine', 'alerts', 'clock'].includes(key));
        if (!stableDay) renderContent(current);
        if (!navigating) scrollAreas.forEach((k, i) => $(k)?.scrollTo(...offsets[i]));
        if (page === 'day') {
            const chip = $('.date-strip [aria-pressed=true]');
            const strip = chip?.parentElement;
            if (chip && strip) {
                const offset = chip.offsetLeft - strip.scrollLeft;
                if (offset < -0.5 || offset + chip.offsetWidth > strip.clientWidth + 0.5 || navigating) {
                    const center = chip.offsetLeft - (strip.clientWidth - chip.offsetWidth) / 2;
                    strip.scrollTo({ left: center, behavior: 'auto' });
                }
            }
        }
    }
    if (!panels.active) {
        if (cityFocus && (d || state.forecastState === 'failed')) {
            cityFocus = false;
            window.scrollTo(0, 0);
            ($('.city') || $('.logo')).focus({ preventScroll: true });
        } else if (navigating) {
            window.scrollTo(0, 0);
            $('#announcement').textContent = state.place.name + ' ' + titles[page];
            const target = pendingFocus ? $(pendingFocus) : null;
            if (page === 'home' && pendingReturn && d && state.generation === pendingReturn.generation) {
                if (pendingReturn.compact === compact.matches) {
                    $('.hours')?.scrollTo(pendingReturn.hoursX, 0);
                    window.scrollTo(0, pendingReturn.y);
                }
                if (!restoreFocus(pendingReturn.focus) && !skipFocus) $('.city')?.focus({ preventScroll: true });
            } else if (d && target) {
                if (!skipFocus) target.focus({ preventScroll: true });
                target.scrollIntoView({ block: 'nearest', inline: 'center' });
            } else if (!skipFocus)
                (main.querySelector('.back') || $('.city') || $('nav .selected'))?.focus({ preventScroll: true });
        } else if (!reason.has('pointer')) restoreFocus(previous);
    }
    compactHeader();
    updateHourArrows();
    skipFocus = false;
    navigating = false;
    pendingFocus = '';
    pendingInstant = undefined;
    pendingReturn = null;
    if ((page === 'sky' || page === 'marine') && d) state.marine();
    if (page === 'alerts' && !document.hidden) state.china();
}
const reasons = new Set();
function schedule(reason) {
    reasons.add(reason);
    if (!frame)
        frame = requestAnimationFrame(() => {
            frame = 0;
            const copy = new Set(reasons);
            reasons.clear();
            render(copy);
        });
}

// Generations restart at page load. Scope them to this document so restoring
// browser history never requires saving a location or query.
const historyScope = crypto.getRandomValues(new Uint32Array(2)).join('.');
const visit = () => historyScope + ':' + state.generation;
function writeHistory(mode, from = null, position = null) {
    try {
        history[mode + 'State'](
            {
                rayn: true,
                page: state.page,
                visit: visit(),
                index: state.index,
                instant: selectionTime(current, state.page, state.index),
                metric: state.metric,
                from,
                position,
                ...(state.page === 'day' ? { dayMetric: state.dayMetric, dayInstant: state.dayInstant } : {})
            },
            '',
            '#' + state.page
        );
    } catch {
        /* Sandboxed file previews can disable History. In-app back still works. */
    }
}
function rememberPosition(trigger = document.activeElement) {
    if (!history.state?.rayn || history.state.page !== state.page) return;
    // Store an anonymous button token, never the user's location or query.
    const position =
        state.page === 'home'
            ? {
                  focus: focusToken(trigger),
                  y: window.scrollY,
                  hoursX: $('.hours')?.scrollLeft || 0,
                  compact: compact.matches,
                  generation: state.generation
              }
            : null;
    writeHistory('replace', history.state.from, position);
}
function go(
    page,
    { index = 0, metric = 'aqi', back = false, pointer = false, replace = false, entry = null, trigger } = {}
) {
    if (!Object.hasOwn(titles, page)) return;
    const previous = state.page;
    if (!back) rememberPosition(trigger);
    pendingInstant = back ? entry?.instant : undefined;
    pendingReturn = back && page === 'home' ? entry?.position : null;
    state.page = page;
    state.index = Math.max(0, index || 0);
    state.metric = metric;
    if (page === 'day') {
        const key = entry?.dayMetric ?? trigger?.dataset.key;
        state.dayMetric = Object.hasOwn(fields, key) ? key : 'temperature';
        state.dayInstant = entry?.dayInstant ?? null;
    }
    navigating = true;
    skipFocus = pointer;
    pendingFocus =
        page === 'hourly'
            ? '[data-go=point][aria-pressed=true]'
            : page === 'daily'
              ? '[data-go=day][aria-pressed=true]'
              : page === 'day' && previous === 'moon'
                ? '.day-moon'
                : page === 'home' && previous === 'air'
                  ? '.air-link'
                  : page === 'home' && previous === 'conditions'
                    ? '.reading'
                    : page === 'sky' && ['sun', 'moon', 'marine'].includes(previous)
                      ? `.sky-summary [data-go="${previous}"]`
                      : '';
    if (page === 'air' && valid(pendingInstant)) pendingFocus = '[data-go=aqpoint][aria-pressed=true]';
    if (!back)
        writeHistory(
            replace || previous === page ? 'replace' : 'push',
            previous === page ? history.state?.from : replace ? null : previous
        );
    if (back && entry?.metric) state.metric = entry.metric;
    schedule('route');
}
function back(pointer = false) {
    if (panels.active) {
        dismissPanel();
        return;
    }
    if (history.state?.rayn && history.state.from && history.state.page === state.page) {
        history.back();
    } else if (parent[state.page] || state.page !== 'home') {
        go(parent[state.page] || 'home', { pointer, replace: true });
    }
}
function select(place, page = state.page) {
    if (page === state.page && state.d && place.id === state.place.id && samePlace(place, state.place)) return;
    const keepDay = page === 'day' && state.page === 'day';
    state.select(place);
    go(page, {
        pointer: true,
        replace: true,
        metric: state.metric,
        ...(keepDay ? { index: state.index, entry: { dayMetric: state.dayMetric } } : {})
    });
    panelTrigger = null;
    cityFocus = true;
    save();
}
window.addEventListener('popstate', (event) => {
    waitingForHistory = false;
    const entry = event.state?.rayn ? event.state : null;
    if (entry?.overlay) {
        panels.open(entry.overlay, entry.depth > 1);
        return;
    }
    if (panels.active) {
        panels.close();
        const place = pendingPlace;
        pendingPlace = null;
        if (place) {
            select(place);
            return;
        }
        if (route() === state.page) return;
    }
    const page = route();
    let restore = entry?.visit === visit() && entry.page === page ? entry : null;
    if (restore && state.page === 'day' && page === 'daily') {
        // Browsing dates inside a detail updates the parent list selection.
        restore = { ...restore, index: state.index, instant: selectionTime(current, 'day', state.index) };
    }
    go(page, { index: restore?.index, back: true, entry: restore });
});

function selectPoint(button) {
    if (!current) return;
    const i = Number(button.dataset.index);
    const kind = button.dataset.go;
    if (!Number.isInteger(i) || state.index === i) return;
    if (kind === 'point' && state.page === 'hourly' && current.hours[i] && $('.hour-readout')) {
        $('.hour-readout').innerHTML = hourReadout(current.hours[i], current.f);
    } else if (kind === 'aqpoint' && state.page === 'air') {
        previewAirPoint(button);
    } else if (kind === 'day' && state.page === 'daily' && current.days[i] && $('.day-overview')) {
        $('.day-overview').innerHTML = overview(current.days[i], current.f);
    } else return;
    main.querySelector(`[data-go="${kind}"][aria-pressed=true]`)?.setAttribute('aria-pressed', 'false');
    button.setAttribute('aria-pressed', 'true');
    state.index = i;
}
function preview(event) {
    const b = event.target.closest('button');
    if (b) selectPoint(b);
}
function updateProbe(index) {
    if (state.page !== 'day' || !current?.dayChart) return;
    const t = moveProbe(main, current.dayChart, index, current.f);
    if (valid(t)) {
        state.dayInstant = t;
        current.dayChart.cursor = index;
    }
}

main.addEventListener('input', (event) => {
    if (event.target.matches('.probe-input')) updateProbe(Number(event.target.value));
});
main.addEventListener('change', (event) => {
    const select = event.target;
    if (select.matches('select[data-go=chart-field]') && Object.hasOwn(fields, select.value)) {
        state.dayMetric = select.value;
        rememberPosition();
        schedule('chart');
    }
});
// Some WebKit versions report zero movementX/Y even while a mouse moves.
// Keep the cursor stable after a keyboard selection or a DOM refresh.
// Touch-only WebKit can also emit a synthetic mouse move after scrolling.
const hover = matchMedia('(any-hover: hover)');
let mouseX, mouseY;
main.addEventListener('pointermove', (event) => {
    if (!hover.matches || event.pointerType !== 'mouse' || event.buttons) return;
    const { clientX: x, clientY: y } = event;
    if (x === mouseX && y === mouseY) return;
    mouseX = x;
    mouseY = y;
    const input = event.target;
    if (!input.matches('.probe-input')) return preview(event);
    const rect = input.parentElement.getBoundingClientRect();
    const count = Number(input.max) + 1;
    const i = Math.min(count - 1, Math.max(0, Math.floor(((x - rect.left) * count) / rect.width)));
    if (Number(input.value) !== i) updateProbe(i);
});
main.addEventListener('focusin', preview);

stage.addEventListener('click', (event) => {
    const b = event.target.closest('button[data-go]');
    if (!b || b.disabled) return;
    const { go: action, index, key } = b.dataset;
    const i = Number(index) || 0,
        pointer = event.detail > 0;
    if (Object.hasOwn(titles, action)) {
        go(action, { index: i, pointer, trigger: b });
        return;
    }
    switch (action) {
        case 'back':
            back(pointer);
            break;
        case 'city':
        case 'about':
        case 'settings':
            panelTrigger = focusToken(b);
            showPanel(action);
            break;
        case 'city-page': {
            const item = cityTargets.get(b);
            if (item && !samePlace(item, state.place)) select(item, 'home');
            break;
        }
        case 'report-jump': {
            const title = key === 'risk' ? $('.risk-reports h2') : $('.official-reports h2');
            title?.focus({ preventScroll: true });
            title?.scrollIntoView({ block: 'start' });
            break;
        }
        case 'hour-scroll':
            scrollHours(key === 'next');
            break;
        case 'hour-metric':
            state.hourMetric = key;
            schedule(pointer ? 'pointer' : 'hourMetric');
            break;
        case 'unit':
            state.prefs.fahrenheit = !state.prefs.fahrenheit;
            save();
            schedule('unit');
            break;
        case 'point':
        case 'aqpoint':
            selectPoint(b);
            break;
        case 'phase-date':
        case 'day-step':
        case 'calendar-day':
        case 'wave-hour':
            state.index = i;
            rememberPosition();
            schedule(pointer ? 'pointer' : 'selection');
            break;
        case 'pollutant':
            state.metric = key;
            rememberPosition();
            schedule(pointer ? 'pointer' : 'selection');
            if (pointer && compact.matches)
                requestAnimationFrame(() => $('.air-graph')?.scrollIntoView({ block: 'nearest' }));
            break;
        case 'nyradar':
            if (sample?.cities.newyork) select(sample.cities.newyork.location, 'radar');
            break;
        case 'refresh':
            if (state.page === 'home') atlasFailed = false;
            if (state.page === 'alerts' && supportsChina(state.place)) void state.fetch('china', true);
            if (!state.d) state.refresh(true);
            else if (state.page === 'marine') void state.fetch('marine');
            else if (state.page === 'air') void state.fetch('air');
            else if (state.page === 'alerts') {
                if (!supportsChina(state.place)) void state.fetch('alerts');
                void state.fetch('forecast');
            } else state.refresh(true);
            break;
        case 'retry-marine':
        case 'retry-air':
        case 'retry-china':
        case 'retry-alerts':
            void state.fetch(action.slice(6), true);
            break;
    }
});

// Give the horizontal drag to the forecast strip everywhere except the
// current reading. Keep the screen edge free for Safari's history gesture.
let drag;
main.addEventListener(
    'touchstart',
    (e) => {
        const point = e.touches[0];
        drag =
            e.touches.length === 1 &&
            e.target.closest('.hero') &&
            point.clientX > 28 &&
            point.clientX < innerWidth - 28
                ? { x: point.clientX, y: point.clientY }
                : null;
    },
    { passive: true }
);
main.addEventListener(
    'touchcancel',
    () => {
        drag = null;
    },
    { passive: true }
);
main.addEventListener(
    'touchend',
    (e) => {
        const start = drag;
        drag = null;
        if (!start || !e.changedTouches.length || state.page !== 'home') return;
        const { clientX, clientY } = e.changedTouches[0];
        const dx = clientX - start.x;
        if (Math.abs(dx) < Math.max(54, Math.abs(clientY - start.y) * 2)) return;
        const list = cityPages();
        const index = list.findIndex((p) => samePlace(p, state.place));
        const other = list[index + (dx < 0 ? 1 : -1)];
        if (other) select(other);
    },
    { passive: true }
);

enableArrows({ stage, back, panels });
$('button.gear').innerHTML = gear;
nav.innerHTML = Object.entries(tabs)
    .map(
        ([page, title]) =>
            `<button data-go="${page}" aria-label="${title}" title="${title}">${tabIcons[page]}${page === 'radar' ? mapIcon : ''}<span>${title}</span></button>`
    )
    .join('');
let reconnected = false;
function resume() {
    clearTimeout(timer);
    if (document.hidden || sample) return;
    const firstOnline = reconnected;
    reconnected = false;
    if (firstOnline) atlasFailed = false;
    state.refresh(firstOnline);
    if (state.page === 'alerts') state.china(firstOnline);
    if (firstOnline && (state.page === 'sky' || state.page === 'marine')) state.marine(true);
    schedule('clock');
    timer = setTimeout(resume, 60100 - (Date.now() % 60000));
}
document.addEventListener('visibilitychange', resume);
window.addEventListener('pagehide', () => {
    // Back/forward cache may keep a complete document alive after navigation.
    for (const input of document.querySelectorAll('.forecast-source input')) input.value = '';
    if (state.qweather) state.setForecastProvider(null, false);
});
window.addEventListener('pageshow', (e) => {
    if (e.persisted) {
        if (panels.active && panels.page !== 'city') panels.open(panels.page, history.state?.depth > 1);
        resume();
    }
});
window.addEventListener('online', () => {
    if (sample) return;
    reconnected = true;
    resume();
});
// Only show the control. Opening a shared link must never request a position.
const enterLocation = !sample && location.hash === '#locate';
state.select(start);
writeHistory('replace');
resume();
if (enterLocation) showPanel('city');
