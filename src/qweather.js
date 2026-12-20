import { qweatherSnapshot, requestJSON } from './weather.js';

// Only a bare, ASCII API Host assigned by QWeather. No scheme, ports,
// userinfo, custom origins, paths, query parameters or redirects.
const apiHost = /^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+qweatherapi\.com$/i;

export function qweatherProvider(host, key) {
    if (typeof host !== 'string' || host.length > 253 || !apiHost.test(host))
        throw new Error('请输入控制台中的 API Host，仅填写以 .qweatherapi.com 结尾的主机名。');
    if (typeof key !== 'string' || !/^[A-Za-z0-9_-]{1,256}$/.test(key))
        throw new Error('请填写 API KEY，检查是否有多余空格。');

    // The active provider is the sole owner of the credentials. Never add
    // them to the weather snapshot, preferences, route or error message.
    return async (place, options = {}) => {
        const { latitude, longitude } = place;
        if (!Number.isFinite(latitude) || !Number.isFinite(longitude) ||
            Math.abs(latitude) > 90 || Math.abs(longitude) > 180) throw new RangeError('经纬度无效');
        const point = latitude.toFixed(2) + '/' + longitude.toFixed(2);
        return requestJSON({ timeoutMs: 40000, ...options }, async (get) => {
            const ask = (product, params) => get(
                'https://' + host + '/weather/v1/' + product + '/' + point,
                { lang: 'zh', localTime: 'true', ...params },
                {
                    headers: { 'X-QW-Api-Key': key },
                    credentials: 'omit',
                    redirect: 'error',
                    referrerPolicy: 'no-referrer',
                    cache: 'no-store'
                }
            );
            const [current, hourly, daily] = await Promise.all([
                ask('current'), ask('hourly', { hours: 48 }), ask('daily', { days: 10 })
            ]);
            return qweatherSnapshot(place, current, hourly, daily);
        });
    };
}
