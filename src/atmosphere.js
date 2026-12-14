/* RAYN sky. Static color depends on solar elevation and the observation.
   Only precipitation needs a clock. The canvas is transparent above skyWash. */
function raynSkyState(snapshot) {
    const c = snapshot.current || {};
    const finite = (n, fallback) => (Number.isFinite(n) ? n : fallback);
    const clamp = (n) => Math.max(0, Math.min(1, n));
    const smooth = (n) => {
        const x = clamp(n);
        return x * x * (3 - 2 * x);
    };
    const code = c.weatherCode;
    const visibility = finite(c.visibility, 100);
    const amount = Math.max(0, finite(c.precipitation, 0));
    const theme =
        snapshot.theme ||
        ([96, 99].includes(code)
            ? 'hail'
            : code === 95
              ? 'storm'
              : [56, 57, 66, 67].includes(code)
                ? 'freezingRain'
                : [51, 53, 55].includes(code)
                  ? 'drizzle'
                  : [80, 81, 82].includes(code)
                    ? 'showers'
                    : [71, 73, 75, 77, 85, 86].includes(code)
                      ? 'snow'
                      : (code >= 61 && code <= 65) || amount > 0.5
                        ? 'rain'
                        : [45, 48].includes(code)
                          ? 'fog'
                          : visibility < 5
                            ? 'haze'
                            : code === 3
                              ? 'overcast'
                              : [1, 2].includes(code)
                                ? 'cloudy'
                                : c.isDay
                                  ? 'clearDay'
                                  : 'clearNight');
    const rad = Math.PI / 180;
    const lat = snapshot.location && snapshot.location.latitude;
    const lon = snapshot.location && snapshot.location.longitude;
    let elevation = snapshot.altitude,
        azimuth = snapshot.azimuth;
    if (!Number.isFinite(elevation) && Number.isFinite(lat) && Number.isFinite(lon)) {
        const epoch = finite(snapshot.fetchedAt, Date.now() / 1000);
        const days = epoch / 86400 - 10957.5;
        const anomaly = (357.528 + 0.9856003 * days) * rad;
        const ecliptic =
            (280.46 + 0.9856474 * days + 1.915 * Math.sin(anomaly) + 0.02 * Math.sin(2 * anomaly)) * rad;
        const obliquity = (23.439 - 0.0000004 * days) * rad;
        const ascension = Math.atan2(Math.cos(obliquity) * Math.sin(ecliptic), Math.cos(ecliptic));
        const declination = Math.asin(Math.sin(obliquity) * Math.sin(ecliptic));
        const angle = ((18.697374558 + 24.06570982441908 * days) * 15 + lon) * rad - ascension;
        const phi = lat * rad;
        elevation =
            Math.asin(
                Math.sin(phi) * Math.sin(declination) + Math.cos(phi) * Math.cos(declination) * Math.cos(angle)
            ) / rad;
        azimuth =
            Math.atan2(Math.sin(angle), Math.cos(angle) * Math.sin(phi) - Math.tan(declination) * Math.cos(phi)) /
                rad +
            180;
    }
    elevation = finite(elevation, c.isDay ? 25 : -12);
    const floor = {
        cloudy: 0.18,
        overcast: 0.7,
        fog: 0.76,
        drizzle: 0.57,
        freezingRain: 0.62,
        showers: 0.5,
        rain: 0.68,
        snow: 0.65,
        storm: 0.88,
        hail: 0.88
    };
    const rainBase = {
        drizzle: 0.45,
        freezingRain: 0.72,
        showers: 0.85,
        rain: 1,
        storm: 1.15,
        snow: 0.72,
        hail: 0.94
    };
    const cover = Math.max(floor[theme] || 0, clamp(finite(c.cloudCover, 0) / 100) * 0.82);
    const mist = Math.max(theme === 'fog' ? 0.86 : theme === 'haze' ? 0.56 : 0, smooth(1 - visibility / 12));
    const base = rainBase[theme] || 0;
    const wind = Math.max(0, finite(c.windSpeed, 0)) / 3.6;
    const crosswind = -Math.sin((finite(c.windDirection, 0) % 360) * rad) * wind;
    return {
        theme,
        cover,
        mist,
        crosswind,
        elevation,
        daylight: smooth((elevation + 10) / 23),
        twilight: smooth(1 - Math.abs(elevation - 1) / 12) * (1 - cover * 0.87),
        east: Math.sin(finite(azimuth, 180) * rad),
        strength: base ? clamp(0.75 * base + (0.47 * amount) / (amount + 0.8)) : 0
    };
}

