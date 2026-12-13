import test from 'node:test';
import assert from 'node:assert/strict';
import { fetchAir, fetchForecast, fetchMarine, searchCities } from '../src/weather.js';

const HOUR = 3600,
    DAY = 86400;
const place = {
    id: 'home',
    name: '上海',
    administrativeArea: '',
    country: '中国',
    latitude: 31.2304,
    longitude: 121.4737,
    timezoneIdentifier: 'Asia/Shanghai'
};
const start = Date.parse('2026-12-13T00:00:00+08:00') / 1000;
const response = (data) => ({ ok: true, json: async () => data });
function serves(data, check = () => {}) {
    return {
        fetcher: async (url, init) => {
            assert.ok(init.signal instanceof AbortSignal);
            check(new URL(url));
            return response(data);
        }
    };
}

function series(n, interval, first, columns) {
    const time = Array.from({ length: n }, (_, i) => first + i * interval);
    return {
        time,
        ...Object.fromEntries(Object.entries(columns).map(([key, value]) => [key, time.map(() => value)]))
    };
}

function forecast(first = start, timezone = 'Asia/Shanghai') {
    const measurements = {
        temperature_2m: -2.3,
        apparent_temperature: -5,
        weather_code: 73,
        is_day: 0,
        precipitation: 0.5,
        snowfall: 0.3,
        visibility: 6250,
        wind_speed_10m: 22.4,
        wind_direction_10m: 215,
        wind_gusts_10m: 40,
        uv_index: 0
    };
    return {
        timezone,
        current: {
            ...measurements,
            time: first + HOUR + 900,
            relative_humidity_2m: 91,
            dew_point_2m: -3,
            pressure_msl: 1003,
            cloud_cover: 87,
            rain: 0,
            cloud_cover_low: 25,
            cloud_cover_mid: 43,
            cloud_cover_high: 19
        },
        hourly: series(60, HOUR, first, { ...measurements, precipitation_probability: 80 }),
        daily: series(10, DAY, first, {
            temperature_2m_min: -3,
            temperature_2m_max: 6.7,
            weather_code: 71,
            precipitation_probability_max: 88,
            precipitation_sum: 3.4,
            wind_speed_10m_max: 28.2,
            wind_gusts_10m_max: 48,
            sunrise: null,
            sunset: null,
            moonrise: null,
            moonset: null,
            uv_index_max: 0.2,
            daylight_duration: 36000
        })
    };
}

test('forecast uses the provider clock, preserves units and exposes the native snapshot fields', async () => {
    const data = forecast();
    data.hourly.precipitation_probability[0] = 15;
    data.hourly.visibility[2] = null;
    data.hourly.uv_index[2] = null;
    data.daily.sunrise[0] = start + 24000;
    data.daily.sunset[0] = start + 60000;
    data.daily.moonrise[0] = start + 30000;
    data.daily.moonset[0] = 0;
    const snapshot = await fetchForecast(
        place,
        serves(data, (url) => {
            assert.equal(url.origin + url.pathname, 'https://api.open-meteo.com/v1/forecast');
            for (const [key, value] of Object.entries({
                latitude: '31.2304',
                longitude: '121.4737',
                timeformat: 'unixtime',
                timezone: 'auto',
                forecast_days: '10',
                temperature_unit: 'celsius',
                wind_speed_unit: 'kmh',
                precipitation_unit: 'mm'
            }))
                assert.equal(url.searchParams.get(key), value);
            assert.match(url.searchParams.get('daily'), /moonrise,moonset/);
            assert.match(url.searchParams.get('current'), /visibility/);
        })
    );
    assert.deepEqual(snapshot.location, place);
    assert.equal(snapshot.updatedAt, data.current.time);
    assert.ok(Math.abs(Date.now() / 1000 - snapshot.fetchedAt) < 5);
    assert.equal(snapshot.theme, 'snow');
    assert.equal(snapshot.summary.hasAlert, true);
    assert.equal(snapshot.isOffline, false);
    assert.equal(snapshot.current.high, 6.7);
    assert.equal(snapshot.current.low, -3);
    assert.equal(snapshot.current.feelsLike, -5);
    assert.equal(snapshot.current.windSpeed, 22.4);
    assert.equal(snapshot.current.visibility, 6.25);
    assert.equal(snapshot.current.precipitationProbability, 80);
    assert.equal(snapshot.current.snowfall, 0.3);
    assert.equal(snapshot.current.isDay, false);
    assert.equal(snapshot.current.sunrise, start + 24000);
    assert.equal(snapshot.current.moonrise, start + 30000);
    assert.equal(snapshot.current.moonset, null);
    assert.equal(snapshot.hourly.length, 48);
    assert.equal(snapshot.hourly[0].time, start + HOUR);
    assert.equal(snapshot.hourly[0].visibility, 6.25);
    assert.equal(snapshot.hourly[1].visibility, null);
    assert.equal(snapshot.hourly[1].uvIndex, null);
    assert.equal(snapshot.daily.length, 10);
    assert.equal(snapshot.daily[0].date, start);
});

