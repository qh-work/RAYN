import { devicePlace, locationLink, locationMessages } from './location.js';
import { escape, makeFormat } from './format.js';
import { close, chevron, cond, icon, pin, star } from './icons.js';
import { presets, samePlace } from './preferences.js';
import { searchRemoteCities } from './weather.js';
import { schoolFor } from './related-places.js';
import { areaMenu, childArea, chinaSearch } from './china-places.js';
import { fresh } from './snapshot.js';
import { qweatherProvider } from './qweather.js';

const credit = (url, name) => `<a href="${url}" target="_blank" rel="noopener noreferrer">${name}</a>`;
const group = (title, key, value, options) =>
    `<div class="preference"><span>${title}</span><div class="switches" role="group" aria-label="${title}">
        ${options.map(([v, label]) => `<button data-choice="${key}" data-value="${v}" aria-pressed="${v === value}">${label}</button>`).join('')}
    </div></div>`;

function canConfigure(sample) {
    return !sample && location.hostname !== 'appassets.androidplatform.net' &&
        (window.isSecureContext || location.protocol === 'file:');
}

function forecastSource(enabled) {
    return `<section class="forecast-source">
        <p class="explain">当前使用${enabled ? '和风天气' : ' Open-Meteo'}。切换后只更换实况、逐小时和每日预报。</p>
        ${enabled ? '<button class="panel-link" data-provider="default">清除凭据并切回 Open-Meteo</button>' : ''}
        <h3>${enabled ? '更换和风天气凭据' : '使用和风天气'}</h3>
        <p class="explain">请在${credit('https://console.qweather.com/', '和风控制台')}创建项目和 API KEY，在控制台设置中复制 API Host。仅在可信页面使用个人凭据。</p>
        <label>API Host<input id="forecast-host" type="text" autocomplete="off" autocapitalize="off" spellcheck="false"
            placeholder="仅填写主机名，不含 https://" maxlength="253" enterkeyhint="next"></label>
        <label>API KEY<input id="forecast-key" type="password" autocomplete="off" autocapitalize="off" spellcheck="false"
            placeholder="输入个人密钥" maxlength="256" enterkeyhint="done"></label>
        <p class="explain">每次刷新向和风发送所选地点坐标，使用个人额度。RAYN 仅在此页面的内存中使用凭据，刷新页面、关闭页面或切回默认服务后清除。请勿让浏览器保存密钥。</p>
        <button class="action primary" data-provider="qweather">启用和风天气</button>
    </section>`;
}

function settings({ prefs, sample, qweather }) {
    return `<div class="preference-list">
        ${group('温度', 'fahrenheit', prefs.fahrenheit, [
            [false, '摄氏 °C'],
            [true, '华氏 °F']
        ])}
        ${group('计量单位', 'imperial', prefs.imperial, [
            [false, '公制'],
            [true, '英制']
        ])}
        ${group('当地时间', 'twelve', prefs.twelve, [
            [false, '24 小时'],
            [true, '12 小时']
        ])}
        ${group('天气动态', 'motion', prefs.motion, [
            [false, '静止'],
            [true, '开启']
        ])}
        ${group('雨雪强度', 'intensity', prefs.intensity, [
            ['low', '轻'],
            ['medium', '适中'],
            ['high', '强']
        ])}
        ${group('雷暴微光', 'lightning', prefs.lightning, [
            [false, '关闭'],
            [true, '开启']
        ])}
    </div>
    <p class="explain">雨雪根据实况显示。系统开启“减弱动态效果”时，背景保持静止，雷达由你手动播放。</p>
    ${canConfigure(sample) ? `<button class="panel-link" data-panel="forecast-source">预报来源<span>${qweather ? '和风天气' : 'Open-Meteo'} ${chevron}</span></button>` : ''}
    ${!sample ? `<button class="panel-link" data-panel="city">管理城市 ${chevron}</button>` : ''}
    <button class="panel-link" data-panel="about">数据来源与隐私 ${chevron}</button>
    <p class="explain">${sample ? '离线样张使用固定时刻的预报，各项设置只在当前页面生效。' : '电脑上可用方向键和回车浏览，按 Esc 返回上一级。'}</p>`;
}

