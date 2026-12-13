import { test } from 'node:test';
import assert from 'node:assert/strict';
import { snapshotAt, fresh } from '../src/snapshot.js';

const start = Date.parse('2026-12-13T23:00+08:00') / 1000;
const midnight = start + 3600;
const d = {
    timezoneIdentifier: 'Asia/Shanghai',
    updatedAt: start + 2700,
    fetchedAt: midnight - 15,
    current: { precipitationProbability: 95, isDay: false, temperature: 3 },
    daily: [{ date: midnight - 86400 }, { date: midnight }],
    hourly: Array.from({ length: 26 }, (_, i) => ({
        time: start + i * 3600,
        precipitationProbability: i ? 0 : 95,
        temperature: 10
    })),
    airQuality: { updatedAt: start, europeanAQI: 12 },
    marine: { updatedAt: start - 3600, waveHeight: 1 }
};

test('midnight rolls the forecast and probability without substituting a predicted temperature', () => {
    const a = snapshotAt(d, midnight - 1),
        b = snapshotAt(d, midnight + 5);
    assert.equal(a.d.current.precipitationProbability, 95);
    assert.equal(b.d.current.precipitationProbability, 0);
    assert.equal(b.hours.length, 24);
    assert.equal(b.days[0].date, midnight);
    assert.equal(b.d.current.temperature, 3);
    assert.equal(d.current.precipitationProbability, 95);
    assert.equal(b.d.marine, null);
    assert.equal(b.marineExpired, true);
    assert.equal(b.d.airQuality.europeanAQI, 12);
    assert.ok(d.marine);
});

test('never borrow probability from the future or present stale air advice', () => {
    const missing = snapshotAt({ ...d, hourly: d.hourly.slice(2) }, midnight + 15);
    assert.equal(missing.d.current.precipitationProbability, null);
    const stale = snapshotAt(d, start + 7201);
    assert.equal(stale.airExpired, true);
    assert.equal(stale.d.airQuality, null);
    assert.equal(stale.expired, false);
    assert.equal(snapshotAt(d, start + 3 * 3600).expired, true);
    assert.deepEqual(snapshotAt(null, start), { d: null, days: [], hours: [] });
});

test('expiry uses source time, including a small bounded clock skew', () => {
    for (const [age, expected] of [
        [-301, false],
        [-300, true],
        [7200, true],
        [7201, false]
    ]) {
        assert.equal(fresh({ updatedAt: start - age }, start), expected);
    }
    assert.equal(fresh({ updatedAt: null }, start), false);
    assert.equal(fresh(d, Infinity), false);
});
