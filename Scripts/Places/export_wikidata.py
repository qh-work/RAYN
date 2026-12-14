#!/usr/bin/env python3
"""Wikidata-only mainland administrative gazetteer for RAYN.

Run python3 export_wikidata.py --refresh to download public source snapshots.
Run python3 export_wikidata.py for an offline rebuild from downloaded JSON.
All data are CC0. Attribution: https://www.wikidata.org/wiki/Wikidata:Licensing
"""
import argparse
import csv
import json
import re
import urllib.parse
import urllib.request
from decimal import Decimal
from pathlib import Path

BASE = Path(__file__).resolve().parent
# Mainland, excluding former Chongqing districts and an organization.
EXCLUDE = {'500105', '500112', '659000'}
# P625 proxies chosen from CC0 Wikidata in the same city or county.
PROXIES = {
    '150703': ('Q14232643', '第一街道', 'Urban subdistrict of Zhalainuoer.'),
    '210421': ('Q13743047', '石文镇', 'Fushun County, distinct from Fushun City.'),
    '211122': ('Q10941529', '太平街道', 'Panshan town centre.'),
    '211321': ('Q11109560', '柳城镇', 'Chaoyang county seat, distinct from Chaoyang City.'),
    '230184': ('Q10881778', '五常镇', 'Wuchang town centre.'),
    '232700': ('Q10910225', '卫东街道', 'Prefecture seat in Jiagedaqi.'),
    '320800': ('Q13936851', '长东街道', 'Huai’an only has a deprecated P625, outside the central urban area.'),
    '331123': ('Q10943068', '妙高街道', 'Suichang county seat.'),
    '340124': ('Q11062781', '庐城镇', 'Lujiang duplicates Luyang District 72 km north of the county seat.'),
    '340400': ('Q11146336', '洞山街道', 'Urban centre of Huainan.'),
    '341504': ('Q10916478', '史河街道', 'Urban centre of Yeji District.'),
    '360222': ('Q11149422', '新平街道', 'Urban centre of Fuliang.'),
    '360724': ('Q31853793', '东山镇', 'Shangyou county seat.'),
    '360725': ('Q31853578', '横水镇', 'Chongyi county seat.'),
    '360730': ('Q11114979', '梅江镇', 'Ningdu county seat.'),
    '360783': ('Q11180933', '龙南镇', 'Longnan city centre. Administrative P625 is about one degree too far north.'),
    '360821': ('Q11079346', '敦厚镇', 'Ji’an county seat.'),
    '360921': ('Q10895328', '冯川镇', 'Fengxin county seat.'),
    '361128': ('Q14598891', '鄱阳镇', 'Poyang county seat.'),
    '370725': ('Q10929343', '宝都街道', 'Changle urban subdistrict.'),
    '370883': ('Q14780975', '钢山街道', 'Urban centre of Zoucheng.'),
    '371002': ('Q14785809', '环翠楼街道', 'Urban centre of Huancui District.'),
    '410721': ('Q10957834', '小冀镇', 'Xinxiang county seat, distinct from Xinxiang City.'),
    '450126': ('Q10952198', '宾州镇', 'Binyang county seat. Administrative P625 is about 90 km to the southwest.'),
    '450421': ('Q14477288', '石桥镇', 'Cangwu county seat.'),
    '450503': ('Q14479142', '银滩镇', 'Yinhai town centre.'),
    '450600': ('Q101111451', '沙潭江街道', 'Urban subdistrict of Fangchenggang.'),
    '469026': ('Q7496784', '石碌镇', 'Changjiang county seat.'),
    '520115': ('Q101842933', '观山街道', 'Urban subdistrict of Guanshanhu.'),
    '520603': ('Q14166404', '谢桥街道', 'Wanshan District seat, also linked by Wikidata P36.'),
    '522629': ('Q14173862', '革东镇', 'Jianhe county seat, also linked by Wikidata P36.'),
    '533422': ('Q10905051', '升平镇', 'Deqin county seat.'),
    '540500': ('Q247599', '泽当街道', 'Urban centre of Shannan in Nedong District.'),
    '620923': ('Q10891156', '党城湾镇', 'Subei county seat, also linked by Wikidata P36.'),
    '620981': ('Q13924727', '玉门镇', 'Yumen city seat, also linked by Wikidata P36.'),
    '621200': ('Q40103057', '钟楼街道', 'Urban centre of Longnan in Wudu District.'),
    '632803': ('Q14051150', '花土沟镇', 'Mangnai city seat, also linked by Wikidata P36.'),
}


