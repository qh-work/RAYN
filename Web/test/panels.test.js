import test from 'node:test';
import assert from 'node:assert/strict';
import { cityReading } from '../src/panels.js';
import { WeatherSession } from '../src/session.js';
import { presets } from '../src/preferences.js';

const [shanghai, beijing] = presets;
const now = 1797178648;
const reading = (location, updatedAt = now - 120, temperature = 0) => ({
    location,
    updatedAt,
    fetchedAt: now,
    current: { temperature }
});
const session = () => new WeatherSession({ changed() {}, now: () => now });

test('the sidebar reads its active city and exact cached points without fetching another city', () => {
    const state = session();
    state.d = reading(shanghai);
    const cached = reading(beijing, now - 650, -8);
    state.recent.set('beijing', cached);
    assert.equal(cityReading(state, shanghai), state.d);
    assert.equal(cityReading(state, beijing), cached);
    assert.equal(cityReading(state, { ...beijing, longitude: beijing.longitude + 0.0001 }), null);
    assert.equal(cityReading(state, { ...beijing, id: 'another' }), null);
    assert.equal(cityReading(state, presets[3]), null);
    assert.equal(state.jobs.size, 0);
});

test('expired, future and missing values never become temperatures', () => {
    const state = session();
    for (const invalid of [
        reading(shanghai, now - 7201),
        reading(shanghai, now + 301),
        reading(shanghai, now, null),
        reading(shanghai, now, NaN)
    ]) {
        state.d = invalid;
        state.recent.set('shanghai', invalid);
        assert.equal(cityReading(state, shanghai), null);
    }
    state.d = reading(shanghai, now - 7200);
    assert.equal(cityReading(state, shanghai).current.temperature, 0);
});

test('only the active device fix may supply a location card', () => {
    const state = session();
    const device = { ...shanghai, id: 'device' };
    state.recent.set('device', reading(device));
    assert.equal(cityReading(state, device), null);
    state.d = reading(device);
    assert.equal(cityReading(state, device), state.d);
    assert.equal(cityReading(state, shanghai), null);
});

test('preview data uses its recorded clock, independent of live session time', () => {
    const d = reading(beijing);
    const state = new WeatherSession({
        sample: { cities: { beijing: d } },
        changed() {},
        now: () => now + 86400
    });
    assert.equal(cityReading(state, beijing), d);
    assert.equal(cityReading(state, shanghai), null);
});
