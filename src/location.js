// A web view may expose geolocation but never deliver a callback. Even a
// granted web permission cannot guarantee a location fix from the host OS.
export const locationMessages = {
    insecure: '这个页面没有安全的定位环境。',
    blocked: '当前窗口限制了网页定位。',
    unsupported: '这个浏览器没有提供定位功能。',
    denied: '浏览器或系统没有把定位权限交给此页面。',
    unavailable: '设备暂时没有返回有效位置。',
    timeout: '等待位置超时，请重试或搜索城市。'
};

export function locationLink(href) {
    const u = new URL(href);
    // Never share a local path, app-internal host, query, fragment or credentials.
    if (u.protocol !== 'https:' || u.hostname === 'appassets.androidplatform.net') return '';
    return u.origin + new URL('./', u).pathname + '#locate';
}

export function devicePlace(signal, retry = false, env = window) {
    return new Promise((resolve, reject) => {
        let settled = false, timer, watch, geo;
        const unwatch = () => {
            if (watch == null) return;
            try {
                geo.clearWatch(watch);
            } catch {
                // Some bridges go away when the app is backgrounded.
            }
            watch = undefined;
        };
        const finish = (place, reason) => {
            if (settled) return;
            settled = true;
            env.clearTimeout(timer);
            signal.removeEventListener('abort', abort);
            unwatch();
            if (place) resolve(place);
            else reject(new Error(reason));
        };
        const abort = () => finish(null, 'cancelled');
        if (signal.aborted) return abort();
        const success = (position) => {
            if (settled) return;
            const { latitude, longitude } = position?.coords ?? {};
            if (!Number.isFinite(latitude) || Math.abs(latitude) > 90 ||
                !Number.isFinite(longitude) || Math.abs(longitude) > 180) {
                return finish(null, 'unavailable');
            }
            finish({
                id: 'device',
                name: '当前位置',
                country: '',
                administrativeArea: '',
                latitude: +latitude.toFixed(2),
                longitude: +longitude.toFixed(2),
                timezoneIdentifier: Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC'
            });
        };
        const failure = (error) => finish(null,
            error?.code === 1 || error?.name === 'NotAllowedError' || error?.name === 'SecurityError'
                ? 'denied' : error?.code === 3 ? 'timeout' : 'unavailable');
        try {
            if (env.isSecureContext === false) return finish(null, 'insecure');
            const policy = env.document?.permissionsPolicy ?? env.document?.featurePolicy;
            if (policy?.allowsFeature?.('geolocation') === false) return finish(null, 'blocked');
            geo = env.navigator.geolocation;
            if (!geo?.getCurrentPosition) return finish(null, 'unsupported');
            signal.addEventListener('abort', abort, { once: true });
            const options = {
                enableHighAccuracy: false,
                timeout: retry ? 15000 : 10000,
                maximumAge: retry ? 0 : 180000
            };
            timer = env.setTimeout(() => finish(null, 'timeout'), options.timeout + 4000);
            // Only a deliberate retry asks for a fresh fix. Stop after one
            // reading even if the native bridge invokes success synchronously.
            if (retry && geo.watchPosition && geo.clearWatch) {
                watch = geo.watchPosition(success, failure, options);
                if (settled) unwatch();
            } else {
                geo.getCurrentPosition(success, failure, options);
            }
        } catch (error) {
            failure(error);
        }
    });
}
