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
    skyHeight = 180;
let density, curtain, lastSheet;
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
    density = new Float32Array(skyWidth * skyHeight);
    curtain = new Float32Array(density.length);
    for (let j = 0, k = 0; j < skyHeight; j++) {
        const v = j / skyHeight,
            depth = 1 / (1.18 - 0.83 * v);
        for (let i = 0; i < skyWidth; i++, k++) {
            const u = i / skyWidth;
            let x = 5.6 * (u - 0.4) * depth + 5.3,
                y = 7.5 * depth + 12.8;
            x += 0.11 * (noise(x * 1.37, y * 1.37) - 0.5);
            y += 0.14 * (noise(y * 1.51, x * 1.51) - 0.5);
            let t = 0,
                f = 0.412;
            for (let octave = 0; octave < 6; octave++) {
                t += f * noise(x, y);
                const nx = 1.66 * x + 1.21 * y;
                y = 1.66 * y - 1.21 * x;
                x = nx;
                f *= 0.6;
            }
            density[k] = t;
            curtain[k] =
                noise(16 * u + 2.1 * v, 0.8 * v + 19) * 0.68 + noise(45 * u + 5.8 * v, 1.1 * v + 27) * 0.32;
        }
    }
}

// One generated image is retained. Recolour only when the weather changes
// substantially. Missing canvas support falls back to the atmospheric ramp.
function cloudSheet(cover, mist, daylight, rain, snow) {
    if (cover < 0.08 || typeof document === 'undefined') return '';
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
    const low = rgb(0x061522, snow ? 0x617d99 : 0x304c60, daylight);
    const high = rgb(0x4a687f, 0xf4f8fa, daylight);
    const cloud = clamp01(cover * 1.22),
        strength = (1 - 0.39 * mist) * (0.54 + 0.26 * cloud);
    for (let y = 0, k = 0; y < skyHeight; y++) {
        const v = y / skyHeight;
        const fade = 1 - smooth01((v - 0.26) / 0.51);
        const slope = skyWidth * Math.min(y, 4);
        const fall = rain ? 0.48 * smooth01((v - 0.18) / 0.3) : 0;
        const veil = rain ? 0.23 * smooth01((v - 0.25) / 0.19) : 0;
        for (let x = 0; x < skyWidth; x++, k++) {
            const n = density[k];
            const edge = density[k - slope];
            const mass = smooth01((n - 0.74 + 0.43 * cloud) * 3.4);
            const backlit = clamp01(0.6 - 0.94 * (n - 0.5) + 0.34 * (edge - n));
            const coverage = mass * fade;
            const value = lerp(backlit, curtain[k], fall);
            for (let ch = 0; ch < 3; ch++) px[4 * k + ch] = lerp(low[ch], high[ch], value);
            px[4 * k + 3] = 255 * strength * clamp01(coverage + veil);
        }
    }
    ctx.putImageData(sheet, 0, 0);
    // A browser blocking canvas readback still gets the colour and sun layers.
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

// The wide layout centres a 16:9 stage. Anchor the light and text
// protection to that same stage on a 4:3 tablet or an ultrawide display.
function stageLength(h) {
    return 'min(' + ((h * 9) / 16).toFixed(4) + 'vw,' + h.toFixed(4) + 'vh)';
}
function stagePosition(percent, aspect = 1) {
    return 'calc(50% ' + (percent < 50 ? '- ' : '+ ') + stageLength(Math.abs(percent - 50) * aspect) + ')';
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
        stop(0x081a34, 0x146cbf, 0x54738e, 0x315588, 0x344b79) + ' 0%',
        stop(0x18375a, 0x3291d2, 0x839bb0, 0x8ea0b9, 0xb09aa3) + ' 34%',
        stop(0x295675, 0x7ec6ec, 0xc3d4dd, 0xeeb79b, 0xf2ac79) + ' 58%',
        stop(0x214567, 0x79bfeb, 0x8caabd, 0x8b92ad, 0xa5768b) + ' 76%',
        stop(0x132f51, 0x4a93d3, 0x698aa5, 0x556f97, 0x5b6892) + ' 100%'
    ];
    // A gentle arc on the open side of the forecast. The dial on the
    // astronomy page carries the measured angles and event times.
    const arc = smooth01(elevation / 44);
    const sx = portrait ? (89.6 - 1.6 * east).toFixed(2) + '%' : stagePosition(75 - 8.5 * east, 16 / 9);
    const radius = (h) => (portrait ? h + 'vmin' : stageLength(h));
    // The phone layout scrolls. Keep the sun in the open margin near the
    // reading, anchored to the header even on tall, notched screens.
    const sy = portrait
        ? 'calc(env(safe-area-inset-top,0px) + ' + (112 - 10 * arc).toFixed(1) + 'px + min(5vw,32px))'
        : stagePosition(33.7 - 13.2 * arc);
    const at = sx + ' ' + sy;
    const beam = (1 - cloud) * (1 - mist);
    const tint = Math.max(twilight, 0.55 * mist);
    const shade = 0.62 + 0.38 * Math.max(day, twilight);
    const layers = portrait
        ? [
              'linear-gradient(180deg,rgba(5,33,69,.57),rgba(5,33,69,.52) calc(env(safe-area-inset-top,0px) + 48px),' +
                  'transparent calc(env(safe-area-inset-top,0px) + 110px),transparent 36%,rgba(7,39,73,.18) 53%,rgba(7,29,60,.56) 100%)',
              'radial-gradient(ellipse 80% 56% at 13% ' +
                  sy +
                  ',' +
                  paint([4, 31, 68], (0.47 + 0.07 * tint) * shade) +
                  ',' +
                  paint([4, 28, 63], (0.41 + 0.1 * tint) * shade) +
                  ' 59%,transparent 100%)'
          ]
        : [
              'linear-gradient(180deg,rgba(5,33,69,.57),rgba(5,33,69,.52) ' +
                  stagePosition(10) +
                  ',rgba(5,33,69,.22) ' +
                  stagePosition(16) +
                  ',transparent ' +
                  stagePosition(22) +
                  ',transparent ' +
                  stagePosition(36) +
                  ',rgba(7,39,73,.18) ' +
                  stagePosition(53) +
                  ',rgba(7,29,60,.56) ' +
                  stagePosition(100) +
                  ')',
              'radial-gradient(ellipse ' +
                  stageLength((51 * 16) / 9) +
                  ' ' +
                  stageLength(57) +
                  ' at ' +
                  stagePosition(17, 16 / 9) +
                  ' ' +
                  stagePosition(26) +
                  ',' +
                  paint([4, 31, 68], (0.445 + 0.07 * tint) * shade) +
                  ',' +
                  paint([4, 28, 63], (0.39 + 0.08 * tint) * shade) +
                  ' 54%,transparent 100%)'
          ];
    if (detailMode) {
        const backing = paint([4, 20, 40], 0.16 + 0.33 * Math.max(day, twilight));
        layers.unshift('linear-gradient(' + backing + ',' + backing + ')');
    }
    const texture = cloudSheet(cover, mist, day, rain, snow);
    if (texture) layers.push(texture);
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
                    paint([255, 255, 245], core) + ' ' + radius(1.82),
                    paint(halo, Math.max(0.89 * disc, 0.61 * light)) + ' ' + radius(2.05),
                    paint(halo, 0.58 * light) + ' ' + radius(3.4),
                    paint(halo, (portrait ? 0.2 : 0.26) * light) + ' ' + radius(6.7),
                    paint([254, 251, 246], (portrait ? 0.07 : 0.12) * light) + ' ' + radius(15),
                    'transparent ' + radius(portrait ? 25 : 42)
                ].join(',') +
                ')'
        );
        layers.push(
            'radial-gradient(circle at ' +
                at +
                ',' +
                paint([239, 248, 255], (portrait ? 0.18 : 0.38) * light) +
                ',transparent ' +
                radius(portrait ? 32 : 68) +
                ')'
        );
    }
    if (twilight > 0.01) {
        layers.push(
            'radial-gradient(ellipse 69% 38% at ' +
                sx +
                ' 39%,' +
                paint([255, 209, 152], 0.87 * twilight) +
                ',' +
                paint([255, 153, 115], 0.4 * twilight) +
                ' 49%,transparent 100%)'
        );
    }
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
