import { data } from './atlas-data.js';
import { escape, valid } from './format.js';
import { chevron, tabIcons } from './icons.js';
import { recentRadar } from './radar.js';

// Natural Earth, 1:10m. Read only the 4° cells around this city. No online
// basemap, geocoding or weather requests are needed to render the card.
const WIDTH = 440,
    HEIGHT = 370,
    COLUMNS = 90,
    ROWS = 45;
const radians = Math.PI / 180;
const mercator = (lat) => Math.asinh(Math.tan(Math.max(-85.051129, Math.min(85.051129, lat)) * radians)) / radians;
const latitude = (y) => Math.atan(Math.sinh(y * radians)) / radians;
const decimal = (value) => Math.round(value * 10) / 10;
const utf8 = new TextDecoder();

function bytes(offset, limit) {
    const first = Math.floor(offset / 3);
    const raw = atob(data.slice(first * 4, Math.ceil(limit / 3) * 4));
    const start = offset % 3;
    const part = new Uint8Array(limit - offset);
    for (let i = 0; i < part.length; i++) part[i] = raw.charCodeAt(start + i);
    return part;
}

const offsets = new DataView(bytes(8, 8 + (COLUMNS * ROWS + 1) * 4).buffer);
const cells = new Map();

function cell(index) {
    if (cells.has(index)) return cells.get(index);
    const source = bytes(offsets.getUint32(index * 4, true), offsets.getUint32((index + 1) * 4, true));
    const paths = [],
        places = [];
    let i = 0;
    const word = () => source[i++] | (source[i++] << 8);
    function uint() {
        let value = 0,
            shift = 0,
            next;
        do {
            next = source[i++];
            value |= (next & 127) << shift;
            shift += 7;
        } while (next & 128);
        return value;
    }
    const signed = (v) => (v >>> 1) ^ -(v & 1);
    while (i < source.length) {
        const kind = source[i++];
        if (kind === 8) {
            const x = word(),
                y = word(),
                rank = source[i++],
                length = source[i++];
            const [en, zh] = utf8.decode(source.subarray(i, i + length)).split('\0');
            i += length;
            places.push({
                x: x / 1024,
                y: y / 1024,
                rank,
                name: zh === '华盛顿哥伦比亚特区' ? '华盛顿' : zh || en
            });
        } else {
            const points = new Uint16Array(uint() * 2);
            let x = 0,
                y = 0;
            for (let j = 0; j < points.length; j += 2) {
                points[j] = x += signed(uint());
                points[j + 1] = y += signed(uint());
            }
            paths.push({ kind, points });
        }
    }
    const result = { paths, places };
    if (cells.size >= 48) cells.delete(cells.keys().next().value);
    cells.set(index, result);
    return result;
}

function region(place, width) {
    const { latitude: lat, longitude: lon } = place;
    const scale = WIDTH / width;
    // Beyond Mercator's limit the small local reference uses a latitude grid.
    const polar = Math.abs(lat) > 85;
    const origin = polar ? lat : mercator(lat);
    const north = polar ? Math.min(90, lat + width) : latitude(origin + width);
    const south = polar ? Math.max(-90, lat - width) : latitude(origin - width);
    const projectX = (longitude) => (longitude - lon) * scale;
    const projectY = (latitude) => (origin - (polar ? latitude : mercator(latitude))) * scale;
    const tiles = [],
        cities = [];
    for (let col = Math.floor((lon - width + 180) / 4); col <= Math.floor((lon + width + 180) / 4); col++) {
        for (
            let row = Math.max(0, Math.floor((south + 90) / 4));
            row <= Math.min(ROWS - 1, Math.floor((north + 90) / 4));
            row++
        ) {
            const tile = cell(row * COLUMNS + ((col + COLUMNS) % COLUMNS));
            const left = col * 4 - 180,
                base = row * 4 - 90;
            tiles.push({ tile, left, base });
            for (const city of tile.places) {
                const x = projectX(left + city.x),
                    y = projectY(base + city.y);
                if (Math.abs(x) > WIDTH / 2 - 12 || Math.abs(y) > HEIGHT / 2 - 12 || Math.hypot(x, y) < 37)
                    continue;
                cities.push({ name: city.name, rank: city.rank, x: decimal(x), y: decimal(y) });
            }
        }
    }
    return { tiles, cities, projectX, projectY, scale };
}

