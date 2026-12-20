import assert from 'node:assert/strict';
import test from 'node:test';
import { qweatherProvider } from '../src/qweather.js';
import { WeatherSession } from '../src/session.js';
import { nearTerm, weatherRisks } from '../src/guidance.js';
import { makeFormat } from '../src/format.js';
import { alerts, clothing, hourly } from '../src/forecast.js';
import { snapshotAt } from '../src/snapshot.js';

// Synthetic data only. The test transport never connects to a weather service.
const host = ['test', 'xy', 'qweatherapi', 'com'].join('.');
const key = 'synthetic';
const place = { id: 'sample', latitude: 0, longitude: 0, timezoneIdentifier: 'UTC' };
const start = Date.UTC(2026, 0, 1) / 1000;
const stamp = hours => new Date((start + hours * 3600) * 1000).toISOString();
const tick = () => new Promise(resolve => setImmediate(resolve));

function responses() {
    const daytime = {
        condition: { code: '100' },
        precipitation: { type: 'none', probability: 0, amount: { value: 0 } },
        wind: { speed: { value: 2 }, direction: { degree: 20 } },
        windGustMax: { value: 5 }
    };
    const current = {
        ...daytime, temperature: { value: 16 }, humidity: 0.65, windGust: { value: 4 },
        visibility: { value: 5100 }, dewPoint: { value: 9 }, pressure: { value: 1010 },
        cloudCover: 0.2, validTime: stamp(0.75), metadata: { attributions: ['Example'] }
    };
    return {
        current,
        hourly: {
            hours: Array.from({ length: 48 }, (_, i) => ({
                ...current, forecastTime: stamp(i + 1), temperature: { value: 8 + (i % 12) }
            }))
        },
        daily: {
            metadata: { attributions: ['Example', 'Secondary'] },
            days: Array.from({ length: 10 }, (_, i) => ({
                forecastStartTime: stamp(i * 24), temperatureMax: { value: 20 },
                temperatureMin: { value: 8 }, daytime, nighttime: structuredClone(daytime)
            }))
        }
    };
}

function transport(data, calls = []) {
    return async (url, init) => {
        const { origin, pathname, searchParams } = new URL(url);
        const product = pathname.split('/')[3];
        assert.equal(origin, 'https://' + host);
        assert.equal(pathname, '/weather/v1/' + product + '/0.00/0.00');
        assert.ok(!url.includes(key));
        assert.ok(!searchParams.has('key'));
        assert.deepEqual(init.headers, { 'X-QW-Api-Key': key });
        assert.equal(init.redirect, 'error');
        assert.equal(init.cache, 'no-store');
        assert.equal(init.credentials, 'omit');
        assert.equal(init.referrerPolicy, 'no-referrer');
        if (product === 'hourly') assert.equal(searchParams.get('hours'), '48');
        if (product === 'daily') assert.equal(searchParams.get('days'), '10');
        calls.push(product);
        return { ok: true, json: async () => data[product] };
    };
}

test('only bare QWeather hostnames and a nonempty API key are accepted', () => {
    for (const bad of ['', 'qweatherapi.com', 'other.example', host + '.example', 'https://' + host,
        host + ':443', host + '/path', 'test@' + host, host + '#test', host + '?arg', '.' + host,
        '-' + host, 'test..' + host, 'test\\' + host, 'ü.' + host]) {
        assert.throws(() => qweatherProvider(bad, key), /API Host/);
    }
    for (const bad of ['', 'bad\nheader', 'two words']) assert.throws(() => qweatherProvider(host, bad), /API KEY/);
});

test('only the three forecast resources use the personal header and no credentials reach the model', async () => {
    const data = responses(), calls = [];
    const d = await qweatherProvider(host, key)(place, { fetcher: transport(data, calls) });
    assert.deepEqual(calls, ['current', 'hourly', 'daily']);
    assert.ok(!JSON.stringify(d).includes(key) && !JSON.stringify(d).includes(host));
    assert.deepEqual(d.forecastCredits, ['Example', 'Secondary']);
    assert.equal(d.updatedAt, start + 2700);
    assert.equal(d.current.visibility, 5.1);
    assert.equal(d.hourly[1].visibility, 5.1);
    assert.equal(d.daily.length, 10);
    assert.equal(d.hourly.length, 48);
    const risk = weatherRisks(nearTerm({ ...snapshotAt(d, d.updatedAt), now: d.updatedAt }));
    assert.equal(risk.complete, true);
    assert.deepEqual(risk.items, []);
});

test('missing future hours leave a chart gap and an incomplete risk assessment', async () => {
    const data = responses();
    data.hourly.hours.splice(2, 1);
    data.current.visibility = { value: 900 };
    data.daily.days[0].nighttime.precipitation.amount.value = null;
    const d = await qweatherProvider(host, key)(place, { fetcher: transport(data) });
    const ctx = { ...snapshotAt(d, d.updatedAt), now: d.updatedAt, place, f: makeFormat('UTC'), index: 3 };
    assert.equal(d.hourly[3].missing, true);
    assert.equal(d.daily[0].precipitation, null);
    assert.equal(d.daily[1].precipitation, 0);
    const risk = weatherRisks(nearTerm(ctx));
    assert.equal(risk.complete, false);
    assert.equal(risk.items[0].title, '低能见度');
    assert.match(alerts(ctx), /无法完整评估/);
    assert.match(clothing(ctx), /部分时段缺少预报/);
    assert.match(hourly(ctx), /暂无预报/);
    assert.doesNotMatch(hourly(ctx), /NaN|undefined|null%/);
});

test('switching sources drops pending answers, cached cities and previous providers', async () => {
    const snapshot = source => ({ source, updatedAt: start, fetchedAt: start, location: place });
    const session = new WeatherSession({
        changed() {}, now: () => start, providers: { forecast: async () => snapshot('default') }
    });
    session.select(place);
    await tick();
    assert.equal(session.d.source, 'default');
    assert.equal(session.recent.size, 1);
    let resolve, signal;
    session.setForecastProvider((p, options) => {
        signal = options.signal;
        return new Promise(done => { resolve = done; });
    });
    assert.equal(session.d, null);
    assert.equal(session.recent.size, 0);
    session.setForecastProvider(async () => snapshot('new'));
    assert.equal(signal.aborted, true);
    resolve(snapshot('old'));
    await tick();
    assert.equal(session.d.source, 'new');
    session.setForecastProvider(null, false);
    assert.equal(session.qweather, false);
    assert.equal(session.d, null);
    assert.equal(session.recent.size, 0);
    session.refresh();
    await tick();
    assert.equal(session.d.source, 'default');
});
