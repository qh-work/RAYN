"""Build a shared city/district index for RAYN. --check runs without network or dependencies."""

import argparse
import csv
import json
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
TV = ROOT / 'RAYN/Resources/Assets.xcassets/ChinaPlaces.dataset/ChinaPlaces.tsv'
WEB = ROOT / 'Web/src/china-data.js'
MUNICIPALITIES = {'11', '12', '31', '50'}
DIRECT = {'4190', '4290', '4690', '6590'}
# Prefer local readings for polyphonic place names. The Chinese label always
# keeps its full suffix even when input by short name or pinyin is supported.
READINGS = {
    '朝阳': 'chaoyang', '长治': 'changzhi', '长兴': 'changxing', '长宁': 'changning',
    '重庆': 'chongqing', '厦门': 'xiamen', '漯河': 'luohe', '亳州': 'bozhou',
    '六安': 'luan', '六盘水': 'liupanshui', '丽水': 'lishui', '台州': 'taizhou',
    '济南': 'jinan', '济宁': 'jining', '乐清': 'yueqing', '乐亭': 'laoting',
    '阿勒泰': 'aletai', '阿克苏': 'akesu', '乌鲁木齐': 'wulumuqi', '番禺': 'panyu',
    '陇南': 'longnan', '阜新': 'fuxin', '枞阳': 'zongyang', '蚌埠': 'bengbu',
    '单县': 'shanxian', '歙县': 'shexian', '浚县': 'xunxian', '蔚县': 'yuxian',
    '郯城': 'tancheng', '郴州': 'chenzhou', '铅山': 'yanshan', '大城': 'daicheng',
    '大兴安岭': 'daxinganling', '西藏': 'xizang', '大兴': 'daxing', '东莞': 'dongguan',
    '贾汪': 'jiawang', '柏乡': 'baixiang', '邛崃': 'qionglai', '井陉': 'jingxing',
    '句容': 'jurong', '盱眙': 'xuyi', '邗江': 'hanjiang', '淮安': 'huaian',
    '尉犁': 'yuli', '尉氏': 'weishi', '台儿庄': 'taierzhuang', '渑池': 'mianchi',
    '繁峙': 'fanshi', '牟平': 'muping', '中牟': 'zhongmu', '柘城': 'zhecheng',
    '黄陂': 'huangpi', '鄱阳': 'poyang', '金华': 'jinhua', '都江堰': 'dujiangyan',
    '浏阳': 'liuyang', '邯郸': 'handan', '涪陵': 'fuling', '长葛': 'changge',
    '徐圩': 'xuwei', '圩丰': 'weifeng', '墟沟': 'xugou', '朐阳': 'quyang',
    '宿城': 'sucheng', '赣榆': 'ganyu', '连云港': 'lianyungang', '海州': 'haizhou',
    '连云': 'lianyun', '灌南': 'guannan', '东海': 'donghai', '灌云': 'guanyun'
}
ETHNIC = re.compile(
    r'(?:达斡尔族|柯尔克孜|哈萨克|维吾尔族?|蒙古族?|朝鲜族|土家族|布依族|傈僳族|哈尼族|'
    r'景颇族|仫佬族|毛南族|仡佬族|撒拉族|保安族|塔吉克|东乡族|鄂温克族|哈萨克族|'
    r'纳西族|裕固族|拉祜族|普米族|布朗族|锡伯族?|独龙族|门巴族|[满回藏羌彝苗侗壮白瑶黎畲傣佤水土各怒]族)+$'
)


def stem(name):
    if len(name) <= 2:
        return name
    if name in ('鄂温克族自治旗', '东乡族自治县', '内蒙古自治区'):
        return {'鄂温克族自治旗': '鄂温克', '东乡族自治县': '东乡', '内蒙古自治区': '内蒙古'}[name]
    short = re.sub(r'(?:自治[州区县旗]|特别行政区|地区|新区|林区|街道|[市省区县旗盟镇乡])$', '', name)
    if '自治' in name:
        short = ETHNIC.sub('', short)
    return short if len(short) >= 2 else name


