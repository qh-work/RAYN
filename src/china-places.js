// This directory stays in the application, including the single-file build.
// It has no dependency on the availability of the online geocoder.
import { places, variants, shortNames, aliases, parentHints } from './china-data.js';
import { presets } from './preferences.js';

const simplified = new Map(variants.split(' ').map((pair) => [...pair]));
const provinceNames = {
    11: 'beijing',
    12: 'tianjin',
    13: 'hebei',
    14: 'shanxi',
    15: 'neimenggu',
    21: 'liaoning',
    22: 'jilin',
    23: 'heilongjiang',
    31: 'shanghai',
    32: 'jiangsu',
    33: 'zhejiang',
    34: 'anhui',
    35: 'fujian',
    36: 'jiangxi',
    37: 'shandong',
    41: 'henan',
    42: 'hubei',
    43: 'hunan',
    44: 'guangdong',
    45: 'guangxi',
    46: 'hainan',
    50: 'chongqing',
    51: 'sichuan',
    52: 'guizhou',
    53: 'yunnan',
    54: 'xizang',
    61: 'shaanxi',
    62: 'gansu',
    63: 'qinghai',
    64: 'ningxia',
    65: 'xinjiang'
};
const familiar = { 110000: 'beijing', 310000: 'shanghai', 330100: 'hangzhou', 440300: 'shenzhen' };
const endings = {
    省: 'sheng',
    市: 'shi',
    县: 'xian',
    区: 'qu',
    旗: 'qi',
    盟: 'meng',
    州: 'zhou',
    自治州: 'zizhizhou',
    自治县: 'zizhixian',
    地区: 'diqu',
    新区: 'xinqu',
    林区: 'linqu',
    街道: 'jiedao',
    镇: 'zhen',
    乡: 'xiang'
};
const suffixAtEnd =
    /(?:特别行政区|(?:维吾尔|壮族|回族)?自治区|自治[州县旗]|新区|地区|林区|街道|[省市县区旗盟镇乡])$/;

