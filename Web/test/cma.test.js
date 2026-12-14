import test from 'node:test';
import assert from 'node:assert/strict';
import { fetchChina, supportsChina } from '../src/cma.js';

const indexURL = 'https://rayn-weather.majesticshortbread16.chatgpt.site/cma/index.xml';
const androidURL = 'https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml';
const hub = 'https://alert-hub-hko.s3.amazonaws.com/cn-cma-xx/';
const now = Date.parse('2026-12-14T07:15:00Z') / 1000;
const iso = (s) => new Date(s * 1000).toISOString();
const gmt = (s) => new Date(s * 1000).toUTCString();
const city = { id: 'hangzhou', name: '杭州', countryCode: 'CN', latitude: 30.27, longitude: 120.15 };
const district = { id: 'cn-330111' };
const street = { id: 'cn-330111001' };

test.beforeEach((t) => {
    t.mock.method(Date, 'now', () => now * 1000);
});

function row(n, code = '330111', changes = {}) {
    return {
        id: code + '41600000_' + (20261214000000 + n),
        url: hub + '2026/12/14/07/10/2026-12-14-07-10-00-000-' + n.toString(16).padStart(5, '0') + '.xml',
        sent: now - 360 + n,
        code: code + '000000',
        ...changes
    };
}

function feed(rows, time = now) {
    const item = (r) => '<item><title>Not a source of official Chinese text</title>' +
        '<guid isPermaLink="false">' + r.id + '</guid><link>' + r.url + '</link>' +
        '<pubDate>' + gmt(r.sent).replace(' GMT', ' +0000') + '</pubDate></item>';
    return '<?xml version="1.0" encoding="UTF-8" ?>\n<rss version="2.0"><channel>' +
        '<pubDate>' + gmt(time) + '</pubDate><lastBuildDate>Wed, 4 Jan 2017 11:31:34 GMT</lastBuildDate>' +
        rows.map(item).join('') + '</channel></rss>';
}

function area(code, label = '富阳区') {
    return '<area><areaDesc>' + label + '</areaDesc><geocode><valueName>CPEAS Geographic Code</valueName>' +
        '<value>' + code + '</value></geocode></area>';
}

function cap(r) {
    const refs = (r.refs || []).map((other) =>
        'District_Observatory,_Hangzhou_City,' + other.id + ',' + iso(r.sent));
    const en = '<info><language>en-US</language><headline>Ignore me</headline>' + area('330100000000') + '</info>';
    return '<?xml version="1.0" encoding="UTF-8" standalone="no"?>' +
        '<alert xmlns="urn:oasis:names:tc:emergency:cap:1.2">' +
        '<identifier>' + r.id + '</identifier><sender>District_Observatory,_Hangzhou_City</sender>' +
        '<sent>' + (r.issued || iso(r.sent)) + '</sent><status>' + (r.status || 'Actual') + '</status>' +
        '<scope>' + (r.scope || 'Public') + '</scope><msgType>' + (r.type || 'Alert') + '</msgType>' +
        '<references>' + refs.join(' ') + '</references>' + en +
        '<info><language>zh-CN</language><category>Met</category><severity>' + (r.severity || 'Minor') + '</severity>' +
        (r.senderName ? '<senderName>' + r.senderName + '</senderName>' : '') +
        '<effective>' + (r.effective || iso(r.sent)) + '</effective>' +
        (r.expires ? '<expires>' + r.expires + '</expires>' : '') +
        '<headline>' + (r.title || '气象台发布大风预警') + '</headline>' +
        '<description><![CDATA[阵风 7 级，<注意>出行。\n沿岸风大。]]></description>' +
        '<instruction>请注意 &amp; &#x9632;&#33539;。</instruction>' + (r.areas ?? area(r.code)) + '</info></alert>';
}

function serve(rows, xml = feed(rows)) {
    const calls = [];
    const fetcher = async (url, options) => {
        calls.push({ url, options });
        if (url === indexURL || url === androidURL) return new Response(xml);
        const record = rows.find((r) => r.url === url);
        assert.ok(record, 'no requests outside the fixture');
        return record.response ? record.response() : new Response(record.xml || cap(record));
    };
    return { fetcher, calls };
}

test('only explicit mainland administrative codes and supported presets can start a lookup', async () => {
    for (const id of ['beijing', 'shanghai', 'shenzhen', 'hangzhou', 'cn-440305', street.id])
        assert.equal(supportsChina({ id }), true);
    for (const place of [
        null, { id: 'device' }, { id: 'hongkong' }, { id: 'cn-810000' }, { id: 'cn-000000' },
        { id: 'cn-33011' }, { id: 'cn-33011101' }, { id: 'cn-330111?x' }, { id: 330111 },
        { id: 'constructor' }, { ...city, countryCode: 'US' }, { countryCode: 'CN', name: city.name }
    ]) {
        assert.equal(supportsChina(place), false);
        assert.equal(await fetchChina(place, { fetcher: assert.fail }), null);
    }
});

