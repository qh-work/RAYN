// CMA uses administrative codes. A place name or GPS point is insufficient
// to identify the issuing authority and the warning's actual coverage.
const presets = new Map([
    ['shanghai', '310000'], ['beijing', '110000'], ['shenzhen', '440300'], ['hangzhou', '330100']
]);

function placeCode(place) {
    if (typeof place?.id !== 'string' || (place.countryCode && place.countryCode !== 'CN')) return null;
    const code = presets.get(place.id) ?? /^cn-(\d{6}(?:\d{3})?)$/.exec(place.id)?.[1];
    return code && /^(?:1[1-5]|2[1-3]|3[1-7]|4[1-6]|5[0-4]|6[1-5])/.test(code) ? code : null;
}

export function supportsChina(place) {
    return placeCode(place) !== null;
}

const rss = 'https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml';
const webIndex = 'https://rayn-weather.majesticshortbread16.chatgpt.site/cma/index.xml';
const hub = 'https://alert-hub-hko.s3.amazonaws.com/cn-cma-xx/';
const capNamespace = 'urn:oasis:names:tc:emergency:cap:1.2';
const idPattern = /^\d{14}_\d{14}$/;
const ranks = ['Unknown', 'Minor', 'Moderate', 'Severe', 'Extreme'];
const day = 86400;
const lifetime = 600;
const maxItems = 8;
const feeds = new WeakMap();

function check(ok) {
    if (!ok) throw new Error('中国气象局预警数据不完整或无效');
}

// A narrow XML reader for the two public feeds, shared with the offline
// tests. No DTD, entity definitions, external resources, or HTML conversion.
// Only the five predefined XML escapes and valid character references exist.
const escapes = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" };
function unescapeXML(text) {
    return text.replace(/&(?:(amp|lt|gt|quot|apos)|#(x[\da-fA-F]{1,6}|\d{1,7}));|&/g, (_, name, scalar) => {
        if (name) return escapes[name];
        check(scalar);
        const n = Number(scalar[0] === 'x' ? '0' + scalar : scalar);
        check(n === 9 || n === 10 || n === 13 ||
            (n >= 32 && n <= 0xd7ff) || (n >= 0xe000 && n <= 0xfffd) || (n >= 0x10000 && n <= 0x10ffff));
        return String.fromCodePoint(n);
    });
}

function parseXML(text, root) {
    check(!/<!DOCTYPE|<!ENTITY|[\x00-\x08\x0b\x0c\x0e-\x1f\ufffe\uffff]/i.test(text));
    const token = /<([\w:.-]{1,64})([^<>]{0,4096})>|<\/([\w:.-]{1,64})\s*>|<!\[CDATA\[([\s\S]*?)\]\]>|<!--([\s\S]*?)-->|([^<]+)/y;
    const attribute = /\s+([\w:.-]{1,64})\s*=\s*(?:"([^"]*)"|'([^']*)')/y;
    const stack = [{ name: '', children: [], text: '' }];
    const header = /^<\?xml\s+version=["']1\.0["'](?:\s+encoding=["']utf-8["'])?(?:\s+standalone=["'](?:yes|no)["'])?\s*\?>/i;
    token.lastIndex = header.exec(text)?.[0].length || 0;
    let count = 0;
    while (token.lastIndex < text.length) {
        const m = token.exec(text);
        check(m && ++count <= 90000);
        const parent = stack[stack.length - 1];
        if (m[1]) {
            check(stack.length <= 18 && /^[a-z_]/i.test(m[1]));
            const empty = m[2].endsWith('/');
            const attrs = empty ? m[2].slice(0, -1).trimEnd() : m[2].trimEnd();
            attribute.lastIndex = 0;
            const seen = new Set();
            let namespace;
            while (attribute.lastIndex < attrs.length) {
                const attr = attribute.exec(attrs);
                check(attr && !seen.has(attr[1]));
                seen.add(attr[1]);
                const value = unescapeXML(attr[2] ?? attr[3]);
                if (attr[1] === 'xmlns') namespace = value;
            }
            if (stack.length === 1 || namespace !== undefined)
                check(root === 'alert' ? namespace === capNamespace : !namespace);
            const node = { name: m[1], children: [], text: '' };
            parent.children.push(node);
            if (!empty) stack.push(node);
        } else if (m[3]) {
            check(stack.length > 1 && parent.name === m[3]);
            stack.pop();
        } else if (m[5] !== undefined) {
            check(!m[5].includes('--'));
        } else {
            check(!m[6]?.includes(']]>'));
            parent.text += m[4] ?? unescapeXML(m[6]);
        }
    }
    const doc = stack[0];
    check(stack.length === 1 && !doc.text.trim() && doc.children.length === 1 && doc.children[0].name === root);
    return doc.children[0];
}