function paths({ tiles, projectX, projectY }) {
    const layer = Array(8).fill('');
    let coast = '';
    for (const { tile, left, base } of tiles) {
        for (const { kind, points } of tile.paths) {
            const xs = [],
                ys = [];
            let x0 = Infinity,
                y0 = Infinity,
                x1 = -Infinity,
                y1 = -Infinity;
            for (let i = 0; i < points.length; i += 2) {
                const x = decimal(projectX(left + points[i] / 1024)),
                    y = decimal(projectY(base + points[i + 1] / 1024));
                xs.push(x);
                ys.push(y);
                x0 = Math.min(x0, x);
                x1 = Math.max(x1, x);
                y0 = Math.min(y0, y);
                y1 = Math.max(y1, y);
            }
            if (x0 > WIDTH || x1 < -WIDTH || y0 > HEIGHT || y1 < -HEIGHT) continue;
            let line = '',
                shoreline = '';
            for (let i = 0; i < xs.length; i++) {
                const point = xs[i] + ' ' + ys[i];
                line += (i ? 'L' : 'M') + point;
                if (kind !== 1) continue;
                const j = (i + 1) % xs.length;
                const edge = (a, b) => a === b && (a === 0 || a === 4096);
                if (edge(points[2 * i], points[2 * j]) || edge(points[2 * i + 1], points[2 * j + 1])) {
                    coast += shoreline;
                    shoreline = '';
                } else {
                    if (!shoreline) shoreline = 'M' + point;
                    shoreline += 'L' + xs[j] + ' ' + ys[j];
                }
            }
            coast += shoreline;
            layer[kind] += line + (kind <= 3 ? 'Z' : '');
        }
    }
    const path = (name, d) => (d ? `<path class="atlas-${name}" d="${d}"/>` : '');
    return (
        path('land', layer[1]) +
        path('urban', layer[2]) +
        path('road', layer[5]) +
        path('highway', layer[6]) +
        path('river', layer[4]) +
        path('stream', layer[7]) +
        path('lake', layer[3]) +
        path('coast', coast)
    );
}

function units(name) {
    let length = 0;
    for (const c of name) length += c.codePointAt(0) < 128 ? 0.62 : 1;
    return length;
}

function localName(name) {
    const characters = Array.from(name);
    if (units(name) <= 8) return name;
    while (characters.length && units(characters.join('')) > 7) characters.pop();
    return characters.join('') + '…';
}

function labels(cities, name, attribution) {
    const half = units(name) * 11 + 10;
    const boxes = [
        [-35, -34, 35, 34],
        [-half, 24, half, 60]
    ];
    if (attribution) boxes.push([90, 145, 220, 185]);
    const output = [];
    const overlaps = ([a, b, c, d]) =>
        boxes.some(([l, t, r, h]) => a < r + 6 && c > l - 6 && b < h + 5 && d > t - 5);
    const accepted = ([l, t, r, b]) =>
        l >= -WIDTH / 2 + 9 && t >= -HEIGHT / 2 + 9 && r <= WIDTH / 2 - 9 && b <= HEIGHT / 2 - 9;
    // Keep the dot on its actual coordinates. Only the attached label moves.
    for (const city of cities.sort((a, b) => a.rank - b.rank || Math.hypot(a.x, a.y) - Math.hypot(b.x, b.y))) {
        const { x, y, rank } = city;
        if (
            city.name === name ||
            output.some((other) => other.name === city.name || Math.hypot(other.x - x, other.y - y) < 38)
        )
            continue;
        const dot = [x - 4, y - 4, x + 4, y + 4];
        if (overlaps(dot)) continue;
        const strong = rank < 34,
            size = strong ? 19 : 17.5;
        const width = units(city.name) * size + 3;
        const side = x < 0 ? -1 : 1;
        const offsets = [
            [side * (width / 2 + 8), 0],
            [-side * (width / 2 + 8), 0],
            [0, -18],
            [0, 18]
        ];
        // When two important cities share a row, orient each name away
        // from its neighbour before considering the remaining positions.
        const blocked = ([dx, dy]) =>
            cities.some(
                (c) =>
                    c !== city &&
                    c.rank <= rank + 3 &&
                    Math.abs(c.x - x - dx) < width / 2 + 9 &&
                    Math.abs(c.y - y - dy) < size
            );
        offsets.sort((a, b) => Number(blocked(a)) - Number(blocked(b)));
        for (const [dx, dy] of offsets) {
            const cx = x + dx,
                cy = y + dy;
            const box = [cx - width / 2, cy - size * 0.61, cx + width / 2, cy + size * 0.61];
            if (!accepted(box) || overlaps(box)) continue;
            boxes.push(dot, box);
            output.push({ ...city, strong, tx: decimal(cx), ty: decimal(cy), box });
            break;
        }
        if (output.length === 8) break;
    }
    return output;
}

