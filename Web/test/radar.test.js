import test from 'node:test';
import assert from 'node:assert/strict';
import {
    closestFrame,
    inMainlandUS,
    noaaTimes,
    observeRadarLifecycle,
    radarRegion,
    radarWindow,
    rainHistory
} from '../src/radar.js';

const ny = { latitude: 40.7128, longitude: -74.006, country: '美国' };
const shanghai = { latitude: 31.2304, longitude: 121.4737, country: '中国' };
const at = Date.parse('2026-08-30T12:00:00Z') / 1000;
const iso = (offset) => new Date((at + offset) * 1000).toISOString();

test('continental radar requires US geography and a matching country', () => {
    assert.equal(inMainlandUS(ny), true);
    assert.equal(inMainlandUS({ ...ny, country: 'United States of America' }), true);
    assert.equal(inMainlandUS({ ...ny, country: '加拿大', latitude: 45.4 }), false);
    assert.equal(inMainlandUS({ ...ny, longitude: -157, latitude: 21 }), false);
    assert.equal(inMainlandUS(shanghai), false);
});

test('WMS and coordinate-tile viewport share the same projected center and scale', () => {
    const region = radarRegion(ny);
    const [west, south, east, north] = region.bbox.split(',').map(Number);
    assert.ok(west < east && south < north);
    assert.ok(Math.abs((west + east) / 2 - -8238310.2356) < 0.01);
    assert.ok(Math.abs((south + north) / 2 - 4970071.5791) < 0.01);
    assert.ok(Math.abs((east - west) / (north - south) - 1224 / 636) < 1e-9);
    assert.equal(region.width, 1 / 32);
    assert.throws(() => radarRegion({ latitude: 90, longitude: 0 }));
    assert.throws(() => radarRegion({ latitude: 30, longitude: NaN }));
});

test('WMS only uses unique advertised instants within two hours and keeps revisions', () => {
    const input = [iso(-7201), iso(-600), iso(-7200), iso(1), iso(-600.5), iso(-599.5), iso(0)].join(',');
    assert.deepEqual(
        noaaTimes(input, at),
        [-7200, -600.5, -599.5, 0].map((t) => (at + t) * 1000)
    );
    const dense = noaaTimes(iso(-86400) + '/' + iso(7200) + '/PT1S', at);
    assert.equal(dense.length, 13);
    assert.deepEqual(
        dense,
        Array.from({ length: 13 }, (_, i) => (at - 7200 + 600 * i) * 1000)
    );
    const irregular = noaaTimes(iso(-401) + '/' + iso(100) + '/PT2M', at);
    assert.deepEqual(
        irregular,
        [-401, -281, -161, -41].map((t) => (at + t) * 1000)
    );
    for (const step of ['PT', 'PT1M1M', 'PT0S', 'PT-10S', 'P0M']) {
        assert.throws(() => noaaTimes(iso(-600) + '/' + iso(0) + '/' + step, at));
    }
    assert.throws(() => noaaTimes('2026-02-30T00:00:00Z', at));
});

test('RainViewer history keeps opaque paths while ignoring forecasts and malformed observations', () => {
    const item = (offset, token) => ({ time: at + offset, path: '/v2/radar/' + token });
    const payload = {
        host: 'https://tilecache.rainviewer.com/',
        generated: at - 1,
        radar: {
            past: [
                item(-120, 'A'),
                item(-7201, 'old'),
                item(-7200, 'ok'),
                item(0, 'afterGeneration'),
                item(10, 'future'),
                item(-1, '..'),
                item(-2, 'a%2fb'),
                item(-3, 'abc?anything'),
                item(-120, 'new_2-b')
            ],
            nowcast: [item(-10, 'extrapolated')]
        }
    };
    const list = rainHistory(payload, shanghai, at);
    assert.deepEqual(
        list.map((frame) => frame.timestamp),
        [at - 7200, at - 120]
    );
    assert.equal(
        list[1].src,
        'https://tilecache.rainviewer.com/v2/radar/new_2-b/512/5/31.230400/121.473700/2/1_0.png'
    );
    assert.deepEqual(rainHistory({ ...payload, radar: { past: [] } }, ny, at), []);
    assert.throws(() => rainHistory({ ...payload, generated: 'yesterday' }, ny, at));
    for (const host of [
        'http://rainviewer.com',
        'https://.rainviewer.com',
        'https://rainviewer.com.bad.test',
        'https://user@rainviewer.com',
        'https://rainviewer.com:444',
        'https://rainviewer.com/path',
        'https://rainviewer.com?url=bad',
        'https://%2e.rainviewer.com'
    ]) {
        assert.throws(() => rainHistory({ ...payload, host }, ny, at));
    }
});

