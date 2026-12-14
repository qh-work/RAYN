import assert from 'node:assert/strict';
import test from 'node:test';
import { clothingAdvice, nearTerm, outfit, weatherRisks } from '../src/guidance.js';
import { alerts, clothing, guidanceBar } from '../src/guidance-view.js';
import { officialStatus, nextOfficialChange } from '../src/alerts.js';
import { makeFormat } from '../src/format.js';
import { presets } from '../src/preferences.js';
import { WeatherSession } from '../src/session.js';

const hour = 3600;
const now = Date.parse('2026-12-13T21:00:00+08:00') / 1000;
const f = makeFormat('Asia/Shanghai');
const baseline = {
    temperature: 16,
    weatherCode: 1,
    isDay: false,
    visibility: 15,
    windSpeed: 9,
    windGust: 18,
    precipitationProbability: 10,
    precipitation: 0,
    snowfall: 0,
    uvIndex: 0
};
function view(change = {}, observations = {}) {
    return {
        now,
        f,
        place: presets[0],
        alertState: 'unsupported',
        d: { updatedAt: now - 60, current: { ...baseline, feelsLike: 14, ...change } },
        hours: Array.from({ length: 8 }, (_, i) => ({
            ...baseline,
            apparentTemperature: 13.5,
            time: now + i * hour,
            ...observations[i]
        })),
        days: [{ low: 11, high: 18, date: now - 21 * hour }]
    };
}
const hazardNames = (ctx) => weatherRisks(nearTerm(ctx)).items.map((i) => i.title);

test('clothing follows apparent temperature, valid zero, fallback and all four boundaries', () => {
    const levels = ['厚外套或羽绒服', '夹克或薄外套', '长袖或薄外套', '短袖或轻薄长袖', '透气夏装'];
    for (const [index, boundary] of [8, 16, 24, 29].entries()) {
        assert.equal(outfit(boundary - 0.01, 45).what, levels[index]);
        assert.equal(outfit(boundary, -4).what, levels[index + 1]);
    }
    assert.equal(outfit(0, 27).what, levels[0]);
    assert.deepEqual(outfit(null, 25), { ...outfit(25, 10), apparent: false });
    assert.equal(outfit(NaN, null), null);
    assert.match(clothing(view({ feelsLike: null })), /气温 16°C/);
    assert.match(clothing({ ...view(), f: makeFormat('Asia/Shanghai', { fahrenheit: true }) }), /体感 57°F/);
    assert.match(guidanceBar(view()), /夹克或薄外套/);
});

test('clothing considers today’s spread and future wind, UV and snow, never a dangerous umbrella', () => {
    const base = { precipitation: 0.2, weatherCode: 61 };
    assert.match(clothing(view(base)), /带伞/);
    for (const risk of [
        ...[95, 96, 99, 56, 57, 66, 67, 71, 73, 75, 77, 85, 86].map((weatherCode) => ({ weatherCode })),
        { windGust: 60 },
        { windSpeed: 50 },
        { snowfall: 0.1 }
    ]) {
        assert.doesNotMatch(clothing(view(base, { 6: risk })), /带伞|打伞/);
        assert.doesNotMatch(clothing(view({ ...base, ...risk })), /带伞|打伞/);
    }
    const ctx = view(base, { 1: { windSpeed: 30 }, 4: { uvIndex: 3 } });
    ctx.days[0].high = 21;
    const text = clothing(ctx);
    assert.match(text, /早晚温差大/);
    assert.match(text, /防风外套/);
    assert.match(text, /雨衣/);
    assert.match(text, /明天 01:00[^。]+防晒/);
    ctx.days[0].high -= 0.01;
    assert.doesNotMatch(clothing(ctx), /早晚温差大/);
    assert.match(clothing(view(base, { 0: { windGust: 78 }, 7: { weatherCode: 99 } })), /带伞/);
});

test('risk rules use actual temperature, km, and km/h rather than displayed units or apparent temperature', () => {
    for (const [title, readings] of [
        ['雷暴', [95]],
        ['雷暴伴冰雹', [96, 99]],
        ['冻雨', [56, 57, 66, 67]],
        ['强降雨', [65, 82]],
        ['强降雪', [75, 86]],
        ['大风', [{ windSpeed: 50 }, { windGust: 60 }]],
        ['高温', [{ temperature: 35 }]],
        ['低温', [{ temperature: -10 }]],
        ['低能见度', [{ visibility: 0 }, { visibility: 0.999 }]]
    ]) {
        for (const reading of readings) {
            const record = typeof reading === 'number' ? { weatherCode: reading } : reading;
            assert.deepEqual(hazardNames(view(record)), [title]);
            assert.deepEqual(hazardNames(view({}, { 6: record })), [title]);
            assert.deepEqual(hazardNames(view({}, { 0: record, 7: record })), []);
        }
    }
    assert.deepEqual(
        hazardNames(
            view(
                {
                    feelsLike: 41,
                    temperature: 34.99,
                    windSpeed: 49.9,
                    windGust: 59.99,
                    visibility: 1,
                    weatherCode: 63
                },
                { 4: { temperature: -9.99, weatherCode: 73 } }
            )
        ),
        []
    );
    const ctx = view({ temperature: -10, windGust: 60, visibility: 0.5, weatherCode: 95 });
    const page = alerts({ ...ctx, f: makeFormat('Asia/Shanghai', { imperial: true, fahrenheit: true }) });
    assert.match(alerts(view({ visibility: 0.999 })), /999.0 m/);
    assert.match(page, /14°F/);
    assert.match(page, /37 mph/);
    assert.match(page, /0.3 mi/);
    assert.match(page, /实况 12月13日 20:59/);
    assert.match(page, /雷暴/);
    assert.match(page, /暂停户外活动/);
});