// A single low-resolution cloud sheet. A slanted view through the cloud
// deck compresses progressively toward the horizon. The texture is stable
// between time updates and does not need its own animation frame.
const clamp01 = (n) => Math.max(0, Math.min(1, n));
function smooth01(n) {
    n = clamp01(n);
    return n * n * (3 - 2 * n);
}
const lerp = (a, b, t) => a + (b - a) * t;
const rgb = (a, b, t) => [16, 8, 0].map((s) => lerp((a >> s) & 255, (b >> s) & 255, t));
const mix = (a, b, t) => a.map((v, i) => lerp(v, b[i], t));
const paint = (c, alpha = 1) => 'rgba(' + c.map(Math.round).join(',') + ',' + clamp01(alpha).toFixed(3) + ')';
const skyWidth = 320,
    skyHeight = 180,
    skyRows = Math.ceil(skyHeight * 0.63);
let density, wisps, lastSheet;
function buildClouds() {
    let seed = 0x692d31a9;
    const lattice = Float64Array.from({ length: 16384 }, () => {
        seed ^= seed << 13;
        seed ^= seed >>> 17;
        seed ^= seed << 5;
        return (seed >>> 0) / 4294967296;
    });
    function noise(x, y) {
        const i = Math.floor(x),
            j = Math.floor(y);
        const a = i & 127,
            b = (i + 1) & 127,
            c = (j & 127) << 7,
            d = ((j + 1) & 127) << 7;
        const u = smooth01(x - i),
            v = smooth01(y - j);
        return lerp(lerp(lattice[a + c], lattice[b + c], u), lerp(lattice[a + d], lattice[b + d], u), v);
    }
    function fractal(x, y, octaves) {
        let t = 0,
            f = 0.425;
        for (let i = 0; i < octaves; i++) {
            t += noise(x, y) * f;
            const nx = 1.67 * x + 1.22 * y;
            y = 1.67 * y - 1.22 * x;
            x = nx;
            f *= 0.59;
        }
        return t;
    }
    density = new Float32Array(skyWidth * skyRows);
    wisps = new Float32Array(density.length);
    for (let j = 0, k = 0; j < skyRows; j++) {
        const v = j / skyHeight,
            depth = 1 / (1.18 - 0.78 * v);
        for (let i = 0; i < skyWidth; i++, k++) {
            const u = i / skyWidth;
            let x = 5.3 * (u - 0.46) * depth + 5.3,
                y = 10.2 * depth + 12.8;
            const warp = noise(x * 1.37, y * 1.37) - 0.5;
            x += 0.36 * warp;
            y += 0.35 * (noise(y * 1.57, x * 1.57) - 0.5);
            density[k] = fractal(x, y, 6);
            // Thin wind-sheared upper layers. Direct sunlight makes
            // faint streaks visible even under clear conditions.
            const haze = fractal(
                5.25 * u + 11.6,
                48 * v + 12.2 * u + 2.8 * warp + 0.33 * noise(32 * u, 54 * v),
                5
            );
            wisps[k] = smooth01((haze - 0.407) * 3.45) * smooth01((density[k] - 0.27) * 2.45);
        }
    }
}