// The review's WMS capture was exported in EPSG:3857 around a different
// center and field of view than the live 1224 × 636 WMS map.
export function atlasEcho(place, at, sample) {
    if (!valid(at)) return null;
    if (sample) {
        if (place.latitude !== 40.7128 || place.longitude !== -74.006 || !Array.isArray(sample.frames))
            return null;
        let frame;
        for (const item of sample.frames) {
            if (
                !Number.isSafeInteger(item?.timestamp) ||
                item.timestamp > at ||
                item.timestamp < at - 7200 ||
                typeof item.src !== 'string' ||
                !item.src.startsWith('data:image/png;base64,')
            )
                continue;
            if (!frame || item.timestamp > frame.timestamp) frame = item;
        }
        if (!frame || !/^data:image\/png;base64,[A-Za-z0-9+/]+=*$/.test(frame.src)) return null;
        return {
            src: frame.src,
            timestamp: frame.timestamp,
            provider: 'sample',
            longitude: -74,
            latitude: 40.85,
            width: (1730000 * 360) / 40075016.68557849,
            ratio: 636 / 1224
        };
    }
    return recentRadar(place, at);
}

let previous;
export function atlasRegion(place, source) {
    const name = localName(place.name || '当前位置');
    const key = JSON.stringify([place.latitude, place.longitude, name, source]);
    if (previous?.key === key) return previous;
    const widths =
        source === 'sample'
            ? [8.8]
            : source === 'noaa'
              ? [5.55]
              : source === 'rain'
                ? [5.3, 7.5, 9.6]
                : [4.65, 5.7, 7.4, 10.2, 14];
    let map, surrounding;
    for (const width of widths) {
        const area = region(place, width);
        const candidates = labels(area.cities, name, !!source);
        if (!map || candidates.length > surrounding.length) {
            map = area;
            surrounding = candidates;
        }
        if (surrounding.length >= 5) break;
    }
    const markers = surrounding
        .map(
            ({ name, x, y, tx, ty, strong }) =>
                `<g class="atlas-city${strong ? ' atlas-large' : ''}"><circle cx="${x}" cy="${y}" r="${strong ? 3.25 : 2.7}"/><text x="${tx}" y="${ty}">${escape(name)}</text></g>`
        )
        .join('');
    previous = {
        key,
        name,
        markers,
        surrounding,
        geography: paths(map),
        projectX: map.projectX,
        projectY: map.projectY,
        scale: map.scale
    };
    return previous;
}

function layer(map, echo) {
    if (!echo) return '';
    const w = echo.width * map.scale,
        h = w * echo.ratio;
    const x = map.projectX(echo.longitude) - w / 2,
        y = map.projectY(echo.latitude) - h / 2;
    return `<image class="atlas-echo" href="${echo.src}" x="${decimal(x)}" y="${decimal(y)}" width="${decimal(w)}" height="${decimal(h)}" preserveAspectRatio="none"/>`;
}

export function atlas({ d, place = d.location, f, daylight = d.current.isDay, now, sampleRadar }) {
    if (
        !valid(place?.latitude) ||
        !valid(place?.longitude) ||
        Math.abs(place.latitude) > 90 ||
        Math.abs(place.longitude) > 180
    ) {
        return `<button class="glass map-link" data-go="radar"><span class="tile-head">${tabIcons.radar}天气地图${chevron}</span>
            <span class="atlas-missing">位置暂不可用</span></button>`;
    }
    const temp = f.degree(d.current.temperature);
    const echo = atlasEcho(place, now, sampleRadar);
    const title = echo ? '雷达回波 · ' + f.time(echo.timestamp) : '天气地图';
    const attribution = echo ? (echo.provider === 'rain' ? 'RainViewer' : 'NOAA / NWS') : '';
    const map = atlasRegion(place, echo?.provider);
    const size = units(temp) > 2.4 ? 17 : units(temp) > 2 ? 20 : 24;
    return `<button class="glass map-link" data-go="radar" aria-label="${escape(place.name)}，${temp}，${title}，查看降水雷达">
        <span class="tile-head">${tabIcons.radar}<span>${title}</span>${chevron}</span>
        <span class="atlas-frame${daylight ? ' atlas-light' : ''}">
        <svg class="atlas-map" aria-hidden="true" viewBox="-220 -185 440 370" fill="none">
            ${map.geography}${layer(map, echo)}${map.markers}
            <g class="atlas-center"><circle r="25"/><text class="atlas-value" font-size="${size}">${temp}</text>
            <text class="atlas-name" y="45">${escape(map.name)}</text></g>
        </svg>
        ${attribution ? `<span class="atlas-source">${attribution}</span>` : ''}</span>
    </button>`;
}
