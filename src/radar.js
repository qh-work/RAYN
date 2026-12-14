// Each frame uses a single, georeferenced weather image. The basemap is
// static across the entire replay. All public timestamps are Unix seconds.
const NOAA = 'https://opengeo.ncep.noaa.gov/geoserver/conus/conus_bref_qcd/ows';
const RAIN = 'https://api.rainviewer.com/public/weather-maps.json';
const WIDTH = 1224,
    HEIGHT = 636,
    ZOOM = 5;
const WORLD = 40075016.68557849;
const deadlines = new Map();
const now = () => Math.floor(Date.now() / 1000);

// Only the last successfully drawn observation can appear on the home map.
// Its Blob outlives the player's URL cache, stays in memory and is never fetched again.
let lastObservation;
export function recentRadar(place, at = now()) {
    const frame = lastObservation;
    if (!frame || !Number.isFinite(at)) return null;
    if (frame.timestamp < at - 7200 || frame.timestamp > at) {
        if (frame.src) URL.revokeObjectURL(frame.src);
        lastObservation = null;
        return null;
    }
    if (place.latitude !== frame.latitude || place.longitude !== frame.longitude) return null;
    frame.src ??= URL.createObjectURL(frame.blob);
    return {
        src: frame.src,
        timestamp: frame.timestamp,
        provider: frame.provider,
        latitude: frame.latitude,
        longitude: frame.longitude,
        width: 360 / 2 ** ZOOM,
        ratio: frame.provider === 'rain' ? 1 : HEIGHT / WIDTH
    };
}

export function inMainlandUS({ latitude, longitude, country, countryCode }) {
    const name = String(countryCode || country || '').trim();
    return (
        /^(US|USA|美国|美國|United States( of America)?|États-Unis|Vereinigte Staaten|Estados Unidos|Stati Uniti|アメリカ合衆国|미국)$/i.test(
            name
        ) &&
        latitude >= 24 &&
        latitude <= 50 &&
        longitude >= -125 &&
        longitude <= -66
    );
}

// A RainViewer coordinate tile spans exactly one z=5 square in Web Mercator.
// Crop the middle of the square to the same rectangular view used for WMS.
export function radarRegion({ latitude, longitude }) {
    if (
        !Number.isFinite(latitude) ||
        !Number.isFinite(longitude) ||
        Math.abs(latitude) > 85 ||
        Math.abs(longitude) > 180
    )
        throw new RangeError('此地点超出地图范围');
    const x = longitude / 360 + 0.5;
    const y = 0.5 - Math.asinh(Math.tan((latitude * Math.PI) / 180)) / (2 * Math.PI);
    const width = 1 / 2 ** ZOOM;
    const height = (width * HEIGHT) / WIDTH;
    const left = x - width / 2,
        top = y - height / 2;
    const bbox = [left - 0.5, 0.5 - top - height, left + width - 0.5, 0.5 - top]
        .map((value) => (value * WORLD).toFixed(5))
        .join(',');
    return { left, top, width, height, bbox };
}

export function rainHistory(data, place, at = now()) {
    // Only a provider-issued path on a RainViewer HTTPS origin may be used.
    const origin = /^https:\/\/(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)*rainviewer\.com(?::443)?\/?$/i;
    if (
        typeof data?.host !== 'string' ||
        !origin.test(data.host) ||
        !Array.isArray(data?.radar?.past) ||
        (data.generated != null && !Number.isSafeInteger(data.generated))
    )
        throw new Error('无效的雷达来源');
    const host = new URL(data.host).origin;
    const latest = Number.isSafeInteger(data.generated) ? Math.min(at, data.generated) : at;
    const unique = new Map();
    const center = place.latitude.toFixed(6) + '/' + place.longitude.toFixed(6);
    for (const item of data.radar.past) {
        const timestamp = item?.time;
        if (
            !Number.isSafeInteger(timestamp) ||
            timestamp < at - 7200 ||
            timestamp > latest ||
            typeof item.path !== 'string' ||
            !/^\/v2\/radar\/[a-z0-9_-]{1,128}$/i.test(item.path)
        )
            continue;
        const src = host + item.path + '/512/' + ZOOM + '/' + center + '/2/1_0.png';
        unique.set(timestamp, { timestamp, src });
    }
    return Array.from(unique.values())
        .sort((a, b) => a.timestamp - b.timestamp)
        .slice(-13);
}

