// Optional build step for local use on a Mac. Runtime has no framework,
// account, API key, build server or CDN dependency.
import { build } from 'esbuild';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { resolve } from 'node:path';

const root = fileURLToPath(new URL('..', import.meta.url));
const fromRoot = (file) => readFile(resolve(root, file), 'utf8');
const options = { absWorkingDir: root, bundle: true, minify: true, write: false, target: 'safari16' };
const [js, css, icon, license, html] = await Promise.all([
    build({ ...options, entryPoints: ['src/app.js'], format: 'iife' }),
    build({
        ...options,
        stdin: {
            contents: (await fromRoot('index.html'))
                .match(/<link rel="stylesheet"[^>]*>/g)
                .map((tag) => '@import "' + tag.match(/href="([^"]+)"/)[1] + '";')
                .join('\n'),
            loader: 'css',
            resolveDir: root
        },
        loader: { '.jpg': 'dataurl', '.woff2': 'dataurl' }
    }),
    fromRoot('assets/icon.svg'),
    fromRoot('assets/Inter-OFL.txt'),
    fromRoot('index.html')
]);
const snapshot = process.argv[2] ? JSON.parse(await readFile(process.argv[2], 'utf8')) : null;
if (snapshot && (!snapshot.cities?.shanghai || !snapshot.radar?.frames?.length)) {
    throw new Error('The offline sample requires timestamped city and radar observations.');
}
const seed = snapshot ? 'window.__RAYN_REVIEW__=' + JSON.stringify(snapshot).replaceAll('<', '\\u003c') + ';' : '';
const destination = resolve(root, 'dist', snapshot ? 'RAYN-Preview.html' : 'RAYN.html');
const result = html
    // Installation metadata only applies to a website with a stable origin.
    .replace(/<link rel="(?:stylesheet|manifest|apple-touch-icon)"[^>]*>\s*/g, '')
    .replace('./assets/icon.svg', 'data:image/svg+xml;base64,' + Buffer.from(icon).toString('base64'))
    .replace('</head>', () => `<style>${css.outputFiles[0].text}</style>\n</head>`)
    .replace(
        '<script type="module" src="./src/app.js"></script>',
        () => `<script>${seed}${js.outputFiles[0].text.replace(/<\/script/gi, '<\\/script')}</script>`
    )
    .replace(
        '</body>',
        () =>
            `<template id="inter-license">${license.replaceAll('&', '&amp;').replaceAll('<', '&lt;')}</template></body>`
    );
if (
    result.includes('type="module"') ||
    result.includes('<link rel="stylesheet"') ||
    result.includes('rel="manifest"') ||
    result.includes('rel="apple-touch-icon"') ||
    !result.includes('<script>') ||
    !result.includes('<style>')
) {
    throw new Error('Standalone HTML still references project files. Check the entry tags in index.html.');
}
await mkdir(resolve(root, 'dist'), { recursive: true });
await writeFile(destination, result, 'utf8');
console.log(destination);
