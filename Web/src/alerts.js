import { requestJSON } from './weather.js';
import { supportsChina } from './cma.js';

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
        const item = { title, detail, instruction, startDate, endDate };
        const issuer = typeof message.senderName === 'string' ? message.senderName.trim() : '';
        if (issuer && !/[_@<>\r\n]/.test(issuer)) item.issuer = issuer;
        alerts.push({ rank, item });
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

// The manual link is identical everywhere. Never pass an address, search
// query or coordinates to an external website. GPS alone is not a country.
function officialSite(place) {
    if (inUnitedStates(place))
        return { name: '美国国家气象局', label: '美国国家气象局 · NWS', url: 'https://www.weather.gov/' };
    const china = /^[A-Z]{2}$/.test(place?.countryCode)
        ? place.countryCode === 'CN'
        : /^(?:中国|中國|中华人民共和国|中華人民共和國|China|CN)$/i.test(
              typeof place?.country === 'string' ? place.country.trim() : ''
          );
    if (china || supportsChina(place))
        return {
            name: '中央气象台',
            label: '中央气象台 · 预警信号',
            url: 'https://www.nmc.cn/publish/alarm.html'
        };
}

export const alertLifetime = 600;

// Official status has its own clock. The forecast's age is irrelevant,
// and an expired record cannot prove that there are no new notices.
function recentStatus(data, state, site, now) {
    const base = { site, checked: data?.checkedAt, items: [], recent: true };
    if (state === 'unsupported') return { ...base, kind: 'unsupported' };
    if (state === 'failed') return { ...base, kind: 'failed' };
    if (state === 'loading') return { ...base, kind: 'loading' };
    if (state !== 'ready') return { ...base, kind: 'manual' };
    if (!data?.recent || !Number.isFinite(base.checked) || !Array.isArray(data.alerts))
        return { ...base, kind: 'failed' };
    if (base.checked > now || now - base.checked >= alertLifetime) return { ...base, kind: 'stale' };
    const items = data.alerts.filter(
        (item) =>
            item &&
            typeof item.title === 'string' &&
            item.title.trim() &&
            Number.isFinite(item.startDate) &&
            item.startDate > now - 86400 &&
            item.startDate <= now &&
            (item.publishedAt === undefined ||
                (Number.isFinite(item.publishedAt) &&
                    item.publishedAt > now - 86400 &&
                    item.publishedAt <= now)) &&
            (item.cancelled || item.endDate === null || (Number.isFinite(item.endDate) && item.endDate > now))
    );
    return { ...base, items, partial: data.partial, kind: 'recent' };
}

export function officialStatus({ alertState, chinaState, d, place, now, sampleMode, notices }) {
    const data = notices ?? d;
    const site = officialSite(place ?? d?.location);
    const checked = data?.alertsCheckedAt;
    const list = data?.alerts;
    const pending = Array.isArray(list) && list.some((item) => item?.startDate <= now && item?.endDate > now);
    const status = { site, checked, items: [], pending };
    if (sampleMode) return { ...status, kind: 'sample' };
    if (supportsChina(place ?? d?.location)) return recentStatus(data?.china, chinaState, site, now);
    if (!alertState || alertState === 'unsupported') return { ...status, kind: 'unsupported' };
    if (alertState === 'failed') return { ...status, kind: 'failed' };
    if (alertState !== 'ready') return { ...status, kind: 'loading' };
    if (
        !Number.isFinite(checked) ||
        !Array.isArray(list) ||
        list.some(
            (item) =>
                !Number.isFinite(item?.startDate) ||
                !Number.isFinite(item.endDate) ||
                item.startDate >= item.endDate ||
                typeof item.title !== 'string' ||
                !item.title.trim()
        )
    )
        return { ...status, kind: 'failed' };
    if (checked > now || now - checked >= alertLifetime) return { ...status, kind: 'stale' };
    const items = list.filter((item) => item.startDate <= now && item.endDate > now);
    return { ...status, items, kind: items.length ? 'active' : list.length ? 'stale' : 'clear' };
}

// An expiry can occur between two minute ticks, including while the detail
// is open. A cancellation remains a historical record until its 24-hour mark.
export function nextOfficialChange(status) {
    if (!['active', 'clear', 'recent'].includes(status?.kind)) return null;
    let cutoff = status.checked + alertLifetime;
    for (const record of status.items) {
        if (status.recent)
            cutoff = Math.min(
                cutoff,
                Math.min(record.startDate, record.publishedAt ?? record.startDate) + 86400
            );
        if (!record.cancelled && Number.isFinite(record.endDate)) cutoff = Math.min(cutoff, record.endDate);
    }
    return cutoff;
}
