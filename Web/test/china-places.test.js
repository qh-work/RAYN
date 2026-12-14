import test from 'node:test';
import assert from 'node:assert/strict';
import { aliases, parentHints, places } from '../src/china-data.js';
import { areaMenu, childArea, chinaLink, chinaSearch } from '../src/china-places.js';
import { presets, samePlace } from '../src/preferences.js';
import { searchCities } from '../src/weather.js';

const noNetwork = { fetcher: () => assert.fail('local search tried the online geocoder') };
const lines = places.trimEnd().split('\n').map((row) => row.split('\t'));
const towns = lines.filter(([code]) => code.length === 9);
const ids = (items) => items.map((p) => p.id);

test('a city resolves offline in either script, pinyin and administrative codes', async () => {
    const districts = ['思明区', '海沧区', '湖里区', '集美区', '同安区', '翔安区'];
    for (const query of [
        '厦门',
        '厦门市',
        '福建厦门',
        '中国，福建省 · 厦门市',
        '廈門',
        'Xiamen',
        'ＸＩＡＭＥＮ',
        'Xià Mén Shì',
        '350200'
    ]) {
        const [city, ...children] = await searchCities(query, noNetwork);
        assert.equal(city.id, 'cn-350200', query);
        assert.equal(city.name, '厦门');
        assert.equal(city.timezoneIdentifier, 'Asia/Shanghai');
        assert.deepEqual(children.map((p) => p.name), districts);
        assert.ok(children.every((p) => p.administrativeArea === '福建省 · 厦门市' && p.countryCode === 'CN'));
        assert.equal(new Set([city, ...children].map((p) => [p.latitude, p.longitude].join(','))).size, 7);
    }
});

test('ambiguous districts need enough qualifiers to identify one location', async () => {
    const matches = await searchCities('鼓楼区', noNetwork);
    assert.deepEqual(
        matches.map((p) => p.administrativeArea).sort(),
        ['江苏省 · 南京市', '江苏省 · 徐州市', '福建省 · 福州市', '河南省 · 开封市'].sort()
    );
    assert.equal(chinaLink('鼓楼区'), null);
    assert.equal(chinaLink('江苏鼓楼区'), null);
    assert.equal(chinaLink('江蘇南京鼓樓區').id, 'cn-320106');
    for (const q of [
        '福州鼓楼',
        '福建省福州市鼓楼区',
        '福建 鼓楼区',
        '福建省福州鼓樓區',
        'fujian fuzhou gulou qu',
        'fuzhou鼓楼区',
        'cn-350102'
    ]) {
        const match = chinaLink(q);
        assert.equal(match.id, 'cn-350102', q);
        assert.ok(match.latitude > 26 && match.latitude < 27 && match.longitude > 119 && match.longitude < 120);
    }
    assert.equal(chinaLink('河南省福州市鼓楼区'), null);
    assert.equal(chinaLink('350100x'), null);
    assert.equal(chinaLink('西安区'), null);
    assert.ok(chinaSearch('西安').matches[0].administrativeArea.includes('陕西'));
});

test('each street and town resolves under its district and carries its own forecast point', () => {
    assert.ok(towns.length > 0);
    for (const [code, province, city, name] of towns) {
        const parent = chinaLink(code.slice(0, 6));
        const result = chinaLink(parent.name + name);
        assert.equal(result.id, 'cn-' + code);
        assert.equal(result.administrativeArea, [province, city, parent.name].join(' · '));
        assert.ok(!samePlace(parent, result));
        assert.ok(ids(chinaSearch(parent.id).children).includes(result.id));
        assert.ok(!ids(chinaSearch(province + city).children).includes(result.id));
        const short = name.replace(/(?:街道|镇|乡)$/, '');
        if (short.length >= 2) {
            const { matches, children } = chinaSearch(city + short);
            assert.ok(ids([...matches, ...children]).includes(result.id));
        }
    }
});

test('aliases resolve to the same current names and coordinates as the catalog codes', async () => {
    assert.ok(Object.keys(aliases).length > 0);
    for (const [code, names] of Object.entries(aliases)) {
        const options = areaMenu(code);
        for (const name of names) {
            const results = await searchCities(name, noNetwork);
            if (options.place) assert.deepEqual(results[0], options.place);
            else assert.deepEqual(results, options.entries.map((e) => e.place));
        }
    }
});

test('unresolved neighbourhoods offer the named parent without an invented point or automatic deep link', () => {
    assert.ok(parentHints.length > 0);
    for (const { code, name, short, qualified } of parentHints) {
        const parent = chinaLink(code);
        const queries = [parent.name + name, parent.administrativeArea + parent.name + name];
        if (!qualified) queries.push(name);
        if (short) queries.push(parent.name + name.replace(/(?:街道|镇|乡)$/, ''));
        for (const term of queries) {
            const result = chinaSearch(term);
            assert.match(result.fallback, /所属区县/);
            assert.deepEqual(result.matches, [parent]);
            assert.equal(chinaLink(term), null);
        }
    }
    assert.equal(chinaLink('宁海县').administrativeArea, '浙江省 · 宁波市');
});

