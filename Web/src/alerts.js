import { requestJSON } from './weather.js';

const endpoint = 'https://api.weather.gov/alerts/active';
const usNames = new Set([
    'us',
    'usa',
    'united states',
    'united states of america',
    '美国',
    '美國',
    '美利坚合众国',
    '美利堅合眾國',
    'états-unis',
    'vereinigte staaten',
    'estados unidos',
    'stati uniti',
    'アメリカ',
    '米国',
    'アメリカ合衆国',
    '미국'
]);
const severities = ['Unknown', 'Minor', 'Moderate', 'Severe', 'Extreme'];

function inUnitedStates(place) {
    // A bounding box alone includes parts of Canada and Mexico, and
    // excludes Alaska and Hawaii. Require explicit country metadata.
    if (/^[A-Z]{2}$/.test(place?.countryCode)) return place.countryCode === 'US';
    const country = place?.country;
    if (typeof country !== 'string') return false;
    return usNames.has(country.trim().toLowerCase().replace(/\./g, ''));
}

function check(condition) {
    if (!condition) throw new Error('美国国家气象局返回的预警数据不完整或无效');
}

// CAP timestamps must identify an absolute instant. Date.parse alone accepts
// local times and silently rolls February 30 into March in some engines.
function capTime(value) {
    const match =
        typeof value === 'string' &&
        /^(\d{4})-(\d{2})-(\d{2})T([01]\d|2[0-3]):\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/.exec(value);
    check(match);
    const seconds = Date.parse(value) / 1000;
    check(Number.isFinite(seconds) && +match[3] <= new Date(Date.UTC(+match[1], +match[2], 0)).getUTCDate());
    return seconds;
}

function activeAlerts(data, now) {
    check(Array.isArray(data.features) && (data.type === undefined || data.type === 'FeatureCollection'));
    const seen = new Set();
    const alerts = [];
    for (const feature of data.features) {
        const message = feature?.properties;
        check(message && typeof feature.id === 'string' && feature.id.trim());
        // Only known non-public records can be skipped. A malformed alert
        // must fail the check instead of producing a false all-clear.
        if (['Exercise', 'System', 'Test', 'Draft'].includes(message.status)) continue;
        check(message.status === 'Actual');
        if (['Cancel', 'Ack'].includes(message.messageType)) continue;
        check(message.messageType === 'Alert' || message.messageType === 'Update');

        const startDate = capTime(message.effective ?? message.sent);
        const endDate = capTime(message.expires);
        const title = message.headline ?? message.event;
        const detail = message.description ?? '';
        const instruction = message.instruction ?? '';
        check(startDate < endDate && typeof title === 'string' && title.trim());
        check(typeof detail === 'string' && typeof instruction === 'string');
        if (startDate > now || endDate <= now || seen.has(feature.id)) continue;

        seen.add(feature.id);
        const rank = Math.max(0, severities.indexOf(message.severity));
        alerts.push({ rank, item: { title, detail, instruction, startDate, endDate } });
    }
    alerts.sort((a, b) => b.rank - a.rank || b.item.startDate - a.item.startDate);
    return alerts.map((alert) => alert.item);
}

// null means unsupported. Only a successful response from the NWS API
// with a valid collection can produce a successful empty list.
export async function fetchAlerts(place, options = {}) {
    if (!inUnitedStates(place)) return null;
    const { latitude, longitude } = place;
    if (
        !Number.isFinite(latitude) ||
        Math.abs(latitude) > 90 ||
        !Number.isFinite(longitude) ||
        Math.abs(longitude) > 180
    )
        throw new RangeError('经纬度无效');
    const params = { point: latitude + ',' + longitude, status: 'actual' };
    const data = await requestJSON(options, (get) =>
        get(endpoint, params, {
            cache: 'no-store',
            headers: { Accept: 'application/geo+json' }
        })
    );
    const checkedAt = Date.now() / 1000;
    return { checkedAt, alerts: activeAlerts(data, checkedAt) };
}