function sampleIndices(length) {
    return Array.from({ length: Math.min(length, 13) }, (_, i) =>
        length <= 13 ? i : Math.round(((length - 1) * i) / 12)
    );
}

function instant(value) {
    if (!/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$/.test(value)) return NaN;
    const date = value.slice(0, 19);
    const ms = Date.parse(date + 'Z');
    if (!Number.isFinite(ms) || new Date(ms).toISOString().slice(0, 19) !== date) return NaN;
    return Date.parse(value);
}

export function noaaTimes(value, at = now()) {
    const times = new Map(),
        end = at * 1000,
        start = end - 7200000;
    function add(ms) {
        if (ms < start || ms > end) return;
        const second = Math.floor(ms / 1000);
        times.set(second, Math.max(times.get(second) ?? ms, ms));
    }
    for (const token of value.split(',')) {
        const parts = token
            .trim()
            .split('/')
            .map((x) => x.trim());
        const from = instant(parts[0]);
        if (parts.length === 1 && Number.isFinite(from)) {
            add(from);
            continue;
        }
        const until = instant(parts[1]);
        const duration = /^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?$/.exec(parts[2]);
        const step =
            duration && ((+duration[1] || 0) * 3600 + (+duration[2] || 0) * 60 + (+duration[3] || 0)) * 1000;
        if (parts.length !== 3 || !(from <= until) || !Number.isFinite(step) || step < 1000) {
            throw new Error('无效的雷达观测时间');
        }
        // Select only advertised instants. Never expand a dense historical interval.
        const first = Math.max(0, Math.ceil((start - from) / step));
        const last = Math.floor((Math.min(end, until) - from) / step);
        if (last >= first) for (const i of sampleIndices(last - first + 1)) add(from + (first + i) * step);
    }
    const sorted = Array.from(times.values()).sort((a, b) => a - b);
    return sampleIndices(sorted.length).map((i) => sorted[i]);
}

function wms(request, params = {}) {
    return NOAA + '?' + new URLSearchParams({ service: 'WMS', request, version: '1.3.0', ...params });
}

// Inherit CRS and time from ancestors only. Style names and neighboring
// products must never change the selected radar mosaic.
function noaaSource(xml, region) {
    const doc = new DOMParser().parseFromString(xml, 'application/xml');
    const children = (node, tag) => Array.from(node?.children || []).filter((child) => child.localName === tag);
    function product(node, mercator, time, depth = 0) {
        if (depth > 40) return;
        const name = children(node, 'Name')[0]?.textContent.trim();
        mercator ||= children(node, 'CRS').some((crs) =>
            crs.textContent.trim().split(/\s+/).includes('EPSG:3857')
        );
        const dimension = children(node, 'Dimension').find(
            (d) => d.getAttribute('name')?.toLowerCase() === 'time'
        );
        if (dimension) time = dimension.textContent;
        if (mercator && time && (name === 'conus_bref_qcd' || name === 'conus:conus_bref_qcd'))
            return { name, time };
        for (const child of children(node, 'Layer')) {
            const match = product(child, mercator, time, depth + 1);
            if (match) return match;
        }
    }
    const selection = product(children(doc.documentElement, 'Capability')[0], false, null);
    if (!selection || doc.querySelector('parsererror')) throw new Error('当前没有美国本土雷达图层');
    const name = selection.name;
    const legend = wms('GetLegendGraphic', { format: 'image/png', layer: name });
    const frames = noaaTimes(selection.time).map((ms) => ({
        timestamp: Math.floor(ms / 1000),
        src: wms('GetMap', {
            layers: name,
            styles: '',
            crs: 'EPSG:3857',
            bbox: region.bbox,
            width: WIDTH,
            height: HEIGHT,
            format: 'image/png',
            transparent: 'true',
            time: new Date(ms).toISOString()
        })
    }));
    return { provider: 'noaa', legend, frames };
}

function delay(ms, signal) {
    return new Promise((resolve, reject) => {
        const abort = () => {
            clearTimeout(timer);
            reject(signal.reason);
        };
        const timer = setTimeout(() => {
            signal.removeEventListener('abort', abort);
            resolve();
        }, ms);
        signal.addEventListener('abort', abort, { once: true });
    });
}