test('browse through provincial divisions, cities and districts to every street without typing', () => {
    const root = areaMenu();
    assert.equal(root.entries.length, 31);
    const province = areaMenu(root.entries.find((s) => s.name === '广东省').code);
    assert.equal(province.entries.length, 21);
    const city = areaMenu(province.entries.find((s) => s.name === '珠海市').code);
    assert.equal(city.back, '44');
    assert.deepEqual(city.entries.map((s) => s.name), ['香洲区', '斗门区', '金湾区']);
    for (const [code] of towns) {
        const district = areaMenu(code.slice(0, 6));
        assert.equal(childArea(district.place).code, code.slice(0, 6));
        assert.ok(district.entries.some((entry) => entry.code === code));
        assert.ok(areaMenu(district.back).entries.some((entry) => entry.place.id === district.place.id));
    }
    assert.equal(areaMenu('31').back, 'all');
    assert.ok(areaMenu('31').entries.some((s) => s.name === '浦东新区'));
    assert.equal(areaMenu('419001').place.name, '济源');
    assert.equal(areaMenu('bogus'), null);
});

test('municipalities, historic suffixes, polyphonic names and shared seats remain distinguishable', () => {
    for (const [query, id] of [
        ['上海市浦东新区', '310115'],
        ['上海浦东', '310115'],
        ['北京朝阳区', '110105'],
        ['chongqing', '500000'],
        ['重庆巫山县', '500237'],
        ['济南市市中区', '370103'],
        ['厦门思明', '350203'],
        ['江苏南京鼓楼', '320106'],
        ['江苏徐州鼓楼', '320302'],
        ['广东深圳南山区', '440305'],
        ['青海省海南州', '632500'],
        ['丽江玉龙', '530721'],
        ['shanxian', '371722'],
        ['Lvliang', '141100'],
        ['Lǚ Liáng', '141100'],
        ['西藏拉萨', '540100']
    ])
        assert.equal(chinaLink(query)?.id, chinaLink(id)?.id, query);
    for (const name of ['上海', '北京', '深圳', '杭州']) {
        const preset = presets.find((p) => p.name === name);
        assert.equal(chinaLink(name).id, preset.id);
        assert.ok(samePlace(chinaLink(name), preset));
    }
    assert.ok(!samePlace(chinaLink('460300'), chinaLink('460302')));
});

test('unsupported queries use the existing global geocoder and exact catalog links never go online', async () => {
    const calls = [];
    const result = await searchCities('Paris', {
        fetcher: async (url) => {
            calls.push(new URL(url));
            return {
                ok: true,
                json: async () => ({
                    results: [
                        {
                            id: 2988507,
                            name: '巴黎',
                            country: '法国',
                            country_code: 'FR',
                            latitude: 48.85,
                            longitude: 2.35,
                            timezone: 'Europe/Paris'
                        }
                    ]
                })
            };
        }
    });
    assert.equal(calls.length, 1);
    assert.equal(calls[0].hostname, 'geocoding-api.open-meteo.com');
    assert.equal(result[0].name, '巴黎');
    for (const term of [
        null,
        '',
        ' ',
        '巴黎',
        'LA',
        'cn-000000',
        '郁'.repeat(300),
        'https://example.com/',
        '12.4,34.5'
    ]) {
        assert.equal(chinaLink(term), null);
    }
    assert.equal(chinaLink('qingdao').id, 'cn-370200');
    assert.equal(chinaLink('cn-440106').name, '天河区');
    assert.deepEqual(await searchCities('海', noNetwork), []);
});

test('every bundled place is reachable by its label, pinyin, fully qualified address and link', () => {
    const districtsByCode = new Map(lines.map((row) => [row[0], row[3]]));
    assert.equal(districtsByCode.size, lines.length);
    assert.equal(lines.filter(([c]) => c.length === 6).length, 3188);
    assert.ok(lines.length >= 3272);
    for (const [code, province, city, part, lat, lon, latin] of lines) {
        const address =
            province +
            (province === city ? '' : city) +
            (code.length === 9 ? districtsByCode.get(code.slice(0, 6)) : '') +
            part;
        const target = chinaLink('cn-' + code);
        assert.ok(target, code);
        assert.equal(chinaLink(address)?.id, target.id, address);
        if (target.id.startsWith('cn-')) {
            assert.equal(target.latitude, Number(lat));
            assert.equal(target.longitude, Number(lon));
        }
        for (const term of [part || city, latin]) {
            const group = chinaSearch(term);
            assert.ok(group && ids([...group.matches, ...group.children]).includes(target.id), code + ' ' + term);
        }
    }
});
