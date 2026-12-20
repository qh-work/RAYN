#include "advice.hpp"
#include "official.hpp"

namespace rayn {
namespace {
bool digits(const std::string& s) {
    return !s.empty() && std::all_of(s.begin(), s.end(), [](char c) { return c >= '0' && c <= '9'; });
}
} // namespace

std::string mainlandCode(const Place& place) {
    if (place.device() || (!place.countryCode.empty() && place.countryCode != "CN"))
        return {};
    if (place.id == "shanghai")
        return "310000";
    if (place.id == "beijing")
        return "110000";
    if (place.id == "shenzhen")
        return "440300";
    if (place.id == "hangzhou")
        return "330100";
    if ((place.id.size() == 9 || place.id.size() == 12) && !place.id.compare(0, 3, "cn-") &&
        digits(place.id.substr(3))) {
        const auto region = (place.id[3] - '0') * 10 + place.id[4] - '0';
        if ((region >= 11 && region <= 15) || (region >= 21 && region <= 23) ||
            (region >= 31 && region <= 37) || (region >= 41 && region <= 46) ||
            (region >= 50 && region <= 54) || (region >= 61 && region <= 65))
            return place.id.substr(3);
    }
    return {};
}

bool useNWS(const Place& p) {
    // A bounding box includes parts of Canada and Mexico. Don't guess the
    // country of a device fix or a remote result without country metadata.
    if (!p.valid() || p.device())
        return false;
    if (!p.countryCode.empty())
        return p.countryCode == "US";
    constexpr const char country[] = " · 美国";
    return p.id == "newyork" || p.id == "losangeles" || p.area == "美国" ||
           (p.area.size() >= sizeof(country) - 1 &&
            !p.area.compare(p.area.size() - sizeof(country) + 1, sizeof(country) - 1, country));
}

int clothingLevel(double t) {
    return t == missing ? -1 : t < 8 ? 0 : t < 16 ? 1 : t < 24 ? 2 : t < 29 ? 3 : 4;
}
const char* clothingName(double t) {
    constexpr const char* names[] = {
        "—", "厚外套或羽绒服", "夹克或薄外套", "长袖或薄外套", "短袖或轻薄长袖", "透气夏装"};
    return names[clothingLevel(t) + 1];
}

bool freshObservation(const Weather& w, int64_t now) {
    if (!w.valid() || w.offset < -50400 || w.offset > 50400)
        return false;
    const auto stamp = w.now.epoch ? w.now.epoch : parseCAPTime(w.now.time + ":00Z");
    const auto age = now - (w.now.epoch ? stamp : stamp - w.offset);
    return stamp && age >= -300 && age < 7200;
}

Advice adviceFor(const Weather& w) {
    if (!w.valid())
        return {};
    Advice a;
    const auto& current = w.now;
    const auto& today = w.days.front();
    const double feels = w.feels == missing ? current.temp : w.feels;
    const int level = clothingLevel(feels);
    a.outfit = clothingName(feels);
    if (level == 0) {
        a.grade = "寒冷";
        a.layer = feels < 0 ? "内搭保暖层，戴好手套和围巾。" : "早晚较冷，外套里加一件保暖内搭。";
    } else if (level == 1) {
        a.grade = "偏凉";
        a.layer = "外套内搭一件长袖，进屋后方便脱下。";
    } else if (level == 2) {
        a.grade = "舒适";
        a.layer = "轻薄长袖就很合适，怕凉可以带件开衫。";
    } else if (level == 3) {
        a.grade = "温暖";
        a.layer = "选轻薄透气的面料，室内有空调可带件衬衫。";
    } else {
        a.grade = "炎热";
        a.layer = "穿宽松、透气的衣物，外出注意补水。";
    }

    bool storm = false, ice = false, snow = false, wet = false, windy = false, sunny = false;
    bool complete = true;
    // Use elapsed time across DST boundaries. Legacy snapshots only have a
    // local time, so compare their wall clocks as before.
    const int64_t base = current.epoch ? current.epoch : parseCAPTime(current.time + ":00Z");
    const auto consider = [&](const Hour& h, bool now) {
        const auto type = condition(h.code);
        storm |= type == Condition::thunder || type == Condition::hail;
        ice |= type == Condition::ice;
        snow |= type == Condition::snow;
        wet |=
            h.rain >= 60 || type == Condition::rain || type == Condition::showers || type == Condition::drizzle;
        const auto wind = h.wind == missing && now ? w.wind : h.wind;
        const auto visibility = h.visibility == missing && now ? w.visibility : h.visibility;
        complete &= h.code >= 0 && h.temp != missing && wind != missing && h.gust != missing &&
                    visibility != missing && (now || h.rain != missing);
        windy |= h.gust >= 40 || wind >= 30;
        sunny |= h.uv >= 3;
        const auto add = [&](const char* title, const char* action) {
            if (std::none_of(a.risks.begin(), a.risks.end(), [&](const Risk& r) { return r.title == title; })) {
                const std::string when =
                    now ? "现在"
                        : (h.time.compare(0, 10, current.time, 0, 10) ? "明天 " : "") + clockTime(h.time);
                a.risks.push_back({title, when, action});
            }
        };
        if (h.code == 96 || h.code == 99)
            add("雷暴伴冰雹", "到坚固建筑内避险，远离窗户。");
        else if (h.code == 95)
            add("雷暴", "暂停户外活动，到室内避雷。");
        if (type == Condition::ice)
            add("冻雨", "留意路面结冰，减少不必要的出行。");
        if (h.code == 65 || h.code == 82)
            add("强降雨", "避开低洼路段，不要涉水通行。");
        if (h.code == 75 || h.code == 86)
            add("强降雪", "注意道路积雪，出行预留更多时间。");
        if (h.gust >= 60 || wind >= 50)
            add("大风", "远离临时搭建物和树下，收好阳台物品。");
        if (h.temp >= 35)
            add("高温", "避开高温时段，及时补水。");
        if (h.temp != missing && h.temp <= -10)
            add("低温", "注意防寒保暖，减少长时间户外停留。");
        if (visibility >= 0 && visibility < 1000)
            add("低能见度", "放慢车速，增加与前车的距离。");
    };
    consider(current, true);
    int64_t last = base;
    for (size_t i = 0; i < w.hours.size(); ++i) {
        const auto& h = w.hours[i];
        const auto t = current.epoch ? h.epoch : parseCAPTime(h.time + ":00Z");
        if (!base || !t || t <= base || t > base + 6 * 3600)
            continue;
        if (t > last && a.hours.size() < 6) {
            if (t - last > 3600 || (last != base && t - last != 3600))
                complete = false;
            a.hours.push_back(i);
            last = t;
        } else
            complete = false;
        consider(h, false);
    }
    a.complete = complete && a.hours.size() == 6;
    if (storm)
        a.conditions = "有雷暴风险，先到室内避雷，等雷雨过后再出门。";
    else if (ice || snow)
        a.conditions = "有雨雪或结冰风险，穿防水外套和防滑鞋。";
    else if (windy)
        a.conditions = wet ? "风雨较大，选择带帽防水外套和防水鞋。" : "风力较强，选防风外套，扣好衣领。";
    else if (wet)
        a.conditions =
            current.temp > 1 ? "出门带伞，也可以穿一件轻便的防雨外套。" : "气温较低，穿防水外套和防滑鞋。";
    else if (sunny || (current.day && today.uv >= 6))
        a.conditions = "今天紫外线较强，户外可加宽檐帽和防晒衣。";
    else if (w.wind >= 25)
        a.conditions = "风吹时体感偏凉，外层选防风面料。";
    if (today.low != missing && today.high != missing && today.high - today.low >= 10)
        a.extra = "今天温差较大，分层穿搭，方便随时增减。";
    else if ((sunny || (current.day && today.uv >= 6)) && (wet || windy))
        a.extra = "今天紫外线较强，户外也要注意防晒。";
    return a;
}
} // namespace rayn
