import { fetchForecast, fetchAir, fetchMarine } from './weather.js';
import { fetchAlerts, alertLifetime } from './alerts.js';
import { fetchChina, supportsChina } from './cma.js';
import { samePlace } from './preferences.js';
import { fresh } from './snapshot.js';

// Short-lived, per-tab city forecasts. Never cache a device fix, an alert
// or a supplement. Cache keys are exact, including the weather grid point.
const cacheKey = (place) =>
    JSON.stringify([place.id, place.latitude, place.longitude, place.timezoneIdentifier]);
const methods = {
    forecast: fetchForecast,
    air: fetchAir,
    alerts: fetchAlerts,
    china: fetchChina,
    marine: fetchMarine
};

// One generation per city and one cancellable task per data source. A slow
// supplement never blocks the forecast and can never write into another city.
export class WeatherSession {
    constructor({ sample, changed, providers = methods, now = () => Date.now() / 1000 }) {
        this.sample = sample;
        this.changed = changed;
        this.providers = { ...providers };
        this.defaultForecast = providers.forecast;
        this.qweather = false;
        this.now = now;
        this.jobs = new Map();
        this.afterFailure = new Set();
        this.recent = new Map();
        this.last = {};
        this.extra = {};
        this.generation = 0;
        this.d = null;
    }
    abort() {
        ++this.generation;
        for (const controller of this.jobs.values()) controller.abort();
        this.jobs.clear();
        this.afterFailure.clear();
    }
    // A provider switch must not reuse an old city's cached forecast or
    // accept a late answer from the previous provider, even for the same city.
    setForecastProvider(provider = null, refresh = true) {
        if (this.sample) return;
        this.abort();
        this.providers.forecast = provider ?? this.defaultForecast;
        this.qweather = !!provider;
        this.recent.clear();
        this.d = null;
        this.last = {};
        this.extra = {};
        this.airState = this.alertState = this.forecastState = this.marineState = this.chinaState = 'idle';
        if (refresh) this.refresh();
    }
    select(place) {
        if (this.place && this.place.id === place.id && samePlace(this.place, place) && this.d) {
            this.changed('same');
            return;
        }
        this.abort();
        this.place = place;
        this.d = null;
        this.last = {};
        this.extra = {};
        this.airState = this.alertState = this.forecastState = this.marineState = this.chinaState = 'idle';
        if (this.sample) {
            this.d = this.sample.cities[place.id];
            this.forecastState = this.d ? 'ready' : 'failed';
            this.airState = this.d?.airQuality ? 'ready' : 'unsupported';
            this.marineState = this.d?.marine ? 'ready' : 'unsupported';
            this.alertState = 'unsupported';
            this.changed('city');
            return;
        }
        const now = this.now();
        for (const [key, value] of this.recent) {
            if (!fresh(value, now)) this.recent.delete(key);
        }
        const cached = place.id !== 'device' && this.recent.get(cacheKey(place));
        if (cached) this.d = { ...cached, location: place };
        this.changed('city');
        this.refresh();
    }
    refresh(force = false) {
        if (this.sample || !this.place) return;
        for (const [key, interval] of [
            ['forecast', 900],
            ['air', 1800],
            ['alerts', alertLifetime]
        ]) {
            const status = this[this.statusKey(key)];
            const observation = key === 'forecast' ? this.d : key === 'air' ? this.extra.airQuality : null;
            const now = this.now();
            const expired = status === 'ready' && observation && !fresh(observation, now);
            const elapsed = now - (this.last[key] ?? -Infinity);
            const wait = status === 'failed' ? 120 : interval;
            if (force && this.jobs.has(key)) this.afterFailure.add(key);
            if (force || expired || elapsed < 0 || elapsed >= wait) void this.fetch(key);
        }
    }
    // Only called from the weather warnings detail. The national bulletin
    // feed is not needed to calculate risk or populate a list of cities.
    china(reconnected = false) {
        if (this.sample || !supportsChina(this.place) || this.chinaState === 'unsupported') return;
        // A different city may reuse a national index fetched several
        // minutes earlier. Its original timestamp remains authoritative.
        const checked = this.extra.china?.checkedAt;
        const cached =
            this.chinaState === 'ready' &&
            Number.isFinite(checked) &&
            checked <= this.last.china &&
            this.last.china - checked < alertLifetime;
        const elapsed = this.now() - (cached ? checked : (this.last.china ?? -Infinity));
        const wait = this.chinaState === 'failed' ? 120 : alertLifetime;
        if (reconnected && this.jobs.has('china')) this.afterFailure.add('china');
        if ((reconnected && this.chinaState === 'failed') || elapsed < 0 || elapsed >= wait)
            void this.fetch('china');
    }
    marine(reconnected = false) {
        const wait = this.marineState === 'failed' ? 120 : 1800;
        if (this.sample || !this.place || !this.d) return;
        if (reconnected && this.jobs.has('marine')) this.afterFailure.add('marine');
        const retry = reconnected && this.marineState === 'failed';
        const expired = this.marineState === 'ready' && !fresh(this.extra.marine, this.now());
        const elapsed = this.now() - (this.last.marine ?? -Infinity);
        if (retry || expired || elapsed < 0 || elapsed >= wait) void this.fetch('marine');
    }
    statusKey(key) {
        return key === 'alerts' ? 'alertState' : key + 'State';
    }
    async fetch(key, force = false) {
        if (this.sample || !this.place || this.jobs.has(key) || !Object.hasOwn(this.providers, key)) return;
        const controller = new AbortController();
        const generation = this.generation;
        this.jobs.set(key, controller);
        const status = this.statusKey(key);
        this[status] = 'loading';
        this.changed(key);
        try {
            const options = { signal: controller.signal };
            if (key === 'china') options.force = force;
            const response = await this.providers[key](this.place, options);
            if (generation !== this.generation) return;
            if (key !== 'alerts' && key !== 'china' && response) {
                if (!fresh(response, response.fetchedAt) || !fresh(response, this.now()))
                    throw new Error('无效的观测时间');
            }
            if (key === 'forecast') {
                this.d = { ...response, ...this.extra };
                if (this.place.id !== 'device') {
                    const key = cacheKey(this.place);
                    this.recent.delete(key);
                    this.recent.set(key, response);
                    if (this.recent.size > 6) this.recent.delete(this.recent.keys().next().value);
                }
                this[status] = 'ready';
            } else {
                this[status] = response ? 'ready' : 'unsupported';
                if (key === 'air') this.extra.airQuality = response;
                if (key === 'marine') this.extra.marine = response;
                if (key === 'china') this.extra.china = response;
                if (key === 'alerts') {
                    this.extra.alerts = response?.alerts;
                    this.extra.alertsCheckedAt = response?.checkedAt;
                }
                if (this.d) this.d = { ...this.d, ...this.extra };
            }
        } catch {
            if (generation !== this.generation) return;
            this[status] = 'failed';
            // An old forecast may still be useful. Its timestamps and
            // failed state remain visible, never replaced by synthetic data.
        } finally {
            if (generation === this.generation) {
                this.jobs.delete(key);
                this.last[key] = this.now();
                const retry = this.afterFailure.delete(key) && this[status] === 'failed';
                this.changed(key);
                // Connectivity can return before an outstanding offline request
                // rejects. Coalesce any number of online events into one retry.
                if (retry && generation === this.generation) void this.fetch(key);
            }
        }
    }
}