function about({ sample, qweather, d }) {
    const android = typeof location === 'object' && location.hostname === 'appassets.androidplatform.net';
    const om = credit('https://open-meteo.com/', 'Open-Meteo');
    const license = credit('https://creativecommons.org/licenses/by/4.0/', 'CC BY 4.0');
    return `<article class="about">
        <h3>天气和空气质量</h3>
        <p>实况、逐小时和每日预报、日出日落及月出月落来自 ${qweather ? credit('https://www.qweather.com/', '和风天气') : om}。${qweather ? (d?.forecastCredits ?? []).map(escape).join(' · ') : ''}</p>
        <p>海况和空气质量由 ${om} 提供，空气质量使用 CAMS ENSEMBLE 等数据，按欧洲 AQI 显示。预报与浓度可能与当地监测站不同。Open-Meteo 数据遵循 ${license}。</p>
        <p>${credit('https://open-meteo.com/en/docs/marine-weather-api', 'Open-Meteo 海况模型')}由 E.U. Copernicus Marine Service / Météo-France、ECMWF、NOAA/NCEP 和 DWD 提供。</p>
        <p>内置省、市、区县和部分街镇的地名与参考坐标来自 ${credit('https://www.wikidata.org/wiki/Wikidata:Licensing', 'Wikidata（CC0）')}。各地使用代表点查询预报，附近地区可能共用气象网格。联网查找地点使用 Open-Meteo 和 ${credit('https://www.geonames.org/', 'GeoNames')}。学校与所在城市的关联由 Wikidata 和 ROR（研究机构注册库）提供。${sample ? '样张不会请求设备位置或查询官方预警。' : '在城市列表中选定的美国城市接入 ' + credit('https://www.weather.gov/', 'NWS') + ' 生效预警，官方原文保留英文。请以当地官方发布为准。'}</p>
        <h3>穿衣指数和天气风险提醒</h3>
        <p>穿衣指数按体感温度计算，缺少体感时采用气温。RAYN 在本机检查实况和未来 6 小时预报，提醒雷暴、冰雹、冻雨、强降水、大风、极端气温和低能见度等风险。请以当地气象部门的官方预警为准。</p>
        ${sample ? '' : `<p>选择国内内置地点后，仅在打开“天气预警”时查询中国气象局的近期通报。${android ? '安卓应用直接读取全国通报索引。' : '网页版通过 RAYN 的公共服务读取全国通报索引。'}设备按行政区划筛选并读取原文，索引请求不含地点，原文服务可从通报编号推断大致地区。</p>
        <p>近 24 小时的通报收录有限，未查到通报不代表当地没有预警。点击官方查询链接会打开外部网站，不会附带城市名、搜索词或坐标。</p>`}
        <h3>地图和雷达</h3>
        <p>首页底图使用 ${credit('https://www.naturalearthdata.com/', 'Natural Earth')} 公有领域数据，在设备上绘制。圆点只显示当前城市的气温。附近地名用于辨认位置。${sample ? '纽约样张包含历史雷达回波。' : '只有进入雷达页时才会请求地图和雷达服务。返回首页后可暂时显示同一地点两小时内的一帧回波。'}</p>
        <p>美国本土雷达来自 ${credit('https://opengeo.ncep.noaa.gov/', 'NOAA / NWS')}。${sample ? '纽约海岸线取自 ' + credit('https://www.naturalearthdata.com/', 'Natural Earth') + ' 公有领域地图，城市为定位参考。' : '其他地区使用 ' + credit('https://www.rainviewer.com/', 'RainViewer') + '。在线底图 © ' + credit('https://www.openstreetmap.org/copyright', 'OpenStreetMap 贡献者') + '。'}雷达反映过去的回波，没有覆盖不等于无雨。</p>
        <h3>太阳、月亮与字体</h3>
        <p>月面资料来自 NASA Goddard Space Flight Center · ${credit('https://images.nasa.gov/details/GSFC_20171208_Archive_e000868', 'LRO / LOLA / LROC')}。太阳位置和月相在设备上估算，明暗随时刻变化，月面纹理固定。NASA 未参与产品制作或背书。</p>
        <p>Inter 由 The Inter Project Authors 设计，遵循 ${credit('https://openfontlicense.org/', 'SIL Open Font License 1.1')}。</p>
        <h3>数据如何使用</h3>
        ${canConfigure(sample) ? '<p>启用和风天气后，所选地点的坐标与个人 API KEY 通过 HTTPS 直接发给和风。RAYN 不把 API Host 或密钥写入浏览器存储，切回 Open-Meteo 或关闭页面后清除。</p>' : ''}
        ${android ? '<p>安卓应用在本机加载页面和地名库。手动选城无需定位权限。使用当前位置时仅申请大致位置，可在系统设置中撤销。收藏和设置保存在应用中，清除应用数据会将它们移除。</p>' : ''}
        <p>${sample ? '离线样张展示采集时的天气，不会自动联网、读取或保存你的个人设置。' : '按省市选择和匹配到内置地名的搜索都在本机完成。未命中的关键词会发给 Open-Meteo。需要联想时，Wikidata 会收到搜索词，ROR 只收到公开条目编号。仅在点击“使用当前位置”后请求定位，设备坐标取至小数点后两位。查看天气会将所选地点的坐标发给天气、空气和海况服务。Open-Meteo 可能为排查故障将含有坐标的请求日志保留最多 90 天。打开雷达页时会请求当地的地图和回波。'}</p>
        ${sample ? '' : '<p>只有设置和主动收藏的城市保存在本机浏览器。设备坐标、搜索记录和未收藏的城市不会写入应用本地存储。RAYN 无账号、无广告或分析脚本。</p>'}
        <p>RAYN Weather · ${credit('https://github.com/qh-work/RAYN', 'QHWORK')}</p>
    </article>`;
}