test('fixed grid over DST keeps local midnights and both New York 01:00 instants', async () => {
    for (const [first, hours] of [
        ['2026-03-08T05:00:00Z', 23],
        ['2026-11-01T04:00:00Z', 25]
    ]) {
        const epoch = Date.parse(first) / 1000;
        const data = forecast(epoch, 'America/New_York');
        data.current.time = epoch + HOUR;
        const snapshot = await fetchForecast(place, serves(data));
        assert.equal(snapshot.timezoneIdentifier, data.timezone);
        assert.equal(snapshot.location.timezoneIdentifier, data.timezone);
        assert.equal(place.timezoneIdentifier, 'Asia/Shanghai');
        assert.equal(snapshot.daily[0].date, epoch);
        assert.equal(snapshot.daily[1].date, epoch + hours * HOUR);
        assert.equal(snapshot.daily[2].date, epoch + hours * HOUR + DAY);
        assert.equal(snapshot.hourly[0].time, epoch + HOUR);
        assert.equal(snapshot.hourly[1].time, epoch + 2 * HOUR);
        if (hours === 25) {
            const hour = new Intl.DateTimeFormat('en-US', { timeZone: data.timezone, hour: 'numeric' });
            assert.equal(hour.format(1000 * snapshot.hourly[0].time), hour.format(1000 * snapshot.hourly[1].time));
        }
    }
});

test('the native sky vocabulary distinguishes frozen precipitation, low visibility and measured rain', async () => {
    const data = forecast();
    for (const [weather_code, theme, is_day = 1, visibility = 12000, precipitation = 0] of [
        [0, 'clearDay'],
        [0, 'clearNight', 0],
        [1, 'cloudy'],
        [3, 'overcast'],
        [2, 'haze', 1, 4300],
        [45, 'fog', 0, 600],
        [51, 'drizzle'],
        [57, 'freezingRain'],
        [67, 'freezingRain'],
        [61, 'rain'],
        [2, 'rain', 1, 10000, 0.8],
        [80, 'showers'],
        [85, 'snow'],
        [95, 'storm'],
        [96, 'hail'],
        [99, 'hail']
    ]) {
        Object.assign(data.current, { weather_code, is_day, visibility, precipitation });
        assert.equal((await fetchForecast(place, serves(data))).theme, theme);
    }
});

test('fractional offsets and polar placeholders stay distinct from missing measurements', async () => {
    const epoch = Date.parse('2026-01-01T00:00:00+05:45') / 1000;
    const data = forecast(epoch, 'Asia/Kathmandu');
    data.current.uv_index = null;
    for (const duration of [0, DAY]) {
        data.daily.sunrise[0] = epoch;
        data.daily.sunset[0] = epoch + duration;
        data.daily.daylight_duration[0] = duration;
        const snapshot = await fetchForecast(place, serves(data));
        assert.equal(snapshot.daily[0].date, epoch);
        assert.equal(snapshot.current.uvIndex, null);
        assert.equal(snapshot.current.daylightDuration, duration);
        assert.equal(snapshot.current.sunrise, null);
        assert.equal(snapshot.current.sunset, null);
    }
});

test('no fabricated zeroes, shifted columns, duplicate hours or invented days', async () => {
    for (const breakData of [
        (data) => {
            data.current.temperature_2m = null;
        },
        (data) => {
            data.current.relative_humidity_2m = 110;
        },
        (data) => {
            data.current.is_day = 2;
        },
        (data) => {
            data.hourly.precipitation.pop();
        },
        (data) => {
            data.hourly.time[2] = data.hourly.time[1];
        },
        (data) => {
            data.daily.time[5] += DAY;
        },
        (data) => {
            data.daily.temperature_2m_min[4] = 10;
        },
        (data) => {
            data.timezone = 'Invalid/Zone';
        },
        (data) => {
            data.current.time = start * 1000;
        }
    ]) {
        const data = forecast();
        breakData(data);
        await assert.rejects(fetchForecast(place, serves(data)));
    }
});