// Mounting another city, pressing retry, or scrubbing rapidly all share
// these service deadlines. No downloads are scheduled for future frames.
async function read(url, controller, kind) {
    const { signal } = controller;
    const host = new URL(url).hostname;
    const rain = host.endsWith('.rainviewer.com') || host === 'rainviewer.com';
    const key = rain ? 'rainviewer' : 'noaa';
    while (!signal.aborted) {
        const wait = (deadlines.get(key) || 0) - performance.now();
        if (wait <= 0) break;
        if (wait > 2000) throw new Error('数据源暂时限流，请稍后再试');
        await delay(wait, signal);
    }
    if (signal.aborted) throw signal.reason;
    deadlines.set(key, performance.now() + (rain ? 700 : 180));
    const timer = setTimeout(() => controller.abort(), 12000);
    try {
        const response = await fetch(url, { signal, credentials: 'omit', redirect: 'error' });
        if (response.status === 429 || response.status === 503) {
            const after = response.headers.get('Retry-After');
            const seconds = /^\d+$/.test(after) ? Number(after) : (Date.parse(after) - Date.now()) / 1000;
            const retry = Number.isFinite(seconds) ? Math.max(1, seconds) : 60;
            deadlines.set(key, Math.max(deadlines.get(key), performance.now() + retry * 1000));
        }
        if (!response.ok) throw new Error('雷达数据源未响应');
        if (kind !== 'image') {
            const text = await response.text();
            if (text.length > 4 * 1024 * 1024) throw new Error('雷达目录过大');
            return kind === 'json' ? JSON.parse(text) : text;
        }
        const blob = await response.blob();
        if (!/^image\/png\b/i.test(blob.type) || blob.size < 57 || blob.size > 2 * 1024 * 1024) {
            throw new Error('雷达图像无效');
        }
        return blob;
    } finally {
        clearTimeout(timer);
    }
}

function svgNode(tag, attributes, text) {
    const node = document.createElementNS('http://www.w3.org/2000/svg', tag);
    for (const [key, value] of Object.entries(attributes)) node.setAttribute(key, value);
    if (text != null) node.textContent = text;
    return node;
}

function mapSVG() {
    return svgNode('svg', { viewBox: '0 0 1224 636', 'aria-hidden': 'true' });
}

function cityLabel(layer, name, x, y, primary) {
    const side = x > WIDTH * 0.7 ? -1 : 1;
    const group = svgNode('g', {
        class: primary ? 'radar-pin radar-primary' : 'radar-pin',
        transform: 'translate(' + x + ' ' + y + ')'
    });
    if (x < 170 || x > WIDTH - 170) group.classList.add('radar-edge');
    if (primary) group.append(svgNode('circle', { r: 18, class: 'radar-halo' }));
    group.append(svgNode('circle', { r: primary ? 8 : 4.5 }));
    group.append(
        svgNode('text', { x: side * (primary ? 28 : 13), y: 8, 'text-anchor': side < 0 ? 'end' : 'start' }, name)
    );
    layer.append(group);
}

// A geographic reference remains available when the OSM basemap cannot
// load or a standalone file has no valid HTTP referrer for the tile server.
function graticule(region) {
    const svg = mapSVG();
    const { left, top, width, height } = region;
    for (let lon = Math.ceil((left - 0.5) * 180) * 2; lon <= (left + width - 0.5) * 360; lon += 2) {
        const x = ((lon / 360 + 0.5 - left) * WIDTH) / width;
        const wrapped = ((lon + 540) % 360) - 180;
        svg.append(svgNode('path', { d: 'M' + x + ' 0v636' }));
        if (x < WIDTH - 64)
            svg.append(svgNode('text', { x: x + 9, y: 52 }, Math.abs(wrapped) + '°' + (wrapped < 0 ? 'W' : 'E')));
    }
    for (let lat = -85; lat <= 85; lat++) {
        const y = ((0.5 - Math.asinh(Math.tan((lat * Math.PI) / 180)) / (2 * Math.PI) - top) * HEIGHT) / height;
        if (y < 0 || y > HEIGHT) continue;
        svg.append(svgNode('path', { d: 'M0 ' + y + 'h1224' }));
        if (y > 80 && y < HEIGHT - 12)
            svg.append(
                svgNode(
                    'text',
                    { class: 'radar-latitude', x: 18, y: y - 8 },
                    Math.abs(lat) + '°' + (lat < 0 ? 'S' : 'N')
                )
            );
    }
    return svg;
}