# P13971 is the civil affairs code. P442 is the statistics code and uses spaces.
# The four forestry districts do not have P13971. For coordinates we only use
# best-ranked P625 statements. The parser accepts default Earth WKT only.
QUERIES = {
    'wd-main': """
SELECT ?code ?item ?zh ?zhHans ?location WHERE {
  ?item p:P13971 ?statement .
  ?statement a wikibase:BestRank ; ps:P13971 ?code .
  FILTER(STRLEN(?code) = 6)
  FILTER NOT EXISTS { ?statement pq:P582 ?end }
  FILTER NOT EXISTS { ?item wdt:P576 ?dissolved }

  OPTIONAL { ?item rdfs:label ?zh FILTER (LANG(?zh) = "zh") }
  OPTIONAL { ?item rdfs:label ?zhHans FILTER (LANG(?zhHans) = "zh-hans") }
  OPTIONAL {
  ?item wdt:P625 ?location .
  }
}""",
    'wd-extra': """SELECT ?code ?item ?zh ?zhHans ?location WHERE {
  VALUES ?code { "23 27 61" "23 27 62" "23 27 63" "23 27 64" }
  ?item wdt:P442 ?code .
  OPTIONAL { ?item wdt:P625 ?location }
  OPTIONAL { ?item rdfs:label ?zh FILTER (LANG(?zh) = "zh") }
  OPTIONAL { ?item rdfs:label ?zhHans FILTER (LANG(?zhHans) = "zh-hans") }
}""",
    'wd-proxies': """SELECT ?item ?zh ?location WHERE {
  VALUES ?item { """ + ' '.join('wd:' + p[0] for p in PROXIES.values()) + """ }
  ?item wdt:P625 ?location .
  OPTIONAL { ?item rdfs:label ?zh FILTER (LANG(?zh) = "zh") }
}""",
}


def read_rows(name, refresh):
    path = BASE / f'{name}.json'
    if refresh:
        params = urllib.parse.urlencode({'format': 'json', 'query': QUERIES[name]})
        request = urllib.request.Request(
            'https://query.wikidata.org/sparql?' + params,
            headers={'User-Agent': 'RAYN-City-Index/1.0 (https://github.com/qh-work/RAYN)'},
        )
        with urllib.request.urlopen(request, timeout=90) as response:
            payload = response.read()
        if not json.loads(payload)['results']['bindings']:
            raise ValueError(f'Empty response for {name}')
        path.write_bytes(payload)
    rows = json.loads(path.read_bytes())['results']['bindings']
    return [{k: v['value'].rsplit('/', 1)[-1] if v['type'] == 'uri' else v['value']
             for k, v in row.items()} for row in rows]


def coordinates(wkt):
    match = re.fullmatch(r'Point\(([-+0-9.eE]+) ([-+0-9.eE]+)\)', wkt)
    if not match:
        raise ValueError(f'Unexpected WKT {wkt!r}')
    longitude, latitude = map(Decimal, match.groups())
    if not (3 <= latitude <= 54 and 72 <= longitude <= 136):
        raise ValueError(f'Out-of-range location {wkt!r}')
    return format(latitude, 'f'), format(longitude, 'f')


def write_tsv(filename, table):
    with (BASE / filename).open('w', encoding='utf-8', newline='') as stream:
        csv.writer(stream, delimiter='\t', lineterminator='\n').writerows(table)


def main(refresh):
    rows = read_rows('wd-main', refresh) + read_rows('wd-extra', refresh)
    places = read_rows('wd-proxies', refresh)
    proxies = {r['item']: r for r in places}
    if len(proxies) != len(places) or len(proxies) != len(PROXIES):
        raise ValueError('Review missing or conflicting substitute coordinates')
    output = {}
    notes = []
    for entry in rows:
        code = entry['code'].replace(' ', '')
        if not re.fullmatch(r'[0-9]{6}', code):
            raise ValueError(f'Unexpected division code {code!r}')
        if int(code[:2]) >= 70 or code in EXCLUDE:
            continue
        qid = entry['item']
        # The Chinese label of 渌口区 is correct. Its zh-hans label says 禄口区.
        name = entry['zh'] if code == '430212' else entry.get('zhHans') or entry['zh']
        point = entry
        if code in PROXIES:
            point_qid, place, reason = PROXIES[code]
            point = proxies[point_qid]
            if point['zh'] != place:
                raise ValueError(f'Review changed place name {point!r}')
            notes.append((code, qid, point_qid, place, reason))
        row = (code, name, *coordinates(point['location']), qid)
        if code in output:
            raise ValueError(f'Duplicate division code {code}')
        output[code] = row
    if len(output) != 3215 or len(notes) != len(PROXIES):
        raise ValueError('Review changed coverage before exporting')
    if len({row[-1] for row in output.values()}) != len(output):
        raise ValueError('Duplicate QID')
    ordered = [output[k] for k in sorted(output)]
    write_tsv('wikidata-cn.tsv', [('code', 'name', 'latitude', 'longitude', 'QID'), *ordered])
    write_tsv('wikidata-proxies.tsv', [('code', 'adminQID', 'pointQID', 'pointName', 'reason'), *sorted(notes)])
    print(f'Wrote {len(output)} unique Wikidata rows with {len(notes)} documented CC0 substitutes.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--refresh', action='store_true')
    main(parser.parse_args().refresh)