test('fixed network targets and exact Chinese CAP text, timezone, publication lag and null expiry', async () => {
    const warning = row(1, '330111', {
        issued: '2026-12-14T15:04:00+08:00', effective: '2026-12-14T15:03:00+08:00', severity: 'Severe'
    });
    const source = serve([warning]);
    const result = await fetchChina(city, source);
    assert.deepEqual(result, {
        checkedAt: now, recent: true, partial: false,
        alerts: [{
            id: warning.id, area: '富阳区', rank: 3, title: '气象台发布大风预警',
            detail: '阵风 7 级，<注意>出行。\n沿岸风大。', instruction: '请注意 & 防范。',
            publishedAt: now - 660, startDate: now - 720, endDate: null
        }]
    });
    assert.deepEqual(source.calls.map((c) => c.url), [indexURL, warning.url]);
    for (const { options } of source.calls) {
        assert.equal(options.credentials, 'omit');
        assert.equal(options.redirect, 'error');
        assert.equal(options.referrerPolicy, 'no-referrer');
        assert.equal(options.cache, 'no-store');
        assert.equal(options.mode, 'cors');
        assert.equal(options.body, undefined);
        assert.ok(options.signal instanceof AbortSignal);
    }
});

test('district and street coverage is verified against Chinese geocodes, not an English area or sender alone', async () => {
    const rows = [
        row(1, '330111', { code: '330111001000', severity: 'Extreme' }),
        row(2, '330111', { code: '330111002000' }),
        row(3, '330111', { code: '330112000000' }),
        row(4, '330100', { areas: area('330100000000', '杭州市'), severity: 'Moderate' }),
        row(5, '330000', { areas: area('330000000000', '浙江省') }),
        row(6, '330112'), row(7, '330200'), row(8, '320100')
    ];
    const source = serve(rows);
    const query = async (place) => (await fetchChina(place, source)).alerts.map((item) => item.id);
    const ids = (...numbers) => numbers.map((n) => rows[n - 1].id);
    assert.deepEqual(await query(street), ids(1, 4, 5));
    assert.deepEqual(await query(district), ids(1, 4, 5, 2));
    assert.equal(source.calls.length, 6, 'one index, five candidate details, no other districts');
    assert.deepEqual(await query(city), ids(1, 4, 6, 5, 3, 2));
    assert.equal(source.calls.length, 7, 'the city includes its other districts but no other prefecture');
    const direct = row(9, '310199', { areas: area('310199000000', '中心城区') });
    const result = await fetchChina({ id: 'shanghai' }, serve([direct]));
    assert.equal(result.alerts[0].area, '中心城区');
});

test('updates, cancellation chains and sender commas replace old editions regardless of feed order', async () => {
    const old = row(1);
    const next = row(2, '330111', { type: 'Update', refs: [old], severity: 'Extreme' });
    const end = row(3, '330111', {
        type: 'Cancel', refs: [next], title: '解除大风预警', expires: iso(now - 45)
    });
    const update = await fetchChina(city, serve([next, old]));
    assert.deepEqual(update.alerts.map((a) => a.id), [next.id]);
    const result = await fetchChina(city, serve([old, end, next]));
    assert.equal(result.partial, false);
    assert.deepEqual(result.alerts.map((a) => [a.id, a.cancelled, a.rank]), [[end.id, true, 0]]);
    const changedArea = { ...next, code: '330112000000' };
    assert.deepEqual((await fetchChina(district, serve([old, changedArea]))).alerts, []);
    const control = { ...end, xml: cap(end).replace(/<info>[\s\S]*<\/info>/, '') };
    const withdrawn = await fetchChina(city, serve([old, next, control]));
    assert.equal(withdrawn.partial, true);
    assert.deepEqual(withdrawn.alerts, []);
});

test('expired and future warnings, non-public status, outdated items and duplicate ids do not appear', async () => {
    const valid = row(1, '330111', { expires: iso(now + 1200) });
    const source = serve([
        valid, valid, row(2, '330111', { status: 'Test' }), row(3, '330111', { scope: 'Private' }),
        row(4, '330111', { sent: now - 86401 }), row(5, '330111', { expires: iso(now) }),
        row(6, '330111', { effective: iso(now + 1200) })
    ]);
    const result = await fetchChina(city, source);
    assert.deepEqual(result.alerts.map((a) => [a.id, a.endDate]), [[valid.id, now + 1200]]);
    assert.equal(source.calls.length, 6);
});

