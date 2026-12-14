import test from 'node:test';
import assert from 'node:assert/strict';
import { places } from '../src/china-data.js';
import { areaMenu, childArea, chinaLink, chinaSearch } from '../src/china-places.js';
import { presets, samePlace } from '../src/preferences.js';
import { searchCities } from '../src/weather.js';

const noNetwork = { fetcher: () => assert.fail('local search tried the online geocoder') };
const districts = ['连云区', '海州区', '赣榆区', '东海县', '灌云县', '灌南县'];
const ids = (items) => items.map((p) => p.id);

test('search for Lianyungang returns the city and exactly its three districts and three counties', async () => {
    for (const query of [
        '连云港',
        '连云港市',
        '江苏连云港',
        '中国，江苏省 · 连云港市',
        '連雲港',
        'Lianyungang',
        'ＬＩＡＮＹＵＮＧＡＮＧ',
        'Lián Yún Gǎng Shì',
        'LYG',
        '320700'
    ]) {
        const [city, ...children] = await searchCities(query, noNetwork);
        assert.equal(city.id, 'cn-320700', query);
        assert.equal(city.name, '连云港');
        assert.equal(city.timezoneIdentifier, 'Asia/Shanghai');
        assert.deepEqual(
            children.map((p) => p.name),
            districts
        );
        assert.ok(children.every((p) => p.administrativeArea === '江苏省 · 连云港市' && p.countryCode === 'CN'));
        assert.equal(new Set([city, ...children].map((p) => [p.latitude, p.longitude].join(','))).size, 7);
    }
});

test('ambiguous districts retain province and city while qualifiers resolve the correct location', async () => {
    const both = await searchCities('海州区', noNetwork);
    assert.deepEqual(
        both.map((p) => p.administrativeArea).sort(),
        ['江苏省 · 连云港市', '辽宁省 · 阜新市'].sort()
    );
    assert.equal(chinaLink('海州区'), null);
    assert.equal(chinaLink('阜新海州区').id, 'cn-210902');
    for (const q of [
        '连云港海州',
        '江苏省连云港市海州区',
        '江苏 海州区',
        '江蘇連雲港海州區',
        'jiangsu lianyungang haizhou qu',
        'lyg海州区',
        'cn-320706'
    ]) {
        const match = chinaLink(q);
        assert.equal(match.id, 'cn-320706', q);
        assert.ok(match.latitude > 34 && match.latitude < 35 && match.longitude > 119 && match.longitude < 120);
    }
    assert.equal(chinaLink('辽宁省连云港市海州区'), null);
    assert.equal(chinaLink('320700x'), null);
    assert.equal(chinaLink('西安区'), null);
    assert.ok(chinaSearch('西安').matches[0].administrativeArea.includes('陕西'));
});

test('street and town queries keep the district and its own forecast point', () => {
    for (const [q, code] of [
        ['墟沟', '320703001'],
        ['连岛街道', '320703003'],
        ['连云港徐圩', '320703012'],
        ['新浦', '320706006'],
        ['连云港市海州区花果山街道', '320706012'],
        ['连云港板浦镇', '320706102'],
        ['连云港赣榆青口', '320707100'],
        ['东海县牛山', '320722001']
    ]) {
        const result = chinaLink(q);
        assert.equal(result.id, 'cn-' + code, q);
        assert.ok(result.administrativeArea.startsWith('江苏省 · 连云港市 · '));
        const parent = chinaLink(code.slice(0, 6));
        assert.ok(!samePlace(parent, result));
        assert.ok(ids(chinaSearch(parent.id).children).includes(result.id));
    }
    assert.equal(chinaLink('赣榆县').name, '赣榆区');
    assert.equal(chinaLink('赣榆').name, '赣榆区');
    assert.equal(chinaLink('灌南县').name, '灌南县');
});

test('unresolved neighbourhoods offer the named parent, never an invented coordinate or automatic deep link', () => {
    for (const [term, district] of [
        ['海州湾街道', '连云区'],
        ['海州区宁海街道', '海州区'],
        ['连云港东海石榴街道', '东海县'],
        ['灌云南岗镇', '灌云县'],
        ['灌南县李集镇', '灌南县']
    ]) {
        const result = chinaSearch(term);
        assert.match(result.fallback, /所属区县/);
        assert.equal(result.matches[0].name, district);
        assert.equal(chinaLink(term), null);
    }
    assert.equal(chinaLink('宁海县').administrativeArea, '浙江省 · 宁波市');
});

test('browse from 31 provincial divisions to cities and down to local streets without typing', () => {
    const root = areaMenu();
    assert.equal(root.entries.length, 31);
    const jiangsu = areaMenu(root.entries.find((s) => s.name === '江苏省').code);
    assert.equal(jiangsu.entries.length, 13);
    const city = areaMenu(jiangsu.entries.find((s) => s.name === '连云港市').code);
    assert.equal(city.back, '32');
    assert.deepEqual(
        city.entries.map((s) => s.name),
        districts
    );
    const hai = city.entries.find((s) => s.name === '海州区').place;
    assert.equal(childArea(hai).code, '320706');
    assert.ok(areaMenu('320706').entries.some((s) => s.name === '花果山街道'));
    assert.equal(areaMenu('320706').back, '320700');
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
    assert.equal(chinaLink('lianyungang').id, 'cn-320700');
    assert.equal(chinaLink('cn-320706012').name, '花果山街道');
    assert.deepEqual(await searchCities('海', noNetwork), []);
});

test('every bundled place is reachable by its label, pinyin, fully qualified address and link', () => {
    const lines = places
        .trimEnd()
        .split('\n')
        .map((s) => s.split('\t'));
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