def spell(name):
    from pypinyin import lazy_pinyin
    short = stem(name)
    syllables = lazy_pinyin(short)
    if short.startswith('长'):
        syllables[0] = 'chang'
    return READINGS.get(short, ''.join(syllables))


def locations():
    with (HERE / 'wikidata-cn.tsv').open(encoding='utf-8') as stream:
        records = list(csv.DictReader(stream, delimiter='\t'))
    assert len(records) == 3215
    with (HERE / 'wikidata-lyg.tsv').open(encoding='utf-8') as stream:
        streets = list(csv.DictReader(stream, delimiter='\t'))
    assert all(re.fullmatch('3207[0-9]{5}', row['code']) for row in streets)
    return records + streets


def assemble():
    records = locations()
    names = {r['code']: r['name'] for r in records}
    assert len(names) == len(records)
    lines = []
    for row in records:
        code = row['code']
        province = names[code[:2] + '0000']
        if code[:2] in MUNICIPALITIES:
            parent = code[:2] + '0000'
        elif code.endswith('0000'):
            continue  # Province names are search qualifiers, never arbitrary weather points.
        elif code[:4] in DIRECT:
            parent = code
        else:
            parent = code[:4] + '00'
        city = names[parent]
        district = row['name'] if parent != code else ''
        lat, lon = (f"{float(row[k]):.5f}".rstrip('0').rstrip('.') for k in ('latitude', 'longitude'))
        lines.append('\t'.join([code, province, city, district, lat, lon, spell(row['name'])]))
    return '\n'.join(lines) + '\n'


def validate(text):
    codes, parents, cities, provinces = set(), set(), set(), set()
    for line in text.splitlines():
        code, province, city, district, lat, lon, pinyin = line.split('\t')
        assert re.fullmatch('[0-9]{6}(?:[0-9]{3})?', code) and code not in codes, line
        assert re.fullmatch('[\u3400-\u9fff]+', province + city + district), line
        assert re.fullmatch('[a-z]+', pinyin), line
        assert 3 <= float(lat) <= 54 and 72 <= float(lon) <= 136, line
        codes.add(code)
        provinces.add(province)
        if district:
            parents.add((province, city))
        else:
            cities.add((province, city))
    assert not parents - cities, parents - cities
    main = {code for code in codes if len(code) == 6}
    assert all(code[:6] in main for code in codes)
    assert (len(provinces), len(cities), len(main)) == (31, 370, 3188)
    assert {k for k in main if k.startswith('3207')} == {
        '320700', '320703', '320706', '320707', '320722', '320723', '320724'
    }


def module(text):
    pairs = (HERE / 'variants.txt').read_text(encoding='utf-8').split()
    assert all(re.fullmatch('[\u3400-\u9fff]{2}', pair) for pair in pairs)
    assert len({pair[0] for pair in pairs}) == len(pairs)
    short_names = {r['code']: stem(r['name']) for r in locations() if '自治' in r['name']}
    return ('// Generated by Scripts/Places/generate.py. Wikidata (CC0). Do not edit.\n'
            f"export const shortNames = {json.dumps(short_names, ensure_ascii=False)};\n"
            f"export const variants = '{' '.join(pairs)}';\n"
            f"export const places = `{text}`;\n")


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='Check shipped resources offline')
    args = parser.parse_args()
    tsv = TV.read_text(encoding='utf-8') if args.check else assemble()
    validate(tsv)
    if args.check:
        assert WEB.read_text(encoding='utf-8') == module(tsv), 'Web and tvOS location data differ'
        records = {r['code']: r for r in locations()}
        assert len(records) == len(tsv.splitlines()) + 27
        for line in tsv.splitlines():
            code, _, city, district, lat, lon, _ = line.split('\t')
            row = records[code]
            assert row['name'] == (district or city)
            for value, key in [(lat, 'latitude'), (lon, 'longitude')]:
                assert abs(float(value) - float(row[key])) < 0.000006, line
    else:
        TV.write_text(tsv, encoding='utf-8')
        WEB.write_text(module(tsv), encoding='utf-8')
    print(f'{len(tsv.splitlines())} unique city and district points · tvOS + Web')
