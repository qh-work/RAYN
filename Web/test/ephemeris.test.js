import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { moonAt, solarAt, goldenHours } from '../src/ephemeris.js';

test('50 principal phases from USNO 2026, without a network connection', () => {
    const samples = JSON.parse(
        readFileSync(new URL('../../Scripts/Fixtures/usno-phases-2026.json', import.meta.url))
    ).phasedata;
    const names = { 'Full Moon': '满月', 'Last Quarter': '下弦月', 'First Quarter': '上弦月', 'New Moon': '新月' };
    let total = 0;
    assert.equal(samples.length, 50);
    for (const p of samples) {
        const [h, m] = p.time.split(':').map(Number);
        const seconds = Date.UTC(p.year, p.month - 1, p.day, h, m) / 1000;
        const moon = moonAt(seconds - 172800);
        const error = Math.abs(seconds - moon.next);
        total += error;
        assert.equal(moon.nextTitle, names[p.phase]);
        assert.equal(moonAt(seconds).title, names[p.phase]);
        assert.ok(error < 240);
    }
    assert.ok(total / samples.length < 90);
});

test('projected lunar geometry is finite throughout a year', () => {
    for (let i = 0; i < 366; i++) {
        const date = Date.UTC(2026, 0, 1 + i) / 1000;
        const m = moonAt(date);
        assert.ok(m.illumination >= 0 && m.illumination <= 1);
        assert.ok(m.age >= 0 && m.age < 30 && m.next > date && m.next < date + 9 * 86400);
        assert.ok(Number.isFinite(m.angle));
    }
});

test('solar elevation and golden hours have no polar fallback values', () => {
    const noon = Date.UTC(2026, 5, 21, 12) / 1000;
    const pole = { latitude: 88, longitude: 0 };
    assert.ok(solarAt(noon, pole).altitude > 20);
    assert.deepEqual(goldenHours(noon - 43200, noon + 43200, pole), [null, null, null, null]);
    const times = goldenHours(noon - 43200, noon + 43200, { latitude: 4, longitude: 0 });
    assert.ok(times[0] < times[1] && times[1] < noon && noon < times[2] && times[2] < times[3]);
});