test('invalid geocodes, CAP times, fields and namespaces cannot silently produce an empty result', async () => {
    const r = row(1);
    for (const xml of [
        cap({ ...r, code: '330111' }), cap({ ...r, areas: '' }), cap({ ...r, type: 'Invalid' }),
        cap({ ...r, status: 'Unrecognized' }), cap({ ...r, effective: '2026-02-30T10:00:00Z' }),
        cap({ ...r, expires: iso(now - 720) }), cap({ ...r, effective: '2026-12-14T08:00:00' }),
        cap({ ...r, issued: iso(now - 86401) }), cap({ ...r, issued: iso(now + 300) }),
        cap(r).replace(r.id, row(2).id), cap(r).replace('cap:1.2', 'cap:1.0'),
        cap(r).replace('zh-CN', 'en-US'), cap(r).replace('CPEAS Geographic Code</valueName><value>330111', 'Other</valueName><value>330111'),
        cap(r).replace('</info></alert>', '<headline>错误</headline></info></alert>'),
        cap(r).replace('气象台发布大风预警', '&undefined;'), cap(r).replace('</alert>', '')
    ]) await assert.rejects(fetchChina(city, serve([{ ...r, xml }])), /未能核实/);
});

test('only canonical CMA archive URLs can be requested, and malformed or stale national data fails closed', async () => {
    const valid = row(1);
    const body = feed([valid]);
    for (const url of [
        valid.url.replace('https:', 'http:'), valid.url.replace('hko.', 'hko.fake.'),
        valid.url.replace('amazonaws.com', 'amazonaws.com@other.test'),
        valid.url.replace('/2026/', '/2025/'), valid.url.replace('2026/12', '2026/%2f12'),
        valid.url + '?city=x', valid.url + '#fragment', valid.url.replace('00001.xml', '../00001.xml')
    ]) {
        const source = serve([{ ...valid, url }]);
        await assert.rejects(fetchChina(city, source));
        assert.equal(source.calls.length, 1);
    }
    for (const xml of [
        '', '<html>error</html>', feed([]), feed([valid], now + 900), feed([valid], now - 7200),
        feed([row(1, '330111', { sent: now - 86401 })]), body.replace(valid.id, 'bad'),
        body.replace('</channel>', '</x>'), body.replace('</channel>', '<pubDate>invalid</pubDate></channel>'),
        body.replace('<rss', '<!DOCTYPE rss [<!ENTITY e SYSTEM "file:///tmp/secret">]><rss'),
        body.replace('<title>', '<title>&#0;'), body.replace('version="2.0"', 'version="2.0" version="2.0"'),
        body.replace('<item>', '<item>' + '<tag>'.repeat(30))
    ]) await assert.rejects(fetchChina(city, serve([valid], xml)));
});

test('at most eight detail requests favor the chosen area, with omissions clearly marked', async () => {
    const rows = Array.from({ length: 10 }, (_, i) => row(i + 11, '330100'));
    const exact = row(1);
    const source = serve([...rows, exact]);
    const result = await fetchChina(district, source);
    assert.equal(result.partial, true);
    assert.equal(result.alerts.length, 8);
    assert.deepEqual(source.calls.map(({ url }) => url), [
        indexURL, exact.url, ...rows.slice(-7).reverse().map((r) => r.url)
    ]);
    const national = Array.from({ length: 1000 }, (_, i) => row(i + 1, '110000', { sent: now - 60 - i }));
    const truncated = await fetchChina(district, serve(national));
    assert.equal(truncated.partial, true);
    assert.deepEqual(truncated.alerts, []);
    national[0].sent = now - 86400;
    assert.equal((await fetchChina(district, serve(national))).partial, false);
});

test('one broken CAP marks partial results, all failed details reject, and failures can retry', async () => {
    const a = row(1), b = row(2);
    const unavailable = () => new Response(null, { status: 503 });
    b.response = unavailable;
    const source = serve([a, b]);
    const partial = await fetchChina(city, source);
    assert.equal(partial.partial, true);
    assert.deepEqual(partial.alerts.map((item) => item.id), [a.id]);
    await assert.rejects(fetchChina(city, serve([b])));
    delete b.response;
    const full = await fetchChina(city, source);
    assert.equal(full.partial, false);
    assert.equal(full.alerts.length, 2);
    assert.equal(source.calls.filter(({ url }) => url === a.url).length, 1);
    assert.equal(source.calls.filter(({ url }) => url === b.url).length, 2);
});

