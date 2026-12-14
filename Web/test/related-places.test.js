import test from 'node:test';
import assert from 'node:assert/strict';
import { searchRemoteCities } from '../src/weather.js';
import { schoolFor } from '../src/related-places.js';

const place = (id, name, country_code = 'US', feature_code = 'PPL') => ({
    id, name, country_code, feature_code, latitude: 43, longitude: -80,
    admin1: 'North', country: country_code, population: 123456, timezone: 'America/Toronto'
});
const ok = (data) => Response.json(data);

test('ordinary namesakes keep their countries and use a single request', async () => {
    let calls = 0;
    const places = await searchRemoteCities('Sampleton', {
        fetcher: async (target) => {
            calls++;
            assert.equal(new URL(target).pathname, '/v1/search');
            return ok({ results: [place(1, 'Sampleton', 'CA'), place(2, 'Sampleton'),
                place(3, 'Sampleton', 'US', 'ADM1'), place(4, 'Sampleton', 'US', 'AIRP')] });
        }
    });
    assert.equal(calls, 1);
    assert.deepEqual(places.map((p) => p.countryCode), ['CA', 'US']);
});

test('suggestions use public IDs and attach labels only to verified city results', async () => {
    const items = [1, 2, 3, 4].map((id) => ({
        status: id === 4 ? 'inactive' : 'active', types: ['education'],
        external_ids: [{ type: 'wikidata', all: ['Q' + id] }],
        names: [{ types: ['ror_display'], value: 'Testvale University ' + id }],
        locations: [{ geonames_id: id, geonames_details: { name: 'Town ' + id, country_code: 'US' } }]
    }));
    const calls = [];
    const places = await searchRemoteCities('Testvale', { fetcher: async (target, options) => {
        const { hostname, pathname, searchParams: params } = new URL(target);
        assert.equal(options.credentials, 'omit');
        assert.equal(options.referrerPolicy, 'no-referrer');
        if (pathname === '/v1/search') return ok({ results: [place(13, 'Testvale', 'US', 'ADM1')] });
        if (params.get('action') === 'query') {
            return ok({ query: { search: ['Q1', 'Q2', 'Q3', 'Q4', 'other'].map((title) => ({ title })) } });
        }
        if (params.get('action') === 'wbgetentities') return ok({ entities: {} });
        if (hostname === 'api.ror.org') {
            assert.equal(params.get('query.advanced'), 'external_ids.all:(Q1 OR Q2 OR Q3 OR Q4)');
            assert.ok(!target.includes('Testvale'));
            return ok({ items });
        }
        const id = Number(params.get('id'));
        calls.push(id);
        return ok(place(id, 'Town ' + id, id === 3 ? 'CA' : 'US'));
    } });
    assert.deepEqual(calls, [1, 2, 3]);
    assert.deepEqual(places.map((p) => p.name), ['Town 1', 'Town 2']);
    assert.equal(schoolFor(places[0]).school, 'Testvale University 1');
    assert.doesNotMatch(JSON.stringify(places), /Testvale/);
});

test('a missing directory cannot hide a town found by the geocoder', async () => {
    const places = await searchRemoteCities('Testvale', { fetcher: async (target) =>
        new URL(target).pathname === '/v1/search'
            ? ok({ results: [{ ...place(1, 'Testvale'), population: 2000 }] })
            : new Response(null, { status: 429 }) });
    assert.equal(places[0].name, 'Testvale');
});