function children(node, name) {
    check(!node.text.trim());
    return node.children.filter((field) => field.name === name);
}

function field(node, name, optional = false) {
    const fields = children(node, name);
    if (optional && !fields.length) return '';
    check(fields.length === 1 && !fields[0].children.length);
    const value = fields[0].text.trim();
    check(optional || value);
    return value;
}

function capTime(value) {
    const parts = /^(\d{4})-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:0\d|1[0-3]):[0-5]\d|[+-]14:00)$/.exec(value);
    check(parts && +parts[3] <= new Date(Date.UTC(+parts[1], +parts[2], 0)).getUTCDate());
    const time = Date.parse(value) / 1000;
    check(Number.isFinite(time));
    return time;
}

function rssTime(value) {
    // This feed uses both GMT and +0000. Round-trip to reject date rollover.
    const canonical = value.replace(/ \+0000$/, ' GMT').replace(/, (\d) /, ', 0$1 ');
    const instant = new Date(canonical);
    check(Number.isFinite(instant.getTime()) && instant.toUTCString() === canonical);
    return instant.getTime() / 1000;
}

function trustedURL(url) {
    check(url.startsWith(hub));
    const path = url.slice(hub.length);
    const match = /^(\d{4})\/(\d\d)\/(\d\d)\/(\d\d)\/(\d\d)\/\1-\2-\3-\4-\5-([0-5]\d)-\d{3}-[a-f0-9]{5}\.xml$/.exec(path);
    check(match);
    capTime(match.slice(1, 4).join('-') + 'T' + match.slice(4).join(':') + 'Z');
    return url;
}

function readFeed(text, checkedAt) {
    const channels = children(parseXML(text, 'rss'), 'channel');
    check(channels.length === 1);
    const channel = channels[0];
    // The feed's lastBuildDate is a fixed 2017 value. Use pubDate instead.
    const published = rssTime(field(channel, 'pubDate'));
    check(published >= checkedAt - 3600 && published <= checkedAt + 300);
    const entries = children(channel, 'item');
    check(entries.length && entries.length <= 2000);
    const unique = new Map();
    for (const entry of entries) {
        const id = field(entry, 'guid');
        const sent = rssTime(field(entry, 'pubDate'));
        check(idPattern.test(id) && sent <= published + 300);
        const url = trustedURL(field(entry, 'link'));
        check(!unique.has(id) || unique.get(id).url === url);
        unique.set(id, { id, sent, url });
    }
    const rows = [...unique.values()].sort((a, b) => b.sent - a.sent);
    check(rows[0].sent >= checkedAt - day);
    return { checkedAt, published, rows, details: new Map(), full: entries.length >= 1000 };
}

// A district includes notices from its city and province, never a sibling
// district. A city view may include its own districts with explicit labels.
function priority(place, agency) {
    const county = place.slice(0, 6), province = county.slice(0, 2);
    if (agency === county) return 0;
    if (agency === county.slice(0, 4) + '00') return 1;
    if (agency === province + '0000') return 2;
    if (!county.endsWith('00')) return -1;
    if (county.endsWith('0000')) return /^(11|12|31|50)$/.test(province) && agency.startsWith(province) ? 3 : -1;
    return agency.startsWith(county.slice(0, 4)) ? 3 : -1;
}

function covers(place, code) {
    const agency = code.slice(0, 6);
    if (priority(place, agency) < 0) return false;
    if (place.length === 9 && place.startsWith(agency)) {
        return code.endsWith('000000') || code.startsWith(place);
    }
    return true;
}

function references(root, current) {
    const text = field(root, 'references', true);
    // Agency names can contain commas and the reference date sometimes
    // repeats the cancellation's sent time. Only the identifier is stable.
    const ids = [...text.matchAll(/,(\d{14}_\d{14}),/g)].map((match) => match[1]);
    check(!ids.includes(current));
    return ids;
}

