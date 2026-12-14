// Only search results have a school label. Weather, favourites and shared
// links use the city, never the query or the institution.
const matches = new WeakMap();
export const schoolFor = (place) => matches.get(place);

const wikidata = 'https://www.wikidata.org/w/api.php';
const ror = 'https://api.ror.org/v2/organizations';
const geonames = 'https://geocoding-api.open-meteo.com/v1/get';
const anonymous = { credentials: 'omit', referrerPolicy: 'no-referrer', redirect: 'error' };
const clean = (s) => typeof s === 'string' && s.length <= 180 && !/[\u0000-\u001f]/.test(s) ? s.trim() : '';
const fold = (s) => s.normalize('NFKC').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
const array = (a) => Array.isArray(a) ? a : [];
const isHan = (s) => /\p{Script=Han}/u.test(s);
const namedSchool = /大学|大學|学院|學院|学校|學校|\b(?:university|college|institute)\b/iu;
const region = /[省州]$|\b(?:state|province)$/iu;
const district = /[区區县縣郡]$|\b(?:county|district)$/iu;
const city = /[市城]$|\bcity$/iu;
export const isSchool = (term) => /大学$|大學$|学院$|學院$|学校$|學校$|^university of |\b(?:university|college)$/iu.test(term);

export function needsSuggestions(term, first) {
    if (term.length > 80 || !/^[\p{L}\p{M}\s.'’&-]+$/u.test(term)) return false;
    if (fold(term).length < (isHan(term) ? 2 : 3)) return false;
    return !first || namedSchool.test(term) || region.test(term) ||
        (Number.isFinite(first.population) && first.population < 50000 && /^PPL/.test(first.feature_code));
}

// Rank only names actually returned by the directories. One differing
// character can be a transliteration variant. It never auto-selects a result.
function score(name, key) {
    const label = fold(name);
    if (label === key) return 0;
    if (label.startsWith(key)) return 1;
    if (label.includes(key)) return 2;
    if (isHan(key) && key.length >= 3 && label.length >= key.length) {
        let different = 0;
        for (let i = 0; i < key.length; i++) if (key[i] !== label[i]) different++;
        if (different <= 1) return label.length === key.length ? 3 : 4;
    }
    return 5;
}

function ranked(items, labels, ids, term) {
    const key = fold(term);
    const found = [];
    for (const item of items) {
        if (item?.status !== 'active' || !array(item.types).includes('education')) continue;
        const codes = array(item.external_ids).find((ref) => ref?.type === 'wikidata');
        const index = ids.findIndex((id) => array(codes?.all).includes(id));
        if (index < 0) continue;
        const localized = labels?.[ids[index]]?.labels;
        const native = ['zh', 'zh-cn', 'zh-hans'].map((lang) => clean(localized?.[lang]?.value)).filter(Boolean);
        const english = clean(array(item.names).find((n) => array(n?.types).includes('ror_display'))?.value);
        if (!english) continue;
        const spellings = [...native, english, ...array(item.names).map((n) => clean(n?.value)).filter(Boolean)];
        const rank = Math.min(...spellings.map((name) => score(name, key)));
        const geographicName = fold(english.replace(/\b(the|university|univ|college|institute|of|state)\b/gi, ''));
        const school = native.sort((a, b) => score(a, key) - score(b, key))[0] || english;
        for (const location of array(item.locations).slice(0, 3)) {
            const details = location?.geonames_details;
            const id = location?.geonames_id;
            if (!Number.isSafeInteger(id) || id < 1 || !clean(details?.name) ||
                !/^[A-Z]{2}$/.test(details.country_code)) continue;
            // Prefer a direct geographic match when several institutions
            // mention the same region, even when translated labels are down.
            const direct = geographicName && [details.name, details.country_subdivision_name]
                .some((s) => fold(clean(s)) === geographicName);
            found.push({ id, school, details, index, rank, direct: Boolean(direct) });
        }
    }
    found.sort((a, b) => (a.rank === 0 || b.rank === 0 ? a.rank - b.rank : 0) ||
        Number(b.direct) - Number(a.direct) || a.rank - b.rank || a.index - b.index);
    if (!labels && found.some((r) => r.direct)) return found.filter((r) => r.direct);
    const best = found[0]?.rank;
    if (namedSchool.test(term) && (best === 0 || best === 3)) return found.filter((row) => row.rank === best);
    return found.filter((row) => best === 5 || row.rank < 5);
}

async function settledLocations(tasks) {
    const results = await Promise.allSettled(tasks);
    if (results.length && results.every((r) => r.status === 'rejected')) throw results[0].reason;
    return results.flatMap((r) => r.status === 'fulfilled' && r.value ? [r.value] : []);
}

export async function relatedCities(term, get, placeFor, validPlace) {
    const specific = district.test(term) || city.test(term);
    const word = term.replace(/^美[国國](?=.{2})/u, '').replace(/^(.{2,})[州省]$/u, '$1')
        .replace(/\s+state$/i, '').trim();
    if (word.length < 2) return [];
    // P1566 identifies a GeoNames place. P6782 identifies a ROR record.
    // Search only for one kind. Do not treat a whole state as a forecast.
    const property = specific ? 'P1566' : 'P6782';
    const data = await get(wikidata, {
        action: 'query', list: 'search', srsearch: word + ' haswbstatement:' + property,
        srnamespace: 0, srlimit: 10, uselang: 'zh', srprop: 'snippet', format: 'json', origin: '*'
    }, anonymous);
    const ids = [...new Set(array(data.query?.search).map((r) => r?.title)
        .filter((id) => typeof id === 'string' && /^Q[1-9]\d{0,11}$/.test(id)))].slice(0, 10);
    if (!ids.length) return [];
    if (specific) {
        return settledLocations(ids.slice(0, district.test(term) ? 2 : 1).map(async (entity) => {
            const data = await get(wikidata, {
                action: 'wbgetclaims', entity, property, format: 'json', origin: '*'
            }, anonymous);
            const claims = array(data.claims?.P1566).filter((r) => r?.rank !== 'deprecated');
            const claim = claims.find((r) => r?.rank === 'preferred') ?? claims[0];
            const id = claim?.mainsnak?.datavalue?.value;
            if (typeof id !== 'string' || !/^[1-9]\d{0,9}$/.test(id)) return null;
            const row = await get(geonames, { id, language: 'zh' }, anonymous);
            if (row.id !== Number(id) || !validPlace(row)) return null;
            const allowed = district.test(term) ? /^(?:PPL[A-Z0-9]*|ADM[2-5])$/ : /^PPL[A-Z0-9]*$/;
            return allowed.test(row.feature_code) ? placeFor(row) : null;
        }));
    }
    // Only public item numbers go to ROR. Never forward user text there.
    const [records, names] = await Promise.all([
        get(ror, { 'query.advanced': 'external_ids.all:(' + ids.join(' OR ') + ')', filter: 'types:education' }, anonymous),
        get(wikidata, { action: 'wbgetentities', ids: ids.join('|'), languages: 'zh|zh-hans|zh-cn|en',
            props: 'labels', format: 'json', origin: '*' }, anonymous).catch(() => null)
    ]);
    const choices = ranked(array(records.items), names?.entities, ids, word);
    const cities = new Map();
    for (const choice of choices) {
        if (!cities.has(choice.id)) cities.set(choice.id, choice);
        if (cities.size === 3) break;
    }
    // A returned organisation is not a forecast location. Check its actual
    // city ID and time zone with the same geocoder used by ordinary search.
    return settledLocations([...cities.values()].map(async ({ id, school, details }) => {
        const row = await get(geonames, { id, language: 'zh' }, anonymous);
        if (row.id !== id || row.country_code !== details.country_code ||
            !/^PPL[A-Z0-9]*$/.test(row.feature_code) || !validPlace(row)) return null;
        const city = placeFor(row);
        matches.set(city, { school, city: clean(details.name) });
        return city;
    }));
}
