import test from 'node:test';
import assert from 'node:assert/strict';
import { compactIndex, advisoryIndex } from '../tools/bulletin-index.mjs';

const url = 'https://weather.invalid/cma/index.xml';
const publicDirectory = 'https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml';
const guid = '31010041600000_20260715202453';
const link = 'https://alert-hub-hko.s3.amazonaws.com/cn-cma-xx/2026/07/15/12/24/2026-07-15-12-24-53-345-abcd1.xml';
const now = Date.parse('2026-07-15T12:24:53Z');
function sample(at = now) {
    const stamp = new Date(at).toUTCString();
    return `<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel>
    <pubDate>${stamp}</pubDate><item><link>${link}</link><guid isPermaLink="false">${guid}</guid>
    <pubDate>${stamp.replace('GMT', '+0000')}</pubDate><title>no title in index</title>
    <description>no report in index</description></item></channel></rss>`;
}

test('the browser directory exposes only checked IDs, times and fixed-origin document links', () => {
    const xml = sample();
    const result = compactIndex(xml, now);
    assert.equal(result.match(/<pubDate>/g).length, 2);
    assert.ok(result.includes(guid) && result.includes(link));
    assert.doesNotMatch(result, /title|description|in index/);
    for (const x of [
        xml.replace('3101', '23x4'),
        xml.replace('s3.amazonaws.com', 'unknown.invalid'),
        xml.replace('abcd1.xml', 'abcd1.xml?foo'),
        xml.replace('<channel>', '<!DOCTYPE rss><channel>'),
        xml.replace('</guid>', '</guid><guid>1</guid>'),
        xml.replace('/2026/07/', '/2026/04/'),
        xml.replace('<item>', ''),
        xml.slice(0, -70)
    ]) assert.throws(() => compactIndex(x, now));
    assert.throws(() => compactIndex(xml, now + 3601000));
    assert.throws(() => compactIndex(xml, now - 301000));
});

test('the fixed directory ignores cookies, supports local HTML and never accepts search or location', async t => {
    const source = sample(Date.now());
    const mock = t.mock.method(globalThis, 'fetch', async (dst, options) => {
        assert.equal(dst, publicDirectory);
        assert.equal(options.headers, undefined);
        assert.equal(options.redirect, 'manual');
        return new Response(source);
    });
    for (const [u, method, status] of [
        [url + '?latitude=9', 'GET', 400],
        [url, 'POST', 405],
        [url, 'OPTIONS', 204],
        [url + '/other', 'GET', 400]
    ]) assert.equal((await advisoryIndex(new Request(u, { method }))).status, status);
    assert.equal(mock.mock.callCount(), 0);
    const response = await advisoryIndex(new Request(url, { headers: { Cookie: 'private=1', Origin: 'null' } }));
    assert.equal(mock.mock.callCount(), 1);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('Access-Control-Allow-Origin'), '*');
    assert.equal(response.headers.get('Access-Control-Allow-Credentials'), null);
    assert.equal(await response.text(), compactIndex(source));
});

test('upstream errors, redirects and incomplete directories fail closed and are never cached', async t => {
    t.mock.method(console, 'error', () => {});
    const mock = t.mock.method(globalThis, 'fetch');
    for (const stub of [
        () => new Response('', { status: 503 }),
        () => new Response('', { status: 302, headers: { Location: link } }),
        () => new Response('invalid'),
        () => new Response(sample(), { headers: { 'Content-Length': '9999999' } })
    ]) {
        mock.mock.mockImplementation(stub);
        const response = await advisoryIndex(new Request(url));
        assert.equal(response.status, 502);
        assert.equal(response.headers.get('Cache-Control'), 'no-store');
        assert.equal(await response.text(), '');
    }
});
