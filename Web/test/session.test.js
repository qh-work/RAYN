import test from 'node:test';
import assert from 'node:assert/strict';
import { WeatherSession } from '../src/session.js';
import { presets, preferences, readStored, persist, defaults } from '../src/preferences.js';

const [a, b] = presets;
const observed = 1755000000;
const tick = () => new Promise((resolve) => setImmediate(resolve));

function controlled() {
    const jobs = [],
        events = [];
    let time = observed;
    const providers = Object.fromEntries(
        ['forecast', 'air', 'marine', 'alerts'].map((key) => [
            key,
            (place, { signal }) =>
                new Promise((resolve, reject) => jobs.push({ key, place, signal, resolve, reject }))
        ])
    );
    const session = new WeatherSession({ providers, changed: (key) => events.push(key), now: () => time });
    const by = (key, place = a) => jobs.findLast((task) => task.key === key && task.place === place);
    return {
        session,
        by,
        jobs,
        events,
        advance: (seconds) => {
            time += seconds;
        }
    };
}
const report = (place, fields = {}) => ({
    location: place,
    updatedAt: observed,
    fetchedAt: observed + 32,
    ...fields
});

test('parallel air and alert receipts are joined even when forecast arrives last', async () => {
    const { session, by, jobs } = controlled();
    session.select(a);
    session.refresh(true);
    session.marine();
    assert.equal(jobs.length, 3);
    by('air').resolve(report(a, { europeanAQI: 72 }));
    by('alerts').resolve({ alerts: [{ title: 'Test' }], checkedAt: observed });
    await tick();
    assert.equal(session.d, null);
    by('forecast').resolve(report(a, { alerts: [] }));
    await tick();
    assert.equal(session.d.airQuality.europeanAQI, 72);
    assert.equal(session.d.alerts[0].title, 'Test');
    assert.equal(session.d.alertsCheckedAt, observed);
    session.marine();
    assert.equal(jobs.length, 4);
    by('marine').resolve(null);
    await tick();
    assert.equal(session.marineState, 'unsupported');
    session.marine();
    assert.equal(jobs.length, 4);
});

test('a rapid A to B to A switch rejects the original callbacks, even if a transport ignores abort', async () => {
    const { session, by, jobs } = controlled();
    session.select(a);
    const first = jobs.slice();
    session.select(b);
    session.select(a);
    assert.equal(jobs.length, 9);
    assert.ok(jobs.slice(0, 6).every((r) => r.signal.aborted));
    by('forecast').resolve(report(a, { version: 3 }));
    by('air').resolve(report(a, { europeanAQI: 15 }));
    by('alerts').resolve(null);
    await tick();
    first.forEach((r) => r.resolve(report(a, { version: 1 })));
    by('forecast', b).reject(Error('cancelled'));
    await tick();
    assert.equal(session.d.version, 3);
    assert.equal(session.d.airQuality.europeanAQI, 15);
    assert.equal(session.alertState, 'unsupported');
    session.select(a);
    assert.equal(jobs.length, 9);
});

test('failed supplements retry independently and a failed refresh preserves the last observation time', async () => {
    const { session, by, jobs, advance } = controlled();
    session.select(a);
    by('forecast').resolve(report(a));
    by('alerts').resolve(null);
    by('air').reject(Error('offline'));
    await tick();
    assert.equal(session.forecastState, 'ready');
    assert.equal(session.airState, 'failed');
    advance(119);
    session.refresh();
    assert.equal(jobs.length, 3);
    advance(1);
    session.refresh();
    assert.equal(jobs.length, 4);
    by('air').resolve(report(a, { europeanAQI: 0 }));
    await tick();
    assert.equal(session.d.airQuality.europeanAQI, 0);
    const job = session.fetch('forecast');
    by('forecast').reject(Error('network'));
    await job;
    assert.equal(session.forecastState, 'failed');
    assert.equal(session.d.fetchedAt, observed + 32);
    session.select(b);
    assert.equal(session.d, null);
    assert.equal(session.airState, 'loading');
});

test('a successful HTTP response cannot make an old or future observation live', async () => {
    for (const age of [-301, 7201, NaN]) {
        const { session, by } = controlled();
        session.select(a);
        by('forecast').resolve(report(a, { fetchedAt: observed + age }));
        await tick();
        assert.equal(session.d, null);
        assert.equal(session.forecastState, 'failed');
    }
});

test('standalone samples are read-only and never call the providers', async () => {
    const sample = { cities: { shanghai: report(a) } };
    const session = new WeatherSession({ sample, providers: { forecast: assert.fail }, changed: () => {} });
    session.select(a);
    session.refresh(true);
    session.marine();
    await session.fetch('forecast');
    assert.equal(session.d, sample.cities.shanghai);
    assert.equal(session.jobs.size, 0);
});

test('preferences accept known types only and storage never keeps a device location', () => {
    const bad = { intensity: 'extreme', imperial: 'yes', motion: 2, debug: true };
    assert.deepEqual(preferences(bad), defaults);
    const savedDescriptor = Object.getOwnPropertyDescriptor(globalThis, 'localStorage');
    let text = '';
    Object.defineProperty(globalThis, 'localStorage', {
        value: {
            getItem: () => text,
            setItem: (_, v) => {
                text = v;
            }
        },
        configurable: true
    });
    try {
        const gps = { ...a, id: 'device', name: 'Private coordinates', latitude: 32.55 };
        const corrupt = { ...b, latitude: 95 };
        assert.ok(persist({ ...defaults, twelve: true }, [a, gps, corrupt], gps));
        assert.ok(!text.includes('Private') && !text.includes('32.55'));
        assert.equal(readStored().saved.length, 1);
        assert.equal(readStored().last, undefined);
        assert.equal(readStored().prefs.twelve, true);
        text = 'not JSON';
        assert.deepEqual(readStored().saved, []);
    } finally {
        if (savedDescriptor) Object.defineProperty(globalThis, 'localStorage', savedDescriptor);
        else delete globalThis.localStorage;
    }
});

