import { outlook, valid } from './format.js';

// A successful request is not by itself evidence of a current observation.
// Use the provider's timestamp for both the memory cache and the visible view.
export function fresh(observation, now) {
    if (!valid(observation?.updatedAt) || !valid(now)) return false;
    const age = now - observation.updatedAt;
    return age >= -300 && age <= 2 * 3600;
}

// Project a view without writing display-time values back to the provider's
// data. Temperature is observed. Rain probability is an hourly forecast.
export function snapshotAt(source, now) {
    if (!source) return { d: null, days: [], hours: [] };
    const window = outlook(source, now);
    const first = window.hours[0];
    const chance = first && first.time <= now ? first.precipitationProbability : null;
    const expired = !fresh(source, now);
    const airExpired = !!source.airQuality && !fresh(source.airQuality, now);
    const marineExpired = !!source.marine && !fresh(source.marine, now);
    const d = {
        ...source,
        current: { ...source.current, precipitationProbability: chance },
        ...(airExpired ? { airQuality: null } : {}),
        ...(marineExpired ? { marine: null } : {})
    };
    return { d, ...window, expired, airExpired, marineExpired };
}