// Recolour a single cached texture only when the weather changes.
// If canvas readback is blocked, the atmospheric gradients still work.
function cloudSheet(cover, mist, daylight, rain, snow) {
    if (typeof document === 'undefined') return '';
    const components = [cover, mist, daylight].map((t) => Math.round(t * 12));
    const key = components.join('/') + rain + snow;
    [cover, mist, daylight] = components.map((n) => n / 12);
    if (lastSheet?.key === key) return lastSheet.css;
    if (!density) buildClouds();
    const cv = document.createElement('canvas');
    cv.width = skyWidth;
    cv.height = skyHeight;
    const ctx = cv.getContext('2d');
    if (!ctx) return '';
    const sheet = ctx.createImageData(skyWidth, skyHeight),
        px = sheet.data;
    const low = rgb(0x061522, snow ? 0x768ca6 : 0x4e667d, daylight);
    const high = rgb(0x597694, snow ? 0xd8e5f7 : 0xe3ebf6, daylight);
    const cloud = clamp01(cover * 1.22),
        strength = (1 - 0.52 * mist) * (0.77 + 0.13 * cloud);
    const overcast = smooth01(cover / 0.3);
    const scattered = (1 - cloud) * (0.71 + 0.29 * daylight);
    for (let y = 0, k = 0; y < skyRows; y++) {
        const v = y / skyHeight;
        const fade = 1 - smooth01((v - 0.25) / 0.38);
        const slope = skyWidth * Math.min(y, 5);
        const distant = skyWidth * Math.min(y, 15);
        for (let x = 0; x < skyWidth; x++, k++) {
            const n = density[k],
                edge = density[k - slope],
                top = density[k - distant];
            const mass = smooth01((n - 0.654 + 0.445 * cloud) * 6.8) * overcast;
            const scatter = scattered * wisps[k];
            // Compare nearby and deeper samples to shade the undersides.
            const relief = 1.16 * (n - edge) + 0.43 * (n - top);
            const backlit = clamp01(0.88 - 0.75 * (n - 0.5) + relief - 0.22 * cloud * cloud);
            const value = lerp(0.98, backlit, mass) * (rain ? 0.78 : 1);
            const coverage = strength * mass + (1 - mass) * 0.25 * scatter;
            for (let ch = 0; ch < 3; ch++) px[4 * k + ch] = lerp(low[ch], high[ch], value);
            px[4 * k + 3] = 255 * fade * coverage;
        }
    }
    ctx.putImageData(sheet, 0, 0);
    let encoded;
    try {
        encoded = cv.toDataURL();
    } catch {
        return '';
    }
    if (!encoded.startsWith('data:image/')) return '';
    const css = 'url("' + encoded + '") center top/cover no-repeat';
    lastSheet = { key, css };
    return css;
}

// Only full-screen details centre a 16:9 stage. The forecast fills the
// viewport, so a 4:3 tablet and a laptop share the same vertical anchors.
function stageLength(h) {
    return 'min(' + ((h * 9) / 16).toFixed(4) + 'vw,' + h.toFixed(4) + 'vh)';
}
function stagePosition(percent, aspect = 1) {
    return 'calc(50% ' + (percent < 50 ? '- ' : '+ ') + stageLength(Math.abs(percent - 50) * aspect) + ')';
}

// Decorative pinpoints in two quiet margins. They remain stationary and
// fade through the same atmospheric attenuation as direct sunlight.
function nightSky(alpha) {
    const points = [
        [172, 196, 1.1],
        [231, 303, 0.85],
        [276, 112, 1.45],
        [303, 184, 0.75],
        [348, 317, 1.15],
        [391, 61, 0.95],
        [418, 226, 1.35],
        [433, 254, 0.9],
        [469, 242, 0.85],
        [509, 171, 1.05],
        [567, 279, 0.85],
        [606, 133, 1.4],
        [657, 96, 0.8],
        [682, 188, 1.1],
        [749, 322, 0.75],
        [1219, 163, 1.05],
        [1284, 75, 0.8],
        [1290, 263, 1.25],
        [1344, 185, 0.8],
        [1392, 314, 1],
        [1435, 59, 1.15],
        [1458, 203, 1.55],
        [1507, 177, 0.85],
        [1566, 263, 1.2],
        [1619, 153, 1],
        [1683, 224, 1.3],
        [1698, 327, 0.8],
        [1773, 151, 1],
        [1844, 264, 0.85]
    ];
    const lights = points
        .map(([x, y, r]) => '<circle cx="' + x + '" cy="' + y + '" r="' + r + '"/>')
        .join('');
    const svg =
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1920 1080" width="1920" height="1080"><g fill="#eaf4ff" opacity="' +
        alpha.toFixed(3) +
        '">' +
        lights +
        '</g></svg>';
    return 'url("data:image/svg+xml,' + encodeURIComponent(svg) + '") center top/cover no-repeat';
}

