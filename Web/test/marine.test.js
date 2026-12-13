import test from 'node:test';
import assert from 'node:assert/strict';
import { makeFormat } from '../src/format.js';
import { sky, lunarDetail, marineDetail } from '../src/sky.js';
import { fetchMarine } from '../src/weather.js';

const location = { latitude: 40.7128, longitude: -74.006 };
const timezoneIdentifier = 'America/New_York';
const f = makeFormat(timezoneIdentifier);
const now = Date.UTC(2026, 11, 13, 17, 15) / 1000;
const context = (marine) => ({ now, days: [], f, d: { location, timezoneIdentifier, marine } });
const getMarine = (response) =>
    fetchMarine(location, {
        fetcher: async () => ({ ok: true, json: async () => response })
    });

test('marine detail starts on the summary reading and excludes past and overlapping hourly points', async () => {
    const time = Array.from({ length: 26 }, (_, i) => now - 4500 + i * 3600);
    const sea = await getMarine({
        current: { time: now, wave_height: 0.16, wave_direction: 170 },
        hourly: { time, wave_height: time.map((_, i) => (i === 0 ? 0.12 : i === 1 ? 0.16 : 0.3)) }
    });
    const ctx = context(sea);
    assert.match(sky(ctx), /浪高 0\.2 m/);
    const initial = marineDetail(ctx);
    assert.match(initial, /12:15 · 浪高/);
    assert.match(initial, /0\.2 m<\/h2>/);
    assert.match(initial, /170°/);
    assert.equal(initial.match(/data-go="wave-hour"/g).length, 24);
    assert.match(initial, /data-index="0" aria-pressed="true"\s+aria-label="12:15，浪高 0\.2 m"/);
    const next = marineDetail({ ...ctx, index: 1 });
    assert.match(next, /13:00 · 浪高/);
    assert.match(next, /0\.3 m<\/h2>/);
    assert.match(marineDetail({ ...ctx, index: 24 }), /data-index="23" aria-pressed="true"/);
});

test('a calm current reading still has a detail page when the hourly series is missing', async () => {
    const sea = await getMarine({ current: { time: now, wave_height: 0, sea_surface_temperature: 0 } });
    const html = marineDetail(context(sea));
    assert.match(html, /12:15 · 浪高/);
    assert.match(html, /0\.0 m<\/h2>/);
    assert.match(html, /<strong>0°<\/strong>/);
    assert.doesNotMatch(html, /暂无海况数据|wave-chart|NaN|undefined/);
});

test('without current data the latest eligible hour is selected once, followed by future waves', async () => {
    const t = Math.floor(Date.now() / 1000);
    const sea = await getMarine({
        hourly: { time: [t - 3800, t - 300, t + 3300], wave_height: [0.2, 0.8, 1.2] }
    });
    assert.equal(sea.updatedAt, t - 300);
    const ctx = context(sea);
    const html = marineDetail(ctx);
    assert.ok(html.includes(f.time(t - 300) + ' · 浪高'));
    assert.match(html, /0\.8 m<\/h2>/);
    assert.equal(html.match(/data-go="wave-hour"/g).length, 2);
    assert.match(marineDetail({ ...ctx, index: 1 }), /1\.2 m<\/h2>/);
    assert.match(marineDetail(context({ hourly: sea.hourly.slice(1) })), /0\.8 m<\/h2>/);
    assert.match(marineDetail(context(null)), /暂无海况数据/);
});

test('moon summary, calendar and spoken labels use the same illuminated fraction wording', () => {
    const ctx = context(null);
    assert.match(sky(ctx), /亮面占比 \d+%/);
    const calendar = lunarDetail({ ...ctx, index: 0 });
    assert.match(calendar, /<p>亮面占比 \d+%/);
    assert.equal(calendar.match(/aria-label="[^"]+，亮面占比 \d+%"/g).length, 14);
});

test('marine outages offer retry, while a genuinely unsupported location offers navigation', () => {
    const ctx = context(null);
    for (const marineState of ['idle', 'loading']) {
        const html = marineDetail({ ...ctx, marineState });
        assert.match(html, /正在获取海况/);
        assert.doesNotMatch(html, /重试|暂无海况/);
    }
    const failed = { ...ctx, marineState: 'failed' };
    assert.match(sky(failed), /data-go="retry-marine"/);
    assert.match(marineDetail(failed), /data-go="retry-marine">重试/);
    assert.doesNotMatch(marineDetail(failed), /暂无海况/);
    const unsupported = { ...ctx, marineState: 'unsupported' };
    assert.doesNotMatch(sky(unsupported), /sea-link/);
    assert.match(marineDetail(unsupported), /data-go="sky">返回天文/);
    assert.doesNotMatch(marineDetail(unsupported), /重试/);
});

test('a failed sea update keeps the last reading available and labels its original local time', () => {
    const sea = { updatedAt: now, waveHeight: 0.5 };
    const ctx = { ...context(sea), marineState: 'failed' };
    assert.match(sky(ctx), /上次海况 12:15/);
    assert.match(sky({ ...ctx, now: now + 86400 }), /上次海况 12\/13 12:15/);
    assert.match(marineDetail(ctx), /0\.5 m<\/h2>/);
});