const magnifier = icon('<circle cx="13.5" cy="13.5" r="9.5"/><path d="m21 21 7 7"/>', '', '0 0 32 32', 2.5);
const check = icon('<path d="m5 16 7 7 15-15"/>', 'place-check', '0 0 32 32', 3);
const info = icon('<circle cx="16" cy="16" r="12"/><path d="M16 14v8M16 10v.3"/>');
const regions = icon('<path d="m3 7 8-3 10 3 8-3v21l-8 3-10-3-8 3zM11 4v21M21 7v21"/>');
const browseLink = `<button class="area-link" data-area="all">${regions}按省市选区县 ${chevron}</button>`;

// Read the current session only. A nearby search result or a previous city
// with the same name must never inherit the weather at another grid point.
export function cityReading(state, place) {
    const sample = state.sample?.cities[place.id];
    const now = state.sample ? sample?.fetchedAt : state.now();
    function matches(d) {
        const p = d?.location;
        return (
            p?.id === place.id &&
            p.latitude === place.latitude &&
            p.longitude === place.longitude &&
            fresh(d, now) &&
            Number.isFinite(d.fetchedAt) &&
            Number.isFinite(d.current?.temperature)
        );
    }
    if (state.sample) return matches(sample) ? sample : null;
    if (matches(state.d)) return state.d;
    if (place.id !== 'device') {
        for (const cached of state.recent.values()) if (matches(cached)) return cached;
    }
    return null;
}

