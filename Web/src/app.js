import { skyWash, installWeather } from './atmosphere.js';
import { solarAt } from './ephemeris.js';
import { escape, makeFormat, outlook, valid } from './format.js';
import { down, gear, pin, chevron, refresh, tabIcons } from './icons.js';
import { home, hourly, hourReadout, daily, overview, dayDetail, conditions, alerts } from './forecast.js';
import { lunarDetail, marineDetail, sky, solarDetail } from './sky.js';
import { air, previewAirPoint } from './air.js';
import { mountRadar } from './radar.js';
import { defaults, presets, readStored, persist } from './preferences.js';
import { createPanels } from './panels.js';
import { WeatherSession } from './session.js';
import { enableArrows } from './navigation.js';

const $ = (selector) => document.querySelector(selector);
const stage = $('#frame'),
    main = $('main'),
    footer = $('footer'),
    nav = $('nav');
const mark = $('.logo svg').outerHTML;
const tabs = { home: '此刻', hourly: '24 小时', daily: '未来 10 天', radar: '降水雷达', sky: '天文' };
const titles = {
    ...tabs,
    air: '空气质量',
    sun: '太阳轨迹与昼长',
    moon: '月相日历',
    marine: '近海状况',
    day: '每日详情',
    conditions: '实况详情',
    alerts: '官方预警'
};
const parent = {
    day: 'daily',
    conditions: 'home',
    alerts: 'conditions',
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
    alerts,
    day: dayDetail,
    moon: lunarDetail,
    sun: solarDetail,
    marine: marineDetail
};
const sample = window.__RAYN_REVIEW__ || null;
const initial = sample ? { prefs: { ...defaults }, saved: [] } : readStored();
const source = sample ? Object.values(sample.cities).map((d) => d.location) : presets;
const startKey = new URLSearchParams(location.search).get('city');
const start =
    source.find((p) => p.id === startKey) || initial.last || source.find((p) => p.id === 'shanghai') || source[0];
const route = () => (Object.hasOwn(titles, location.hash.slice(1)) ? location.hash.slice(1) : 'home');
const session = new WeatherSession({ sample, changed: schedule });
const state = Object.assign(session, { ...initial, page: route(), index: 0, metric: 'aqi' });
const compact = matchMedia('(max-width:960px), (max-aspect-ratio:6/5)');
let current,
    weatherStop,
    radarStop,
    lastSky = '',
    lastRadar = '',
    timer,
    frame = 0;
