import { test } from 'node:test';
import assert from 'node:assert/strict';
import { installWeather, skyWash } from '../src/atmosphere.js';

const clear = { weatherCode: 0, cloudCover: 0, visibility: 20 };
const sun = /radial-gradient\(circle at/;
const stars = /data:image\/svg\+xml/;

test('direct sunlight and stars follow the sun and visibility', () => {
    const day = { current: clear, altitude: 18 };
    const night = { current: clear, altitude: -30 };
    assert.match(skyWash(day), sun);
    assert.doesNotMatch(skyWash(day), stars);
    assert.match(skyWash(night), stars);
    assert.doesNotMatch(skyWash(night), sun);
    assert.doesNotMatch(skyWash({ ...day, current: { ...clear, visibility: 0.2 } }), sun);
    assert.doesNotMatch(skyWash({ ...night, current: { ...clear, cloudCover: 85 } }), stars);
    for (const scene of [day, night]) {
        const detail = skyWash(scene, { detailMode: true });
        assert.doesNotMatch(detail, sun);
        assert.doesNotMatch(detail, stars);
    }
});

test('the sky stays deterministic without a canvas and uses the local solar bearing at twilight', () => {
    const dawn = { current: clear, altitude: 1, azimuth: 90 };
    assert.notEqual(skyWash(dawn), skyWash({ ...dawn, azimuth: 270 }));
    for (const portrait of [true, false]) {
        for (const altitude of [-90, -6, 0, 90, NaN]) {
            const scene = { current: clear, altitude, azimuth: NaN };
            const layer = skyWash(scene, { portrait });
            assert.match(layer, /linear-gradient/);
            assert.doesNotMatch(layer, /NaN|Infinity|undefined/);
            assert.equal(layer, skyWash(scene, { portrait }));
        }
    }
});

test('dry observations clear previous precipitation without starting an animation', () => {
    let clears = 0;
    const context = { setTransform() {}, clearRect: () => clears++ };
    const canvas = { width: 1920, height: 1080, getContext: () => context };
    for (const weatherCode of [0, 1, 2, 3, 45, 48]) {
        const current = { ...clear, weatherCode, precipitationProbability: 95 };
        const before = clears;
        const dispose = installWeather(canvas, { current });
        assert.ok(clears > before);
        dispose();
    }
});

test('cloud texture survives small updates and degrades gracefully when readback fails', (t) => {
    const original = globalThis.document;
    t.after(() => {
        if (original === undefined) delete globalThis.document;
        else globalThis.document = original;
    });
    let renders = 0;
    const context = {
        createImageData(width, height) {
            assert.equal(width, 320);
            assert.equal(height, 180);
            return { data: new Uint8ClampedArray(width * height * 4) };
        },
        putImageData({ data }) {
            assert.ok(data.some((value, i) => i % 4 === 3 && value > 0));
            renders++;
        }
    };
    globalThis.document = {
        createElement: () => ({
            getContext: () => context,
            toDataURL() {
                if (renders > 1) throw new Error('Canvas readback unavailable');
                return 'data:image/png;base64,AA==';
            }
        })
    };
    const day = { current: clear, altitude: 18 };
    assert.match(skyWash(day), /data:image\/png/);
    const update = { current: { ...clear, cloudCover: 1 }, altitude: 19 };
    assert.match(skyWash(update), /data:image\/png/);
    assert.equal(renders, 1);
    const cloudy = skyWash({ ...day, current: { ...clear, cloudCover: 85 } });
    assert.equal(renders, 2);
    assert.doesNotMatch(cloudy, /data:image\/png/);
    assert.match(cloudy, /linear-gradient/);
});
