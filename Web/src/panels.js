import { escape } from './format.js';
import { close, chevron, pin, star } from './icons.js';
import { presets, samePlace } from './preferences.js';
import { searchCities } from './weather.js';

const credit = (url, name) => `<a href="${url}" target="_blank" rel="noopener noreferrer">${name}</a>`;
const group = (title, key, value, options) =>
    `<div class="preference"><span>${title}</span><div class="switches" role="group" aria-label="${title}">
        ${options.map(([v, label]) => `<button data-choice="${key}" data-value="${v}" aria-pressed="${v === value}">${label}</button>`).join('')}
    </div></div>`;

function settings({ prefs, sample }) {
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
    ${!sample ? `<button class="panel-link" data-panel="city">管理城市 ${chevron}</button>` : ''}
    <button class="panel-link" data-panel="about">数据来源与隐私 ${chevron}</button>
    <p class="explain">${sample ? '离线样张使用固定时刻的预报，各项设置只在当前页面生效。' : '电脑上可用方向键和回车浏览，按 Esc 返回上一级。'}</p>`;
}

function about(sample) {
    const om = credit('https://open-meteo.com/', 'Open-Meteo');
    const license = credit('https://creativecommons.org/licenses/by/4.0/', 'CC BY 4.0');
    return `<article class="about">
        <h3>天气和空气质量</h3>
        <p>天气、日出日落、月出月落及海况来自 ${om}。空气质量采用 CAMS ENSEMBLE 的欧洲 AQI 标准。预报与浓度来自模型，可能与当地监测站不同。数据按所选时区和单位处理，许可为 ${license}。</p>
        <p>${credit('https://open-meteo.com/en/docs/marine-weather-api', 'Open-Meteo 海况模型')}由 E.U. Copernicus Marine Service / Météo-France、ECMWF、NOAA/NCEP 和 DWD 提供。</p>
        <p>城市检索由 Open-Meteo 和 ${credit('https://www.geonames.org/', 'GeoNames')} 提供。${sample ? '样张不会请求设备位置或查询官方预警。' : '在城市列表中选定的美国城市接入 ' + credit('https://www.weather.gov/', 'NWS') + ' 生效预警，官方原文保留英文。请以当地官方发布为准。'}</p>
        <h3>雷达</h3>
        <p>美国本土雷达来自 ${credit('https://opengeo.ncep.noaa.gov/', 'NOAA / NWS')}。${sample ? '纽约海岸线取自 ' + credit('https://www.naturalearthdata.com/', 'Natural Earth') + ' 公有领域地图，城市为定位参考。' : '其他地区使用 ' + credit('https://www.rainviewer.com/', 'RainViewer') + '。在线底图 © ' + credit('https://www.openstreetmap.org/copyright', 'OpenStreetMap 贡献者') + '。'}雷达反映过去的回波，没有覆盖不等于无雨。</p>
        <h3>太阳、月亮与字体</h3>
        <p>月面资料来自 NASA Goddard Space Flight Center · ${credit('https://images.nasa.gov/details/GSFC_20171208_Archive_e000868', 'LRO / LOLA / LROC')}。太阳位置和月相在设备上估算，明暗随时刻变化，月面纹理固定。NASA 未参与产品制作或背书。</p>
        <p>Inter 由 The Inter Project Authors 设计，遵循 ${credit('https://openfontlicense.org/', 'SIL Open Font License 1.1')}。</p>
        <h3>数据如何使用</h3>
        <p>${sample ? '离线样张展示采集时的天气，不会自动联网、读取或保存你的个人设置。' : '点击“使用当前位置”后，浏览器才会请求定位。坐标取至小数点后两位，用于向天气、空气和海况服务请求数据。输入的地名发送给城市检索服务。Open-Meteo 可能为排查故障将含有坐标的请求日志保留最多 90 天。打开雷达页时会请求当地的地图和回波。'}</p>
        ${sample ? '' : '<p>只有设置和主动收藏的城市保存在本机浏览器。设备坐标、搜索记录和未收藏的城市不会写入应用本地存储。RAYN 无账号、无广告或分析脚本。</p>'}
        <p>RAYN Weather · ${credit('https://github.com/qh-work/RAYN', 'QHWORK')}</p>
    </article>`;
}

export function createPanels({ state, choose, change, save, afterClose, show, dismiss }) {
    const dialog = document.getElementById('panel');
    let pending,
        debounce,
        generation = 0,
        list = [],
        page = '',
        composing = false;
    const query = (selector) => dialog.querySelector(selector);
    function cancel() {
        generation++;
        clearTimeout(debounce);
        pending?.abort();
        pending = null;
    }
    function renderList(rows, title) {
        const { place, saved, sample } = state;
        return `<section><h3>${title}</h3>${rows
            .map((p) => {
                const i = list.push(p) - 1,
                    on = saved.some((s) => samePlace(s, p));
                const detail = [p.administrativeArea, p.country].filter((v) => v && v !== p.name).join(' · ');
                return `<div class="place-row">
                <button data-select="${i}" aria-current="${samePlace(place, p)}"><strong>${escape(p.name)}</strong><small>${escape(detail)}</small></button>
                ${sample ? '' : `<button class="save-star" aria-label="${on ? '取消收藏' : '收藏'}${escape(p.name)}" aria-pressed="${on}" data-save="${i}">${star(on)}</button>`}
            </div>`;
            })
            .join('')}</section>`;
    }
    function initialList() {
        list = [];
        const { saved, sample, place } = state;
        if (sample)
            return renderList(
                Object.values(sample.cities).map((s) => s.location),
                '已采集的城市'
            );
        const stored = saved.length ? renderList(saved, '收藏') : '';
        const current =
            place.id !== 'device' && !saved.some((p) => samePlace(p, place))
                ? renderList([place], '当前城市')
                : '';
        const options = presets.filter((p) => ![place, ...saved].some((s) => samePlace(s, p)));
        return current + stored + (options.length ? renderList(options, '常用城市') : '');
    }
    function status(text) {
        const live = query('[role="status"]');
        if (live) live.textContent = text;
    }
    function filter() {
        cancel();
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
            results.innerHTML = matches.length ? renderList(matches, '已采集的城市') : '';
            if (!matches.length) status('样张收录了六座城市，清空搜索即可查看。');
            return;
        }
        if (term.length < 2) {
            status('再输入一个字即可搜索');
            return;
        }
        status('正在搜索…');
        debounce = setTimeout(async () => {
            pending = new AbortController();
            try {
                const rows = await searchCities(term, { signal: pending.signal });
                if (generation !== generationAtStart) return;
                list = [];
                status(rows.length ? '' : '没有匹配的城市，试试另一种拼写。');
                results.innerHTML = rows.length ? renderList(rows, '搜索结果') : '';
            } catch {
                if (generation === generationAtStart) status('搜索服务暂时不可用。请清空搜索，从常用城市中选择。');
            }
        }, 280);
    }
    function open(name, nested = false) {
        cancel();
        composing = false;
        page = name;
        const title = name === 'city' ? '选择城市' : name === 'about' ? '数据来源与隐私' : '设置';
        const closePanel = `<button class="panel-close" aria-label="关闭" data-panel="close">${close}</button>`;
        const head = `<div class="panel-head">${name === 'about' && nested ? `<button class="panel-back" data-panel="settings" aria-label="返回设置">${chevron}</button>` : ''}<h2 id="panel-title">${title}</h2>${closePanel}</div>`;
        const cities =
            () => `<input id="city-search" type="search" maxlength="80" autocomplete="off" spellcheck="false"
            placeholder="${state.sample ? '搜索样张城市' : '搜索城市，中英文均可'}" aria-label="搜索城市">
            ${state.sample ? '' : `<button class="locate" data-panel="locate">${pin}使用当前位置</button>`}
            <p role="status"></p><div id="city-results">${initialList()}</div>`;
        dialog.innerHTML = `<div class="panel-inner">${head}${name === 'city' ? cities() : name === 'about' ? about(state.sample) : settings(state)}<p class="storage-warning" role="alert"></p></div>`;
        if (!dialog.open) dialog.showModal();
        dialog.scrollTop = 0;
        (query('#city-search') || query('.panel-back') || query('.panel-close')).focus({ preventScroll: true });
    }
    function locate() {
        cancel();
        const gen = generation;
        if (!navigator.geolocation || !window.isSecureContext) {
            status('此浏览器环境无法定位，可搜索城市或使用 HTTPS 打开。');
            return;
        }
        status('正在获取位置…');
        const failure = () => {
            if (gen === generation) status('未能获取位置，请检查浏览器定位权限或搜索城市。');
        };
        navigator.geolocation.getCurrentPosition(
            ({ coords }) => {
                if (gen !== generation) return;
                const latitude = +coords.latitude.toFixed(2),
                    longitude = +coords.longitude.toFixed(2);
                choose({
                    id: 'device',
                    name: '当前位置',
                    country: '',
                    administrativeArea: '',
                    latitude,
                    longitude,
                    timezoneIdentifier: Intl.DateTimeFormat().resolvedOptions().timeZone
                });
            },
            failure,
            { enableHighAccuracy: false, timeout: 10000, maximumAge: 180000 }
        );
    }
    dialog.addEventListener('cancel', (e) => {
        e.preventDefault();
        dismiss(false);
    });
    dialog.addEventListener('keydown', (e) => {
        if (e.key !== 'Enter' || composing || e.isComposing || e.target.id !== 'city-search') return;
        const results = dialog.querySelectorAll('#city-results [data-select]');
        if (e.target.value.trim() && results.length === 1) {
            e.preventDefault();
            results[0].click();
        } else if (results.length) {
            e.preventDefault();
            results[0].focus();
        }
    });
    dialog.addEventListener('close', () => {
        cancel();
        if (!dialog.open) {
            page = '';
            afterClose();
        }
    });
    dialog.addEventListener('compositionstart', () => {
        composing = true;
        cancel();
    });
    dialog.addEventListener('compositionend', () => {
        composing = false;
        filter();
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
        const { panel, select, choice, value, save: index } = btn.dataset;
        if (panel === 'close') dismiss(true);
        else if (panel === 'locate') locate();
        else if (panel === 'settings' && page === 'about') dismiss(false);
        else if (panel) show(panel);
        else if (select != null && list[select]) {
            cancel();
            choose(list[select]);
        } else if (index != null && list[index]) {
            const p = list[index],
                i = state.saved.findIndex((s) => samePlace(s, p));
            if (i >= 0) state.saved.splice(i, 1);
            else if (state.saved.length < 50) state.saved.push(p);
            else {
                status('最多可收藏 50 个城市，请先移除一项。');
                return;
            }
            const results = query('#city-results');
            if (!query('#city-search').value) {
                const y = results.scrollTop;
                results.innerHTML = initialList();
                results.scrollTop = y;
                const row = list.findIndex((s) => samePlace(s, p));
                (query(`[data-save="${row}"]`) || query('#city-search')).focus({ preventScroll: true });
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