test('reject redirects, HTTP errors, oversized decoded streams, invalid UTF-8 and declared oversize bodies', async () => {
    for (const fetcher of [
        async () => new Response(null, { status: 503 }),
        async () => new Response(null, { status: 204 }),
        async () => Object.defineProperty(new Response(feed([row(1)])), 'redirected', { value: true }),
        async () => Object.defineProperty(new Response(feed([row(1)])), 'url', { value: 'https://other.test/' }),
        async () => new Response(feed([row(1)]), { headers: { 'content-length': 2097153 } }),
        async () => new Response(feed([row(1)]) + ' '.repeat(2097152)),
        async () => new Response(new Uint8Array([0xff, 0xfe]))
    ]) await assert.rejects(fetchChina(city, { fetcher }));
    const r = row(1);
    r.response = () => new Response(cap(r) + ' '.repeat(256 * 1024));
    await assert.rejects(fetchChina(city, serve([r])), /未能核实/);
});

test('use the original index clock for ten minutes across cities, with explicit refresh and expiry', async (t) => {
    let clock = now;
    t.mock.method(Date, 'now', () => clock * 1000);
    const source = serve([row(1, '330111', { expires: iso(now + 500) })]);
    const query = (place, force) => fetchChina(place, { fetcher: source.fetcher, force });
    assert.equal((await query(city)).alerts.length, 1);
    clock += 599;
    const cached = await query(district);
    assert.equal(cached.checkedAt, now);
    assert.deepEqual(cached.alerts, []);
    assert.equal(source.calls.length, 2);
    clock++;
    assert.equal((await query(city)).checkedAt, now + 600);
    assert.equal(source.calls.length, 4);
    clock++;
    assert.equal((await query(city, true)).checkedAt, now + 601);
    assert.equal(source.calls.length, 6);
});

test('parallel cities share one index while each caller can cancel independently', async () => {
    let resolve;
    const delayed = new Promise((done) => { resolve = done; });
    const source = serve([row(1)]);
    const fetcher = async (url, options) => {
        const out = source.fetcher(url, options);
        if (url === indexURL) await delayed;
        return out;
    };
    const controller = new AbortController();
    const first = fetchChina(city, { fetcher, signal: controller.signal });
    const second = fetchChina(district, { fetcher });
    controller.abort();
    await assert.rejects(first, { name: 'AbortError' });
    assert.equal(source.calls.length, 1);
    assert.equal(source.calls[0].options.signal.aborted, false);
    resolve();
    assert.equal((await second).alerts.length, 1);
});

test('cancellation and a shared deadline also stop a stalled response body', async () => {
    const controller = new AbortController();
    controller.abort();
    await assert.rejects(fetchChina(city, { signal: controller.signal, fetcher: assert.fail }), { name: 'AbortError' });
    const never = () => new Promise(() => {});
    await assert.rejects(fetchChina(city, { fetcher: never, timeoutMs: 10 }), { name: 'TimeoutError' });
    let cancelled = false;
    const r = row(1, '330111', {
        response: () => new Response(new ReadableStream({
            pull: never,
            cancel() { cancelled = true; }
        }))
    });
    await assert.rejects(fetchChina(city, { fetcher: serve([r]).fetcher, timeoutMs: 20 }), { name: 'TimeoutError' });
    assert.equal(cancelled, true);
});

test('the Android app uses only its fixed native RSS channel and never retries on a web relay', async (t) => {
    const old = Object.getOwnPropertyDescriptor(globalThis, 'location');
    Object.defineProperty(globalThis, 'location', {
        value: new URL('https://appassets.androidplatform.net/index.html'), configurable: true
    });
    t.after(() => {
        if (old) Object.defineProperty(globalThis, 'location', old);
        else delete globalThis.location;
    });
    const source = serve([row(1)]);
    assert.equal((await fetchChina(city, source)).alerts.length, 1);
    assert.equal(source.calls[0].url, androidURL);
    const requests = [];
    await assert.rejects(fetchChina(city, {
        fetcher: async (url) => {
            requests.push(url);
            throw new Error('offline');
        }
    }), /offline/);
    assert.deepEqual(requests, [androidURL]);
});

test('CMA offices come from explicit organisation names, never the operator or a signing identifier', async () => {
    for (const [title, senderName, expected] of [
        ['杭州市富阳区气象台发布大风预警', '气象预警签发员', '杭州市富阳区气象台'],
        ['富阳区气象台解除大风预警', '示例_签发', '富阳区气象台'],
        ['【中央气象台发布】测试', 'SIGNATURE', '中央气象台'],
        ['大风预警', '杭州市气象台', '杭州市气象台'],
        ['测试通报', '区气象台采集员', undefined],
        ['示例', '签发人姓名', undefined],
        ['示例', 'SIGNATURE_CODE', undefined]
    ]) {
        const warning = row(1, '330111', { title, senderName });
        const [notice] = (await fetchChina(city, serve([warning]))).alerts;
        assert.equal(notice.issuer, expected);
        assert.equal(notice.title, title);
        assert.ok(!JSON.stringify(notice).includes('SIGNATURE'));
    }
});
