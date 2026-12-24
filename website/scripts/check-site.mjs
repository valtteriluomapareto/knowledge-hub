import assert from 'node:assert/strict';
import { readFileSync, existsSync, readdirSync } from 'node:fs';

const [owner, repo] = (
	process.env.GITHUB_REPOSITORY || 'valtteriluomapareto/uplink'
).split('/');
const base = '/' + repo + '/';
const host = 'https://' + owner.toLowerCase() + '.github.io';
const read = (file) => readFileSync('dist/' + file, 'utf8');
const pages = ['', 'setup/', 'support/', 'privacy/'];
const store =
	process.env.PUBLIC_APP_STORE_URL ||
	'https://apps.apple.com/app/uplink-knowledge-capture/id6850194492';
assert.equal(new URL(store).origin, 'https://apps.apple.com');
const storeLink = 'href="' + store.replaceAll('&', '&amp;') + '"';
for (const path of [...pages, '404.html']) {
	const html = read(path === '404.html' ? path : path + 'index.html');
	const url = host + base + path;
	const footer = html.slice(html.indexOf('<footer'));
	assert.ok(footer.includes(storeLink), 'Missing footer store link on ' + path);
	assert.ok(
		footer.includes('href="https://github.com/valtteriluomapareto/uplink"'),
		'Missing repository link on ' + path,
	);
	if (!path)
		assert.ok(
			html.split('</main>')[0].includes(storeLink),
			'Missing homepage store link',
		);

	assert.ok(
		html.includes('rel="canonical" href="' + url + '"'),
		'Canonical for ' + path,
	);
	assert.equal(
		/name="robots" content="noindex/.test(html),
		path === '404.html',
		'Unexpected indexing for ' + path,
	);
	assert.ok(
		html.includes('href="' + base + '"'),
		'Missing home link on ' + path,
	);
	for (const [, ref] of html.matchAll(/\s(?:href|src)="([^"]+)"/g)) {
		const target = new URL(ref, url);
		if (target.origin !== host) continue;
		assert.ok(target.pathname.startsWith(base), 'Outside Pages base: ' + ref);
		const local = target.pathname.slice(base.length);
		const file = !local || local.endsWith('/') ? local + 'index.html' : local;
		assert.ok(existsSync('dist/' + file), 'Missing ' + file + ' on ' + path);
		if (target.hash)
			assert.ok(
				read(file).includes('id="' + target.hash.slice(1) + '"'),
				'Missing section ' + ref,
			);
	}
}
for (const name of readdirSync('dist/_astro').filter((name) =>
	name.endsWith('.css'),
)) {
	const css = read('_astro/' + name);
	for (const [, url] of css.matchAll(/url\(["']?([^"')]+)["']?\)/g)) {
		if (url.startsWith('data:')) continue;
		const { pathname } = new URL(url, host + base + '_astro/' + name);
		assert.ok(
			pathname.startsWith(base) &&
				existsSync('dist/' + pathname.slice(base.length)),
			'Missing CSS asset ' + url,
		);
	}
}
const sitemap = read('sitemap-0.xml');
for (const page of pages)
	assert.ok(
		sitemap.includes(host + base + page + '</loc>'),
		'Missing from sitemap: ' + page,
	);
assert.ok(!sitemap.includes('/404'));
console.log(
	'Verified pages, links, assets, anchors, canonical URLs and sitemap at ' +
		base,
);
