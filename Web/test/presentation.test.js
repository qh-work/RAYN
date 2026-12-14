import { cond, wx } from '../src/icons.js';
import test from 'node:test';
import assert from 'node:assert/strict';
import { airBand, makeFormat, noonSeries, scaled, number, outlook } from '../src/format.js';
import { solarDial, solarDetail, moonDisk } from '../src/sky.js';
import { alerts, home, hourly, daily } from '../src/forecast.js';
import { moonAt } from '../src/ephemeris.js';

const t = (s) => Date.parse(s) / 1000;

test('formatters handle midnight, negative zero, units and absent readings', () => {
    const f = makeFormat('Asia/Kathmandu');
    assert.equal(f.time(t('2026-12-13T18:15Z')), '00:00');
    assert.equal(f.time(null), '—');
    assert.equal(f.degree(-0.1), '0°');
    assert.equal(f.precip(0), '0.0 mm');
    assert.equal(f.precip(0.03), '＜0.1 mm');
    assert.equal(f.velocity(NaN), '—');
    const us = makeFormat('America/New_York', { imperial: true, twelve: true, fahrenheit: true });
    assert.equal(us.time(t('2026-12-13T17:00Z')), '下午12:00');
    assert.equal(us.velocity(100), '62 mph');
    assert.equal(us.precip(25.4), '1.00 in');
    assert.equal(us.precip(0.1), '＜0.01 in');
    assert.equal(us.precip(0), '0.00 in');
    assert.equal(us.degree(0), '32°');
    assert.equal(number(-0.002, 1), '0.0');
});

test('local calendar maintains fourteen noons across 23/25 hour days', () => {
    for (const [start, span] of [
        ['2026-03-07T21:00Z', 23],
        ['2026-10-31T21:00Z', 25]
    ]) {
        const zone = 'America/New_York',
            f = makeFormat(zone),
            dates = noonSeries(t(start), zone);
        assert.ok(dates.every((d) => f.time(d) === '12:00'));
        assert.equal(new Set(dates.map(f.short)).size, 14);
        assert.equal(dates[1] - dates[0], span * 3600);
    }
});

test('forecast rollover respects actual instants and the current daylight interval', () => {
    const start = t('2026-12-13T16:00Z');
    const d = {
        timezoneIdentifier: 'Asia/Shanghai',
        current: { isDay: false },
        daily: [{ date: start - 86400 }, { date: start, sunrise: start + 21600, sunset: start + 64800 }],
        hourly: Array.from({ length: 48 }, (_, i) => ({ time: start + i * 3600 }))
    };
    const early = outlook(d, start + 1799);
    assert.equal(early.days.length, 1);
    assert.equal(early.hours[0].time, start);
    assert.equal(early.daylight, false);
    const after = outlook(d, start + 21600);
    assert.equal(after.daylight, true);
    assert.equal(after.hours[0].time, start + 21600);
    assert.equal(after.hours.length, 24);
    assert.equal(outlook(d, start + 64800).daylight, false);
    assert.equal(outlook(d, start + 172800).hours.length, 0);
});

test('polar day and night do not share the same bar or invented sunrise', () => {
    const now = t('2026-12-13T12:00Z'),
        f = makeFormat('Europe/Oslo');
    const d = { location: { latitude: 69.66, longitude: 18.95 } };
    for (const [value, label, percent] of [
        [0, '极夜', 0],
        [86400, '极昼', 100]
    ]) {
        const days = [{ date: now - 43200, sunrise: null, sunset: null, daylightDuration: value }];
        const ctx = { days, now, f, d };
        const dial = solarDial(ctx);
        assert.ok(dial.includes(label));
        assert.doesNotMatch(dial, /00:00|NaN|undefined/);
        assert.ok(solarDetail(ctx).includes('width:' + percent + '%'));
    }
});
test('a halo does not substitute for the shadow and all path coordinates are finite', () => {
    for (const illumination of [0, 0.2, 0.5, 0.8, 1]) {
        const svg = moonDisk({ ...moonAt(1755000000), illumination });
        assert.ok(svg.includes('moon-face'));
        assert.doesNotMatch(svg, /NaN|Infinity|undefined/);
    }
});

