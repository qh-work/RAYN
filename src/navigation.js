// Tab order stays native. Only the large-screen arrow keys use geometry.
const arrows = new Set(['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown']);
const focusables = 'button:not(:disabled),a[href],input:not(:disabled),select:not(:disabled),[tabindex="0"]';

export function nextControl(origin, controls, key) {
    const a = origin.getBoundingClientRect();
    const horizontal = key === 'ArrowLeft' || key === 'ArrowRight';
    let candidate,
        best = Infinity;
    for (const el of controls) {
        if (el === origin) continue;
        const b = el.getBoundingClientRect();
        // Measure from the facing edges. A label inside the x span of a
        // wide card is not to its right just because its centre is farther right.
        const gap =
            key === 'ArrowRight'
                ? b.left - a.right
                : key === 'ArrowLeft'
                  ? a.left - b.right
                  : key === 'ArrowDown'
                    ? b.top - a.bottom
                    : a.top - b.bottom;
        if (gap < -1) continue; // allow a fractional pixel at adjacent edges
        const across = horizontal
            ? Math.max(a.top - b.bottom, b.top - a.bottom)
            : Math.max(a.left - b.right, b.left - a.right);
        // Left/right stays in the row. Up/down also bridges staggered
        // sections, such as the close button above a two-column settings row.
        if (horizontal && across >= 0) continue;
        const offset = horizontal
            ? Math.abs(a.top + a.bottom - b.top - b.bottom) / 2
            : Math.abs(a.left + a.right - b.left - b.right) / 2;
        // A wide forecast row spans several tabs. Moving back up should
        // land on the active tab before its neighbours.
        const currentTab = key === 'ArrowUp' && across < 0 && el.getAttribute('aria-current') === 'page';
        const score =
            Math.max(0, gap) + (currentTab ? 0 : offset * (horizontal ? 1 : 0.25)) + Math.max(0, across) * 2;
        if (score < best) {
            best = score;
            candidate = el;
        }
    }
    return candidate;
}

function move(event, target) {
    if (!target) return;
    event.preventDefault();
    target.focus({ preventScroll: true });
    target.scrollIntoView({ block: 'nearest', inline: 'nearest' });
}

export function enableArrows({ stage, back, panels }) {
    const doc = stage.ownerDocument;
    doc.addEventListener('keydown', (event) => {
        const { key, target } = event;
        if (
            event.defaultPrevented ||
            event.isComposing ||
            event.metaKey ||
            event.ctrlKey ||
            event.altKey ||
            event.shiftKey
        )
            return;
        if (key === 'Escape') {
            if (panels.active) return; // native search cancellation or dialog dismissal
            event.preventDefault();
            if (!event.repeat) back();
            return;
        }
        if (!arrows.has(key) || target.isContentEditable || target.matches('textarea,select')) return;
        const vertical = key === 'ArrowDown' || key === 'ArrowUp';
        if (!panels.active && doc.body.classList.contains('compact') && (vertical || target === doc.body)) return;
        const root = panels.active ? doc.getElementById('panel') : stage;
        const origin = doc.activeElement;
        if (target.matches('input')) {
            // The radar owns scrubbing and the search field owns text editing.
            if (!vertical || !target.matches('#city-search,input[type=range]')) return;
            if (key === 'ArrowDown' && target.id === 'city-search' && target.value.trim()) {
                // Never land on Use Current Location while waiting for search results.
                move(event, root.querySelector('#city-results [data-select]'));
                return;
            }
        }
        if (key === 'ArrowUp' && panels.active && origin === root.querySelector('#city-results [data-select]')) {
            const search = root.querySelector('#city-search');
            if (search?.value.trim()) {
                move(event, search);
                return;
            }
        }
        if (vertical && (origin.matches('.alerts') || origin.matches('.clothing-detail'))) {
            const canScroll =
                key === 'ArrowDown'
                    ? origin.scrollTop + origin.clientHeight < origin.scrollHeight - 1
                    : origin.scrollTop > 0;
            if (canScroll) return;
        }
        if (!panels.active && key === 'ArrowDown' && origin.matches('.city') && root.querySelector('.reading')) {
            move(event, root.querySelector('.reading'));
            return;
        }
        const list = [...root.querySelectorAll(focusables)].filter((el) => {
            if (!el.getClientRects().length || el.matches('.hours-step')) return false;
            // Offscreen hours belong to horizontal navigation. An invisible
            // hour under the adjacent map must not receive a vertical move.
            if (el.matches('.hour') && (vertical || !origin.matches('.hour'))) {
                const strip = el.parentElement.getBoundingClientRect();
                const b = el.getBoundingClientRect();
                return (b.left + b.right) / 2 >= strip.left && (b.left + b.right) / 2 <= strip.right;
            }
            return true;
        });
        if (!list.includes(origin)) {
            move(event, root.querySelector('.city') || root.querySelector('nav .selected') || list[0]);
            return;
        }
        move(event, nextControl(origin, list, key));
    });
}