function basemap(scene, place, region, sample) {
    const map = scene.querySelector('.radar-map');
    const world = scene.querySelector('.radar-world');
    const base = scene.querySelector('.radar-base');
    const credit = scene.querySelector('.radar-credit');
    const labels = mapSVG();
    labels.classList.add('radar-labels');
    world.append(labels);
    if (sample) {
        const svg = mapSVG();
        svg.append(svgNode('path', { d: sample.coast, class: 'radar-land', 'fill-rule': 'evenodd' }));
        base.append(svg);
        for (const [name, point] of Object.entries(sample.cities)) {
            cityLabel(labels, name, point[0], point[1], name === '纽约');
        }
        return { resume() {}, dispose() {} };
    }

    cityLabel(labels, place.name, WIDTH / 2, HEIGHT / 2, true);
    const tiles = new Map();
    let observer;
    function removeTile(image) {
        image.onerror = null;
        image.removeAttribute('src');
        image.remove();
    }
    function dispose() {
        observer?.disconnect();
        observer = null;
        tiles.forEach(removeTile);
        tiles.clear();
    }
    function fallback() {
        dispose();
        base.classList.remove('radar-osm');
        base.replaceChildren(graticule(region));
        credit.textContent = '经纬网';
    }
    // Load only visible OSM tiles, with the browser's normal HTTP cache
    // and Referer. Never copy them to the sample or a service-worker cache.
    function update() {
        if (!observer || document.hidden || !world.clientWidth || !world.clientHeight) return;
        const count = 128,
            z = 7;
        const x0 = region.left * count,
            y0 = region.top * count;
        const width = region.width * count,
            height = region.height * count;
        const dx = Math.max(0, (1 - map.clientWidth / world.clientWidth) / 2) * width;
        const dy = Math.max(0, (1 - map.clientHeight / world.clientHeight) / 2) * height;
        const visible = new Set();
        for (let x = Math.floor(x0 + dx); x < x0 + width - dx; x++) {
            for (let y = Math.floor(y0 + dy); y < y0 + height - dy; y++) {
                if (y < 0 || y >= count) continue;
                const key = x + '/' + y;
                visible.add(key);
                if (tiles.has(key)) continue;
                const image = new Image();
                image.alt = '';
                image.referrerPolicy = 'strict-origin-when-cross-origin';
                image.style.left = (100 * (x - x0)) / width + '%';
                image.style.top = (100 * (y - y0)) / height + '%';
                image.style.width = 'calc(' + 100 / width + '% + .4px)';
                image.style.height = 'calc(' + 100 / height + '% + .4px)';
                image.onerror = fallback;
                image.src = 'https://tile.openstreetmap.org/' + z + '/' + ((x + count) % count) + '/' + y + '.png';
                tiles.set(key, image);
                base.append(image);
            }
        }
        for (const [key, image] of tiles)
            if (!visible.has(key)) {
                removeTile(image);
                tiles.delete(key);
            }
    }
    function resume(online) {
        if (observer) return update();
        // Retry a failed basemap only on an actual connection change.
        if (!online || !/^https?:$/.test(location.protocol)) return;
        base.replaceChildren();
        base.classList.add('radar-osm');
        credit.innerHTML =
            '<a target="_blank" rel="noopener" href="https://www.openstreetmap.org/copyright">© OpenStreetMap contributors</a>';
        observer = new ResizeObserver(update);
        observer.observe(map);
        update();
    }
    if (/^https?:$/.test(location.protocol)) resume(true);
    else fallback();
    return { resume, dispose };
}

const icons = {
    previous: 'M13 4 3 12l10 8Zm9 0-9 8 9 8Z',
    play: 'M5 3 21 12 5 21Z',
    pause: 'M5 3h5v18H5Zm9 0h5v18h-5Z',
    next: 'M2 4l9 8-9 8Zm9 0 10 8-10 8Z'
};

function control(action, label) {
    return (
        '<button type="button" data-radar="' +
        action +
        '" aria-label="' +
        label +
        '" title="' +
        label +
        '"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="' +
        icons[action] +
        '"/></svg></button>'
    );
}