// CMA senderName can identify an individual operator or a signing account.
// Keep only an explicit Chinese organisation, never infer one from the area.
function issuingOffice(zh, title, detail) {
    const office = /^[【〔（\[]?([\u3400-\u9fff·]{1,45}?(?:气象台|气象局|气象站|气象中心|气象预警中心|气象服务中心|气象灾害预警中心|预警信息发布中心))/u;
    for (const text of [title, detail]) {
        const match = office.exec(text);
        if (!match) continue;
        const follows = text.slice(match[0].length).trimStart();
        if (/^(?:发布|解除|继续|更新|变更|调整|升级|降级|维持|终止|取消|于|[0-9])/.test(follows)) return match[1];
    }
    const sender = field(zh, 'senderName', true);
    const match = office.exec(sender);
    return match && match[1] === sender ? sender : '';
}

function readNotice(text, row) {
    const root = parseXML(text, 'alert');
    check(field(root, 'identifier') === row.id);
    const status = field(root, 'status'), scope = field(root, 'scope');
    if (['Test', 'Draft', 'System', 'Exercise'].includes(status) || ['Private', 'Restricted'].includes(scope))
        return null;
    check(status === 'Actual' && scope === 'Public');
    const type = field(root, 'msgType');
    check(['Alert', 'Update', 'Cancel'].includes(type));
    const sent = capTime(field(root, 'sent'));
    // Publication, issue, and the opaque ID suffix can use different clocks.
    const cancelled = type === 'Cancel';
    const removed = type === 'Alert' ? [] : references(root, row.id);
    const info = children(root, 'info').filter((entry) => field(entry, 'language', true) === 'zh-CN');
    // A valid CAP cancellation need not include an info block. It can
    // withdraw a previous edition but cannot supply text for a local card.
    if (!info.length && removed.length) return { sent, removed, partial: true };
    check(info.length === 1);
    const zh = info[0];
    const areas = [];
    for (const area of children(zh, 'area')) {
        const label = field(area, 'areaDesc');
        for (const tag of children(area, 'geocode')) {
            if (field(tag, 'valueName') !== 'CPEAS Geographic Code') continue;
            const code = field(tag, 'value');
            check(/^\d{12}$/.test(code));
            areas.push({ code, label });
        }
    }
    check(areas.length);
    const startDate = capTime(field(zh, 'effective', true) || field(root, 'sent'));
    const expiry = field(zh, 'expires', true);
    const endDate = expiry ? capTime(expiry) : null;
    check(endDate === null || startDate < endDate);
    const rank = cancelled ? 0 : Math.max(0, ranks.indexOf(field(zh, 'severity', true)));
    const notice = {
        id: row.id, title: field(zh, 'headline'), detail: field(zh, 'description'),
        instruction: field(zh, 'instruction', true), publishedAt: sent, startDate, endDate, rank
    };
    const issuer = issuingOffice(zh, notice.title, notice.detail);
    if (issuer) notice.issuer = issuer;
    if (cancelled) notice.cancelled = true;
    return { notice, areas, sent, removed, partial: type !== 'Alert' && !removed.length };
}

const abortError = () => new DOMException('已取消请求', 'AbortError');
async function download(url, limit, fetcher, signal) {
    if (signal.aborted) throw abortError();
    const response = await fetcher(url, {
        mode: 'cors', credentials: 'omit', cache: 'no-store', referrerPolicy: 'no-referrer', redirect: 'error', signal
    });
    if (signal.aborted) throw abortError();
    if (!response?.ok || response.status !== 200) throw new Error('预警服务 HTTP ' + response?.status);
    check(!response.redirected && (!response.url || response.url === url));
    const length = response.headers.get('content-length');
    if (length !== null) check(/^\d+$/.test(length) && Number(length) <= limit);
    const decoder = new TextDecoder('utf-8', { fatal: true });
    const reader = response.body?.getReader?.();
    if (!reader) {
        check(length && response.arrayBuffer);
        const data = await response.arrayBuffer();
        check(data.byteLength <= limit);
        return decoder.decode(data);
    }
    // Bound decoded bytes too. Content-Length can be absent or compressed.
    const cancel = () => reader.cancel().catch(() => {});
    signal.addEventListener('abort', cancel, { once: true });
    try {
        let text = '', size = 0;
        for (;;) {
            const { done, value } = await reader.read();
            if (signal.aborted) throw abortError();
            if (done) return text + decoder.decode();
            size += value.byteLength;
            check(size <= limit);
            text += decoder.decode(value, { stream: true });
        }
    } catch (error) {
        cancel();
        throw error;
    } finally {
        signal.removeEventListener('abort', cancel);
        reader.releaseLock();
    }
}

// The same national index serves every city. Cache the original check time,
// never the user's selection. Different transports cannot reuse each other's data.
async function getFeed(fetcher, signal, force) {
    const url = globalThis.location?.origin === 'https://appassets.androidplatform.net' ? rss : webIndex;
    let state = feeds.get(fetcher);
    if (!state || state.url !== url || force) {
        state = { url };
        feeds.set(fetcher, state);
    }
    const prior = state.feed;
    const now = Math.floor(Date.now() / 1000);
    if (prior && now >= prior.checkedAt && now - prior.checkedAt < lifetime &&
        now - prior.published <= 3600) return prior;

    // Concurrent lookups share one national download. Cancelling one lookup
    // leaves it available to the others. The last cancellation aborts I/O.
    if (!state.pending || state.pending.controller.signal.aborted) {
        const job = { controller: new AbortController(), readers: 0 };
        state.pending = job;
        job.promise = download(url, 2 * 1024 * 1024, fetcher, job.controller.signal)
            .then((text) => {
                if (job.controller.signal.aborted) throw abortError();
                state.feed = readFeed(text, Math.floor(Date.now() / 1000));
                return state.feed;
            })
            .finally(() => {
                if (state.pending === job) state.pending = null;
            });
    }
    const job = state.pending;
    job.readers++;
    const release = () => {
        if (!--job.readers && state.pending === job) job.controller.abort();
    };
    signal.addEventListener('abort', release, { once: true });
    try {
        return await job.promise;
    } finally {
        signal.removeEventListener('abort', release);
        if (!signal.aborted) release();
    }
}

async function lookup(code, fetcher, signal, force) {
    const feed = await getFeed(fetcher, signal, force);
    if (signal.aborted) throw abortError();
    const now = Math.floor(Date.now() / 1000);
    const candidates = [];
    let partial = feed.full && feed.rows[feed.rows.length - 1].sent > now - day;
    for (const row of feed.rows) {
        if (row.sent <= now - day) break;
        const order = priority(code, row.id.slice(0, 6));
        if (order < 0) continue;
        if (row.sent > now) partial = true;
        else candidates.push({ ...row, order });
    }
    candidates.sort((a, b) => a.order - b.order || b.sent - a.sent);
    if (candidates.length > maxItems) partial = true;
    const selected = candidates.slice(0, maxItems);
    const records = [];
    let failures = 0;
    for (let i = 0; i < selected.length; i += 4) {
        await Promise.all(selected.slice(i, i + 4).map(async (row) => {
            try {
                if (!feed.details.has(row.id)) {
                    const text = await download(row.url, 256 * 1024, fetcher, signal);
                    if (signal.aborted) throw abortError();
                    const record = readNotice(text, row);
                    if (feed.details.size >= 64) feed.details.delete(feed.details.keys().next().value);
                    feed.details.set(row.id, record);
                }
                const record = feed.details.get(row.id);
                if (!record) return;
                check(record.sent > now - day && record.sent <= now);
                if (record.partial) partial = true;
                records.push(record);
            } catch (error) {
                if (signal.aborted) throw abortError();
                failures++;
                partial = true;
            }
        }));
    }
    if (failures && failures === selected.length) throw new Error('未能核实中国气象局预警原文');

    // A district may be removed by an update that now names only other
    // districts. Apply replacements before deciding which areas still match.
    const superseded = new Set(records.flatMap((record) => record.removed));
    const alerts = [];
    for (const { notice, areas } of records) {
        if (!notice || superseded.has(notice.id) || notice.startDate > now || notice.startDate <= now - day) continue;
        if (!notice.cancelled && notice.endDate !== null && notice.endDate <= now) continue;
        const labels = new Set(areas.filter((area) => covers(code, area.code)).map((area) => area.label));
        if (!labels.size) continue;
        alerts.push({ ...notice, area: [...labels].join('、') });
    }
    alerts.sort((a, b) => b.rank - a.rank || b.startDate - a.startDate || a.id.localeCompare(b.id));
    return { checkedAt: feed.checkedAt, alerts, recent: true, partial };
}

// One cancellable deadline covers both the national index and the CAP bodies.
// A successful empty result describes recent reports only, never an all-clear.
export async function fetchChina(place, { signal, fetcher = globalThis.fetch, timeoutMs = 18000, force = false } = {}) {
    const code = placeCode(place);
    if (!code) return null;
    if (signal?.aborted) throw abortError();
    const controller = new AbortController();
    let timer, abort;
    const cancelled = new Promise((_, reject) => {
        function stop(error) {
            reject(error);
            controller.abort();
        }
        abort = () => stop(abortError());
        signal?.addEventListener('abort', abort, { once: true });
        timer = setTimeout(() => stop(new DOMException('预警请求超时', 'TimeoutError')), timeoutMs);
    });
    try {
        return await Promise.race([cancelled, lookup(code, fetcher, controller.signal, force)]);
    } finally {
        clearTimeout(timer);
        signal?.removeEventListener('abort', abort);
    }
}