let skipFocus = false,
    pendingFocus = '',
    panelTrigger,
    navigating = false,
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
    save,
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
    const pool = [...stage.querySelectorAll('button[data-go]')];
    const matches = pool.filter((b) => signature(b) === signature(node));
    return { key: signature(node), number: matches.indexOf(node) };
}
function restoreFocus(token) {
    if (!token) return;
    const pool = [...stage.querySelectorAll('button[data-go]')];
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
function context() {
    const { d, place, prefs, page, index, metric, airState, alertState, marineState } = state;
    const f = makeFormat(d?.timezoneIdentifier || place.timezoneIdentifier, prefs);
    const now = clock();
    return {
        d,
        f,
        now,
        place,
        page,
        index,
        metric,
        airState,
        alertState,
        marineState,
        ...(d ? outlook(d, now) : { days: [], hours: [] })
    };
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
        logo.innerHTML = (home ? pin : mark) + `<span class="place-name">${escape(place.name)}</span>${down}`;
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
}
function renderSky({ d, now, page }) {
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
function renderFooter({ d, f, now, page: scene }) {
    // A direct link can fail before the first forecast arrives. The footer
    // and Retry must both describe that request, even inside a detail route.
    const page = d || scene === 'radar' ? scene : 'forecast';
    const radar = page === 'radar';
    let data = d,
        status = state.forecastState,
        source = 'Open-Meteo · CC BY 4.0';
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
    if (page === 'alerts') {
        data = { fetchedAt: d?.alertsCheckedAt };
        status = state.alertState;
        source = 'NOAA · National Weather Service';
    }
    if (page === 'home' && d?.airQuality) source = 'CAMS · Open-Meteo · CC BY 4.0';
    if (['sky', 'moon'].includes(page)) source = 'NASA / LRO　·　Open-Meteo · CC BY 4.0';
    if (radar) source = '雷达数据来源与说明';
    const stamp = (t) => (f.short(t) === f.short(now) ? f.time(t) : f.md(t) + ' ' + f.time(t));
    const outdated =
        status === 'failed' || (valid(data?.fetchedAt) && now - data.fetchedAt > (page === 'air' ? 7200 : 1800));
    const color = sample ? 'sample' : outdated ? 'stale' : status === 'loading' ? 'loading' : '';
    const label = sample
        ? '离线样张'
        : status === 'loading'
          ? '更新中'
          : outdated
            ? '更新失败'
            : status === 'unsupported'
              ? '暂无数据'
              : page === 'alerts'
                ? '已查询'
                : data
                  ? '已更新'
                  : '正在连接';
    const statusLine = `<span class="status row ${color}"><i></i>${label}</span>`;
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
    footer.innerHTML = `<div class="row">${brand}${left}</div><div class="row meta">
      <button class="source" data-go="about" aria-label="数据来源与隐私，${source}">${source}</button>
      <button class="unit" data-go="unit" aria-label="切换温度单位，当前${f.unit}">${f.unit}</button></div>`;
}

function empty(title, message = '', retry = '', button = '重试') {
    return `<section class="empty" role="status"><h1>${escape(title)}</h1>
        ${message ? `<p>${escape(message)}</p>` : ''}
        ${
            retry
                ? `<div class="row"><button class="action primary" data-go="${retry}">${button}</button>
            <button class="action" data-go="city">切换城市</button></div>`
                : '<div class="loading-bar"></div>'
        }
    </section>`;
}

function renderView(ctx) {
    const { d, page, f, index, metric, place } = ctx;
    if (!d) {
        const failed = state.forecastState === 'failed';
        return failed
            ? empty('暂时无法获取' + place.name + '的天气', '请检查网络连接后重试，或选择其他城市。', 'refresh')
            : empty('正在获取' + place.name + '的天气');
    }
    const head = parent[page]
        ? `<div class="subhead ${page === 'air' ? 'air-top' : ''}">
        <button class="back" data-go="back" aria-label="返回">${chevron}</button><h1>${titles[page]}</h1></div>`
        : '';
    if (page === 'air') {
        if (!d.airQuality)
            return (
                head +
                (state.airState === 'loading'
                    ? empty('正在读取空气质量')
                    : empty('暂无空气质量数据', '', 'retry-air'))
            );
        return head + air(d, index, metric, f.time);
    }
    return head + views[page](ctx);
}

const scrollAreas = ['.hours', '.plot-scroll', '.wave-scroll', '.air-hours', '.alerts'];
function render(reason) {
    const previous = focusToken(document.activeElement);
    const offsets = scrollAreas.map((k) => [$(k)?.scrollLeft || 0, $(k)?.scrollTop || 0]);
    const prior = current;
    current = context();
    const { page, d, f } = current;
    // A refresh can slide a forecast window even before the next timer tick.
    // Restore both the readout and keyboard focus by time, never by column.
    if (!navigating && d && prior?.d && prior.page === page) {
        if (page === 'hourly' || page === 'day' || page === 'daily') {
            const hourly = page === 'hourly';
            const rows = hourly ? 'hours' : 'days',
                key = hourly ? 'time' : 'date';
            const value = prior[rows][state.index]?.[key];
            if (valid(value))
                state.index = Math.max(
                    0,
                    current[rows].findIndex((row) => row[key] === value)
                );
        } else if (page === 'air' && prior.d.airQuality && d.airQuality) {
            const shift = (d.airQuality.updatedAt - prior.d.airQuality.updatedAt) / 3600;
            if (Number.isInteger(shift)) state.index = Math.min(23, Math.max(0, state.index - shift));
        }
        current.index = state.index;
    }
    renderHeader(current);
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
        main.innerHTML = renderView(current);
        if (!navigating) scrollAreas.forEach((k, i) => $(k)?.scrollTo(...offsets[i]));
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
    skipFocus = false;
    navigating = false;
    pendingFocus = '';
    pendingReturn = null;
    if ((page === 'sky' || page === 'marine') && d) state.marine();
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

function writeHistory(mode, from = null, position = null) {
    try {
        history[mode + 'State'](
            { rayn: true, page: state.page, index: state.index, metric: state.metric, from, position },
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
    pendingReturn = back && page === 'home' ? entry?.position : null;
    state.page = page;
    state.index = Math.max(0, index || 0);
    state.metric = metric;
    navigating = true;
    skipFocus = pointer;
    pendingFocus =
        page === 'hourly'
            ? '[data-go=point][aria-pressed=true]'
            : page === 'daily'
              ? '[data-go=day][aria-pressed=true]'
              : page === 'home' && previous === 'air'
                ? '.air-link'
                : page === 'home' && previous === 'conditions'
                  ? '.reading'
                  : page === 'sky' && ['sun', 'moon', 'marine'].includes(previous)
                    ? `.sky-summary [data-go="${previous}"]`
                    : '';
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
    go(page, { pointer: true, replace: true, metric: state.metric });
    panelTrigger = null;
    cityFocus = true;
    state.select(place);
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
    const index = state.page === 'day' && route() === 'daily' ? state.index : entry?.index;
    go(route(), { index, back: true, entry });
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
    if (event.type === 'pointermove' && (event.pointerType !== 'mouse' || (!event.movementX && !event.movementY)))
        return;
    const b = event.target.closest('button');
    if (b) selectPoint(b);
}
main.addEventListener('focusin', preview);
main.addEventListener('pointermove', preview);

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
            if (!state.d) state.refresh(true);
            else if (state.page === 'marine') void state.fetch('marine');
            else if (state.page === 'air') void state.fetch('air');
            else if (state.page === 'alerts') void state.fetch('alerts');
            else state.refresh(true);
            break;
        case 'retry-marine':
        case 'retry-air':
        case 'retry-alerts':
            void state.fetch(action.slice(6));
            break;
    }
});

enableArrows({ stage, back, panels });
$('button.gear').innerHTML = gear;
nav.innerHTML = Object.entries(tabs)
    .map(([page, title]) => `<button data-go="${page}">${tabIcons[page]}<span>${title}</span></button>`)
    .join('');
function resume() {
    clearTimeout(timer);
    if (document.hidden || sample) return;
    state.refresh();
    schedule('clock');
    timer = setTimeout(resume, 60100 - (Date.now() % 60000));
}
document.addEventListener('visibilitychange', resume);
window.addEventListener('pageshow', (e) => {
    if (e.persisted) resume();
});
window.addEventListener('online', () => {
    if (document.hidden || sample) return;
    state.refresh(true);
    if ((state.page === 'sky' || state.page === 'marine') && state.marineState === 'failed')
        void state.fetch('marine');
});
writeHistory('replace');
state.select(start);
resume();
