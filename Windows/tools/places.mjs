// Build a UTF-8 RCDATA resource from the same CC0 place catalog as the web app.
import { writeFile } from 'node:fs/promises';
import { aliases, places, shortNames } from '../../Web/src/china-data.js';
import { presets } from '../../Web/src/preferences.js';

const rows = places.trimEnd().split('\n').map(line => line.split('\t'));
const tidy = s => s.toLowerCase().replace(/[-'\s]/g, '');
const trim = s => s.replace(/(特别行政区|壮族自治区|回族自治区|维吾尔自治区|自治区|省|市)$/u,'');
const roman = new Map(rows.filter(row=>!row[3]).map(row=>[row[2],row[6]]));
const out = [];
const join = a => '|' + [...new Set(a.filter(Boolean).map(tidy))].join('|') + '|';
for (const p of presets) {
    out.push([p.id, p.name, p.country, p.latitude, p.longitude, p.name, p.id, p.name, join([p.name]), 'preset']);
}
for (const [code, province, city, part, lat, lon, pinyin] of rows) {
    const raw = part || city;
    const name = part || trim(city);
    const short = shortNames[code] || name.replace(/(区|县|市|镇|街道)$/u, '');
    const area = [...new Set([province, city].filter(v=>v && v!==raw))].join(' · ') || '中国';
    const context = [province + city + part, trim(province) + trim(city) + part,
        trim(city) + part, trim(province) + name, (roman.get(city) || '') + (part ? pinyin : '')];
    out.push(['cn-' + code, name, area, lat, lon, short, tidy(pinyin), join(context),
        join([raw, ...(aliases[code] || [])]), part ? 'district' : 'city']);
}
if (out.some(row=>row.some(v=>/[\t\n\r]/.test(v)))) throw new Error('invalid directory row');
await writeFile(process.argv[2], out.map(row=>row.join('\t')).join('\n') + '\n');
console.log(`Built directory with ${rows.length} entries and ${presets.length} shortcuts`);