test('air quality keeps six independent channels, valid zeroes, missing slots and aligned absolute times', async () => {
    const current = {
        time: start,
        european_aqi: 12,
        pm2_5: 3,
        pm10: 4,
        ozone: 5,
        nitrogen_dioxide: 6,
        sulphur_dioxide: 0,
        carbon_monoxide: 234
    };
    const hourly = {
        time: [start + HOUR, start, start + 1800, start, start + DAY, start + 3 * HOUR],
        european_aqi: [null, 12, 6, 8, 1, 14],
        pm2_5: [1, 3, 4, 0, 0, '5'],
        pm10: [4, 4, 5, 0, 0, 10],
        ozone: [null, 5, 6, 0, 0, 8],
        nitrogen_dioxide: [7, 6, 7, 0, 0, -1],
        sulphur_dioxide: [0, 0, 8, 0, 0, 2],
        carbon_monoxide: [238, 234, 0, 0, 0, 252]
    };
    const air = await fetchAir(
        place,
        serves({ current, hourly }, (url) => {
            assert.equal(url.hostname, 'air-quality-api.open-meteo.com');
            assert.equal(url.searchParams.get('forecast_hours'), '24');
            assert.equal(url.searchParams.get('current'), url.searchParams.get('hourly'));
            assert.equal(url.searchParams.get('hourly').split(',').length, 7);
        })
    );
    assert.equal(air.updatedAt, start);
    assert.equal(air.carbonMonoxide, 234);
    assert.deepEqual(
        air.hourly.map((point) => point.time),
        [start, start + HOUR, start + 3 * HOUR]
    );
    assert.deepEqual(air.hourly[0].concentrations, { pm25: 3, pm10: 4, o3: 5, no2: 6, so2: 0, co: 234 });
    assert.equal(air.hourly[1].value, null);
    assert.equal(air.hourly[1].concentrations.pm25, 1);
    assert.equal(air.hourly[1].concentrations.o3, null);
    assert.equal(air.hourly[2].concentrations.pm25, null);
    assert.equal(air.hourly[2].concentrations.no2, null);
    hourly.pm10.pop();
    const shortened = await fetchAir(place, serves({ current, hourly }));
    assert.equal(shortened.hourly[0].concentrations.pm10, null);
    assert.equal(shortened.hourly[0].concentrations.co, 234);
    current.european_aqi = 1e20;
    await assert.rejects(fetchAir(place, serves({ current })));
    current.european_aqi = null;
    await assert.rejects(fetchAir(place, serves({ current })));
});

test('marine allows a calm sea and negative sea level but never substitutes future or stale waves', async () => {
    const now = Math.floor(Date.now() / 1000);
    const current = {
        time: now,
        wave_height: 0,
        wave_period: 3.4,
        wave_direction: 325,
        sea_level_height_msl: -0.6,
        ocean_current_velocity: 2.4,
        sea_surface_temperature: -1.2
    };
    const hourly = { time: [now + 60, now - 300, now - 4000, now - 300], wave_height: [1.1, 1.2, 1.3, 1.4] };
    const marine = await fetchMarine(
        place,
        serves({ current, hourly }, (url) => {
            assert.equal(url.hostname, 'marine-api.open-meteo.com');
            assert.equal(url.searchParams.get('cell_selection'), 'sea');
            assert.equal(url.searchParams.get('past_hours'), '1');
            assert.equal(url.searchParams.get('forecast_hours'), '25');
        })
    );
    assert.equal(marine.waveHeight, 0);
    assert.equal(marine.wavePeriod, 3.4);
    assert.equal(marine.seaLevelHeight, -0.6);
    assert.equal(marine.seaSurfaceTemperature, -1.2);
    assert.equal(marine.oceanCurrentVelocity, 2.4);
    assert.deepEqual(
        marine.hourly.map((p) => p.waveHeight),
        [1.3, 1.2, 1.1]
    );
    current.wave_height = null;
    const fallback = await fetchMarine(place, serves({ current, hourly }));
    assert.equal(fallback.updatedAt, now - 300);
    assert.equal(fallback.waveHeight, 1.2);
    assert.equal(fallback.wavePeriod, null);
    hourly.wave_height = [1.1, null, 1.3, -1];
    assert.equal(await fetchMarine(place, serves({ current, hourly })), null);
});

const city = {
    id: 1808926,
    name: '杭州',
    country: '中国',
    country_code: 'CN',
    admin1: '浙江',
    admin2: '杭州市',
    latitude: 30.29365,
    longitude: 120.16142,
    timezone: 'Asia/Shanghai',
    feature_code: 'PPLA'
};