function cityCard(d, prefs) {
    const c = d.current;
    const f = makeFormat(d.timezoneIdentifier || d.location.timezoneIdentifier, prefs);
    const sky = c.isDay ? 'day' : 'night';
    const weather = ['rain', 'drizzle', 'freezingRain', 'storm', 'hail', 'showers'].includes(d.theme)
        ? 'rain'
        : d.theme === 'snow'
          ? 'snow'
          : ['overcast', 'fog', 'haze', 'cloudy'].includes(d.theme)
            ? 'clouds'
            : 'clear';
    const conditions = cond(c.weatherCode, c.isDay, c.visibility);
    const time = f.time(d.fetchedAt);
    return {
        tone: sky + ' ' + weather,
        body: `<span class="place-temp">${f.degree(c.temperature)}</span>
            <span class="place-time">${time} 更新</span>
            <span class="place-summary">${escape(conditions)}</span>
            <span class="place-range">高 ${f.degree(c.high)}　低 ${f.degree(c.low)}</span>`
    };
}

export function createPanels({ state, choose, change, save, afterClose, show, dismiss }) {
    const dialog = document.getElementById('panel');
    let pending,
        debounce,
        generation = 0,
        list = [],
        page = '',
        browsing = '',
        uniqueMatch = false,
        composing = false,
        previousCities;
    const query = (selector) => dialog.querySelector(selector);
    function cancel() {
        generation++;
        clearTimeout(debounce);
        pending?.abort();
        query('.location-help')?.remove();
        pending = null;
    }
    function placeRow(p, i, cards, grouped = false, expanded = false) {
        const { place, saved, sample, prefs } = state;
        const on = saved.some((s) => samePlace(s, p));
        const current = p.id === place.id && samePlace(place, p);
        const match = !cards && schoolFor(p);
        const detail = match
            ? [...new Set([match.city, p.administrativeArea, p.country].filter(Boolean))].join(' · ')
            : p.countryCode === 'CN' && p.administrativeArea
                ? p.administrativeArea
                : [p.administrativeArea, p.country].filter((v) => v && v !== p.name).join(' · ');
        const area = !sample && !expanded && childArea(p);
        const reading = cards && cityReading(state, p);
        const card = reading && cityCard(reading, prefs);
        const name = escape(match?.school || p.name);
        const city = escape(p.name);
        return `<div class="place-row${card ? ' place-weather ' + card.tone : ''}">
                    <button data-select="${i}" aria-current="${current}" title="${name}${detail ? ' · ' + escape(detail) : ''}">
                        <strong><bdi>${name}</bdi>${current ? check : ''}</strong>
                        ${card ? card.body : detail ? `<small${grouped ? ' class="sr-only"' : ''}>${escape(detail)}</small>` : ''}
                    </button>
                    ${sample || p.id === 'device' ? '' : `<button class="save-star" aria-label="${on ? '取消收藏' : '收藏'}${city}" aria-pressed="${on}" data-save="${i}">${star(on)}</button>`}
                    ${area && !card && browsing !== area.code ? `<button class="area-next" aria-label="查看${escape(area.label)}" title="查看${escape(area.label)}" data-area="${area.code}">${chevron}</button>` : ''}
                </div>`;
    }
    function renderList(rows, title, cards = false, { grouped = false, expanded = false } = {}) {
        return `<section${grouped ? ' class="area-group"' : ''}>${title ? `<h3>${title}</h3>` : ''}${rows
            .map((p) => placeRow(p, list.push(p) - 1, cards, grouped, expanded))
            .join('')}</section>`;
    }
    function searchRows(rows) {
        list = [];
        const schools = rows.filter((p) => schoolFor(p));
        const places = rows.filter((p) => !schoolFor(p));
        return (
            (schools.length ? renderList(schools, '学校所在城市') : '') +
            (places.length ? renderList(places, schools.length ? '其他地点' : '搜索结果') : '')
        );
    }
    // A newly loaded forecast should appear in an already open drawer.
    // Preserve the actual controls, native text selection and scroll offset.
    function updateCurrent() {
        if (state.sample || page !== 'city' || browsing || !dialog.open || query('#city-search').value.trim())
            return;
        const button = query('button[data-select][aria-current=true]');
        const i = Number(button?.dataset.select);
        if (!button || !list[i]) return;
        const template = document.createElement('template');
        template.innerHTML = placeRow(list[i], i, true);
        const row = template.content.firstElementChild;
        button.parentElement.className = row.className;
        const label = row.firstElementChild.innerHTML;
        if (button.innerHTML !== label) button.innerHTML = label;
    }
    function initialList() {
        list = [];
        const { saved, sample, place } = state;
        if (sample) {
            const others = Object.values(sample.cities)
                .map((s) => s.location)
                .filter((p) => p.id !== place.id);
            return renderList([place, ...others], '', true);
        }
        const favorites = saved.filter((p) => place.id === 'device' || !samePlace(p, place));
        const options = presets.filter((p) => ![place, ...saved].some((s) => samePlace(s, p)));
        return (
            renderList([place], '', true) +
            browseLink +
            (favorites.length ? renderList(favorites, '收藏', true) : '') +
            (options.length ? renderList(options, '常用城市') : '')
        );
    }
    function menuRows(code) {
        const menu = areaMenu(code);
        list = [];
        const back = `<button class="area-back" data-area="${menu.back}">${chevron}${escape(menu.backName)}</button>`;
        const head = `<div class="area-title">${back}<h3>${escape(menu.name)}</h3></div>`;
        if (menu.place) {
            return (
                head +
                renderList([menu.place], '', false, { expanded: true }) +
                (menu.entries.length
                    ? renderList(
                          menu.entries.map((e) => e.place),
                          menu.entries[0].code.length === 9 ? '街道和乡镇' : '区县',
                          false,
                          { grouped: true }
                      )
                    : '')
            );
        }
        const links = menu.entries
            .map((entry) => `<button data-area="${entry.code}">${escape(entry.name)}${chevron}</button>`)
            .join('');
        return head + `<div class="area-grid">${links}</div>`;
    }
    function browse(code) {
        cancel();
        browsing = code;
        uniqueMatch = false;
        status('');
        query('#city-search').value = '';
        const results = query('#city-results');
        results.innerHTML = code ? menuRows(code) : initialList();
        results.scrollTop = 0;
        query(code ? '.area-back' : '.area-link')?.focus({ preventScroll: true });
    }
    function localRows(local) {
        list = [];
        uniqueMatch = local.exact;
        const primary = local.matches.length
            ? renderList(local.matches, local.fallback || '搜索结果', false, { expanded: local.exact })
            : '';
        const title = escape(local.parent) + ' · ' + local.childTitle;
        return (
            primary + (local.children.length ? renderList(local.children, title, false, { grouped: true }) : '')
        );
    }
    function status(text) {
        const live = query('[role="status"]');
        if (live) live.textContent = text;
    }
    function filter() {
        cancel();
        browsing = '';
        uniqueMatch = false;
        const generationAtStart = generation;
        const results = query('#city-results'),
            term = query('#city-search').value.trim();
        results.scrollTop = 0;
        status('');
        if (!term) {
            results.innerHTML = initialList();
            return;
        }
        results.replaceChildren();
        if (state.sample) {
            list = [];
            const matches = Object.values(state.sample.cities)
                .map((s) => s.location)
                .filter((p) =>
                    (p.name + p.country + p.id).toLowerCase().includes(term.toLowerCase().replaceAll(' ', ''))
                );
            results.innerHTML = matches.length ? renderList(matches, '搜索结果', true) : '';
            if (!matches.length) status('样张收录了六座城市，清空搜索即可查看。');
            return;
        }
        if (term.length < 2) {
            status('再输入一个字即可搜索');
            return;
        }
        const local = chinaSearch(term);
        if (local) {
            results.innerHTML = localRows(local);
            return;
        }
        status('正在搜索…');
        debounce = setTimeout(async () => {
            pending = new AbortController();
            try {
                const rows = await searchRemoteCities(term, { signal: pending.signal });
                if (generation !== generationAtStart) return;
                list = [];
                status(rows.length ? '' : '没找到匹配地点，试试城市全名、英文名或其他拼写。');
                results.innerHTML = rows.length ? searchRows(rows) : browseLink;
            } catch {
                if (generation === generationAtStart) {
                    status('在线搜索暂时不可用。仍可输入国内城市、区县，或按省市选择。');
                    results.innerHTML = browseLink;
                }
            }
        }, 500);
    }
    // Mobile browsers can shrink only the visual viewport for the keyboard.
    const viewport = window.visualViewport;
    function fitKeyboard() {
        if (page !== 'city' || !viewport) return;
        const covered = viewport.scale === 1 && viewport.height < window.innerHeight - 40;
        dialog.style.setProperty('--places-height', covered ? viewport.height + 'px' : '100dvh');
        dialog.style.setProperty('--places-top', covered ? viewport.offsetTop + 'px' : '0px');
    }
    viewport?.addEventListener('resize', fitKeyboard);
    viewport?.addEventListener('scroll', fitKeyboard);

    function open(name, nested = false) {
        // Back from the privacy notice restores the list without sending a
        // second geocoding request. Nothing survives closing the dialog.
        const restore = name === 'city' && previousCities;
        previousCities =
            name === 'about' && page === 'city' && query('#city-results button')
                ? {
                      term: query('#city-search').value.trim(),
                      rows: list,
                      browsing,
                      top: query('#city-results').scrollTop
                  }
                : null;
        cancel();
        composing = false;
        browsing = restore?.browsing || '';
        uniqueMatch = false;
        page = name;
        const city = name === 'city';
        const provider = name === 'forecast-source' && canConfigure(state.sample);
        const title = city ? '城市' : provider ? '预报来源' : name === 'about' ? '数据来源与隐私' : '设置';
        const back = nested
            ? `<button class="panel-back" data-panel="back" aria-label="返回上一级">${chevron}</button>`
            : '';
        const closePanel = `<button class="panel-close" aria-label="关闭" data-panel="close">${close}</button>`;
        const location =
            city && !state.sample ? `<button class="locate" data-panel="locate">${pin}使用当前位置</button>` : '';
        const head = `<div class="panel-head">${back}<h2 id="panel-title">${title}</h2>${location}${closePanel}</div>`;
        const cities = () => {
            list = [];
            const local = !state.sample && restore?.term && chinaSearch(restore.term);
            const rows = browsing
                ? menuRows(browsing)
                : local
                  ? localRows(local)
                  : restore?.term
                    ? state.sample ? renderList(restore.rows, '搜索结果', true) : searchRows(restore.rows)
                    : initialList();
            return `<label class="place-search">${magnifier}<input id="city-search" type="search" maxlength="80" autocomplete="off" spellcheck="false" enterkeyhint="search"
            placeholder="${state.sample ? '搜索样张城市' : '城市、区县、学校或拼音'}" aria-label="搜索城市" aria-controls="city-results"></label>
            <p role="status"></p><div id="city-results">${rows}</div>
            <button class="place-privacy" data-panel="about">${info}${state.sample ? '离线样张 · 数据来源' : '城市搜索与定位隐私'}${chevron}</button>`;
        };
        dialog.classList.toggle('places', city);
        fitKeyboard();
        const content = city ? cities() : provider ? forecastSource(state.qweather) : name === 'about' ? about(state) : settings(state);
        dialog.innerHTML = `<div class="panel-inner">${head}${content}<p class="storage-warning" role="alert"></p></div>`;
        // Keep the software keyboard out of the way until a touch user taps Search.
        const target = restore
            ? query('.place-privacy')
            : city
              ? query(matchMedia('(pointer: coarse)').matches ? '#panel-title' : '#city-search')
              : query('.panel-back') || query('.panel-close');
        if (city) query('#panel-title').tabIndex = -1;
        target.autofocus = true;
        if (!dialog.open) dialog.showModal();
        dialog.scrollTop = 0;
        if (restore) {
            query('#city-search').value = restore.term;
            query('#city-results').scrollTop = restore.top;
        }
        target.focus({ preventScroll: true });
    }
    async function locate(retry = false) {
        cancel();
        const gen = generation;
        pending = new AbortController();
        status(retry ? '正在重新获取位置…' : '正在获取位置…');
        let place;
        try {
            place = await devicePlace(pending.signal, retry);
        } catch (error) {
            if (gen !== generation || !dialog.open) return;
            pending = null;
            status(locationMessages[error.message] || locationMessages.unavailable);
            const link = locationLink(location.href);
            const help = document.createElement('div');
            help.className = 'location-help';
            const canRetry = !['insecure', 'blocked', 'unsupported'].includes(error.message);
            const message = link
                ? '如已允许定位，请复制链接到 Safari 或 Chrome 打开，再点「使用当前位置」。也可以直接搜索城市。'
                : '请检查系统和浏览器的定位权限，或在上方搜索城市。';
            help.innerHTML = `<p>${message}</p>
                ${canRetry ? '<button data-panel="retry-location">重新定位</button>' : ''}
                ${link ? '<button data-panel="copy-location">复制定位链接</button>' : ''}`;
            const results = query('#city-results');
            results.prepend(help);
            results.scrollTop = 0;
            return;
        }
        if (gen !== generation || !dialog.open) return;
        pending = null;
        choose(place);
    }
    async function copyLocation(button) {
        const link = locationLink(location.href);
        if (!link) return;
        try {
            await navigator.clipboard.writeText(link);
            if (button.isConnected) status('链接已复制，请在 Safari 或 Chrome 打开。');
        } catch {
            if (!button.isConnected) return;
            const field = document.createElement('input');
            field.readOnly = true;
            field.value = link;
            field.setAttribute('aria-label', '定位入口链接');
            button.replaceWith(field);
            field.focus();
            field.select();
            status('请手动复制下方链接，在 Safari 或 Chrome 打开。');
        }
    }
    dialog.addEventListener('cancel', (e) => {
        e.preventDefault();
        dismiss(false);
    });
    dialog.addEventListener('keydown', (e) => {
        if (page === 'forecast-source' && e.key === 'Enter' && !e.isComposing && e.target.matches('input')) {
            e.preventDefault();
            if (e.target.id === 'forecast-host') query('#forecast-key').focus();
            else query('[data-provider="qweather"]').click();
            return;
        }
        if (page !== 'city' || composing || e.isComposing || e.altKey || e.metaKey || e.ctrlKey || e.shiftKey)
            return;
        const search = query('#city-search');
        if (e.key === 'Escape' && browsing) {
            e.preventDefault();
            browse(areaMenu(browsing).back);
            return;
        }
        if (e.key === 'Escape' && search.value) {
            e.preventDefault();
            search.value = '';
            filter();
            search.focus();
            return;
        }
        // Keep the selected column in the scrolling list even as rows pass
        // behind the fixed search field and the privacy link.
        if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
            const column = e.target.matches('[data-save]') ? '[data-save]' : '[data-select]';
            const rows = Array.from(dialog.querySelectorAll('#city-results ' + column));
            const index = rows.indexOf(e.target);
            const next = e.key === 'ArrowDown';
            if (index >= 0 || (next && e.target === search)) {
                e.preventDefault();
                const target =
                    rows[index + (next ? 1 : -1)] ||
                    (next ? (index >= 0 ? query('.place-privacy') : null) : search);
                target?.focus({ preventScroll: true });
                target?.scrollIntoView({ block: 'nearest' });
                return;
            }
        }
        if (e.key !== 'Enter' || e.target !== search) return;
        const results = dialog.querySelectorAll('#city-results [data-select]');
        if (e.target.value.trim() && (uniqueMatch || (results.length === 1 && !schoolFor(list[0])))) {
            e.preventDefault();
            results[0].click();
        } else if (results.length) {
            e.preventDefault();
            results[0].focus();
        }
    });
    dialog.addEventListener('close', () => {
        if (dialog.open) return;
        cancel();
        page = '';
        list = [];
        previousCities = null;
        dialog.replaceChildren();
        afterClose();
    });
    dialog.addEventListener('compositionstart', () => {
        composing = true;
        cancel();
    });
    dialog.addEventListener('compositionend', (e) => {
        composing = false;
        if (e.target.id === 'city-search') filter();
    });
    dialog.addEventListener('input', (e) => {
        if (!composing && !e.isComposing && e.target.id === 'city-search') filter();
    });
    dialog.addEventListener('click', (e) => {
        if (e.target === dialog) {
            const r = dialog.getBoundingClientRect();
            if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom)
                dismiss(true);
        }
        const btn = e.target.closest('button');
        if (!btn) return;
        const { panel, select, choice, value, save: index, area } = btn.dataset;
        if (btn.dataset.provider && page === 'forecast-source' && canConfigure(state.sample)) {
            const host = query('#forecast-host'), key = query('#forecast-key');
            let provider = null;
            if (btn.dataset.provider === 'qweather') {
                try {
                    provider = qweatherProvider(host.value.trim(), key.value.trim());
                } catch (error) {
                    query('.storage-warning').textContent = error.message;
                    return;
                }
            }
            host.value = key.value = '';
            state.setForecastProvider(provider);
            dismiss(true);
        } else if (panel === 'close') dismiss(true);
        else if (panel === 'locate') locate();
        else if (panel === 'retry-location') locate(true);
        else if (panel === 'copy-location') copyLocation(btn);
        else if (panel === 'back') dismiss(false);
        else if (panel) show(panel);
        else if (area != null && !state.sample) browse(area);
        else if (select != null && list[select]) {
            cancel();
            choose(list[select]);
        } else if (index != null && list[index]) {
            const p = list[index],
                i = state.saved.findIndex((s) => samePlace(s, p));
            if (p.id === 'device' || state.sample) return;
            if (i >= 0) state.saved.splice(i, 1);
            else if (state.saved.length < 50) state.saved.push(p);
            else {
                status('最多可收藏 50 个城市，请先移除一项。');
                return;
            }
            const results = query('#city-results');
            if (!browsing && !query('#city-search').value.trim()) {
                const y = results.scrollTop;
                results.innerHTML = initialList();
                results.scrollTop = y;
                const row = list.findIndex((s) => samePlace(s, p));
                const target = query(`[data-save="${row}"]`) || query('#city-search');
                target.focus({ preventScroll: true });
                target.scrollIntoView({ block: 'nearest' });
            } else {
                btn.innerHTML = star(i < 0);
                btn.setAttribute('aria-pressed', String(i < 0));
                btn.setAttribute('aria-label', (i < 0 ? '取消收藏' : '收藏') + p.name);
            }
            status(p.name + (i < 0 ? '已收藏' : '已取消收藏'));
            if (!save()) query('.storage-warning').textContent = '浏览器未开启存储，修改仅在本次浏览生效。';
        } else if (choice) {
            const ok = change(choice, value === 'true' ? true : value === 'false' ? false : value);
            btn.parentElement
                .querySelectorAll('button')
                .forEach((b) => b.setAttribute('aria-pressed', String(b === btn)));
            if (!ok) query('.storage-warning').textContent = '浏览器未开启存储，修改仅在本次浏览生效。';
        }
    });
    return {
        open,
        updateCurrent,
        close: () => {
            cancel();
            dialog.close();
        },
        get active() {
            return dialog.open;
        },
        get page() {
            return page;
        }
    };
}
