# Wikidata city search snapshot

All names, codes, entity IDs and coordinates in `wikidata-cn.tsv` are derived from [Wikidata structured data](https://www.wikidata.org/wiki/Wikidata:Licensing), released under [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). Snapshot retrieved on 2026-12-14. The index can be bundled, hosted or searched offline. No account or search API is needed on client devices.

The 3,215 distinct records contain 31 provincial-level entries, 333 prefecture-level entries and 2,851 county-level entries from this code list. The results match the six-digit administrative codes and simplified Chinese names checked against cn-division 2026.0.1. The four direct-administered cities use provincial codes. Ordinary provincial centres should be omitted from the list of local weather observations. Development zones and township-level records are excluded.

- [P13971](https://www.wikidata.org/wiki/Property:P13971) identifies 3,211 civil affairs division codes. Four forestry districts in Daxing’anling use [P442](https://www.wikidata.org/wiki/Property:P442) statistics codes 232761–232764.
- Names are Wikidata zh-Hans labels with zh fallback. 渌口区 uses the correct zh label. Two former Chongqing districts and one non-geographic entity are excluded.
- [P625](https://www.wikidata.org/wiki/Property:P625) points are approximate WGS84 latitude and longitude for local forecasts. The main QID identifies the administrative entity. The 37 exceptions in `wikidata-proxies.tsv` use a town, subdistrict or other local centre with its own point QID. The Xisha District and Sansha City coordinates coincide.
- Raw points are crowd-sourced. They can be administrative centroids or populated areas, may change over time and are unsuitable for navigation or boundary decisions. Code coverage and outlier screening do not establish survey-grade accuracy.

Copy `export_wikidata.py` to an empty directory and run `python3 export_wikidata.py --refresh` to download public data from the [Wikidata Query Service](https://query.wikidata.org/). Run without arguments to rebuild offline using the saved JSON snapshots. Review upstream changes before replacing a release snapshot.

For this snapshot, the SHA-256 hashes are
```text
ac542e0853416ee9e436c03415058e89b8cca91caa8089d611d13ac050e2b872  wikidata-cn.tsv
f096a9528d74621c7b10fe55f6ecd91f92cb2dc94441c0475f47cdcb682e84b3  wikidata-proxies.tsv
```

## Lianyungang streets, towns and townships

The additional 84 records in `wikidata-lyg.tsv` cover 27 subdistricts, 53 towns and four townships. Query [Wikidata](https://query.wikidata.org/) with [export.sparql](export.sparql). Match each current nine-digit P13971 code starting with 3207 to the P131 parent corresponding to its six-digit prefix. The query requires a single referenced best-rank Earth coordinate with positive WDQS-reported precision at most 0.001°. Some source statements omit precision, in which case the query service supplies a default. The filter screens out coarse records and does not guarantee positional accuracy. WKT uses longitude before latitude.

The [government name checks](name-checks.tsv) establish usage of the names and parent regions, independent of the point coordinates. The table covers 11 localities in 连云区, 18 in 海州区, 15 in 赣榆区, 18 in 东海县, 12 in 灌云县 and 10 in 灌南县. 海州湾街道, 宁海街道 and 石榴街道 lacked a reliable single coordinate. The directory also lacks stand-alone points for 南岗镇 in 灌云县 and 李集镇 in 灌南县. The web and Android search panels explicitly offer the parent district or county for these names. They do not relabel a county forecast as a street forecast.

## Shared application assets

The application uses 3,188 city and county points and 84 street and town points. The 27 other provincial records supply parent labels only. Every row has an administrative code, province, city, optional locality, latitude, longitude and local pinyin. Use the first six digits of a street code to resolve its parent. Most pinyin comes from pypinyin 0.55.0 with local pronunciation corrections. The character pairs in `variants.txt` support traditional forms of place names, based on Wikidata language labels with common variant spellings.

Run from the repository root with Python 3.10 or later.

```sh
python3 Scripts/Places/generate.py --check
```

Rebuild using the checked-in snapshots and a local environment with `pypinyin==0.55.0`.

```sh
python3 Scripts/Places/generate.py
python3 Scripts/Places/generate.py --check
node --test Web/test/china-places.test.js
```

The deployed application does not require Python, the Wikidata service, a search API key or a running build server.
