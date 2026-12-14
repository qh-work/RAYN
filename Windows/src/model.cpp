#include "model.hpp"
#include <cstdio>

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
    if (iso.size() < 10 || iso[4] != '-' || iso[7] != '-')
        return -1;
    for (int i : {0, 1, 2, 3, 5, 6, 8, 9})
        if (iso[i] < '0' || iso[i] > '9')
            return -1;
    const auto pair = [&](int i) { return (iso[i] - '0') * 10 + iso[i + 1] - '0'; };
    int y = pair(0) * 100 + pair(2);
    const int m = pair(5), d = pair(8);
    if (y < 1900 || m < 1 || m > 12 || d < 1)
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
           "wind_speed_10m,wind_gusts_10m,wind_direction_10m,is_day,surface_pressure,visibility"
           "&hourly=temperature_2m,weather_code,is_day,precipitation_probability,wind_speed_10m,wind_gusts_10m"
           ",apparent_temperature,visibility,uv_index"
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

} // namespace rayn
