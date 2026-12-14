export const presets = [
    ['shanghai', '上海', '中国', 31.2304, 121.4737, 'Asia/Shanghai'],
    ['beijing', '北京', '中国', 39.9042, 116.4074, 'Asia/Shanghai'],
    ['shenzhen', '深圳', '中国', 22.5431, 114.0579, 'Asia/Shanghai'],
    ['hangzhou', '杭州', '中国', 30.2741, 120.1551, 'Asia/Shanghai'],
    ['hongkong', '香港', '中国', 22.3193, 114.1694, 'Asia/Hong_Kong'],
    ['tokyo', '东京', '日本', 35.6762, 139.6503, 'Asia/Tokyo'],
    ['london', '伦敦', '英国', 51.5072, -0.1276, 'Europe/London'],
    ['paris', '巴黎', '法国', 48.8566, 2.3522, 'Europe/Paris'],
    ['newyork', '纽约', '美国', 40.7128, -74.006, 'America/New_York'],
    ['losangeles', '洛杉矶', '美国', 34.0522, -118.2437, 'America/Los_Angeles']
].map(([id, name, country, latitude, longitude, timezoneIdentifier]) => ({
    id,
    name,
    country,
    latitude,
    longitude,
    timezoneIdentifier,
    administrativeArea: ''
}));

export const samePlace = (a, b) => {
    if (!a || !b) return false;
    // A city and a district may share a seat (e.g. 三沙市 and 西沙区).
    if (a.id?.startsWith('cn-') && b.id?.startsWith('cn-')) return a.id === b.id;
    return Math.abs(a.latitude - b.latitude) < 0.001 && Math.abs(a.longitude - b.longitude) < 0.001;
};
export const defaults = {
    fahrenheit: false,
    imperial: false,
    twelve: false,
    motion: true,
    intensity: 'medium',
    lightning: false
};
const storeKey = 'rayn.web.v1';

export function normalizedPlace(p) {
    if (
        !p ||
        typeof p.id !== 'string' ||
        p.id === 'device' ||
        !p.id ||
        p.id.length > 96 ||
        typeof p.name !== 'string' ||
        !p.name.trim() ||
        p.name.length > 180 ||
        !Number.isFinite(p.latitude) ||
        Math.abs(p.latitude) > 90 ||
        !Number.isFinite(p.longitude) ||
        Math.abs(p.longitude) > 180 ||
        typeof p.timezoneIdentifier !== 'string' ||
        !p.timezoneIdentifier
    )
        return null;
    try {
        new Intl.DateTimeFormat('en', { timeZone: p.timezoneIdentifier });
    } catch {
        return null;
    }
    return {
        id: p.id,
        name: p.name,
        latitude: p.latitude,
        longitude: p.longitude,
        timezoneIdentifier: p.timezoneIdentifier,
        administrativeArea: typeof p.administrativeArea === 'string' ? p.administrativeArea.slice(0, 120) : '',
        ...(/^[A-Z]{2}$/.test(p.countryCode) ? { countryCode: p.countryCode } : {}),
        country: typeof p.country === 'string' ? p.country.slice(0, 120) : ''
    };
}

export function preferences(input) {
    const prefs = { ...defaults };
    for (const key of Object.keys(prefs)) {
        const value = input?.[key];
        if (key === 'intensity' ? ['low', 'medium', 'high'].includes(value) : typeof value === 'boolean')
            prefs[key] = value;
    }
    return prefs;
}

export function readStored() {
    let data;
    try {
        data = JSON.parse(localStorage.getItem(storeKey));
    } catch {
        /* Storage can be disabled. */
    }
    const saved = [];
    if (Array.isArray(data?.saved))
        for (const item of data.saved.slice(0, 50)) {
            const p = normalizedPlace(item);
            if (p && !saved.some((other) => samePlace(p, other))) saved.push(p);
        }
    return { prefs: preferences(data?.prefs), saved, last: saved.find((item) => item.id === data?.last) };
}

export function persist(prefs, saved, place) {
    const list = saved.map(normalizedPlace).filter(Boolean).slice(0, 50);
    // Persist only an explicitly saved location. Device fixes, previous results,
    // typed queries and unsaved locations never go into localStorage.
    const last = place?.id !== 'device' ? list.find((p) => samePlace(place, p))?.id : undefined;
    try {
        localStorage.setItem(storeKey, JSON.stringify({ prefs: preferences(prefs), saved: list, last }));
        return true;
    } catch {
        return false;
    }
}
