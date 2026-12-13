import test from 'node:test';
import assert from 'node:assert/strict';
import { air, airStart } from '../src/air.js';
import { airBand, makeFormat } from '../src/format.js';

const start = Date.UTC(2026, 10, 1, 4) / 1000;
const rows = Array.from({ length: 24 }, (_, i) => ({
    time: start + i * 3600,
    value: 20 + i,
    concentrations: { pm25: i, pm10: 100 + i, o3: 200 + i, no2: 300 + i, so2: 400 + i, co: 500 + i }
}));

function render(fields = {}, index = 0, metric = 'aqi', zone = 'UTC', twelve = false, now) {
    const airQuality = { updatedAt: start, europeanAQI: 20, hourly: rows, ...fields };
    return air({ airQuality, timezoneIdentifier: zone }, index, metric, makeFormat(zone, { twelve }).time, now);
}

function buttonAt(html, index) {
    return html.match(new RegExp(`<button [^>]*data-index="${index}"[^>]*>.*?</button>`))[0];
}

test('European AQI thresholds share the home page labels, including the open final band', () => {
    for (const [value, label] of [
        [0, '优'],
        [20, '优'],
        [21, '良'],
        [40, '良'],
        [60, '中等'],
        [80, '较差'],
        [100, '很差'],
        [101, '极差'],
        [222, '极差']
    ]) {
        const html = render({ europeanAQI: value });
        assert.equal(airBand(value).label, label);
        assert.ok(html.includes(`欧洲空气质量指数 ${value}，${label}`));
        assert.ok(html.includes(`color:${airBand(value).color}">${label}</span>`));
        assert.doesNotMatch(html, /NaN|Infinity|undefined/);
    }
    assert.match(render({ europeanAQI: -1 }), /无法获得空气质量数据/);
    assert.match(air({}), /无法获得空气质量数据/);
});

test('six stable pollutant selectors switch the same hour to concentration units', () => {
    for (const [i, key] of ['pm25', 'pm10', 'o3', 'no2', 'so2', 'co'].entries()) {
        const html = render({ pm25: 0, pm10: null }, 11, key);
        assert.equal(html.match(/data-go="pollutant"/g).length, 7);
        assert.equal(html.match(/data-go="aqpoint"/g).length, 24);
        assert.match(html, new RegExp(`data-key="${key}"[^>]*aria-pressed="true"`));
        assert.match(html, /PM2.5 细颗粒物，0.0 μg\/m³/);
        assert.match(html, /PM10 可吸入颗粒物，暂无读数/);
        assert.match(buttonAt(html, 11), /aria-pressed="true"/);
        assert.ok(buttonAt(html, 11).includes(`${i * 100 + 11}.0 μg/m³`));
    }
});

test('absent samples, missing timestamps and gaps do not move adjacent readings or connect across gaps', () => {
    const hourly = [rows[4], rows[3], rows[0], rows[1], { ...rows[5], value: null }];
    const html = render({ hourly }, 2);
    assert.match(buttonAt(html, 2), /06:00，AQI 暂无读数/);
    assert.match(buttonAt(html, 3), /07:00，AQI 23 良/);
    assert.match(buttonAt(html, 5), /09:00，AQI 暂无读数/);
    assert.match(buttonAt(render({ hourly }, 5, 'pm25'), 5), /09:00，PM2.5 5.0 μg\/m³/);
    const graph = html.match(/<svg class="air-trace"[\s\S]*?<\/svg>/)[0];
    assert.equal(graph.match(/fill="url\(#air-mist\)"/g).length, 2);
    assert.match(render({ hourly: rows.map(({ time, value }) => ({ time, value })) }, 0, 'co'), /暂无逐小时数据/);
    assert.doesNotMatch(render({ hourly: [] }), /data-go="aqpoint"/);
});

test('the repeated hour has two distinct accessible labels and a chosen reading', () => {
    const html = render({}, 2, 'aqi', 'America/New_York', true);
    assert.match(buttonAt(html, 1), /上午1:00 GMT-4，AQI 21/);
    assert.match(buttonAt(html, 2), /上午1:00 GMT-5，AQI 22/);
    assert.match(html, /上午1:00 GMT-5\s*<strong>22/);
    assert.match(buttonAt(render({}, 0, 'aqi', 'Asia/Kathmandu'), 0), /09:45，AQI 20/);
});

test('the rolling window stays anchored to the provider grid through missing first hours', () => {
    const anchor = start + 1800;
    const quality = { updatedAt: anchor, hourly: [{ time: anchor + 7200 }] };
    assert.equal(airStart(null, start), null);
    assert.equal(airStart({ hourly: [] }, start), null);
    assert.equal(airStart({ hourly: rows }), start);
    assert.equal(airStart(quality), anchor);
    assert.equal(airStart(quality, anchor - 300), anchor);
    assert.equal(airStart(quality, anchor + 3599.99), anchor);
    assert.equal(airStart(quality, anchor + 3600), anchor + 3600);
    assert.equal(airStart(quality, anchor + 7200), anchor + 7200);
});

test('the 24-hour chart rolls across midnight without shifting a missing AQI or a pollutant', () => {
    const hourly = [
        rows[0],
        { ...rows[1], value: null },
        ...rows.slice(3),
        { time: start + 24 * 3600, value: 44, concentrations: { pm25: 24 } },
        { time: start + 25 * 3600, value: 45, concentrations: { pm25: 25 } }
    ];
    const show = (offset, metric) => render({ hourly }, 2, metric, 'America/Bogota', false, start + offset);
    const first = show(3600, 'aqi');
    assert.equal(first.match(/data-go="aqpoint"/g).length, 24);
    assert.match(buttonAt(first, 0), /周日 00:00，AQI 暂无读数/);
    assert.match(buttonAt(first, 1), /周日 01:00，AQI 暂无读数/);
    assert.match(buttonAt(first, 2), /周日 02:00，AQI 23/);
    assert.match(buttonAt(first, 23), /周日 23:00，AQI 44/);
    assert.match(buttonAt(show(3600, 'pm25'), 0), /周日 00:00，PM2.5 1.0 μg\/m³/);
    const second = show(7200, 'pm25');
    assert.equal(second.match(/data-go="aqpoint"/g).length, 24);
    assert.match(buttonAt(second, 0), /周日 01:00，PM2.5 暂无读数/);
    assert.match(buttonAt(second, 23), /周一 00:00，PM2.5 25.0 μg\/m³/);
    assert.ok(buttonAt(second, 23).includes(`data-instant="${start + 25 * 3600}"`));
    const legacy = render({}, 0, 'aqi', 'America/New_York', true, start + 3600);
    assert.match(buttonAt(legacy, 0), /上午1:00 GMT-4，AQI 21/);
    assert.match(buttonAt(legacy, 1), /上午1:00 GMT-5，AQI 22/);
    assert.match(buttonAt(legacy, 23), /AQI 暂无读数/);
});