// A few bright clouds can sit directly behind a label. Add contrast early
// as cloud cover rises, while leaving the open sky around the sun bright.
function skyShading({ detailMode, portrait, day, twilight, cloud, mist, position }) {
    const tint = Math.max(twilight, 0.65 * mist, detailMode ? cloud : Math.sqrt(cloud));
    const shade = 0.55 + 0.45 * Math.max(day, twilight);
    const safeY = (px) => `calc(env(safe-area-inset-top,0px) + ${px}px)`;
    const layers = [];
    let upper;
    if (detailMode) {
        const backing = paint([4, 20, 40], 0.28 + 0.34 * Math.max(day, twilight));
        layers.push(`linear-gradient(${backing},${backing})`);
        const top = portrait ? safeY(54) : position(10.5);
        const edge = portrait ? safeY(106) : position(18);
        const taper = portrait ? safeY(95) : position(16);
        upper = `rgba(6,23,50,.615),rgba(5,23,50,.585) ${top},rgba(5,23,50,.045) ${taper},transparent ${edge}`;
    } else {
        // A long, faint fade with local shading under the two tool groups.
        // The sun clears their lower edge, even in a short landscape window.
        const fade = portrait ? safeY(135) : position(23);
        upper = `${paint([6, 23, 50], (0.21 + 0.24 * tint) * shade)},transparent ${fade}`;
        const height = portrait
            ? 'calc(env(safe-area-inset-top,0px) + clamp(102px,14vh,120px))'
            : 'max(101px,17.5vh)';
        const ink = paint([6, 23, 50], (0.4 + 0.2 * tint) * shade);
        for (const x of ['14%', '86%']) {
            layers.push(`radial-gradient(ellipse 42% ${height} at ${x} 0%,${ink} 40%,transparent 100%)`);
        }
    }
    const floor = paint([6, 24, 54], 0.53 + 0.13 * mist);
    layers.push(
        `linear-gradient(180deg,${upper},transparent ${position(35)},rgba(6,34,64,.14) ${position(61)},${floor} ${position(100)})`
    );
    const mask = portrait
        ? `max(42vw,174px) 312px at 50% ${safeY(150)}`
        : detailMode
          ? `${stageLength(43 + 14 * tint)} ${stageLength(52)} at 50% ${position(19)}`
          : `${(24 + 9 * tint).toFixed(1)}% 52% at 50% 19%`;
    const center = detailMode ? 0.49 + 0.15 * tint : 0.45 + 0.2 * tint;
    const shoulder = detailMode ? 0.47 + 0.17 * tint : 0.41 + 0.25 * tint;
    const inner = paint([3, 30, 63], center * shade);
    const outer = paint([4, 36, 75], shoulder * shade);
    layers.push(`radial-gradient(ellipse ${mask},${inner},${outer} 39%,transparent 100%)`);
    if (portrait) {
        // The range is below the temperature, even in a landscape phone window.
        const range = paint([8, 36, 66], ((detailMode ? 0.15 : 0.17) + 0.14 * tint) * shade);
        layers.push(`radial-gradient(ellipse 245px 94px at 50% ${safeY(225)},${range} 40%,transparent 100%)`);
    }
    return layers;
}

