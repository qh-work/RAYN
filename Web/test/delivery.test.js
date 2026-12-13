import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';

async function startServer(t) {
    const server = spawn(process.execPath, [fileURLToPath(new URL('../serve.js', import.meta.url))], {
        env: { ...process.env, HOST: '127.0.0.1', PORT: '0' },
        stdio: ['ignore', 'pipe', 'inherit']
    });
    t.after(async () => {
        if (server.exitCode === null && server.signalCode === null) {
            const closed = once(server, 'close');
            server.kill();
            await closed;
        }
    });
    const [line] = await Promise.race([
        once(server.stdout, 'data'),
        once(server, 'exit').then(([status]) => {
            throw new Error('Local server stopped before startup with status ' + status);
        })
    ]);
    return new URL(line.toString().trim().split(' ').at(-1));
}

test('the local app serves its manifest, touch icon and scoped launch icons', { timeout: 10000 }, async (t) => {
    const root = await startServer(t);
    const html = await (await fetch(root)).text();
    const link = (rel) => new URL(html.match(new RegExp(`<link rel="${rel}"[^>]+href="([^"]+)"`))[1], root);
    const manifest = await fetch(link('manifest'));
    assert.equal(manifest.status, 200);
    assert.match(manifest.headers.get('content-type'), /^application\/manifest\+json/);
    const config = await manifest.json();
    assert.equal(config.display, 'standalone');
    for (const key of ['scope', 'start_url', 'id'])
        assert.equal(new URL(config[key], manifest.url).href, root.href);
    assert.deepEqual(
        config.icons.map((item) => item.sizes),
        ['192x192', '512x512']
    );
    const tab = await fetch(link('icon'));
    assert.match(tab.headers.get('content-type'), /^image\/svg\+xml/);
    assert.match(await tab.text(), /viewBox="100 20 200 200"/);
    const icons = [{ src: link('apple-touch-icon'), sizes: '180x180' }, ...config.icons];
    for (const { src, sizes } of icons) {
        const imageURL = new URL(src, manifest.url);
        assert.equal(imageURL.origin, root.origin);
        const image = await fetch(imageURL);
        assert.equal(image.status, 200);
        assert.equal(image.headers.get('content-type'), 'image/png');
        const bytes = Buffer.from(await image.arrayBuffer());
        assert.equal(bytes.toString('ascii', 1, 4), 'PNG');
        assert.equal(`${bytes.readUInt32BE(16)}x${bytes.readUInt32BE(20)}`, sizes);
        assert.equal(bytes[25], 2, 'opaque RGB icon for the system mask');
    }
});

test(
    'the development server exposes the runtime separately from tests and review data',
    { timeout: 10000 },
    async (t) => {
        const root = await startServer(t);
        const get = (path, options) => fetch(new URL(path, root), options);
        const response = await get('/?city=newyork');
        assert.equal(response.status, 200);
        assert.match(response.headers.get('content-type'), /^text\/html/);
        const html = await response.text();
        for (const [, href] of html.matchAll(/(?:href|src)="(\.\/[^"]+)"/g)) {
            const asset = await get(href, { method: 'HEAD' });
            assert.equal(asset.status, 200, href);
            assert.ok(Number(asset.headers.get('content-length')) > 0, href);
            assert.equal(asset.headers.get('x-content-type-options'), 'nosniff');
            assert.equal(await asset.text(), '');
        }
        for (const file of ['test/browser.py', 'dist/RAYN-Preview.html', 'package.json', 'tools/standalone.js']) {
            assert.equal((await get(file)).status, 404, file);
        }
    }
);