test('brief offline city revisits show only that city’s last forecast while reconnecting', async () => {
    const { session, by, advance } = controlled();
    session.select(a);
    by('forecast').resolve(report(a, { version: 1 }));
    by('air').resolve(report(a, { europeanAQI: 5 }));
    by('alerts').resolve({ alerts: [{ title: 'Expired' }], checkedAt: observed });
    await tick();
    session.select(b);
    assert.equal(session.d, null);
    advance(600);
    session.select(a);
    assert.equal(session.d.version, 1);
    assert.equal(session.forecastState, 'loading');
    assert.equal(session.d.airQuality, undefined);
    assert.equal(session.d.alerts, undefined);
    by('forecast').reject(Error('offline'));
    await tick();
    assert.equal(session.forecastState, 'failed');
    assert.equal(session.d.fetchedAt, observed + 32);
    session.select({ ...a, latitude: a.latitude + 1 });
    assert.equal(session.d, null);
    advance(6601);
    session.select(a);
    assert.equal(session.d, null);
});

test('per-tab city cache is bounded and never contains a device location', async () => {
    const { session, by } = controlled();
    const device = { ...a, id: 'device' };
    session.select(device);
    by('forecast', device).resolve(report(device));
    await tick();
    assert.equal(session.recent.size, 0);
    for (const place of presets) {
        session.select(place);
        by('forecast', place).resolve(report(place));
        await tick();
    }
    assert.equal(session.recent.size, 6);
    session.select(a);
    assert.equal(session.d, null);
    session.select(device);
    assert.equal(session.d, null);
});

test('failed marine loads retry after two minutes without waiting for the normal interval', async () => {
    const { session, by, jobs, advance } = controlled();
    session.select(a);
    by('forecast').resolve(report(a));
    await tick();
    session.marine();
    by('marine').reject(Error('service unavailable'));
    await tick();
    assert.equal(session.marineState, 'failed');
    advance(119);
    session.marine();
    assert.equal(jobs.length, 4);
    advance(1);
    session.marine();
    assert.equal(jobs.length, 5);
});

test('reconnecting during a marine request retries one timeout and keeps a successful response', async () => {
    const { session, by, jobs } = controlled();
    session.select(a);
    by('forecast').resolve(report(a));
    await tick();
    session.marine();
    session.marine(true);
    session.marine(true);
    assert.equal(jobs.length, 4);
    by('marine').reject(new DOMException('offline', 'TimeoutError'));
    await tick();
    assert.equal(jobs.length, 5);
    assert.equal(session.marineState, 'loading');
    session.marine(true);
    by('marine').resolve(report(a, { waveHeight: 0.8 }));
    await tick();
    session.marine(true);
    assert.equal(jobs.length, 5);
    assert.equal(session.marineState, 'ready');
    assert.equal(session.d.marine.waveHeight, 0.8);
});

test('a deferred marine retry cannot carry over to the next city', async () => {
    const { session, by, jobs } = controlled();
    session.select(a);
    by('forecast').resolve(report(a));
    await tick();
    session.marine();
    session.marine(true);
    session.select(b);
    by('forecast', b).resolve(report(b));
    await tick();
    session.marine();
    by('marine', a).reject(Error('cancelled'));
    by('marine', b).reject(Error('offline'));
    await tick();
    assert.equal(session.marineState, 'failed');
    assert.equal(jobs.length, 8);
    session.marine(true);
    assert.equal(jobs.length, 9);
    assert.equal(jobs.at(-1).place, b);
});

test('an online event during a failed request triggers exactly one retry in the same session', async () => {
    const { session, by, jobs } = controlled();
    session.select(a);
    session.refresh(true);
    session.refresh(true);
    by('forecast').reject(Error('offline'));
    by('air').resolve(report(a));
    by('alerts').resolve(null);
    await tick();
    assert.equal(jobs.length, 4);
    assert.equal(session.forecastState, 'loading');
    by('forecast').reject(Error('still offline'));
    await tick();
    assert.equal(session.forecastState, 'failed');
    assert.equal(jobs.length, 4);
});

test('a late offline callback cannot retry a request in a new city', async () => {
    const { session, by, jobs } = controlled();
    session.select(a);
    session.refresh(true);
    session.select(b);
    by('forecast', a).reject(Error('late'));
    by('forecast', b).reject(Error('offline'));
    await tick();
    assert.equal(jobs.length, 6);
    assert.equal(session.forecastState, 'failed');
});

test('a newly expired observation is rechecked regardless of request age, with backoff on failure', async () => {
    const { session, by, jobs, advance } = controlled();
    session.select(a);
    by('forecast').resolve(report(a, { updatedAt: observed - 7130 }));
    by('air').resolve(report(a, { updatedAt: observed - 7130 }));
    by('alerts').resolve(null);
    await tick();
    advance(71);
    session.refresh();
    assert.equal(jobs.length, 5);
    by('forecast').reject(Error('offline'));
    by('air').reject(Error('offline'));
    await tick();
    advance(2);
    session.refresh();
    assert.equal(jobs.length, 5);
});