function skyWash(snapshot, { detailMode = false, portrait = false } = {}) {
    const { theme, elevation, east, cover, mist, daylight: day, twilight } = raynSkyState(snapshot);
    const snow = theme === 'snow';
    const rain = ['drizzle', 'rain', 'showers', 'freezingRain', 'storm', 'hail'].includes(theme);
    const cloud = clamp01(cover * 1.13);
    const muted = theme === 'haze' ? 0xcfbca6 : 0xbdd1dc;
    function stop(night, blue, grey, dawn, dusk) {
        const lit = mix(rgb(night, blue, day), rgb(night, grey, day), cloud);
        const warm = mix(lit, rgb(dusk, dawn, 0.5 + 0.5 * east), twilight);
        return paint(mix(warm, rgb(0x3c5069, muted, day), mist * 0.63));
    }
    const ramp = [
        stop(0x010e26, 0x0a4f9d, 0x44586f, 0x385b91, 0x334e77) + ' 0%',
        stop(0x0f2c4f, 0x267fd0, 0x6f869d, 0x909db8, 0xb399a5) + ' 27%',
        stop(0x1a3c60, 0x58a6ea, 0xa2b5c7, 0xeab28e, 0xe8a57a) + ' 53%',
        stop(0x172e50, 0x6bacdf, 0x8caabc, 0x9c9db7, 0xa27692) + ' 76%',
        stop(0x122749, 0x558cc9, 0x6788a3, 0x567097, 0x596c90) + ' 100%'
    ];
    // A short arc beside the central reading. The compact layout scrolls
    // so its light stays anchored to the safe area of the header.
    const arc = smooth01(elevation / 44);
    const position = detailMode && !portrait ? stagePosition : (n) => Number(n.toFixed(2)) + '%';
    const sx = portrait ? (88 + 1.8 * east).toFixed(2) + '%' : position(22.5 + 2.65 * east, 16 / 9);
    const sy = portrait
        ? 'calc(env(safe-area-inset-top,0px) + ' + (112 - 10 * arc).toFixed(1) + 'px + min(5vw,32px))'
        : 'max(122px,' + position(25 - 7 * arc) + ')';
    const at = sx + ' ' + sy;
    const radius = (h) => h + 'vmin';
    const beam = (1 - cloud) * (1 - mist);
    const layers = skyShading({ detailMode, portrait, day, twilight, cloud, mist, position });
    const texture = cloudSheet(cover, mist, day, rain, snow);
    if (texture) layers.push(texture);
    const stars = smooth01((-elevation - 6) / 9) * smooth01(1 - cover / 0.4) * (1 - mist);
    if (!detailMode && stars > 0.04) layers.push(nightSky(0.67 * stars));
    if (!detailMode && beam > 0.06 && elevation > -4) {
        const light = smooth01((elevation + 4) / 9) * beam;
        const disc = smooth01((elevation + 0.82) / 1.5) * beam * smooth01((0.7 - cover) / 0.29);
        const core = Math.max(disc, 0.62 * light);
        const halo = rgb(0xffcb88, 0xfffbf2, smooth01(elevation / 14));
        layers.push(
            'radial-gradient(circle at ' +
                at +
                ',' +
                [
                    paint([255, 255, 252], core) + ' 0',
                    paint([255, 255, 247], core) + ' ' + radius(1.65),
                    paint(halo, Math.max(0.95 * disc, 0.66 * light)) + ' ' + radius(1.97),
                    paint(halo, 0.81 * light) + ' ' + radius(2.36),
                    paint(halo, 0.58 * light) + ' ' + radius(3.8),
                    paint(halo, 0.29 * light) + ' ' + radius(7.4),
                    paint([255, 251, 241], 0.06 * light) + ' ' + radius(13),
                    'transparent ' + radius(20)
                ].join(',') +
                ')'
        );
        layers.push(
            'radial-gradient(circle at ' +
                at +
                ',' +
                paint([255, 241, 226], 0.58 * light) +
                ',' +
                paint([223, 243, 255], 0.29 * light) +
                ' ' +
                radius(16) +
                ',transparent ' +
                radius(portrait ? 36 : 50) +
                ')'
        );
    }
    if (twilight > 0.01)
        layers.push(
            'radial-gradient(ellipse 69% 38% at ' +
                sx +
                ' 39%,' +
                paint([255, 209, 152], 0.87 * twilight) +
                ',' +
                paint([255, 153, 115], 0.4 * twilight) +
                ' 49%,transparent 100%)'
        );
    layers.push('linear-gradient(180deg,' + ramp.join(',') + ')');
    return layers.join(',');
}

