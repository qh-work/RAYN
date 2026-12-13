// Minimal development server. Never expose the repository or system files.
import { createServer } from 'node:http';
import { readFile, realpath } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const port = Number(process.env.PORT || 4173);
const host = process.env.HOST || '127.0.0.1';
const root = fileURLToPath(new URL('.', import.meta.url));
const types = {
    html: 'text/html; charset=utf-8',
    css: 'text/css; charset=utf-8',
    js: 'text/javascript; charset=utf-8',
    webmanifest: 'application/manifest+json; charset=utf-8',
    png: 'image/png',
    jpg: 'image/jpeg',
    svg: 'image/svg+xml',
    woff2: 'font/woff2',
    txt: 'text/plain; charset=utf-8'
};

const app = createServer(async (req, res) => {
    const finish = (status, text) => res.writeHead(status, { 'Content-Type': 'text/plain' }).end(text);
    if (!['GET', 'HEAD'].includes(req.method)) return finish(405, 'Method not allowed');
    try {
        const pathname = req.url.split('?')[0];
        const name = pathname === '/' ? '/index.html' : pathname;
        if (
            !/^\/(?:index\.html|manifest\.webmanifest|styles\/[\w-]+\.css|src\/[\w-]+\.js|assets\/[\w-]+\.(?:jpg|png|svg|woff2|txt))$/.test(
                name
            )
        ) {
            return finish(404, 'Not found');
        }
        const path = root + name.slice(1);
        if ((await realpath(path)) !== path) return finish(404, 'Not found');
        const bytes = await readFile(path);
        res.writeHead(200, {
            'Content-Type': types[name.split('.').at(-1)],
            'Content-Length': bytes.length,
            'Cache-Control': 'no-cache',
            'X-Content-Type-Options': 'nosniff',
            'Referrer-Policy': 'strict-origin-when-cross-origin',
            'Permissions-Policy': 'geolocation=(self), microphone=(), camera=()'
        });
        res.end(req.method === 'HEAD' ? undefined : bytes);
    } catch {
        finish(404, 'Not found');
    }
});
app.listen(port, host, () => console.log(`RAYN · http://${host}:${app.address().port}/`));