function normalize(value) {
    if (typeof value !== 'string' || value.length > 120) return '';
    const clean = value
        .normalize('NFKC')
        .toLowerCase()
        .normalize('NFD')
        .replace(/u\u0308|u:/g, 'v')
        .replace(/[\u0300-\u036f\s'’·,，/、.–-]/g, '');
    return Array.from(clean, (letter) => simplified.get(letter) ?? letter)
        .join('')
        .replace(/^中国/, '');
}

function spellings(name, code, latin) {
    const ending = name.match(suffixAtEnd)?.[0] || '';
    const stem = ending && name.length - ending.length >= 2 ? name.slice(0, -ending.length) : name;
    const keys = new Set([name, stem, latin, ...(aliases[code] || [])]);
    if (endings[ending] && stem !== name) keys.add(latin + endings[ending]);
    if (ending === '新区') keys.add(stem + '新');
    if (shortNames[code]) {
        const short = shortNames[code];
        keys.add(short);
        keys.add(short + ending.at(-1));
    }
    return [...keys];
}

let directory;
function catalog() {
    if (directory) return directory;
    const byKey = new Map(),
        byCode = new Map(),
        byId = new Map();
    const root = { code: 'all', name: '选择省份', children: [] };
    byCode.set(root.code, root);
    function register(entry, latin) {
        byCode.set(entry.code, entry);
        if (entry.place) byId.set(entry.place.id, entry);
        entry.parent.children.push(entry);
        entry.keys = spellings(entry.name, entry.code, latin);
        for (const key of entry.keys) {
            if (!byKey.has(key)) byKey.set(key, []);
            byKey.get(key).push(entry);
        }
    }
    const cities = new Map();
    for (const line of places.trimEnd().split('\n')) {
        const [code, province, city, part, lat, lon, latin] = line.split('\t');
        const region = code.slice(0, 2);
        if (!byCode.has(region)) {
            register({ code: region, name: province, parent: root, children: [] }, provinceNames[region]);
        }
        const cityKey = province + '/' + city;
        const subdistrict = code.length === 9;
        const parent = subdistrict
            ? byCode.get(code.slice(0, 6))
            : part
              ? cities.get(cityKey)
              : byCode.get(region);
        const name = part || city;
        const labels = part
            ? [province, city, ...(subdistrict ? [parent.name] : [])]
            : province === city
              ? []
              : [province];
        // Preserve the exact position and ID of existing quick picks and favourites.
        const preset = familiar[code] && presets.find((p) => p.id === familiar[code]);
        const place = {
            id: 'cn-' + code,
            name: part || (city.length > 2 ? city.replace(/市$/, '') : city),
            country: '中国',
            latitude: +lat,
            longitude: +lon,
            timezoneIdentifier: 'Asia/Shanghai',
            ...preset,
            administrativeArea: [...new Set(labels)].join(' · '),
            countryCode: 'CN'
        };
        const entry = { code, name, place, parent, children: [] };
        register(entry, latin);
        if (!part) cities.set(cityKey, entry);
    }
    directory = { byKey, byCode, byId, root };
    return directory;
}

function inside(node, ancestor) {
    for (let parent = node.parent; parent; parent = parent.parent) {
        if (parent === ancestor) return true;
    }
    return false;
}

// Match the original names first. Decompose a qualified query only at known
// parent names so 市中区, 市北区 and other embedded suffixes remain intact.
function candidates(input) {
    const { byKey, byCode, root } = catalog();
    const exact = new Set(),
        partial = new Set();
    const code = byCode.get(input.replace(/^cn/, ''));
    if (code?.place) return { hits: [code], precise: true };
    function find(term, scope) {
        for (const node of byKey.get(term) || []) if (inside(node, scope)) exact.add(node);
        for (let i = 2; i < term.length; i++) {
            for (const node of byKey.get(term.slice(0, i)) || []) {
                if (node.children.length && inside(node, scope)) find(term.slice(i), node);
            }
        }
        if (exact.size || (scope === root && (term.length < 2 || /^[a-z]{2,3}$/.test(term)))) return;
        for (const node of byCode.values()) {
            if (inside(node, scope) && node.keys.some((key) => key.startsWith(term))) partial.add(node);
        }
    }
    find(input, root);
    // For 上海 or 北京, the municipality itself is the useful selectable result.
    if (exact.size) {
        const hits = [...exact].filter((node) => node.place || !node.children.some((c) => exact.has(c)));
        // Show the children of a unique parent once. Preserve namesakes in other regions.
        const top = hits.filter((node) => node.code.length !== 9 || !exact.has(node.parent));
        const rank = (node) => (!node.place ? 0 : !node.parent.place ? 1 : node.code.length === 6 ? 2 : 3);
        return { hits: top.length === 1 ? top : hits.sort((a, b) => rank(a) - rank(b)), precise: true };
    }
    return { hits: [...partial].filter((node) => node.place).slice(0, 40), precise: false };
}

// A hint can only match the exact locality or its own administrative chain.
// Common names require a district, even if the database contains a single hit.
function matchesParentHint(term, hint) {
    const names = [hint.name];
    if (hint.short) names.push(hint.name.replace(suffixAtEnd, ''));
    const name = names.find((n) => term.endsWith(n));
    if (!name) return false;
    let prefix = term.slice(0, -name.length);
    for (let node = catalog().byCode.get(hint.code); node?.parent; node = node.parent) {
        const match = node.keys.find((key) => prefix.endsWith(key));
        if (match) prefix = prefix.slice(0, -match.length);
        else if (hint.qualified && node.code === hint.code) return false;
    }
    return !prefix;
}

export function chinaSearch(value) {
    const term = normalize(value);
    if (term.length < 2) return null;
    const { hits, precise } = candidates(term);
    if (!hits.length) {
        // These names have a known county but no sufficiently reliable point.
        // Offer the actual county explicitly, without inventing a street fix.
        const known = parentHints.find((hint) => matchesParentHint(term, hint));
        if (!known) return null;
        return {
            matches: [catalog().byCode.get(known.code).place],
            children: [],
            exact: false,
            parent: '',
            childTitle: '',
            fallback: known.name + '暂无单独坐标，可查看所属区县'
        };
    }
    const primary = hits.filter((entry) => entry.place);
    const focus = !precise ? null : primary.length === 1 ? primary[0] : hits.length === 1 ? hits[0] : null;
    const children = focus ? focus.children.map((entry) => entry.place) : [];
    return {
        matches: primary.map((entry) => entry.place),
        children,
        parent: focus?.name || '',
        exact: !!focus?.place,
        childTitle: !focus?.place ? '城市和地区' : focus.parent.place ? '街道和乡镇' : '区县'
    };
}

// Navigation uses codes, never a display name that could collide across provinces.
export function areaMenu(code = 'all') {
    const { byCode, root } = catalog();
    let node = byCode.get(code);
    if (!node) return null;
    if (node.parent === root && node.children.length === 1 && node.children[0].name === node.name) {
        node = node.children[0];
    }
    let parent = node.parent;
    if (parent?.name === node.name) parent = parent.parent;
    return {
        name: node.name,
        place: node.place,
        back: parent?.code || '',
        backName: parent?.name || '城市',
        entries: node.children.map((c) => ({
            code: c.code,
            name: c.name,
            place: c.place,
            hasChildren: !!c.children.length
        }))
    };
}

export function childArea(place) {
    if (!place || (!place.id.startsWith('cn-') && !Object.values(familiar).includes(place.id))) return null;
    const node = catalog().byId.get(place.id);
    if (!node?.children.length) return null;
    return { code: node.code, label: node.name + (node.parent.place ? '街镇' : '区县') };
}

// Only a unique resolved catalog item can become a link target. Neither
// coordinates nor arbitrary text from a URL are passed to any remote service.
export function chinaLink(value) {
    if (!value) return null;
    const result = chinaSearch(value);
    return result?.exact ? result.matches[0] : null;
}
