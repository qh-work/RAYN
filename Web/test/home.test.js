import { test } from 'node:test';
import assert from 'node:assert/strict';
import { home, homeSlots, rangeBar, temperatureTint, trend } from '../src/home.js';
import { makeFormat, scaled } from '../src/format.js';
import { miniature } from '../src/instruments.js';

const f = makeFormat('Asia/Shanghai');
const now = Date.parse('2026-12-13T16:12:00Z') / 1000;
const clear = {
    weatherCode: 0,
    visibility: 12,
    precipitationProbability: 1,
    precipitation: 0,
    snowfall: 0,
    temperature: 4
};
const rain = {
    weatherCode: 51,
    visibility: 8,
    precipitationProbability: 82,
    precipitation: 0.1,
    snowfall: 0,
    temperature: 4
};
const cloudy = { ...clear, weatherCode: 2 };
const schedule = (points) =>
    points.map((h, i) => ({ ...h, time: Math.floor(now / 3600) * 3600 + 3600 * (i + 1) }));
const summarize = (current, points) => trend(current, schedule(points), now, f);

test('a single dry hour between showers never promises the end of rain', () => {
    assert.equal(summarize(rain, [rain, rain, rain, clear, rain, clear]), '逐小时预报');
    assert.match(summarize(rain, [rain, rain, rain, clear, rain, rain]), /^逐小时预报/);
    assert.match(summarize(rain, [rain, rain, rain, clear, clear, clear]), /04:00.*降水减弱/);
    assert.match(summarize(rain, Array(6).fill(rain)), /毛毛雨/);
    assert.match(summarize(rain, Array(6).fill({ ...rain, weatherCode: 71 })), /雪/);
    assert.match(summarize(clear, [clear, rain, rain, rain, rain, rain]), /02:00.*82%/);
});

test('a gap, a lone change or a short forecast falls back to the label', () => {
    assert.match(summarize(clear, [clear, clear, cloudy, clear, clear, clear]), /^逐小时预报$/);
    assert.equal(summarize(clear, [clear, rain]), '逐小时预报');
    const gap = schedule(Array(7).fill(rain));
    gap.splice(2, 1);
    assert.equal(trend(clear, gap, now, f), '逐小时预报');
    assert.equal(trend(clear, schedule(Array(7).fill(clear)).slice(1), now, f), '逐小时预报');
    assert.match(summarize(clear, [clear, clear, cloudy, cloudy, cloudy, cloudy]), /03:00.*云量增多/);
    assert.match(summarize(cloudy, [clear, clear, clear, clear, clear, clear]), /01:00.*转晴/);
    assert.match(summarize(clear, Array(6).fill(clear)), /晴朗/);
});

test('solar events retain their own timestamps and never consume an hourly index', () => {
    const hours = [{ ...clear, time: now - 12 * 60 }, ...schedule(Array(23).fill(clear))];
    const days = [{ date: now - 12 * 60, sunrise: hours[1].time, sunset: hours[6].time + 500 }];
    const slots = homeSlots({ now, d: { current: clear }, hours, days });
    assert.equal(slots.length, 26);
    assert.equal(slots[1].time, slots[2].time);
    assert.equal(slots[2].rise, true);
    assert.equal(slots[2].reading, undefined);
    assert.equal(slots[8].rise, false);
    assert.equal(slots.at(-1).index, 23);
    assert.equal(
        homeSlots({ now, d: { current: clear }, hours, days: [{ sunrise: null, sunset: now }] }).length,
        24
    );
});

test('repeated local hours retain unambiguous accessible names', () => {
    const start = Date.parse('2026-11-01T04:01:00Z') / 1000;
    const ny = makeFormat('America/New_York');
    const hours = Array.from({ length: 12 }, (_, i) => ({ ...clear, time: start - 60 + i * 3600 }));
    const view = home({ now: start, d: { current: clear, location: { name: '纽约' } }, f: ny, days: [], hours });
    assert.match(view, /01:00 GMT-4/);
    assert.match(view, /01:00 GMT-5/);
    assert.equal(ny.hourLabel(hours[1].time), ny.hourLabel(hours[2].time));
    assert.equal(makeFormat('Asia/Kathmandu').hourLabel(hours[1].time), '10:45');
    assert.equal(makeFormat('Asia/Shanghai', { twelve: true }).hourLabel(hours[1].time), '下午1时');
});

test('temperature bars use absolute color anchors and a bounded current marker', () => {
    assert.equal(temperatureTint(9), '#65e2ce');
    assert.equal(temperatureTint(99), temperatureTint(39));
    assert.equal(temperatureTint(-99), temperatureTint(-20));
    assert.notEqual(temperatureTint(11), temperatureTint(12));
    const flat = rangeBar({ low: 0, high: 0 }, scaled([0, 0], 4), -18);
    assert.match(flat, /<b style="left:50%"/);
    const tomorrow = rangeBar({ low: -5, high: 10 }, scaled([-5, 10], 4), null);
    assert.doesNotMatch(tomorrow, /<b |NaN|undefined/);
});

test('the current scene prioritizes weather, alerts and AQ over astronomy', () => {
    const hours = schedule(Array(23).fill(clear));
    const days = Array.from({ length: 10 }, (_, i) => ({
        date: now + 86400 * i,
        low: -2,
        high: 6,
        weatherCode: 2
    }));
    const d = {
        current: clear,
        location: { name: '测试城市' },
        airQuality: { europeanAQI: 40 },
        alertsCheckedAt: now,
        alerts: [{ title: '重要预警', startDate: now - 1, endDate: now + 1 }]
    };
    const view = home({ now, d, f, days, hours, alertState: 'ready' });
    assert.equal((view.match(/class="outlook-row"/g) || []).length, 10);
    assert.match(view, /重要预警/);
    const stale = home({ now, d, f, days, hours, alertState: 'failed' });
    assert.doesNotMatch(stale, /重要预警/);
    assert.match(stale, /上次预警暂未核实/);
    assert.match(stale, /预警待核实/);
    assert.match(view, /欧洲 AQI/);
    assert.doesNotMatch(view, /moon-|月相|home-dial|NaN|undefined/);
});

test('home mini charts use true hourly slots and break each line at missing observations', () => {
    const points = schedule(Array.from({ length: 24 }, (_, i) => ({ relativeHumidity: 50 + i })));
    const svg = miniature(points, 'humidity');
    assert.match(svg, /未来 24 小时预报趋势/);
    assert.equal((svg.match(/vector-effect/g) || []).length, 1);
    points[5].relativeHumidity = null;
    points.splice(13, 1);
    const sparse = miniature(points, 'humidity');
    assert.equal((sparse.match(/vector-effect/g) || []).length, 3);
    assert.doesNotMatch(sparse, /NaN|Infinity|undefined/);
    assert.equal(miniature(points, 'pressure'), '');
    assert.equal(miniature(points.slice(0, 1), 'humidity'), '');
});