test('Chinese province and city suffixes disambiguate names and allow the index spelling', async () => {
    const calls = [];
    const matches = await searchCities(' 中国 浙江省 杭州市 ', {
        fetcher: async (url) => {
            const { hostname, searchParams } = new URL(url);
            assert.equal(hostname, 'geocoding-api.open-meteo.com');
            assert.equal(searchParams.get('language'), 'zh');
            assert.equal(searchParams.get('countryCode'), 'CN');
            const name = searchParams.get('name');
            calls.push(name);
            if (name === '杭州市') return response({ generationtime_ms: 0.2 });
            return response({
                results: [city, { ...city, id: 2, admin1: '四川' }, { ...city, latitude: null }, city]
            });
        }
    });
    assert.deepEqual(calls, ['杭州市', '杭州']);
    assert.deepEqual(matches, [
        {
            id: 'geo-1808926',
            countryCode: 'CN',
            name: '杭州',
            administrativeArea: '浙江',
            country: '中国',
            latitude: city.latitude,
            longitude: city.longitude,
            timezoneIdentifier: 'Asia/Shanghai'
        }
    ]);
});

test('an exact town match cannot hide the same-name provincial capital', async () => {
    const matches = await searchCities('长沙', {
        fetcher: async (url) => {
            const name = new URL(url).searchParams.get('name');
            const result =
                name === '长沙'
                    ? { ...city, id: 1, name, feature_code: 'PPLA4', admin1: '重庆市', admin2: '重庆市' }
                    : { ...city, id: 2, name, feature_code: 'PPLA', admin1: '湖南', admin2: '长沙市' };
            return response({ results: [result] });
        }
    });
    assert.deepEqual(
        matches.map((row) => row.administrativeArea),
        ['湖南', '重庆市']
    );
});

test('district and exonym lookups constrain the region and avoid unrelated landmarks', async () => {
    const rows = [
        { ...city, name: '浦东新区', admin1: '上海市' },
        { ...city, id: 3, name: '浦东', admin1: '浙江' }
    ];
    const district = await searchCities(
        '上海市浦东新区',
        serves({ results: rows }, (url) => {
            assert.equal(url.searchParams.get('name'), '浦东新区');
        })
    );
    assert.equal(district.length, 1);
    assert.equal(district[0].name, '浦东新区');
    const london = { ...city, country_code: 'GB', name: '倫敦', timezone: 'Europe/London' };
    const names = await searchCities(
        '伦敦',
        serves({ results: [london, { ...london, id: 9, name: 'London Bridge' }] }, (url) => {
            assert.equal(url.searchParams.get('name'), 'London');
            assert.equal(url.searchParams.get('countryCode'), 'GB');
        })
    );
    assert.deepEqual(
        names.map((row) => row.name),
        ['伦敦']
    );
    assert.deepEqual(await searchCities('  ', { fetcher: assert.fail }), []);
    assert.deepEqual(await searchCities('No Such Place', serves({ generationtime_ms: 0 })), []);
    await assert.rejects(searchCities('Broken', serves({})));
    await assert.rejects(searchCities('Broken', serves({ results: [{ ...city, timezone: 'No/Zone' }] })));
});

test('request rejects invalid coordinates, non-2xx, malformed JSON and service errors', async () => {
    await assert.rejects(fetchForecast({ ...place, latitude: 90.01 }, { fetcher: assert.fail }), RangeError);
    await assert.rejects(fetchMarine({ ...place, longitude: null }, { fetcher: assert.fail }), RangeError);
    await assert.rejects(fetchAir(place, { fetcher: async () => ({ ok: false, status: 429 }) }), /429/);
    await assert.rejects(
        fetchForecast(place, { fetcher: async () => ({ ok: true, json: () => JSON.parse('{') }) }),
        SyntaxError
    );
    await assert.rejects(searchCities('Paris', serves({ error: true, reason: 'bad request' })));
});

test('cancellation prevents fetch, stops in-flight work, and releases listeners after success', async () => {
    const controller = new AbortController();
    controller.abort();
    await assert.rejects(fetchForecast(place, { signal: controller.signal, fetcher: assert.fail }), {
        name: 'AbortError'
    });
    const inflight = new AbortController();
    let networkSignal;
    const pending = fetchMarine(place, {
        signal: inflight.signal,
        fetcher: async (_, init) => {
            networkSignal = init.signal;
            return new Promise(() => {});
        }
    });
    inflight.abort();
    await assert.rejects(pending, { name: 'AbortError' });
    assert.equal(networkSignal.aborted, true);
    const done = new AbortController();
    await searchCities('Paris', {
        signal: done.signal,
        fetcher: async (_, init) => {
            networkSignal = init.signal;
            return response({ results: [] });
        }
    });
    done.abort();
    assert.equal(networkSignal.aborted, false);
});

test('timeout aborts stalled body reads even if the fetcher ignores abort', async () => {
    let networkSignal;
    const pending = fetchAir(place, {
        timeoutMs: 10,
        fetcher: async (_, init) => {
            networkSignal = init.signal;
            return { ok: true, json: () => new Promise(() => {}) };
        }
    });
    await assert.rejects(pending, { name: 'TimeoutError' });
    assert.equal(networkSignal.aborted, true);
});
