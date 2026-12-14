#include "model.hpp"
#include <cctype>
#include <cstdio>
#include <sstream>

namespace rayn {

Condition condition(int code) {
    switch (code) {
    case 0:
        return Condition::sun;
    case 1:
        return Condition::part;
    case 2:
        return Condition::cloud;
    case 3:
        return Condition::overcast;
    case 45:
    case 48:
        return Condition::fog;
    case 51:
    case 53:
    case 55:
        return Condition::drizzle;
    case 56:
    case 57:
    case 66:
    case 67:
        return Condition::ice;
    case 61:
    case 63:
    case 65:
        return Condition::rain;
    case 80:
    case 81:
    case 82:
        return Condition::showers;
    case 71:
    case 73:
    case 75:
    case 77:
    case 85:
    case 86:
        return Condition::snow;
    case 95:
        return Condition::thunder;
    case 96:
    case 99:
        return Condition::hail;
    default:
        return Condition::unknown;
    }
}

const char* caption(int code, bool day) {
    switch (code) {
    case 0:
        return day ? "晴" : "晴夜";
    case 1:
        return "大部晴朗";
    case 2:
        return "多云";
    case 3:
        return "阴";
    case 45:
        return "雾";
    case 48:
        return "雾凇";
    case 51:
    case 53:
    case 55:
        return "毛毛雨";
    case 56:
    case 57:
    case 66:
    case 67:
        return "冻雨";
    case 61:
        return "小雨";
    case 63:
        return "中雨";
    case 65:
        return "大雨";
    case 71:
        return "小雪";
    case 73:
        return "中雪";
    case 75:
        return "大雪";
    case 77:
        return "雪粒";
    case 80:
    case 81:
        return "阵雨";
    case 82:
        return "强阵雨";
    case 85:
    case 86:
        return "阵雪";
    case 95:
        return "雷雨";
    case 96:
    case 99:
        return "雷雨伴冰雹";
    default:
        return "天气未知";
    }
}

const char* airGrade(int value) {
    static const char* grades[] = {"优", "良", "中等", "较差", "很差", "极差"};
    return value == missing ? "—" : grades[std::clamp((value - 1) / 20, 0, 5)];
}
const char* windDirection(int degrees) {
    static const char* directions[] = {"北", "东北", "东", "东南", "南", "西南", "西", "西北"};
    return degrees < 0 ? "—" : directions[((degrees + 22) / 45) % 8];
}
std::string weekday(int index) {
    static const char* days[] = {"周日", "周一", "周二", "周三", "周四", "周五", "周六"};
    return index < 0 || index > 6 ? "—" : days[index];
}

// All dates come from the forecast grid in the selected place's local time.
// Never convert them through the PC's current UTC offset or time zone.
int weekdayOf(const std::string& iso) {
    int y, m, d;
    if (iso.size() < 10 || iso[4] != '-' || iso[7] != '-' ||
        std::sscanf(iso.c_str(), "%4d-%2d-%2d", &y, &m, &d) != 3 || y < 1900 || m < 1 || m > 12 || d < 1)
        return -1;
    const bool leap = !(y % 400) || (!(y % 4) && y % 100);
    const int lengths[] = {31, 28 + leap, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    if (d > lengths[m - 1])
        return -1;
    const int offsets[] = {0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4};
    if (m < 3)
        --y;
    return (y + y / 4 - y / 100 + y / 400 + offsets[m - 1] + d) % 7;
}

std::string number(int value) {
    return value == missing ? "—" : std::to_string(value);
}
std::string percent(int value) {
    return value == missing ? "—" : number(value) + "%";
}
std::string temperature(double celsius, bool fahrenheit) {
    if (celsius == missing)
        return "—";
    return number(int(std::lround(fahrenheit ? celsius * 1.8 + 32 : celsius))) + "°";
}
std::string clockTime(const std::string& iso) {
    return iso.size() >= 16 ? iso.substr(11, 5) : "—";
}

static std::string coordinates(const Place& place) {
    auto format = [&place](double v) {
        // A device fix is already coarse. Keep local directory coordinates
        // for small districts, which may share the same forecast grid cell.
        char buf[32];
        std::snprintf(buf, sizeof(buf), place.device() ? "%.2f" : "%.5f", v);
        return std::string(buf);
    };
    return "latitude=" + format(place.latitude) + "&longitude=" + format(place.longitude) + "&timezone=auto";
}

std::string queryWeather(const Place& p) {
    return "/v1/forecast?" + coordinates(p) +
           "&forecast_days=10"
           "&current=temperature_2m,apparent_temperature,weather_code,relative_humidity_2m,"
           "wind_speed_10m,wind_direction_10m,is_day,surface_pressure,visibility"
           "&hourly=temperature_2m,weather_code,is_day,precipitation_probability"
           "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,"
           "sunrise,sunset,uv_index_max,wind_speed_10m_max,precipitation_sum";
}
std::string queryAir(const Place& p) {
    return "/v1/air-quality?" + coordinates(p) + "&current=european_aqi,pm2_5,pm10";
}

std::string encode(const std::string& value) {
    static const char hex[] = "0123456789ABCDEF";
    std::string result;
    for (unsigned char ch : value) {
        if ((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') || ch == '-' ||
            ch == '_' || ch == '.' || ch == '~')
            result += ch;
        else {
            result += '%';
            result += hex[ch >> 4];
            result += hex[ch & 15];
        }
    }
    return result;
}
std::string queryCities(const std::string& term) {
    return "/v1/search?name=" + encode(term) + "&count=10&language=zh&format=json";
}

std::string compact(const std::string& name) {
    std::string out;
    for (unsigned char ch : name) {
        if (ch <= ' ' || ch == '-' || ch == '\'')
            continue;
        out.push_back(ch >= 'A' && ch <= 'Z' ? ch + 32 : ch);
    }
    return out;
}

Directory::Directory(const std::string& tsv) {
    std::istringstream input(tsv);
    std::string line;
    entries.reserve(3400);
    while (std::getline(input, line)) {
        std::istringstream parts(line);
        std::string id, name, area, lat, lon, primary, pinyin, context, aliases, kind;
        if (!std::getline(parts, id, '\t') || !std::getline(parts, name, '\t') ||
            !std::getline(parts, area, '\t') || !std::getline(parts, lat, '\t') ||
            !std::getline(parts, lon, '\t') || !std::getline(parts, primary, '\t') ||
            !std::getline(parts, pinyin, '\t') || !std::getline(parts, context, '\t') ||
            !std::getline(parts, aliases, '\t') || !std::getline(parts, kind))
            continue;
        Place place{id, name, area, std::strtod(lat.c_str(), nullptr), std::strtod(lon.c_str(), nullptr)};
        if (!place.valid())
            continue;
        if (kind == "preset")
            favorites.push_back(place);
        entries.push_back({std::move(place), primary, pinyin, context, aliases, kind == "district"});
    }
}

std::vector<Place> Directory::search(const std::string& raw, size_t limit) const {
    const auto term = compact(raw);
    if (term.empty()) {
        auto result = favorites;
        if (result.size() > limit)
            result.resize(limit);
        return result;
    }
    std::vector<std::pair<int, size_t>> ranked;
    for (size_t i = 0; i < entries.size(); ++i) {
        const auto& e = entries[i];
        const auto& name = e.place.name;
        int rank;
        if (term == name || term == e.key || term == e.pinyin)
            rank = 0;
        else if (e.aliases.find("|" + term + "|") != std::string::npos)
            rank = 1;
        else if (!e.key.compare(0, term.size(), term) || !e.pinyin.compare(0, term.size(), term))
            rank = 2;
        else if (e.context.find(term) != std::string::npos || e.aliases.find(term) != std::string::npos)
            rank = 3;
        else if (e.key.find(term) != std::string::npos || e.pinyin.find(term) != std::string::npos)
            rank = 4;
        else
            continue;
        ranked.emplace_back(rank * 2 + e.district, i);
    }
    std::sort(ranked.begin(), ranked.end());
    std::vector<Place> result;
    for (auto& match : ranked) {
        if (result.size() >= limit)
            break;
        const auto& place = entries[match.second].place;
        // Merge the standard shortcuts with the equivalent municipality.
        if (std::none_of(result.begin(), result.end(), [&](const Place& p) {
                return place.name == p.name && std::abs(place.latitude - p.latitude) < .15 &&
                       std::abs(place.longitude - p.longitude) < .15;
            }))
            result.push_back(place);
    }
    return result;
}
} // namespace rayn