function renderSource(scene, source) {
    const scale = scene.querySelector('.radar-scale');
    const byline = scene.querySelector('.radar-source');
    scale.replaceChildren();
    if (source.provider === 'rain') {
        byline.innerHTML =
            '<a href="https://www.rainviewer.com/" target="_blank" rel="noopener">天气数据由 RainViewer 提供</a>';
        const values = ['88ddee', '0077aa', 'ffee00', 'ff4400', 'ffaaff', 'ffffff'];
        values.forEach((color, i) => {
            const cell = document.createElement('span');
            cell.textContent = String(i * 10 + 15);
            cell.style.borderColor = '#' + color;
            scale.append(cell);
        });
    } else {
        byline.textContent = source.provider === 'sample' ? 'NOAA/NWS · Natural Earth' : 'NOAA / NWS';
        // Two halves on narrow screens keep the official printed dBZ
        // numerals readable while preserving the exact published palette.
        const row = document.createElement('div');
        row.className = 'radar-graphic';
        scale.append(row);
        for (let i = 0; i < 2; i++) {
            const segment = document.createElement('div');
            const image = new Image();
            image.alt = i === 0 ? 'NOAA 官方反射率图例' : '';
            image.onerror = () => {
                if (row.parentNode === scale) scale.textContent = '图例暂不可用';
            };
            image.src = source.legend;
            segment.append(image);
            row.append(segment);
        }
    }
}

function renderShell(scene) {
    scene.innerHTML = [
        '<div class="radar-main">',
        '<div class="radar-map"><div class="radar-world">',
        '<div class="radar-base" aria-hidden="true"></div>',
        '<div class="radar-echo"></div>',
        '</div><div class="radar-credit"></div></div>',
        '<div class="radar-details">',
        '<div class="radar-title"><h1>降水回放</h1><span></span></div>',
        '<div class="radar-when"><time>—</time><p class="radar-date"></p></div>',
        '<div class="radar-count">正在读取雷达观测</div>',
        '<div class="radar-buttons">',
        control('previous', '上一帧'),
        control('play', '播放雷达'),
        control('next', '下一帧'),
        '</div>',
        '<div class="radar-note"><span>颜色表示雷达回波强度。</span>没有回波，也可能是雷达未覆盖。</div>',
        '<div class="radar-error" hidden><p role="status"></p><button type="button" data-radar="retry">重试</button></div>',
        '</div>',
        '</div>',
        '<div class="radar-timeline">',
        '<time class="radar-start"></time>',
        '<div class="radar-seek"><div class="radar-track">',
        '<div class="radar-ticks"></div><i class="radar-dot" hidden></i><i class="radar-target" hidden></i>',
        '<input type="range" aria-label="雷达观测时间" step="1" disabled>',
        '</div></div>',
        '<time class="radar-end"></time>',
        '</div>',
        '<div class="radar-legend"><span>反射率（dBZ）</span><div class="radar-scale"></div><div class="radar-source"></div></div>'
    ].join('');
}

export function closestFrame(frames, timestamp) {
    if (!frames.length) return -1;
    let nearest = 0;
    for (let i = 1; i < frames.length; i++) {
        if (Math.abs(frames[i].timestamp - timestamp) < Math.abs(frames[nearest].timestamp - timestamp))
            nearest = i;
    }
    return nearest;
}

// Keep an explicit selection anchored to its original instant across WMS
// resamplings. An untouched player follows the latest, even in reduced motion.
// Only the bundled historical sample has no live observation window.
export function radarWindow(frames, selectedTime = null, at = now()) {
    const current =
        at === null ? frames : frames.filter(({ timestamp }) => timestamp >= at - 7200 && timestamp <= at);
    return {
        frames: current,
        index: selectedTime === null ? current.length - 1 : closestFrame(current, selectedTime)
    };
}

// Decode away from the visible layer. The old image, time and selector stay
// together until this exact request has succeeded.
async function decodeFrame(frame, controller, provider) {
    const image = new Image();
    const { signal } = controller;
    const cached = provider === 'sample' ? frame.src : frame.cached;
    const blob = cached ? null : await read(frame.src, controller, 'image');
    if (signal.aborted) throw signal.reason;
    const src = cached || URL.createObjectURL(blob);
    const cancel = () => image.removeAttribute('src');
    signal.addEventListener('abort', cancel, { once: true });
    try {
        image.src = src;
        await image.decode();
        if (signal.aborted) throw signal.reason;
        const square = provider === 'rain';
        if (image.naturalWidth !== (square ? 512 : WIDTH) || image.naturalHeight !== (square ? 512 : HEIGHT)) {
            throw new Error('雷达图像尺寸与地图不符');
        }
        if (!cached) {
            frame.blob = blob;
            frame.cached = src;
        }
        return image;
    } catch (error) {
        if (!cached) URL.revokeObjectURL(src);
        else if (!signal.aborted && frame.cached === src) {
            // Never retry a broken object URL indefinitely after a tab restore.
            URL.revokeObjectURL(src);
            delete frame.cached;
        }
        throw error;
    } finally {
        signal.removeEventListener('abort', cancel);
    }
}