test('inclusive AQ bands and constant chart values retain their scale', () => {
    for (const n of [20, 40, 60, 80, 100]) {
        assert.deepEqual(airBand(n), airBand(n - 1));
        assert.notEqual(airBand(n).color, airBand(n + 0.1).color);
    }
    assert.equal(scaled([2, 2, null, undefined], 5)(2), 0.5);
    assert.equal(scaled([0, 0], 20, true)(0), 0);
});
test('provider-controlled place names and alert text stay text', () => {
    const text = '<bad-tag onclick="boom">&';
    const f = makeFormat('UTC'),
        now = 1755000000;
    const d = {
        location: { name: text },
        current: { weatherCode: 0, isDay: true },
        alertsCheckedAt: now,
        alerts: [{ title: text, detail: text, instruction: text, startDate: now - 10, endDate: now + 10 }]
    };
    const ctx = { d, f, now, alertState: 'ready', hours: [], days: [], daylight: true };
    for (const html of [home(ctx), alerts(ctx)]) {
        assert.equal(html.includes('<bad-tag'), false);
        assert.ok(html.includes('&lt;bad-tag'));
    }
    assert.ok(!alerts({ ...ctx, now: now + 10 }).includes('&lt;bad-tag'));
    assert.ok(!alerts({ ...ctx, alertState: 'failed' }).includes('没有生效'));
});

test('visibility never turns missing values into haze, or a storm into fair weather', () => {
    assert.equal(cond(0, true, null), '晴');
    assert.equal(cond(0, true, 5), '晴');
    assert.equal(cond(2, true, 4.9), '低能见度');
    assert.equal(cond(95, true, 0.6), '雷雨');
    assert.equal(cond(56), '冻毛毛雨');
    assert.equal(cond(4), '天气多变');
    assert.equal(wx(0, true, 1), wx(45));
    assert.notEqual(wx(51), wx(61));
    assert.notEqual(wx(96), wx(95));
    for (let c = 0; c <= 99; c++) assert.doesNotMatch(wx(c, false), /undefined|NaN/);
});

test('previous-day readings are never pinned to a new temperature range', () => {
    const f = makeFormat('Asia/Shanghai'),
        now = t('2026-12-14T16:02:00Z');
    const days = [{ date: now, low: 4, high: 8, weatherCode: 1 }];
    const d = { current: { temperature: 6 }, updatedAt: now - 900 };
    const opts = { days, index: 0, f, d, now };
    assert.doesNotMatch(daily(opts), /<b style="left:/);
    d.updatedAt = now - 1;
    assert.match(daily(opts), /<b style="left:50%/);
});

test('24-hour chart announces each repeated hour on the autumn day', () => {
    const f = makeFormat('America/New_York');
    const hours = [5, 6, 7].map((h) => ({
        time: Date.UTC(2026, 10, 1, h) / 1000,
        temperature: 6,
        apparentTemperature: 5,
        weatherCode: 1,
        precipitationProbability: 0,
        windSpeed: 10
    }));
    const page = hourly({ hours, index: 0, f });
    assert.match(page, /01:00 GMT-4/);
    assert.match(page, /01:00 GMT-5/);
    assert.doesNotMatch(page, /02:00 GMT/);
});

test('hourly apparent temperature trace restarts after a gap and does not draw zero', () => {
    const f = makeFormat('Asia/Shanghai');
    const hours = [10, 11, null, 12, 13].map((apparentTemperature, index) => ({
        time: Date.UTC(2026, 5, 1, index) / 1000, temperature: 12, apparentTemperature,
        weatherCode: 0, precipitationProbability: 0, windSpeed: 8
    }));
    const page = hourly({ hours, index: 2, f });
    const dashed = page.match(/<path d="([^"]+)" stroke="#ffdc99"/)[1];
    assert.equal(dashed.replace(/[^ML]/g, ''), 'MLML');
    assert.match(page, /体感 —/);
});
