import test from 'node:test';
import assert from 'node:assert/strict';
import { devicePlace, locationLink } from '../src/location.js';

function bridge(geo = {}) {
    const controller = new AbortController();
    let alarm;
    const env = {
        navigator: { geolocation: geo },
        setTimeout: (fn) => (alarm = fn),
        clearTimeout: () => (alarm = undefined)
    };
    return {
        env,
        controller,
        hasAlarm: () => !!alarm,
        timeout: () => alarm(),
        start: (retry = false) => devicePlace(controller.signal, retry, env)
    };
}
const point = { coords: { latitude: 35.6153, longitude: -120.4224 } };

test('a normal permission gesture uses the existing low power path and rounds before passing on', async () => {
    let options;
    const b = bridge({ getCurrentPosition(ok, fail, settings) { options = settings; ok(point); } });
    const result = b.start();
    assert.deepEqual(options, { enableHighAccuracy: false, timeout: 10000, maximumAge: 180000 });
    const p = await result;
    assert.equal(p.latitude, 35.62);
    assert.equal(p.longitude, -120.42);
    assert.equal(p.id, 'device');
    assert.equal(b.hasAlarm(), false);
});

test('known restrictions, missing API and native failures each have a useful reason', async () => {
    const api = { getCurrentPosition() { throw new Error('unexpected request'); } };
    const b = bridge(api);
    b.env.isSecureContext = false;
    await assert.rejects(b.start(), /insecure/);
    b.env.isSecureContext = true;
    b.env.document = { permissionsPolicy: { allowsFeature: () => false } };
    await assert.rejects(b.start(), /blocked/);
    await assert.rejects(bridge().start(), /unsupported/);
    await assert.rejects(bridge({ getCurrentPosition() { throw { name: 'SecurityError' }; } }).start(), /denied/);
    for (const [code, reason] of [[1, 'denied'], [2, 'unavailable'], [3, 'timeout']]) {
        await assert.rejects(bridge({ getCurrentPosition: (_, fail) => fail({ code }) }).start(), new RegExp(reason));
    }
});

test('a silent bridge times out, malformed positions are rejected and stale callbacks do nothing', async () => {
    for (const coords of [{}, { latitude: 91, longitude: 0 }, { latitude: NaN, longitude: 5 }]) {
        await assert.rejects(bridge({ getCurrentPosition: (ok) => ok({ coords }) }).start(), /unavailable/);
    }
    let late;
    const b = bridge({ getCurrentPosition: (ok) => (late = ok) });
    const p = b.start();
    b.timeout();
    late(point);
    await assert.rejects(p, /timeout/);
    assert.equal(b.hasAlarm(), false);
});

test('a deliberate fresh attempt clears its watch even on synchronous callback, timeout or cancel', async () => {
    for (const action of ['cancelled', 'timeout', 'sync', 'denied', 'ok']) {
        let options, ok, fail;
        const cleared = [];
        const b = bridge({
            getCurrentPosition() { throw new Error('unexpected'); },
            watchPosition(resolve, reject, opts) {
                options = opts;
                ok = resolve;
                fail = reject;
                if (action === 'sync') ok(point);
                return 0;
            },
            clearWatch: (id) => cleared.push(id)
        });
        const p = b.start(true);
        assert.equal(options.maximumAge, 0);
        if (action === 'cancelled') b.controller.abort();
        if (action === 'timeout') b.timeout();
        if (action === 'denied') fail({ code: 1 });
        ok(point);
        if (action === 'ok' || action === 'sync') assert.equal((await p).id, 'device');
        else await assert.rejects(p, new RegExp(action));
        assert.deepEqual(cleared, [0]);
        assert.equal(b.hasAlarm(), false);
    }
});

test('link to user-activated controls carries no point, query, credentials, or device file path', () => {
    assert.equal(locationLink('https://example.test/?q=private#place'), 'https://example.test/#locate');
    assert.equal(locationLink('https://user:pass@example.test/w/index.html?x=32#point'), 'https://example.test/w/#locate');
    for (const s of ['https://appassets.androidplatform.net/assets/index.html', 'file:///tmp/a.html', 'http://local/']) {
        assert.equal(locationLink(s), '');
    }
});