test('scrubbing selects an actual observation for nonuniform time steps', () => {
    const frames = [0, 60, 1800, 1900].map((timestamp) => ({ timestamp }));
    assert.equal(closestFrame(frames, -1), 0);
    assert.equal(closestFrame(frames, 500), 1);
    assert.equal(closestFrame(frames, 1790), 2);
    assert.equal(closestFrame(frames, 3000), 3);
    assert.equal(closestFrame([], 3000), -1);
});

test('catalog refresh follows the latest unless playback explicitly selected a time', () => {
    const timeline = (...times) => times.map((time) => ({ timestamp: at + time }));
    const recent = timeline(-1200, -600, 0);
    assert.equal(radarWindow(recent, null, at).index, 2);
    assert.equal(radarWindow(recent, at - 600, at).index, 1);
    const selection = at - 1200;
    const first = radarWindow(timeline(-1410, -1050, -400), selection, at);
    const second = radarWindow(timeline(-1260, -1010, 0), selection, at);
    assert.equal(first.frames[first.index].timestamp, at - 1050);
    assert.equal(second.frames[second.index].timestamp, at - 1260);
});

test('resuming offline drops expired frames, clamps an old selection and exempts bundled samples', () => {
    const frames = [-7200, -600, 0, 30].map((offset) => ({ timestamp: at + offset }));
    assert.deepEqual(radarWindow(frames, null, at), { frames: frames.slice(0, 3), index: 2 });
    assert.deepEqual(radarWindow(frames, at - 7200, at + 1), { frames: frames.slice(1, 3), index: 0 });
    assert.deepEqual(radarWindow(frames, at, at + 14400), { frames: [], index: -1 });
    assert.deepEqual(radarWindow(frames, null, at + 14400), { frames: [], index: -1 });
    assert.deepEqual(radarWindow(frames, at - 7200, null), { frames, index: 0 });
});

test('a hidden radar waits for visibility, coalesces reconnects and removes both listeners on exit', () => {
    const page = new EventTarget(),
        browser = new EventTarget(),
        calls = [];
    const dispose = observeRadarLifecycle(page, browser, {
        live: true,
        pause: () => calls.push('pause'),
        resume: (action) => calls.push(action)
    });
    const visible = (value) => {
        page.hidden = !value;
        page.dispatchEvent(new Event('visibilitychange'));
    };
    const reconnect = () => browser.dispatchEvent(new Event('online'));
    reconnect();
    visible(false);
    reconnect();
    reconnect();
    assert.deepEqual(calls, [{ foreground: false, online: true }, 'pause']);
    visible(true);
    assert.deepEqual(calls.at(-1), { foreground: true, online: true });
    visible(false);
    visible(true);
    assert.deepEqual(calls.at(-1), { foreground: true, online: false });
    dispose();
    reconnect();
    visible(false);
    visible(true);
    assert.equal(calls.length, 5);
});

test('standalone radar samples never trigger a network recovery', () => {
    const page = new EventTarget(),
        browser = new EventTarget(),
        calls = [];
    const dispose = observeRadarLifecycle(page, browser, {
        live: false,
        pause: () => {},
        resume: (action) => calls.push(action)
    });
    browser.dispatchEvent(new Event('online'));
    page.dispatchEvent(new Event('visibilitychange'));
    dispose();
    assert.deepEqual(calls, [{ foreground: true, online: false }]);
});
