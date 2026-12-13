import test from 'node:test';
import assert from 'node:assert/strict';
import { enableArrows, nextControl } from '../src/navigation.js';

function control(left, top, width, height, ...selectors) {
    return {
        getBoundingClientRect: () => ({ left, top, right: left + width, bottom: top + height }),
        getClientRects: () => [{}],
        getAttribute: () => null,
        matches: (query) => query.split(',').some((selector) => selectors.includes(selector)),
        scrollIntoView() {}
    };
}

test('sun and moon are horizontal neighbours even when a tab centre is much closer', () => {
    const sun = control(104, 253, 784, 602),
        moon = control(1032, 253, 784, 602);
    const items = [control(537, 61, 110, 62), control(1219, 61, 164, 62), sun, moon];
    assert.equal(nextControl(sun, items, 'ArrowRight'), moon);
    assert.equal(nextControl(moon, items, 'ArrowLeft'), sun);
    assert.equal(nextControl(moon, items, 'ArrowRight'), undefined);
});

test('day controls stay in their own row and returning from a wide row prioritises the current tab', () => {
    const previous = control(104, 878, 175, 71),
        next = control(1641, 878, 175, 71);
    const phase = control(957, 711, 859, 128),
        items = [previous, phase, next];
    assert.equal(nextControl(previous, items, 'ArrowRight'), next);
    assert.equal(nextControl(next, items, 'ArrowLeft'), previous);
    const home = control(537, 61, 110, 62),
        daily = control(837, 61, 180, 62);
    daily.getAttribute = (key) => (key === 'aria-current' ? 'page' : null);
    const rows = [control(112, 169, 1007, 74), control(112, 246, 1007, 74)];
    assert.equal(nextControl(rows[1], [home, daily, ...rows], 'ArrowUp'), rows[0]);
    assert.equal(nextControl(rows[0], [home, daily, ...rows], 'ArrowUp'), daily);
});

test('air-quality controls move across columns before descending to the timeline', () => {
    const index = control(104, 203, 655, 427);
    const pm25 = control(888, 260, 274, 170),
        no2 = control(888, 460, 274, 170);
    const pm10 = control(1215, 260, 274, 170),
        point = control(995, 740, 70, 209);
    const items = [index, pm25, no2, pm10, point];
    assert.equal(nextControl(index, items, 'ArrowRight'), pm25);
    assert.equal(nextControl(pm25, items, 'ArrowRight'), pm10);
    assert.equal(nextControl(pm25, items, 'ArrowDown'), no2);
    assert.equal(nextControl(no2, items, 'ArrowDown'), point);
});

// A minimal event surface lets the Node test target cover key ownership
// without adding a browser dependency or any test data to the running app.
function keyboard(items, { modal = false, compact = false, targets = {} } = {}) {
    let listener;
    const doc = {
        activeElement: items[0],
        body: { classList: { contains: (name) => compact && name === 'compact' } },
        addEventListener(type, handler) {
            assert.equal(type, 'keydown');
            listener = handler;
        },
        getElementById: () => stage
    };
    const stage = { ownerDocument: doc, querySelectorAll: () => items, querySelector: (key) => targets[key] };
    for (const el of items)
        el.focus = () => {
            doc.activeElement = el;
        };
    const result = {
        backs: 0,
        get focus() {
            return doc.activeElement;
        },
        press(key, options = {}) {
            let cancelled = false;
            listener({
                key,
                target: doc.activeElement,
                preventDefault() {
                    cancelled = true;
                },
                ...options
            });
            return cancelled;
        }
    };
    enableArrows({
        stage,
        panels: { active: modal },
        back() {
            result.backs++;
        }
    });
    return result;
}

test('search results bypass the location request and preserve editing and IME composition', () => {
    const field = control(0, 0, 200, 40, 'input', '#city-search');
    Object.assign(field, { id: 'city-search', value: '北京' });
    const locate = control(0, 50, 100, 35),
        match = control(0, 140, 200, 45);
    const targets = { '#city-search': field };
    const remote = keyboard([field, locate, match], { modal: true, targets });
    assert.equal(remote.press('ArrowDown'), false);
    assert.equal(remote.focus, field);
    targets['#city-results [data-select]'] = match;
    assert.equal(remote.press('ArrowDown', { isComposing: true }), false);
    for (const key of ['ArrowLeft', 'ArrowRight', 'Enter', 'Escape']) assert.equal(remote.press(key), false);
    assert.equal(remote.press('ArrowDown'), true);
    assert.equal(remote.focus, match);
    remote.press('ArrowUp');
    assert.equal(remote.focus, field);
    assert.equal(remote.backs, 0);
});

test('radar keeps its seek commands, alerts scroll natively and compact pages keep vertical scrolling', () => {
    const slider = control(0, 100, 500, 40, 'input', 'input[type=range]');
    const button = control(250, 10, 40, 40);
    const radar = keyboard([slider, button]);
    for (const key of ['ArrowLeft', 'ArrowRight', 'Home', 'End']) assert.equal(radar.press(key), false);
    assert.equal(radar.press('ArrowUp'), true);
    assert.equal(radar.focus, button);
    const alerts = control(0, 80, 400, 100, '.alerts');
    Object.assign(alerts, { scrollTop: 120, scrollHeight: 400, clientHeight: 100 });
    const list = keyboard([alerts, button, control(0, 200, 100, 40)]);
    assert.equal(list.press('ArrowUp'), false);
    assert.equal(list.press('ArrowDown'), false);
    alerts.scrollTop = 0;
    assert.equal(list.press('ArrowUp'), true);
    const mobile = keyboard([button, slider], { compact: true });
    assert.equal(mobile.press('ArrowDown'), false);
    assert.equal(mobile.focus, button);
});

test('normal activation, modifiers and handled keys pass through, one Escape backs up once', () => {
    const remote = keyboard([control(10, 0, 50, 40), control(70, 0, 50, 40)]);
    for (const key of ['Tab', 'Enter', ' ']) assert.equal(remote.press(key), false);
    for (const flag of ['metaKey', 'altKey', 'ctrlKey', 'shiftKey', 'defaultPrevented']) {
        assert.equal(remote.press('ArrowRight', { [flag]: true }), false);
    }
    assert.equal(remote.press('Escape'), true);
    remote.press('Escape', { repeat: true });
    assert.equal(remote.backs, 1);
});
