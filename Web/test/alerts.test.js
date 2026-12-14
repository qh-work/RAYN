import test from 'node:test';
import assert from 'node:assert/strict';
import { fetchAlerts } from '../src/alerts.js';

const newYork = { name: '纽约', country: '美国', latitude: 40.7128, longitude: -74.006 };
const now = Math.floor(Date.now() / 1000);
const iso = (seconds) => new Date(seconds * 1000).toISOString();
const active = {
    status: 'Actual',
    messageType: 'Alert',
    severity: 'Moderate',
    effective: iso(now - 900),
    expires: iso(now + 3600),
    headline: 'Wind Advisory',
    description: 'Strong winds.\n\nCoast & inland.',
    instruction: 'Use extra caution.'
};

function feature(id, changes = {}) {
    return { id, properties: { ...active, ...changes } };
}

function serves(features) {
    return { fetcher: async () => ({ ok: true, json: async () => ({ type: 'FeatureCollection', features }) }) };
}

test('NWS only checks explicit US locations and never infers jurisdiction from coordinates', async () => {
    for (const country of ['', null, 'Canada', 'US Virgin Islands', '中国', 'Mexico', 'Australia']) {
        assert.equal(await fetchAlerts({ ...newYork, country }, { fetcher: assert.fail }), null);
    }
    for (const country of [
        '美国',
        '美國',
        ' US ',
        'U.S.A.',
        'United States',
        'United States of America',
        'États-Unis'
    ]) {
        const hawaii = { country, latitude: 21.30694, longitude: -157.85833 };
        const result = await fetchAlerts(hawaii, serves([]));
        assert.deepEqual(result.alerts, []);
    }
    await assert.rejects(fetchAlerts({ ...newYork, latitude: null }, { fetcher: assert.fail }), RangeError);
});

test('active query sends point and actual status, bypasses cache and preserves original plain text', async () => {
    const description = '* WHERE...Valley < 1 mile.\n\nDo not enter & return.';
    const effective = iso(now - 3600 - 9 * 3600).replace('Z', '-09:00');
    const input = feature('nws:1', { description, effective, onset: iso(now + 500), ends: iso(now + 7000) });
    const result = await fetchAlerts(newYork, {
        fetcher: async (url, init) => {
            const target = new URL(url);
            assert.equal(target.origin + target.pathname, 'https://api.weather.gov/alerts/active');
            assert.equal(target.searchParams.get('point'), '40.7128,-74.006');
            assert.equal(target.searchParams.get('status'), 'actual');
            assert.equal(init.cache, 'no-store');
            assert.equal(init.headers.Accept, 'application/geo+json');
            assert.equal(init.headers['User-Agent'], undefined);
            assert.ok(init.signal instanceof AbortSignal);
            return { ok: true, json: async () => ({ features: [input] }) };
        }
    });
    assert.ok(Math.abs(Date.now() / 1000 - result.checkedAt) < 5);
    assert.deepEqual(result.alerts, [
        {
            title: active.headline,
            detail: description,
            instruction: active.instruction,
            startDate: now - 3600,
            endDate: now + 3600
        }
    ]);
});

test('severity then newest effective time, duplicate ids, expiry, CAP control records and updates', async () => {
    const features = [
        feature('minor', { severity: 'Minor', headline: 'Advisory' }),
        feature('severe', { severity: 'Severe', headline: 'Earlier warning' }),
        feature('extreme', { severity: 'Extreme', headline: 'Most urgent' }),
        feature('severe', { severity: 'Severe', headline: 'Duplicate' }),
        feature('update', {
            messageType: 'Update',
            severity: 'Severe',
            headline: null,
            event: 'Updated warning',
            effective: null,
            sent: iso(now - 100),
            description: null,
            instruction: null
        }),
        feature('past', { expires: iso(now) }),
        feature('future', { effective: iso(now + 30) }),
        ...['Test', 'Draft', 'Exercise', 'System'].map((status) => feature(status, { status })),
        ...['Cancel', 'Ack'].map((messageType) => feature(messageType, { messageType }))
    ];
    const result = await fetchAlerts(newYork, serves(features));
    assert.deepEqual(
        result.alerts.map((item) => item.title),
        ['Most urgent', 'Updated warning', 'Earlier warning', 'Advisory']
    );
    assert.equal(result.alerts[1].startDate, now - 100);
    assert.equal(result.alerts[1].instruction, '');
    assert.equal(result.alerts[1].detail, '');
});

test('invalid messages fail the check instead of claiming there are no warnings', async () => {
    for (const bad of [
        null,
        { id: 'missing props' },
        feature('  '),
        feature('a', { status: undefined }),
        feature('a', { messageType: 'Unexpected' }),
        feature('a', { expires: null }),
        feature('a', { effective: '2025-02-30T12:00:00Z' }),
        feature('a', { effective: '2025-01-05T12:00:00' }),
        feature('a', { effective: active.expires }),
        feature('a', { headline: ' ' }),
        feature('a', { instruction: {} }),
        feature('a', { description: 123 })
    ]) {
        await assert.rejects(fetchAlerts(newYork, serves([bad])));
    }
    await assert.rejects(fetchAlerts(newYork, serves(null)));
    await assert.rejects(fetchAlerts(newYork, { fetcher: async () => ({ ok: false, status: 503 }) }), /503/);
});

test('network failures, cancellation and timeouts remain distinct from an unsupported location', async () => {
    await assert.rejects(
        fetchAlerts(newYork, {
            fetcher: async () => {
                throw new TypeError('offline');
            }
        }),
        /offline/
    );
    const controller = new AbortController();
    const stalled = () => new Promise(() => {});
    const pending = fetchAlerts(newYork, { signal: controller.signal, fetcher: stalled });
    controller.abort();
    await assert.rejects(pending, { name: 'AbortError' });
    await assert.rejects(fetchAlerts(newYork, { timeoutMs: 10, fetcher: stalled }), { name: 'TimeoutError' });
});

test('US metadata survives translated labels and rejects a conflicting country name', async () => {
    assert.equal(await fetchAlerts({ ...newYork, countryCode: 'CA' }, { fetcher: assert.fail }), null);
    const result = await fetchAlerts({ ...newYork, country: '', countryCode: 'US' }, serves([]));
    assert.deepEqual(result.alerts, []);
    for (const country of ['アメリカ', '米国']) {
        assert.deepEqual((await fetchAlerts({ ...newYork, country }, serves([]))).alerts, []);
    }
});

test('NWS retains the public issuing office without substituting the sender address', async () => {
    const [item] = (await fetchAlerts(newYork, serves([
        feature('nws:1', { senderName: 'NWS New York NY', sender: 'unused@example.invalid' })
    ]))).alerts;
    assert.equal(item.issuer, 'NWS New York NY');
    assert.equal(item.sender, undefined);
});