// An online event can arrive before a background tab becomes visible.
// Defer it and resume only once so it cannot race a foreground frame load.
export function observeRadarLifecycle(page, browser, { live, pause, resume }) {
    let reconnected = false;
    function visibility() {
        if (page.hidden) return pause();
        resume({ foreground: true, online: reconnected });
        reconnected = false;
    }
    function online() {
        if (page.hidden) reconnected = true;
        else resume({ foreground: false, online: true });
    }
    page.addEventListener('visibilitychange', visibility);
    if (live) browser.addEventListener('online', online);
    return () => {
        page.removeEventListener('visibilitychange', visibility);
        if (live) browser.removeEventListener('online', online);
    };
}

export function mountRadar(root, snapshot, options = {}) {
    const scene = document.createElement('section');
    scene.className = 'radar-scene';
    root.replaceChildren(scene);
    const { location: place } = snapshot;
    const sample = options.sample;
    if (sample && (Math.abs(place.latitude - 40.7128) > 0.15 || Math.abs(place.longitude + 74.006) > 0.15)) {
        scene.innerHTML =
            '<div class="radar-empty">离线样张只收录了纽约的雷达<button data-go="nyradar">查看纽约</button></div>';
        return () => scene.remove();
    }
    let region;
    try {
        region = radarRegion(place);
    } catch {
        scene.innerHTML = '<div class="radar-empty">此地点超出当前雷达地图范围</div>';
        return () => scene.remove();
    }

    const zone = snapshot.timezoneIdentifier || place.timezoneIdentifier || 'UTC';
    const date = new Intl.DateTimeFormat('zh-CN', {
        timeZone: zone,
        month: 'long',
        day: 'numeric',
        weekday: 'long'
    });
    const clock = new Intl.DateTimeFormat('zh-CN', {
        timeZone: zone,
        hour: '2-digit',
        minute: '2-digit',
        hour12: false
    });
    const time = options.time || ((seconds) => clock.format(seconds * 1000));
    renderShell(scene);
    const find = (selector) => scene.querySelector(selector);
    const previous = find('[data-radar=previous]'),
        play = find('[data-radar=play]'),
        next = find('[data-radar=next]');
    const range = find('input'),
        imageLayer = find('.radar-echo');
    const error = find('.radar-error'),
        count = find('.radar-count');
    const dot = find('.radar-dot'),
        target = find('.radar-target');
    const map = basemap(scene, place, region, sample);
    let provider = null,
        frames = [],
        displayed = -1,
        requested = -1;
    const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)');
    let playing = options.motion === true && !reduceMotion.matches;
    let job,
        playTimer,
        refreshTimer,
        refreshAt = 0,
        destroyed = false;
    let refocus = false,
        selectedTime = null,
        renewing = false;

    function stop() {
        clearTimeout(playTimer);
        job?.abort();
        job = null;
        renewing = false;
    }

    function begin(catalog = false) {
        stop();
        renewing = catalog;
        job = new AbortController();
        if (!error.hidden && error.contains(document.activeElement)) refocus = true;
        error.hidden = true;
        return job;
    }

    function position(frame) {
        if (frames.length < 2) return '50%';
        return (
            (100 * (frame.timestamp - frames[0].timestamp)) / (frames.at(-1).timestamp - frames[0].timestamp) + '%'
        );
    }

    function update() {
        const frame = frames[displayed],
            pending = frames[requested];
        scene.classList.toggle('radar-loading', !!job);
        find('.radar-when time').textContent = frame ? time(frame.timestamp) : '—';
        find('.radar-date').textContent = frame ? date.format(frame.timestamp * 1000) : '';
        count.textContent = frame
            ? '第 ' + (displayed + 1) + ' / ' + frames.length + ' 帧'
            : job
              ? '正在读取雷达观测'
              : '暂无观测';
        const single = frames.length < 2;
        const label = playing && !single ? '暂停雷达' : '播放雷达';
        play.setAttribute('aria-label', label);
        play.title = label;
        play.querySelector('path').setAttribute('d', playing && !single ? icons.pause : icons.play);
        const focus = document.activeElement;
        previous.disabled = single || requested <= 0;
        next.disabled = single || requested >= frames.length - 1;
        play.disabled = range.disabled = single;
        if (!single && ((focus === previous && previous.disabled) || (focus === next && next.disabled)))
            play.focus({ preventScroll: true });
        dot.hidden = !frame;
        target.hidden = !pending || displayed === requested;
        if (frame) dot.style.left = position(frame);
        if (pending) {
            target.style.left = position(pending);
            range.value = pending.timestamp;
            range.setAttribute('aria-valuetext', time(pending.timestamp));
        }
    }

    function schedule() {
        clearTimeout(playTimer);
        if (destroyed || !playing || job || frames.length < 2 || document.hidden) return;
        playTimer = setTimeout(
            () => select((requested + 1) % frames.length),
            requested === frames.length - 1 ? 1600 : 950
        );
    }

    // Catalog renewal is independent of an in-flight frame request. A
    // scrub during renewal cannot silently disable the next refresh.
    function scheduleRefresh() {
        if (sample || destroyed || document.hidden) return;
        clearTimeout(refreshTimer);
        const interval = provider === 'rain' ? 600000 : 300000;
        refreshAt = Date.now() + interval;
        refreshTimer = setTimeout(() => load(), interval);
    }

    function restoreFocus(button) {
        const active = document.activeElement;
        if (refocus && (active === document.body || active === root || error.contains(active))) {
            button.focus({ preventScroll: true });
        }
        refocus = false;
    }

    function fail(message) {
        stop();
        playing = false;
        requested = displayed;
        error.hidden = false;
        find('.radar-error p').textContent = message;
        update();
        restoreFocus(find('[data-radar=retry]'));
    }

    async function present() {
        if (destroyed || document.hidden) return;
        const active = begin();
        replaceFrames();
        if (!frames.length) return load();
        const index = requested;
        update();
        const frame = frames[index];
        try {
            if (index !== displayed) {
                const image = await decodeFrame(frame, active, provider);
                if (job !== active) return;
                image.alt = place.name + ' ' + time(frame.timestamp) + ' 雷达反射率';
                imageLayer.replaceChildren(image);
                displayed = index;
                if (!sample && frame.blob) {
                    if (lastObservation?.src) URL.revokeObjectURL(lastObservation.src);
                    const { latitude, longitude } = place;
                    lastObservation = {
                        latitude,
                        longitude,
                        blob: frame.blob,
                        timestamp: frame.timestamp,
                        provider
                    };
                }
            }
            job = null;
            update();
            restoreFocus(play.disabled ? root : play);
            schedule();
        } catch {
            if (job !== active) return;
            if (provider === 'noaa' && displayed < 0) return load(true);
            fail('这帧雷达图暂时无法加载');
        }
    }

    function timeline() {
        if (!frames.length) {
            for (const selector of [
                '.radar-title span',
                '.radar-start',
                '.radar-end',
                '.radar-ticks',
                '.radar-source',
                '.radar-scale'
            ])
                find(selector).replaceChildren();
            range.min = range.max = 0;
            range.removeAttribute('aria-valuetext');
            return;
        }
        const start = frames[0].timestamp,
            end = frames.at(-1).timestamp;
        const minutes = Math.floor((end - start) / 60);
        find('.radar-title span').textContent = minutes ? minutes + ' 分钟' : '';
        range.min = start;
        range.max = end;
        find('.radar-start').textContent = time(start);
        find('.radar-end').textContent = time(end);
        find('.radar-ticks').replaceChildren(
            ...frames.map((frame) => {
                const tick = document.createElement('i');
                tick.style.left = position(frame);
                return tick;
            })
        );
    }

    // Revalidate the cached list before a tab restore or a catalog retry,
    // even when the new request fails. Never replay an expired image.
    function replaceFrames(incoming = frames) {
        const current = radarWindow(incoming, selectedTime, sample ? null : now());
        requested = current.index;
        const nextFrames = current.frames;
        if (incoming === frames && frames.length === nextFrames.length) return;
        if (nextFrames.length < 2 && [previous, play, next, range].includes(document.activeElement))
            refocus = true;
        const existing = frames[displayed];
        const matches = (a, b) => a && a.timestamp === b.timestamp && a.src === b.src;
        for (const old of frames) {
            if (!old.cached) continue;
            const replacement = nextFrames.find((frame) => matches(old, frame));
            if (replacement) {
                replacement.cached = old.cached;
                replacement.blob = old.blob;
            } else URL.revokeObjectURL(old.cached);
        }
        frames = nextFrames;
        displayed = frames.findIndex((frame) => matches(existing, frame));
        if (displayed < 0) imageLayer.replaceChildren();
        timeline();
    }

    function install(result) {
        replaceFrames(result.frames);
        if (!frames.length) throw new Error('没有可用的雷达观测');
        provider = result.provider;
        renderSource(scene, result);
        scheduleRefresh();
        present();
    }

    async function load(forceRain = false) {
        if (destroyed || document.hidden) return;
        scheduleRefresh();
        const active = begin(true);
        replaceFrames();
        const preferNOAA = !sample && !forceRain && inMainlandUS(place);
        update();
        try {
            let result;
            if (sample) {
                result = { provider: 'sample', frames: sample.frames, legend: sample.legend };
            } else if (preferNOAA) {
                result = noaaSource(await read(wms('GetCapabilities'), active, 'xml'), region);
            } else {
                result = { provider: 'rain', frames: rainHistory(await read(RAIN, active, 'json'), place) };
            }
            if (job !== active) return;
            if (!result.frames.length) throw new Error('没有可用的雷达观测');
            install(result);
        } catch {
            if (job !== active) return;
            if (preferNOAA) return load(true);
            fail('雷达观测暂时不可用');
        }
    }

    function select(index) {
        if (!frames.length) return;
        selectedTime = frames[Math.min(frames.length - 1, Math.max(0, index))].timestamp;
        present();
    }
    function seek(index) {
        playing = false;
        select(index);
    }
    function action(event) {
        const button = event.target.closest('button[data-radar]');
        if (!button || button.disabled) return;
        switch (button.dataset.radar) {
            case 'previous':
                seek(requested - 1);
                break;
            case 'next':
                seek(requested + 1);
                break;
            case 'play':
                playing = !playing;
                if (!playing) selectedTime ??= frames[requested]?.timestamp ?? null;
                if (!error.hidden && playing) load();
                else {
                    update();
                    schedule();
                }
                break;
            case 'retry':
                refocus = true;
                load();
                break;
        }
    }
    function move(event) {
        const indices = { ArrowLeft: requested - 1, ArrowRight: requested + 1, Home: 0, End: frames.length - 1 };
        if (!Object.hasOwn(indices, event.key)) return;
        event.preventDefault();
        event.stopPropagation();
        seek(indices[event.key]);
    }
    function choose() {
        seek(closestFrame(frames, range.valueAsNumber));
    }
    function motion() {
        if (!reduceMotion.matches) return;
        playing = false;
        clearTimeout(playTimer);
        update();
    }
    function pause() {
        if (renewing) refreshAt = 0;
        stop();
        clearTimeout(refreshTimer);
    }
    function resume({ foreground, online }) {
        if (destroyed) return;
        map.resume(online);
        if (job || (!foreground && error.hidden)) return;
        clearTimeout(refreshTimer);
        if (!frames.length || requested < 0 || (!sample && (!error.hidden || Date.now() >= refreshAt)))
            return load();
        if (!sample) refreshTimer = setTimeout(() => load(), refreshAt - Date.now());
        present();
    }
    scene.addEventListener('click', action);
    range.addEventListener('keydown', move);
    range.addEventListener('input', choose);
    const unobserve = observeRadarLifecycle(document, window, { live: !sample, pause, resume });
    reduceMotion.addEventListener('change', motion);
    load();

    return () => {
        destroyed = true;
        stop();
        clearTimeout(refreshTimer);
        unobserve();
        map.dispose();
        scene.removeEventListener('click', action);
        range.removeEventListener('keydown', move);
        range.removeEventListener('input', choose);
        reduceMotion.removeEventListener('change', motion);
        for (const frame of frames) if (frame.cached) URL.revokeObjectURL(frame.cached);
        scene.querySelectorAll('img').forEach((image) => {
            image.onerror = null;
            image.removeAttribute('src');
        });
        scene.remove();
    };
}
