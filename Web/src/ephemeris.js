// UTC seconds throughout. Mirrors RAYN/Models/LunarEphemeris.swift. The
// truncated series is for a phase display, never for eclipse predictions.
const { sin, cos, tan, asin, atan2, PI, sqrt } = Math;
const rad = PI / 180;
const cycle = 29.530588853 * 86400;
const names = ['新月', '娥眉月', '上弦月', '盈凸月', '满月', '亏凸月', '下弦月', '残月'];
const angle = (degrees) => (degrees % 360) * rad;
const positive = (n, m) => ((n % m) + m) % m;

function coordinates(seconds) {
    const t = (seconds + 69.184 - 946728000) / 3155760000;
    const t2 = t * t;
    const l = angle(218.3164477 + 481267.88123421 * t - 0.0015786 * t2);
    const d = angle(297.8501921 + 445267.1114034 * t - 0.0018819 * t2);
    const m = angle(357.5291092 + 35999.0502909 * t - 0.0001536 * t2);
    const p = angle(134.9633964 + 477198.8675055 * t + 0.0087414 * t2);
    const f = angle(93.272095 + 483202.0175233 * t - 0.0036539 * t2);
    const e = 1 - 0.002516 * t - 0.0000074 * t2;
    const sunMean = angle(280.46646 + 36000.76983 * t + 0.0003032 * t2);
    const correction =
        (1.914602 - 0.004817 * t) * sin(m) + (0.019993 - 0.000101 * t) * sin(2 * m) + 0.000289 * sin(3 * m);
    const sun = sunMean + angle(correction - 0.00569);
    let delta = 6.288774 * sin(p) + 1.274027 * sin(2 * d - p) + 0.658314 * sin(2 * d);
    delta += 0.213618 * sin(2 * p) - 0.185116 * e * sin(m) - 0.114332 * sin(2 * f);
    delta += 0.058793 * sin(2 * d - 2 * p) + 0.057066 * e * sin(2 * d - m - p);
    delta += 0.053322 * sin(2 * d + p) + 0.045758 * e * sin(2 * d - m);
    delta -= 0.040923 * e * sin(m - p) + 0.03472 * sin(d) + 0.030383 * e * sin(m + p);
    delta += 0.015327 * sin(2 * d - 2 * f) - 0.012528 * sin(p + 2 * f);
    delta += 0.01098 * sin(p - 2 * f) + 0.010675 * sin(4 * d - p) + 0.010034 * sin(3 * p);
    delta += 0.008548 * sin(4 * d - 2 * p) - 0.007888 * e * sin(2 * d + m - p);
    delta -= 0.006766 * e * sin(2 * d + m) + 0.005163 * sin(d - p);
    delta += 0.004987 * e * sin(d + m) + 0.004036 * e * sin(2 * d - m + p);
    delta += 0.003956 * sin(angle(119.75 + 131.849 * t)) + 0.001962 * sin(l - f);
    delta += 0.000318 * sin(angle(53.09 + 479264.29 * t));
    const latitude = angle(
        5.128122 * sin(f) +
            0.280602 * sin(p + f) +
            0.277693 * sin(p - f) +
            0.173237 * sin(2 * d - f) +
            0.055413 * sin(2 * d - p + f)
    );
    return {
        phase: positive(l + angle(delta) - sun, 2 * PI),
        latitude,
        sun,
        epsilon: angle(23.439291 - 0.013004 * t)
    };
}

function crossing(seconds, target) {
    for (let i = 0; i < 6; i++) {
        const error = coordinates(seconds).phase - target;
        const delta = (atan2(sin(error), cos(error)) * cycle) / (2 * PI);
        seconds -= delta;
        if (Math.abs(delta) < 0.1) break;
    }
    return seconds;
}

export function moonAt(seconds) {
    const { phase, latitude, sun, epsilon } = coordinates(seconds);
    const f = phase / (2 * PI),
        quarter = Math.floor(f * 4) + 1;
    const previous = crossing(seconds - f * cycle, 0);
    const next = crossing(seconds + (quarter / 4 - f) * cycle, (quarter * PI) / 2);
    const separation = cos(phase) * cos(latitude);
    const l = (1 + (0.00257 - separation) / sqrt(1.0000066049 - 0.00514 * separation)) / 2;
    const equatorial = (lng, lat) => ({
        ra: atan2(sin(lng) * cos(epsilon) - tan(lat) * sin(epsilon), cos(lng)),
        dec: asin(sin(lat) * cos(epsilon) + cos(lat) * sin(epsilon) * sin(lng))
    });
    const s = equatorial(sun, 0),
        m = equatorial(sun + phase, latitude);
    const east = cos(s.dec) * sin(s.ra - m.ra);
    const north = sin(s.dec) * cos(m.dec) - cos(s.dec) * sin(m.dec) * cos(s.ra - m.ra);
    return {
        title: names[Math.round(f * 8) % 8],
        fraction: f,
        illumination: Math.min(1, Math.max(0, l)),
        angle: atan2(-north, -east),
        age: Math.max(0, (seconds - previous) / 86400),
        next,
        nextTitle: names[(quarter * 2) % 8]
    };
}

export function solarAt(seconds, location) {
    const days = (seconds - 946728000) / 86400;
    const anomaly = angle(357.528 + 0.9856003 * days);
    const longitude = angle(280.46 + 0.9856474 * days + 1.915 * sin(anomaly) + 0.02 * sin(2 * anomaly));
    const epsilon = angle(23.439 - 0.0000004 * days);
    const ra = atan2(cos(epsilon) * sin(longitude), cos(longitude));
    const declination = asin(sin(epsilon) * sin(longitude));
    const h = angle((18.697374558 + 24.06570982441908 * days) * 15 + location.longitude) - ra;
    const lat = location.latitude * rad;
    const altitude = asin(sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(h)) / rad;
    const azimuth = positive(atan2(sin(h), cos(h) * sin(lat) - tan(declination) * cos(lat)) / rad + 180, 360);
    return { altitude, azimuth };
}

// Morning and evening crossings of −4° and +6°. An absent solar event
// remains absent. The caller passes adjacent local day boundaries.
export function goldenHours(start, end, location) {
    const result = [null, null, null, null];
    if (!(start < end) || end - start > 93000) return result;
    const height = (t) => solarAt(t, location).altitude;
    let a = height(start);
    for (let t = start; t < end; t += 300) {
        const limit = Math.min(t + 300, end),
            b = height(limit);
        for (const target of [-4, 6]) {
            if (a < target === b < target) continue;
            let low = t,
                high = limit;
            for (let i = 0; i < 11; i++) {
                const mid = (low + high) / 2;
                if (a < target === height(mid) < target) low = mid;
                else high = mid;
            }
            result[b > a ? (target === -4 ? 0 : 1) : target === 6 ? 2 : 3] = (low + high) / 2;
        }
        a = b;
    }
    return result;
}
