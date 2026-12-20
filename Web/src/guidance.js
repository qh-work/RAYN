import { valid } from './format.js';
import { fresh } from './snapshot.js';

const HOUR = 3600;
const freezing = [56, 57, 66, 67];
const snow = [71, 73, 75, 77, 85, 86];
const thunder = [95, 96, 99];
const rain = [51, 53, 55, 61, 63, 65, 80, 81, 82];
const strongWind = (r) => r.windGust >= 60 || r.windSpeed >= 50;
const wet = (r) => rain.includes(r.weatherCode) || r.precipitation > 0 || r.precipitationProbability >= 60;
const snowy = (r) => snow.includes(r.weatherCode) || r.snowfall > 0;

// Work in elapsed seconds, including across a local midnight or a DST fold.
// Skip the already-started hourly bucket. It is not the current observation.
export function nearTerm({ d, hours = [], days = [], now, expired }) {
    if (!d?.current || expired || !fresh(d, now)) return null;
    const future = hours.filter((r) => !r.missing && r.time > now && r.time <= now + 6 * HOUR);
    const whole =
        future.length === 6 &&
        future[0].time - now <= HOUR &&
        future.every((r, i) => !i || r.time - future[i - 1].time === HOUR);
    return { current: d.current, observed: d.updatedAt, future, whole, today: days[0] };
}

export function outfit(feelsLike, temperature) {
    const apparent = valid(feelsLike);
    const value = apparent ? feelsLike : temperature;
    if (!valid(value)) return null;
    const band = [8, 16, 24, 29].filter((threshold) => value >= threshold).length;
    const [what, why] = [
        ['厚外套或羽绒服', '内搭保暖层，长时间在户外可加围巾和手套。'],
        ['夹克或薄外套', '里面穿一件长袖，进到室内可以脱去外套。'],
        ['长袖或薄外套', '选容易穿脱的轻薄衣物，活动时方便减一层。'],
        ['短袖或轻薄长袖', '选轻薄、排汗的面料，避免穿得太闷。'],
        ['透气夏装', '宜穿宽松、浅色的衣物，出门带水，避开暴晒。']
    ][band];
    return { apparent, value, what, why };
}

export function clothingAdvice(window) {
    if (!window) return null;
    const { current, future, today } = window;
    const base = outfit(current.feelsLike, current.temperature);
    if (!base) return null;
    const points = [current, ...future];
    const tips = [];
    const first = (when, text) => {
        const point = points.find(when);
        if (point) tips.push({ time: point === current ? null : point.time, text });
    };
    const storm = (r) => thunder.includes(r.weatherCode);
    const ice = (r) => freezing.includes(r.weatherCode);
    const windy = (r) => r.windSpeed >= 30 || r.windGust >= 40;
    first(storm, '有雷暴时先到室内躲避，暂停户外活动。');
    first(ice, '冻雨易使路面结冰，穿防滑鞋，尽量减少外出。');
    first(snowy, '穿保暖防水鞋，外层选带帽的防风外套。');
    first(windy, '风力较大，选能收紧领口和袖口的防风外套。');
    if (!points.some((r) => storm(r) || ice(r) || snowy(r))) {
        first(
            wet,
            points.some(windy)
                ? '可能有降水，准备带帽雨衣和防水鞋。'
                : '可能有降水，随身带伞，鞋子选防滑鞋底。'
        );
    }
    if (valid(today?.high) && valid(today?.low) && today.high - today.low >= 10)
        tips.push({ range: today, text: '早晚温差大，分层穿搭，随气温增减衣物。' });
    first((r) => r.uvIndex >= 3, '户外注意防晒，戴遮阳帽或穿防晒长袖。');
    const start = (tip) => (tip.range ? Infinity : (tip.time ?? 0));
    tips.sort((a, b) => start(a) - start(b));
    return { ...base, tips };
}

// One entry per hazard, with separate times for disjoint forecast runs.
// This list is computed from weather readings only. It never creates an
// official warning, severity colour, issue date or cancellation.
const risks = [
    ['雷暴伴冰雹', (r) => [96, 99].includes(r.weatherCode), '进入坚固建筑物内，避开窗户和玻璃顶棚。'],
    ['雷暴', (r) => r.weatherCode === 95, '暂停户外活动，进入室内，远离水面和孤立的树木。'],
    ['冻雨', (r) => freezing.includes(r.weatherCode), '路面可能结冰，尽量推迟出行，步行时注意防滑。'],
    ['强降雨', (r) => [65, 82].includes(r.weatherCode), '避开低洼路段和下穿通道，不要涉水通过。'],
    ['强降雪', (r) => [75, 86].includes(r.weatherCode), '注意积雪和结冰，减少驾车出行，步行时穿防滑鞋。'],
    ['大风', strongWind, '远离临时搭建物和高处悬挂物，收好阳台物品。'],
    ['高温', (r) => r.temperature >= 35, '减少高温时段的户外活动，到阴凉处休息并及时补水。'],
    ['低温', (r) => valid(r.temperature) && r.temperature <= -10, '减少长时间户外停留，保护好耳朵、手和脚。'],
    [
        '低能见度',
        (r) => valid(r.visibility) && r.visibility >= 0 && r.visibility < 1,
        '能见度较低，尽量推迟驾车出行，行车时减速并保持车距。'
    ]
];

export function weatherRisks(window) {
    if (!window) return null;
    const { current, future, observed, whole } = window;
    const complete =
        whole &&
        [current, ...future].every((r) =>
            [r.weatherCode, r.temperature, r.visibility, r.windSpeed, r.windGust].every(valid)
        );
    const items = [];
    for (const [title, test, action] of risks) {
        const active = test(current);
        const points = future.filter(test);
        if (!active && !points.length) continue;
        const runs = [];
        for (const { time } of points) {
            const last = runs[runs.length - 1];
            if (last && last.end + HOUR === time) last.end = time;
            else runs.push({ start: time, end: time });
        }
        items.push({ title, action, active, observed, runs, points: active ? [current, ...points] : points });
    }
    const first = (item) => (item.active ? observed : item.runs[0].start);
    items.sort((a, b) => first(a) - first(b));
    return { items, complete };
}
