export const icon = (body, cl = '', view = '0 0 32 32', w = 2) =>
    '<svg aria-hidden="true" class="icon ' +
    cl +
    '" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="' +
    w +
    '" viewBox="' +
    view +
    '">' +
    body +
    '</svg>';
export const down = icon('<path d="m7 12 9 9 9-9"/>', 'chevron', '0 0 32 32', 3);
export const chevron = icon('<path d="m12 6 10 10-10 10"/>', 'chevron', '0 0 32 32', 3);
export const arrow = (up = true) =>
    icon(
        up ? '<path d="M16 28V4M6 14 16 4l10 10"/>' : '<path d="M16 4v24M6 18l10 10 10-10"/>',
        '',
        '0 0 32 32',
        2.7
    );
export const gear = icon(
    '<path d="m12.5 5 .8-3h5.4l.8 3 3.2 1.3 2.8-1.6 3.8 3.8-1.6 2.8 1.3 3.1 2.8.9v5.4l-2.8.9-1.3 3.1 1.6 2.8-3.8 3.8-2.8-1.6-3.2 1.3-.8 3h-5.4l-.8-3-3.2-1.3-2.8 1.6-3.8-3.8 1.6-2.8L3 21.6.2 20.7v-5.4l2.8-.9 1.3-3.1-1.6-2.8 3.8-3.8 2.8 1.6Z" transform="translate(2 0) scale(.88)"/><circle cx="16" cy="16" r="5.6"/>'
);
export const wind = icon(
    '<path d="M3 11h13a4 4 0 1 0-4-4M2 16h24a3.5 3.5 0 1 0-3.5-3.5M6 21h11a3.5 3.5 0 1 1-3.5 3.5"/>'
);
export const drop = icon(
    '<path d="M16 2C13 8 6 14 6 20a10 10 0 0 0 20 0c0-6-7-12-10-18Z"/><path d="M11 20a5 5 0 0 0 4 5"/>'
);
export const sunrise = (up) =>
    icon(
        '<path d="M2 23h28M6 28h20M9 20a7 7 0 0 1 14 0M3 13l2 2M29 13l-2 2M8 8l1 2M24 8l-1 2"/>' +
            (up ? '<path d="M16 9V2m-3 3 3-3 3 3"/>' : '<path d="M16 2v7m-3-3 3 3 3-3"/>')
    );
const sunny =
    '<g stroke="#ffda8c" fill="#ffda8c"><circle cx="24" cy="24" r="10.1"/>' +
    Array.from(
        { length: 8 },
        (_, i) => '<path stroke-width="3.2" transform="rotate(' + i * 45 + ' 24 24)" d="M24 3v5"/>'
    ).join('') +
    '</g>';
const moon =
    '<path d="M37 32A18 18 0 0 1 18 5a18 18 0 1 0 23 25Z" stroke="none" fill="#f4f7fb"/><path d="m32 5 1.5 5 5 1.5-5 1.5-1.5 5-1.5-5-5-1.5 5-1.5ZM23 18l1 3 3 1-3 1-1 3-1-3-3-1 3-1Z" stroke="none" fill="#f5f8fc"/>';
const cloud =
    '<path fill="#eff5fc" stroke="none" d="M12 37A9 9 0 0 1 11 19a13 13 0 0 1 25-1 9.5 9.5 0 0 1 0 19Z"/>';
// Keep the WMO groups explicit. A newly added code must never silently
// become a thunderstorm. Reduced visibility qualifies fair weather only.
const families = [
    [[0], 'clear', '晴'],
    [[1], 'mostlyClear', '大致晴朗'],
    [[2], 'partlyCloudy', '多云'],
    [[3], 'cloud', '阴'],
    [[45, 48], 'fog', '雾'],
    [[51, 53, 55], 'drizzle', '毛毛雨'],
    [[56, 57], 'freezing', '冻毛毛雨'],
    [[61, 63, 65], 'rain', '雨'],
    [[66, 67], 'freezing', '冻雨'],
    [[71, 73, 75, 77], 'snow', '雪'],
    [[80, 81, 82], 'rain', '阵雨'],
    [[85, 86], 'snow', '阵雪'],
    [[95], 'storm', '雷雨'],
    [[96, 99], 'hail', '雷阵雨伴冰雹']
];
const weatherCodes = new Map(families.flatMap(([codes, kind, label]) => codes.map((c) => [c, { kind, label }])));
function condition(code, day, visibility) {
    if (Number.isFinite(visibility) && visibility < 5 && code < 45) return { kind: 'fog', label: '低能见度' };
    if (code === 0 && !day) return { kind: 'clear', label: '晴夜' };
    return weatherCodes.get(code) || { kind: 'cloud', label: '天气多变' };
}
export const cond = (code, day = true, visibility) => condition(code, day, visibility).label;

