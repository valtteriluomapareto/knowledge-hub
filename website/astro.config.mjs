import { defineConfig } from 'astro/config';
import sitemap from '@astrojs/sitemap';
const [owner, name, extra] = (
	process.env.GITHUB_REPOSITORY || 'valtteriluomapareto/uplink'
).split('/');
if (!owner || !name || extra !== undefined)
	throw new Error('Expected GITHUB_REPOSITORY=owner/repo');
export default defineConfig({
	site: 'https://' + owner.toLowerCase() + '.github.io',
	base: '/' + name,
	trailingSlash: 'always',
	integrations: [
		sitemap({
			filter: (url) => !url.endsWith('/privacy/') && !url.endsWith('/404/'),
		}),
	],
});