test('gaps do not join nonadjacent hazards or create a false all-clear', () => {
    const wet = { weatherCode: 65 };
    const ctx = view({}, { 1: wet, 2: wet, 5: wet, 6: { windSpeed: 53 } });
    assert.match(alerts(ctx), /22:00 – 23:00、明天 02:00/);
    assert.deepEqual(hazardNames(ctx), ['强降雨', '大风']);
    ctx.hours.splice(3, 1);
    assert.equal(weatherRisks(nearTerm(ctx)).complete, false);
    assert.match(alerts(ctx), /部分时段或指标缺少数据/);
    assert.match(alerts(ctx), /强降雨/);
    const missing = view({ visibility: null, windGust: null });
    assert.doesNotMatch(alerts(missing), /触发提醒|低能见度|暂无生效/);
    assert.match(alerts(view()), /未触发提醒/);
    assert.equal(clothingAdvice(nearTerm({ ...ctx, expired: true })), null);
    ctx.d.updatedAt = now - 7201;
    assert.equal(nearTerm(ctx), null);
    assert.doesNotMatch(alerts(ctx), /强降雨|未触发提醒/);
    assert.match(alerts({ ...ctx, d: null }), /暂时无法评估/);
});

test('local labels disambiguate repeated hours across daylight saving fall-back', () => {
    const start = Date.parse('2026-11-01T04:00:00Z') / 1000;
    const ctx = view();
    ctx.now = ctx.d.updatedAt = start;
    ctx.f = makeFormat('America/New_York');
    ctx.hours.forEach((r, i) => {
        r.time = start + i * hour;
        if (i === 1 || i === 2) r.weatherCode = 95;
    });
    for (const text of [clothing(ctx), alerts(ctx)]) {
        assert.match(text, /01:00 GMT-4/);
        assert.match(text, /01:00 GMT-5/);
    }
});

test('NWS results have separate ten-minute freshness and expiration. Never infer an empty query', () => {
    const current = { title: 'Wind', detail: 'Stay indoors', startDate: now - 90, endDate: now + 3 };
    const base = { ...view(), place: presets.find((p) => p.id === 'newyork'), alertState: 'ready' };
    const info = (d) => ({ ...base, d: { ...base.d, ...d } });
    for (const [d, expected] of [
        [{ alerts: [current], alertsCheckedAt: now - 20 }, 'active'],
        [{ alerts: [], alertsCheckedAt: now - 599 }, 'clear'],
        [{ alerts: [], alertsCheckedAt: now - 600 }, 'stale'],
        [{ alerts: [current], alertsCheckedAt: now + 1 }, 'stale'],
        [{ alerts: [{ ...current, endDate: now }], alertsCheckedAt: now }, 'stale'],
        [{ alerts: [{ ...current, endDate: null }], alertsCheckedAt: now }, 'failed'],
        [{ alerts: [] }, 'failed'],
        [{ alertsCheckedAt: now }, 'failed']
    ]) {
        assert.equal(officialStatus(info(d)).kind, expected);
        if (expected !== 'clear') assert.doesNotMatch(alerts(info(d)), /没有生效中的官方预警/);
    }
    const ok = info({ alerts: [current], alertsCheckedAt: now });
    assert.equal(nextOfficialChange(officialStatus(ok)), now + 3);
    assert.equal(
        nextOfficialChange(officialStatus(info({ alerts: [], alertsCheckedAt: now - 599 }))),
        now + 1
    );
    assert.equal(nextOfficialChange(officialStatus({ ...ok, alertState: 'failed' })), null);
    for (const alertState of ['loading', 'failed', 'unsupported']) {
        assert.doesNotMatch(alerts({ ...ok, alertState }), /Stay indoors|没有生效中的官方预警/);
    }
    assert.match(alerts({ ...ok, expired: true }), /Stay indoors/);
    assert.match(alerts({ ...ok, expired: true }), /暂时无法评估/);
    assert.doesNotMatch(alerts({ ...ok, now: now + 3 }), /Stay indoors/);
    assert.doesNotMatch(alerts({ ...ok, sampleMode: true }), /Stay indoors|official-site/);
});