const rain = '<path d="M15 34l-3 8M25 34l-3 8M35 34l-3 8" stroke-width="3.4" stroke="#9de1ff"/>';
const bolt = '<path d="m25 27-8 12h6l-2 8 11-14h-6l2-6" stroke="none" fill="#ffdc91"/>';
const drops = {
    rain,
    drizzle: '<path d="M13 35l-1 3M20 38l-1 3M27 35l-1 3M34 38l-1 3" stroke-width="3" stroke="#9de1ff"/>',
    freezing:
        '<path d="M15 34l-3 8M33 34l-3 8" stroke-width="3.4" stroke="#9de1ff"/><path d="M24 35v.3m-2 7v.3" stroke-width="4"/>',
    snow: '<path d="M14 36v.4M21 41v.4M28 35v.4M36 40v.4" stroke-width="4.5"/>',
    storm: bolt,
    hail: bolt + '<path d="M12 34v.5M35 38v.5" stroke-width="5" stroke="#eaf8ff"/>'
};
export function wx(code, day = true, visibility) {
    const { kind } = condition(code, day, visibility);
    const sky = day ? sunny : moon;
    let body;
    switch (kind) {
        case 'clear':
            body = sky;
            break;
        case 'mostlyClear':
            body =
                '<g transform="translate(12 -1) scale(.76)">' +
                sky +
                '</g><g transform="translate(2 21) scale(.58)">' +
                cloud +
                '</g>';
            break;
        case 'partlyCloudy':
            body =
                '<g transform="translate(14 -2) scale(.7)">' +
                sky +
                '</g><g transform="translate(1 11) scale(.85)">' +
                cloud +
                '</g>';
            break;
        case 'cloud':
            body = cloud;
            break;
        case 'fog':
            body =
                '<g transform="translate(4 -1) scale(.8)">' +
                cloud +
                '</g><path d="M5 34h38M10 40h28" stroke-width="3" stroke="#cad3dd"/>';
            break;
        default:
            body = '<g transform="translate(3 -3) scale(.88)">' + cloud + '</g>' + drops[kind];
    }
    return icon(body, 'wx', '0 0 48 48', 1.5);
}

export const refresh = icon('<path d="M27 13a11.5 11.5 0 1 0 .2 6M27 4v9h-9"/>');
export const close = icon('<path d="m7 7 18 18M25 7 7 25"/>');
export const pin = icon('<path d="m3 13 26-10-10 26-4-12Z"/>');
export const star = (on = false) =>
    icon(
        `<path d="m16 2 4 9 10 .9-7.5 6.7 2.1 10.2-8.6-5.2-8.6 5.2 2.1-10.2L2 11.9 12 11Z" fill="${on ? 'currentColor' : 'none'}"/>`
    );
export const tabIcons = {
    home: icon(
        '<circle cx="16" cy="16" r="6"/><path d="M16 2v4M16 26v4M2 16h4M26 16h4M6 6l3 3m14 14 3 3M26 6l-3 3M6 26l3-3"/>'
    ),
    hourly: icon('<circle cx="16" cy="16" r="12"/><path d="M16 8v8l6 3"/>'),
    daily: icon(
        '<rect x="4" y="6" width="24" height="22" rx="4"/><path d="M4 12h24M10 3v6M22 3v6M10 18h1m4 0h1m4 0h1m-11 5h1m4 0h1"/>'
    ),
    radar: icon(
        '<circle cx="16" cy="16" r="13"/><path d="M16 16 25 7M22 13a7 7 0 1 1-5-4"/><circle cx="16" cy="16" r="1.5" fill="currentColor"/>'
    ),
    sky: sunrise(false)
};
