// The application is a first-party document inside the APK, never a remote site.
// Authorize only this build's inline script in the response CSP.
import { createHash } from 'node:crypto';
import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../..', import.meta.url));
const destination = process.argv[2];
const { places } = await import('../../Web/src/china-data.js');
if (!destination) throw new Error('Specify the Android build asset directory.');
// Android reads the fixed RSS endpoint natively. Remove only the web
// relay's exact quoted literal, before hashing the script for WebView.
const webIndex = '"https://rayn-weather.majesticshortbread16.chatgpt.site/cma/index.xml"';
const nativeIndex = '"https://alert-feed-worldweather-org.s3.amazonaws.com/cn-cma-xx/rss.xml"';
const source = (await readFile(join(root, 'Web/dist/RAYN.html'), 'utf8')).replace(/\r\n?/g, '\n');
const html = source.replace(webIndex, nativeIndex);
const scripts = [...html.matchAll(/<script>(.*?)<\/script>/gs)];
if (
    scripts.length !== 1 ||
    /<script[^>]+src=|<link[^>]+stylesheet|<script>window\.__RAYN_REVIEW__=|\.chatgpt\.site\b/i.test(html) ||
    !html.includes(nativeIndex) ||
    !places.trim().split('\n').every((line) => html.includes(line.split('\t', 1)[0])) ||
    !html.includes('https://api.open-meteo.com/v1/forecast')
) {
    throw new Error('Build the live single-file app with the bundled directory before packaging.');
}
const digest = createHash('sha256').update(scripts[0][1], 'utf8').digest('base64');
await mkdir(destination, { recursive: true });
await writeFile(join(destination, 'index.html'), html);
await writeFile(join(destination, 'script.sha256'), digest + '\n');
for (const file of ['LICENSE', 'NOTICE.md', 'PRIVACY.md']) {
    await copyFile(join(root, file), join(destination, file));
}
