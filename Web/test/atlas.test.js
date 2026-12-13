import test from 'node:test';
import assert from 'node:assert/strict';
import { atlas, atlasEcho, atlasRegion } from '../src/atlas.js';
import { data } from '../src/atlas-data.js';
import { makeFormat } from '../src/format.js';
import { presets } from '../src/preferences.js';

const sh = presets.find((p) => p.id === 'shanghai');
const ny = presets.find((p) => p.id === 'newyork');
const at = Date.parse('2026-12-13T16:16Z') / 1000;
const render = (location, opts = {}) =>
    atlas({
        d: { location, current: { temperature: 10.4, isDay: true } },
        f: makeFormat(location.timezoneIdentifier || 'UTC'),
        now: at,
        ...opts
    });

test('the shared archive indexes all geographic cells with valid quantized points and UTF-8 labels', () => {
    const bytes = Buffer.from(data, 'base64');
    assert.equal(bytes.toString('ascii', 0, 8), 'RAYNATL1');
    const n = 90 * 45,
        offset = (i) => bytes.readUInt32LE(8 + 4 * i);
    assert.equal(offset(0), 8 + 4 * (n + 1));
    assert.equal(offset(n), bytes.length);
    let cities = 0,
        high = 0,
        low = 4096,
        i = offset(0);
    const names = new TextDecoder('utf-8', { fatal: true });
    function uint() {
        let v = 0;
        for (let j = 0; j < 5; j++) {
            const b = bytes[i++];
            v |= (b & 127) << (j * 7);
            if (!(b & 128)) return v;
        }
        throw new Error('invalid atlas varint');
    }
    const signed = (v) => (v >>> 1) ^ -(v & 1);
    for (let j = 1; j <= n; j++) {
        const end = offset(j);
        while (i < end) {
            const kind = bytes[i++];
            if (kind === 8) {
                const x = bytes.readUInt16LE(i),
                    y = bytes.readUInt16LE(i + 2),
                    length = bytes[i + 5];
                i += 6;
                assert.ok(x <= 4096 && y <= 4096 && length > 0);
                assert.ok(names.decode(bytes.subarray(i, i + length)).split('\0')[0]);
                i += length;
                cities++;
            } else {
                const size = uint();
                assert.ok(kind >= 1 && kind <= 7 && size >= (kind <= 3 ? 3 : 2) && size <= (end - i) / 2);
                let x = 0,
                    y = 0;
                for (let k = 0; k < size; k++) {
                    x += signed(uint());
                    y += signed(uint());
                    high = Math.max(high, x, y);
                    low = Math.min(low, x, y);
                }
            }
        }
        assert.equal(i, end);
    }
    assert.equal(cities, 7342);
    assert.equal(low, 0);
    assert.equal(high, 4096);
});

test('preset maps show a single measured temperature, true local roads and water, and collision-free names', () => {
    for (const place of presets) {
        const map = atlasRegion(place);
        assert.ok(map.surrounding.length >= 4 && map.surrounding.length <= 9, place.name);
        const names = new Set();
        const boxes = [
            [-35, -34, 35, 34],
            [-34, 24, 34, 60]
        ];
        for (const { box, name, x, y } of map.surrounding) {
            assert.ok(!names.has(name) && name !== place.name);
            names.add(name);
            for (const bounds of [[x - 4, y - 4, x + 4, y + 4], box]) {
                const [a, b, c, d] = bounds;
                assert.ok(a >= -220 && b >= -185 && c <= 220 && d <= 185);
                assert.ok(
                    boxes.every(([l, t, r, m]) => a >= r || c <= l || b >= m || d <= t),
                    place.name + ' ' + name
                );
            }
            boxes.push([x - 4, y - 4, x + 4, y + 4], box);
        }
        const html = render(place);
        assert.match(html, /class="glass map-link" data-go="radar"/);
        assert.match(html, /天气地图/);
        assert.match(html, /class="atlas-land"/);
        assert.match(html, /class="atlas-highway"/);
        assert.match(html, /class="atlas-(coast|river|stream|lake)"/);
        assert.equal(html.match(/class="atlas-value"/g).length, 1);
        assert.doesNotMatch(html, /NaN|Infinity|undefined|<image|https?:\/\//);
    }
    assert.match(render(sh), /杭州/);
    assert.match(render(sh), /苏州/);
    assert.match(render(ny), /费城/);
});

test('daylight, temperature units and escaped display names do not affect the projection', () => {
    const day = render(sh);
    const night = render(sh, { daylight: false, f: makeFormat('Asia/Shanghai', { fahrenheit: true }) });
    assert.match(day, /atlas-light/);
    assert.doesNotMatch(night, /atlas-light/);
    assert.match(day, />10°<\/text>/);
    assert.match(night, />51°<\/text>/);
    assert.equal(day.match(/class="atlas-land" d="[^"]+"/)[0], night.match(/class="atlas-land" d="[^"]+"/)[0]);
    const injected = render({ ...sh, name: '<img onerror=alert(1)>' });
    assert.doesNotMatch(injected, /<img/);
    assert.match(injected, /&lt;img/);
    assert.doesNotMatch(render({ name: '未知' }), /atlas-map|undefined|NaN/);
});

test('sample WMS uses the actual captured bounds, latest matching instant and a safe inline PNG', () => {
    const src = 'data:image/png;base64,iVBORw0KGgo=';
    const frames = [
        { src, timestamp: at - 60 },
        { src, timestamp: at - 600 },
        { src, timestamp: at + 1 }
    ];
    const echo = atlasEcho(ny, at, { frames });
    assert.equal(echo.timestamp, at - 60);
    assert.deepEqual([echo.longitude, echo.latitude], [-74, 40.85]);
    assert.ok(Math.abs((echo.width * 40075016.68557849) / 360 - 1730000) < 1e-6);
    assert.equal(echo.ratio, 636 / 1224);
    const html = render(ny, { sampleRadar: { frames } });
    assert.match(html, /雷达回波 · 11:15/);
    assert.match(html, /NOAA \/ NWS/);
    assert.equal(html.match(/<image /g).length, 1);
    assert.doesNotMatch(render(sh, { sampleRadar: { frames } }), /<image /);
    assert.equal(atlasEcho({ ...ny, latitude: 40.714 }, at, { frames }), null);
    assert.equal(atlasEcho(ny, at, { frames: [{ src, timestamp: at - 7201 }] }), null);
    for (const bad of ['https://example.com/image.png', 'data:image/svg+xml;base64,AQ==', src + '" onload="x']) {
        assert.equal(atlasEcho(ny, at, { frames: [{ src: bad, timestamp: at }] }), null);
    }
});

test('the antimeridian wraps to the same islands and remote areas never invent towns', () => {
    const west = atlasRegion({ name: '斐济', longitude: -180, latitude: -17.5 });
    const east = atlasRegion({ name: '斐济', longitude: 180, latitude: -17.5 });
    assert.equal(west.geography, east.geography);
    assert.ok(east.geography.includes('atlas-coast'));
    const ocean = atlasRegion({ name: '太平洋', longitude: -140, latitude: 0 });
    assert.equal(ocean.surrounding.length, 0);
});
