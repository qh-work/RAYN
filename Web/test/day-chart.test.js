import test from 'node:test';
import assert from 'node:assert/strict';
import { makeFormat } from '../src/format.js';
import { dayChart, dayGrid, fields, pickTime, projection, traces } from '../src/day-chart.js';

const hour = 3600;
const timestamp = (iso) => Date.parse(iso) / 1000;
function day(iso, count = 24, offset = 0) {
    const date = timestamp(iso);
    return {
        date,
        hours: Array.from({ length: count }, (_, i) => ({
            time: date + offset + i * hour,
            temperature: i - 3,
            apparentTemperature: i - 6,
            isDay: i > 6 && i < 19,
            weatherCode: 2,
            visibility: 8,
            windDirection: 356,
            windSpeed: 16,
            windGust: 24,
            pressure: 1013.25,
            precipitationProbability: i * 3,
            precipitation: 0.1,
            dewPoint: -8,
            relativeHumidity: 65,
            uvIndex: 0
        }))
    };
}

const f = makeFormat('America/New_York');
const winter = day('2026-01-04T00:00-05:00');
const spring = day('2026-03-08T00:00-05:00', 23);
const fall = day('2026-11-01T00:00-04:00', 25);
const context = (point = winter) => ({
    days: [point],
    index: 0,
    f,
    now: winter.date + 10 * hour + 515,
    dayMetric: 'temperature'
});

test('last day ends at local midnight even on 23-hour and 25-hour days', () => {
    const a = dayGrid(spring, null, f),
        b = dayGrid(fall, null, f);
    assert.equal(a.length, 23);
    assert.equal(b.length, 25);
    assert.equal(a[2].name, '03:00');
    assert.equal(a.at(-1).name, '23:00');
    assert.match(b[1].name, /01:00 GMT-4/);
    assert.match(b[2].name, /01:00 GMT-5/);
    assert.equal(b.at(-1).name, '23:00');
    assert.equal(pickTime(b, b[2].time, b[1].time, f), 2);
    assert.equal(pickTime(b, null, b[2].time + 100, f), 2);
});

test('preserve local clock when hopping between dates and avoid a fictitious spring hour', () => {
    const a = dayGrid(spring, null, f),
        b = dayGrid(fall, null, f);
    assert.equal(a[pickTime(a, winter.date + 15 * hour, 0, f)].name, '15:00');
    assert.equal(b[pickTime(b, winter.date + 15 * hour, 0, f)].name, '15:00');
    assert.equal(a[pickTime(a, winter.date + 2 * hour, 0, f)].name, '01:00');
    assert.equal(projection(context(winter), 'temperature').cursor, 10);
    assert.equal(projection(context(fall), 'temperature').cursor, 13);
});

test('preserve the real :45 or :30 sample grid across fractional offsets', () => {
    for (const [zone, iso, offset] of [
        ['Asia/Kathmandu', '2026-01-01T00:00+05:45', 2700],
        ['Asia/Kolkata', '2026-01-01T00:00+05:30', 1800]
    ]) {
        const d = day(iso, 24, offset);
        const rows = dayGrid(d, null, makeFormat(zone));
        assert.equal(rows.length, 24);
        assert.equal(rows[0].name, offset === 2700 ? '00:45' : '00:30');
        assert.equal(rows[23].time, d.hours[23].time);
    }
});

test('missing time slots and missing scalar readings break paths, real zeroes remain plotted', () => {
    const d = day('2026-02-16T00:00-05:00');
    d.hours[5].temperature = null;
    d.hours.splice(12, 1);
    const ctx = { ...context(d), dayInstant: d.date + 12 * hour };
    const result = projection(ctx, 'temperature');
    assert.equal(result.points.length, 24);
    assert.equal(result.points[3].value, 0);
    assert.equal(result.points[5].y, null);
    assert.equal(result.points[12].y, null);
    assert.equal(result.points[12].reading, null);
    assert.equal(result.cursor, 12);
    assert.deepEqual(
        traces(result.points).map((path) => path.length),
        [5, 6, 11]
    );
    const markup = dayChart(ctx);
    assert.equal((markup.match(/class="trace-line"/g) || []).length, 3);
    assert.match(markup, /该时段暂无读数/);
    assert.match(markup, /缺失时段留空/);
    assert.doesNotMatch(markup, /NaN|undefined|Infinity/);
});

test('the selector, tick labels and cursor all respect display settings without mutating forecasts', () => {
    const metric = context(),
        us = { ...metric, f: makeFormat(f.zone, { fahrenheit: true, imperial: true, twelve: true }) };
    const before = JSON.stringify(metric.days);
    assert.equal(projection(us, 'temperature').points[3].value, 32);
    assert.equal(projection(us, 'wind').unit, 'mph');
    assert.equal(projection(us, 'visibility').unit, 'mi');
    assert.equal(projection(us, 'pressure').unit, 'inHg');
    assert.equal(projection(us, 'precipitation').field.bars, true);
    assert.deepEqual(projection(us, 'humidity').ticks, ['0', '25', '50', '75', '100']);
    assert.equal(projection(metric, 'pressure').unit, 'hPa');
    for (const c of [metric, us]) {
        for (const key of Object.keys(fields)) {
            const chart = projection(c, key);
            assert.equal(chart.complete, true);
            assert.ok(chart.points.every((p) => p.y >= 0 && p.y <= 100));
            assert.match(dayChart({ ...c, dayMetric: key }), new RegExp('value="' + key + '" selected'));
            assert.doesNotMatch(dayChart({ ...c, dayMetric: key }), /NaN|undefined|Infinity/);
        }
    }
    assert.equal(JSON.stringify(metric.days), before);
});

test('all-missing values are explained and days without hourly coverage use the summary layout', () => {
    const d = day('2026-05-12T00:00-04:00');
    for (const row of d.hours) row.uvIndex = null;
    const ctx = { ...context(d), dayMetric: 'uv' };
    assert.match(dayChart(ctx), /该日期暂无紫外线指数预报/);
    assert.doesNotMatch(dayChart(ctx), /trace-line/);
    assert.equal(dayChart(context({ date: d.date })), '');
    assert.equal(dayChart(context({ date: d.date, hours: [] })), '');
    assert.equal(dayChart({ ...ctx, index: 33 }), '');
});
