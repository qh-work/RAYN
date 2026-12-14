// A single fixed, public-domain national directory is missing the browser
// CORS header. Never relay request parameters, headers or bulletin bodies.
const upstream = "https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml";
const maxSize = 2 * 1024 * 1024;
const corsHeaders = {
    "Access-Control-Allow-Origin": "*",
    "Cross-Origin-Resource-Policy": "cross-origin",
    "X-Content-Type-Options": "nosniff",
    "Cache-Control": "no-store",
    "Referrer-Policy": "no-referrer"
};

function requireField(ok) {
    if (!ok) throw new Error("Invalid public directory");
}

function field(item, tag) {
    const start = "<"+tag+">";
    const end = "</"+tag+">";
    const a = item.indexOf(start);
    const b = item.indexOf(end);
    requireField(a >= 0 && b > a && item.lastIndexOf(start) === a && item.lastIndexOf(end) === b);
    return item.slice(a + start.length, b).trim();
}

function dateField(item) {
    const value = field(item, "pubDate").replace(/ \+0000$/, " GMT").replace(/, (\d) /, ", 0$1 ");
    const date = new Date(value);
    requireField(Number.isFinite(date.getTime()) && date.toUTCString() === value);
    return { value, time: date.getTime() };
}

const capFile = /^https:\/\/alert-hub-hko\.s3\.amazonaws\.com\/cn-cma-xx\/(\d{4})\/(\d{2})\/(\d{2})\/(\d{2})\/(\d{2})\/\1-\2-\3-\4-\5-[0-5]\d-\d{3}-[0-9a-f]{5}\.xml$/;

export function compactIndex(text, now = Date.now()) {
    requireField(text.length <= maxSize && !/<!(?:DOCTYPE|ENTITY|\[CDATA\[|--)|[\x00-\x08\x0b\x0c\x0e-\x1f]/i.test(text));
    requireField(/^<\?xml [^>]+>\s*<rss [^>]+>\s*<channel>\s*/.test(text) && /<\/channel>\s*<\/rss>\s*$/.test(text));
    const [head, ...items] = text.split("<item>");
    requireField(items.length > 0 && items.length <= 2000);
    requireField((text.match(/<item\b/g) || []).length === items.length);
    requireField((text.match(/<\/item>/g) || []).length === items.length);
    const date = dateField(head);
    requireField(date.time >= now - 3600000 && date.time <= now + 300000);
    const out = ['<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><pubDate>',date.value,"</pubDate>"];
    let newest = 0;
    for (const item of items) {
        requireField(item.includes("</item>") && item.indexOf("</item>") === item.lastIndexOf("</item>"));
        const id = field(item.replace('<guid isPermaLink="false">', "<guid>"), "guid");
        const dateOfItem = dateField(item);
        const link = field(item, "link");
        requireField(dateOfItem.time <= date.time + 300000);
        requireField(/^\d{14}_\d{14}$/.test(id) && capFile.test(link));
        newest = Math.max(newest, dateOfItem.time);
        // Every emitted character belongs to a checked type. No titles,
        // descriptions, case worker names or markup survive the transform.
        out.push("<item><guid>",id,"</guid><link>",link,"</link><pubDate>",dateOfItem.value,"</pubDate></item>");
    }
    requireField(newest >= now - 86400000);
    out.push("</channel></rss>");
    return out.join("");
}

async function readIndex(response) {
    requireField(response.status === 200 && response.body && !response.redirected);
    requireField(Number(response.headers.get("content-length") || 0) <= maxSize);
    const reader = response.body.getReader();
    const decoder = new TextDecoder("utf-8", { fatal: true });
    let total = 0, text = "";
    try {
        for (;;) {
            const { done, value } = await reader.read();
            if (done) return text + decoder.decode();
            total += value.byteLength;
            requireField(total <= maxSize);
            text += decoder.decode(value, { stream: true });
        }
    } catch (error) {
        await reader.cancel().catch(() => {});
        throw error;
    } finally {
        reader.releaseLock();
    }
}

export async function advisoryIndex(request, ctx) {
    const url = new URL(request.url);
    const failure = status => new Response(null, {status,headers:corsHeaders});
    if (url.pathname !== "/cma/index.xml" || url.search) return failure(400);
    if (request.method === "OPTIONS")
        return new Response(null, {status:204,headers:{...corsHeaders,"Access-Control-Allow-Methods":"GET, HEAD, OPTIONS"}});
    if (request.method !== "GET" && request.method !== "HEAD") return failure(405);
    const cache = globalThis.caches?.default;
    const key = new Request(url.origin + "/cma/index.xml");
    const headOnly = response => request.method === "HEAD" ?
        new Response(null,{headers:response.headers,status:response.status}) : response;
    if (cache) {
        const entry = await cache.match(key).catch(() => null);
        if (entry) return headOnly(entry);
    }
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 8500);
    let phase = "fetch";
    try {
        const source = await fetch(upstream, {redirect:"manual",signal:controller.signal});
        phase = "read " + source.status;
        const text = await readIndex(source);
        phase = "validate";
        const xml = compactIndex(text);
        phase = "response";
        const response = new Response(xml, {headers:{
            ...corsHeaders, "Content-Type":"application/xml; charset=utf-8", "Cache-Control":"public, max-age=90, no-transform"
        }});
        if (cache && ctx?.waitUntil) ctx.waitUntil(cache.put(key, response.clone()).catch(() => {}));
        return headOnly(response);
    } catch (error) {
        // Confine diagnostics to the fixed public feed. Do not log any
        // incoming request, headers, body, device or location data.
        console.error("Public directory", phase, error.name,
            String(error.message).replace(/https?:\/\/\S+/g,"[source]").slice(0,125));
        return failure(502);
    } finally {
        clearTimeout(timer);
    }
}