test('Chinese bulletins stay recent, escaped and independent of forecasts, partial results and manual links', () => {
    const item = {
        area: '<em>区域</em>',
        title: '<b>发布</b>',
        startDate: now - 630,
        endDate: null,
        instruction: '<script>'
    };
    const ctx = { ...view({ weatherCode: 95 }), chinaState: 'ready' };
    const page = (alertsList, overrides = {}) =>
        alerts({
            ...ctx,
            notices: {
                china: { checkedAt: now, alerts: alertsList, recent: true, partial: false, ...overrides }
            }
        });
    const html = page([item], { partial: true });
    assert.match(html, /中国气象局 · 近期官方通报/);
    assert.match(html, /未注明截止时间/);
    assert.match(html, /列表不完整/);
    assert.match(html, /&lt;b&gt;发布/);
    assert.match(html, /适用区域 · &lt;em&gt;区域/);
    assert.equal(
        nextOfficialChange({
            kind: 'recent',
            checked: now,
            recent: true,
            items: [{ ...item, startDate: now - 86398 }]
        }),
        now + 2
    );
    assert.doesNotMatch(html, /<script>|条预警生效中|暂无生效/);
    assert.match(
        html,
        /href="https:\/\/www.nmc.cn\/publish\/alarm.html" target="_blank" rel="noopener noreferrer"/
    );
    assert.match(html, /天气风险提醒/);
    assert.match(html, /Open-Meteo/);
    assert.match(page([{ ...item, cancelled: true, endDate: now - 3 }]), /解除通报/);
    for (const text of [
        page([]),
        page([{ ...item, startDate: now - 86400 }]),
        page([{ ...item, endDate: now }])
    ]) {
        assert.match(text, /不代表当地没有预警/);
        assert.doesNotMatch(text, /&lt;b&gt;/);
    }
    assert.match(page([item], { checkedAt: now - 600 }), /待复核/);
    assert.doesNotMatch(page([item], { checkedAt: now - 600 }), /&lt;b&gt;/);
    assert.doesNotMatch(alerts({ ...ctx, place: { id: 'device', country: '' } }), /nmc.cn|weather.gov/);
});

test('China feed is opt-in, coalesced, city-bound, and independent of refresh and sample mode', async () => {
    let time = now;
    const jobs = [];
    const china = (place, { signal }) =>
        new Promise((resolve, reject) => {
            jobs.push({ resolve, reject, place, signal });
        });
    const options = { providers: { china }, now: () => time, changed() {} };
    const session = new WeatherSession(options);
    session.select(presets[0]);
    session.refresh(true);
    assert.equal(jobs.length, 0);
    session.china();
    session.china();
    assert.equal(jobs.length, 1);
    const tick = () => new Promise((resolve) => setImmediate(resolve));
    const data = () => ({ checkedAt: time, recent: true, partial: false, alerts: [] });
    jobs[0].resolve(data());
    await tick();
    assert.equal(session.chinaState, 'ready');
    time += 599;
    session.china();
    assert.equal(jobs.length, 1);
    time += 1;
    session.china();
    assert.equal(jobs.length, 2);
    session.select(presets[1]);
    assert.equal(jobs[1].signal.aborted, true);
    jobs[1].resolve(data());
    await tick();
    assert.equal(session.extra.china, undefined);
    assert.equal(session.chinaState, 'idle');
    session.china();
    jobs[2].reject(new Error('offline'));
    await tick();
    assert.equal(session.chinaState, 'failed');
    session.china();
    assert.equal(jobs.length, 3);
    session.china(true);
    assert.equal(jobs.length, 4);
    session.select(presets.find((p) => p.id === 'newyork'));
    session.china();
    assert.equal(jobs.length, 4);
    const sample = new WeatherSession({ ...options, sample: { cities: { shanghai: view().d } } });
    sample.select(presets[0]);
    sample.china();
    assert.equal(jobs.length, 4);
});

test('China uses the original index clock when a second location shares it; manual retry forces a recheck', async () => {
    let time = now;
    const forces = [];
    const china = async (_, { force }) => {
        forces.push(force);
        return {
            checkedAt: forces.length === 1 ? time - 598 : time,
            recent: true,
            partial: false,
            alerts: []
        };
    };
    const session = new WeatherSession({ providers: { china }, now: () => time, changed() {} });
    session.select(presets[0]);
    await session.fetch('china');
    time += 1;
    session.china();
    assert.deepEqual(forces, [false]);
    time += 1;
    session.china();
    await new Promise((resolve) => setImmediate(resolve));
    assert.deepEqual(forces, [false, false]);
    await session.fetch('china', true);
    assert.deepEqual(forces, [false, false, true]);
});