function installWeather(canvas, snapshot, options = {}) {
    const { theme, strength, crosswind } = raynSkyState(snapshot);
    const ctx = canvas && canvas.getContext('2d');
    if (!ctx) return () => {};
    const clear = () => {
        ctx.setTransform(1, 0, 0, 1, 0, 0);
        ctx.clearRect(0, 0, canvas.width, canvas.height);
    };
    clear();
    if (!strength) return clear;
    const reduced = window.matchMedia('(prefers-reduced-motion: reduce)');
    const snow = theme === 'snow',
        hail = theme === 'hail',
        fine = theme === 'drizzle';
    const visualSpeed = snow ? 58 : hail ? 610 : fine ? 270 + 110 * strength : 360 + 190 * strength;
    const terminal = snow ? 1.35 : hail ? 12 : fine ? 3.1 : 5 + 2.5 * strength;
    const maxTilt = snow ? 2.2 : hail ? 0.48 : 0.78;
    const tilt = Math.max(-maxTilt, Math.min(maxTilt, crosswind / terminal));
    const intensity = { low: 18, medium: 34, high: 52 }[options.intensity] || 34;
    const count = Math.round(intensity * (2.1 + 3.8 * strength) * (snow || hail ? 0.8 : 1));
    let state = 0x79bdf0ac;
    const sample = () => {
        state ^= state << 13;
        state ^= state >>> 17;
        state ^= state << 5;
        return (state >>> 0) / 4294967296;
    };
    const seeds = Array.from({ length: count }, () => ({
        x: sample(),
        y: sample(),
        scale: 0.82 + 0.36 * sample(),
        phase: 6.283185307 * sample(),
        flutter: 0.5 + sample()
    }));
    const wrap = (value, limit) => ((value % limit) + limit) % limit;
    const rgb = snow ? '237,247,255' : hail || theme === 'freezingRain' ? '198,232,255' : '195,224,243';
    const planes = [0.56, 0.79, 1.03];
    let surface,
        request = 0,
        last = null,
        seconds = 0,
        stopped = false;
    function resize() {
        const scale = Math.max(1, canvas.width, canvas.height) / 1920;
        const w = canvas.width / scale,
            h = canvas.height / scale;
        const shades = planes.map((depth) => {
            const alpha = snow ? 0.07 + 0.2 * depth : 0.035 + depth * (0.079 + 0.091 * strength);
            const gradient = ctx.createLinearGradient(0, 0, 0, h);
            [
                [0, 0.4],
                [0.19, 0.94],
                [0.48, 1],
                [0.65, 0.66],
                [0.82, 0.24],
                [1, 0.12]
            ].forEach(([fraction, opacity]) =>
                gradient.addColorStop(fraction, 'rgba(' + rgb + ',' + alpha * opacity + ')')
            );
            return gradient;
        });
        surface = { scale, w, h, shades, n: Math.min(count, Math.round((count * w * h) / 2073600)) };
    }
    function draw(moving) {
        clear();
        const { scale, w, h, shades, n } = surface;
        ctx.setTransform(scale, 0, 0, scale, 0, 0);
        ctx.lineCap = 'round';
        for (let layer = 0; layer < 3; layer++) {
            const depth = planes[layer];
            const path = new Path2D();
            const gust = Math.sin(seconds * 0.77 + depth) * tilt * depth * 21;
            for (let i = layer; i < n; i += 3) {
                const seed = seeds[i];
                const v = visualSpeed * depth * seed.scale;
                const flutter = snow ? Math.sin(seconds * seed.flutter + seed.phase) * 17 * depth : 0;
                const x = wrap(seed.x * (w + 96) + seconds * v * tilt + gust + flutter, w + 96) - 48;
                const y = wrap(seed.y * (h + 96) + seconds * v, h + 96) - 48;
                if (snow || (hail && i % 4 !== 0)) {
                    const radius = (snow ? 2.5 : 2.0) * depth * seed.scale;
                    path.moveTo(x + radius, y);
                    path.arc(x, y, radius, 0, 2 * Math.PI);
                } else {
                    const length = v / (fine ? 18 : 20);
                    path.moveTo(x - tilt * length, y - length);
                    path.lineTo(x, y);
                }
            }
            ctx.lineWidth = (fine ? 0.67 : 0.9) + depth * 1.08;
            ctx.strokeStyle = ctx.fillStyle = shades[layer];
            if (snow || hail) ctx.fill(path);
            if (!snow) ctx.stroke(path);
        }
        if (theme === 'storm' && moving && options.lightningEnabled === true) {
            const t = (seconds + 11) % 71;
            const beat = t < 3.2 ? t : t - 41;
            if (beat >= 0 && beat < 3.2) {
                const alpha = Math.sin((Math.PI * beat) / 3.2) ** 2 * 0.044;
                const glow = ctx.createRadialGradient(w * 0.79, 0, 0, w * 0.79, 0, h * 0.61);
                glow.addColorStop(0, 'rgba(203,221,255,' + alpha + ')');
                glow.addColorStop(1, 'rgba(203,221,255,0)');
                ctx.fillStyle = glow;
                ctx.fillRect(0, 0, w, h * 0.61);
            }
        }
    }
    function loop(now) {
        if (stopped || document.hidden || reduced.matches || options.motion === false) return;
        if (last === null || now - last >= 32) {
            if (last !== null) seconds += Math.min(0.1, (now - last) / 1000);
            last = now;
            draw(true);
        }
        request = requestAnimationFrame(loop);
    }
    function sync() {
        cancelAnimationFrame(request);
        last = null;
        if (stopped || document.hidden) return;
        resize();
        if (reduced.matches || options.motion === false) draw(false);
        else loop(performance.now());
    }
    const observer = new MutationObserver(sync);
    observer.observe(canvas, { attributes: true, attributeFilter: ['width', 'height'] });
    document.addEventListener('visibilitychange', sync);
    if (reduced.addEventListener) reduced.addEventListener('change', sync);
    else reduced.addListener(sync);
    sync();
    return function dispose() {
        stopped = true;
        cancelAnimationFrame(request);
        observer.disconnect();
        document.removeEventListener('visibilitychange', sync);
        if (reduced.removeEventListener) reduced.removeEventListener('change', sync);
        else reduced.removeListener(sync);
        clear();
    };
}

export { skyWash, installWeather };
