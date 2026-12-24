export const email = 'valtteri.e.luoma@gmail.com';
export const storeURL =
	import.meta.env.PUBLIC_APP_STORE_URL ||
	'https://apps.apple.com/app/uplink-knowledge-capture/id6850194492';
export function href(path = '') {
	return import.meta.env.BASE_URL + path;
}
