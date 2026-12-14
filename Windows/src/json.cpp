#include "model.hpp"
#include <nlohmann/json.hpp>

namespace rayn {
namespace {
using json = nlohmann::json;
constexpr size_t scalar = size_t(-1);
const json& field(const json& obj, const char* key, size_t i = scalar) {
    static const json empty;
    const auto it = obj.find(key);
    if (it == obj.end())
        return empty;
    if (i == scalar)
        return *it;
    if (!it->is_array() || i >= it->size())
        return empty;
    return (*it)[i];
}
double read(const json& obj, const char* key, double lo, double hi, size_t i = scalar) {
    auto& value = field(obj, key, i);
    if (!value.is_number())
        return missing;
    const double v = value.get<double>();
    return (v >= lo && v <= hi) ? v : missing;
}
int integer(const json& obj, const char* key, int lo, int hi, size_t i = scalar) {
    return int(std::lround(read(obj, key, lo, hi, i)));
}
bool flag(const json& obj, const char* key) {
    auto& v = field(obj, key);
    return v.is_boolean() && v.get<bool>();
}
std::string text(const json& obj, const char* key, size_t i = scalar) {
    auto& v = field(obj, key, i);
    if (!v.is_string())
        return {};
    auto s = v.get<std::string>();
    if (s.size() > 256 || std::any_of(s.begin(), s.end(), [](unsigned char c) { return c < 32; }))
        return {};
    return s;
}
bool validTime(const std::string& s) {
    if (s.size() != 16 || s[10] != 'T' || s[13] != ':' || weekdayOf(s) < 0)
        return false;
    for (int i : {11, 12, 14, 15})
        if (s[i] < '0' || s[i] > '9')
            return false;
    return s.substr(11, 2) < "24" && s.substr(14, 2) < "60";
}
Hour parseHour(const json& row, size_t i = scalar) {
    Hour h;
    h.time = text(row, "time", i);
    h.temp = read(row, "temperature_2m", -110, 80, i);
    h.code = integer(row, "weather_code", 0, 99, i);
    h.rain = integer(row, "precipitation_probability", 0, 100, i);
    h.wind = read(row, "wind_speed_10m", 0, 600, i);
    h.gust = read(row, "wind_gusts_10m", 0, 600, i);
    h.apparent = read(row, "apparent_temperature", -160, 140, i);
    h.visibility = read(row, "visibility", 0, 1000000, i);
    h.uv = read(row, "uv_index", 0, 40, i);
    h.day = integer(row, "is_day", 0, 1, i) != 0;
    return h;
}
Place readPlace(const json& row, std::string id, std::string area) {
    return {std::move(id),
            text(row, "name"),
            std::move(area),
            read(row, "latitude", -90, 90),
            read(row, "longitude", -180, 180),
            text(row, "country_code")};
}
} // namespace

Weather parseWeather(const std::string& body) {
    const auto root = json::parse(body, nullptr, false);
    const auto& current = field(root, "current");
    const auto& hourly = field(root, "hourly");
    const auto& daily = field(root, "daily");
    Weather w;
    w.now = parseHour(current);
    if (!validTime(w.now.time) || w.now.temp == missing)
        return {};
    w.offset = integer(root, "utc_offset_seconds", -50400, 50400);
    w.feels = w.now.apparent;
    w.humidity = integer(current, "relative_humidity_2m", 0, 100);
    w.wind = integer(current, "wind_speed_10m", 0, 600);
    w.direction = integer(current, "wind_direction_10m", 0, 360);
    w.pressure = integer(current, "surface_pressure", 200, 1200);
    w.visibility = integer(current, "visibility", 0, 1000000);
    w.days.reserve(10);
    w.hours.reserve(25);
    const auto today = w.now.time.substr(0, 10);
    for (size_t i = 0; i < std::min<size_t>(16, field(daily, "time").size()) && w.days.size() < 10; ++i) {
        Day d;
        d.date = text(daily, "time", i);
        d.weekday = weekdayOf(d.date);
        if (d.date.size() != 10 || d.weekday == -1 || d.date < today ||
            (!w.days.empty() && d.date <= w.days.back().date))
            continue;
        d.low = read(daily, "temperature_2m_min", -110, 80, i);
        d.high = read(daily, "temperature_2m_max", -110, 80, i);
        if (d.low != missing && d.high != missing && d.low > d.high)
            d.low = d.high = missing;
        d.rain = integer(daily, "precipitation_probability_max", 0, 100, i);
        d.code = integer(daily, "weather_code", 0, 99, i);
        d.uv = integer(daily, "uv_index_max", 0, 40, i);
        d.maxWind = integer(daily, "wind_speed_10m_max", 0, 600, i);
        d.precipitation = read(daily, "precipitation_sum", 0, 3000, i);
        d.sunrise = text(daily, "sunrise", i);
        d.sunset = text(daily, "sunset", i);
        if (!validTime(d.sunrise))
            d.sunrise.clear();
        if (!validTime(d.sunset))
            d.sunset.clear();
        d.trend.reserve(25);
        w.days.push_back(std::move(d));
    }
    if (w.days.empty() || w.days.front().date != today)
        return {};

    // Keep the provider's hour order, including a repeated local hour at DST.
    const std::string currentHour = w.now.time.substr(0, 13);
    for (size_t i = 0; i < std::min<size_t>(300, field(hourly, "time").size()); ++i) {
        auto h = parseHour(hourly, i);
        if (!validTime(h.time))
            continue;
        const int order = h.time.compare(0, 13, currentHour);
        if (w.hours.size() < 25 && order >= 0) {
            if (w.hours.empty()) {
                if (order == 0) {
                    w.now.rain = h.rain;
                    w.now.uv = h.uv;
                }
                w.hours.push_back(w.now);
                if (order > 0)
                    w.hours.push_back(h);
            } else {
                w.hours.push_back(h);
            }
        }
        for (auto& d : w.days) {
            if (!h.time.compare(0, 10, d.date) && d.trend.size() < 25) {
                d.trend.push_back(std::move(h));
                break;
            }
        }
    }
    return w;
}

Air parseAir(const std::string& body) {
    const auto root = json::parse(body, nullptr, false);
    const auto& now = field(root, "current");
    Air info;
    info.time = text(now, "time");
    if (!validTime(info.time))
        return {};
    info.aqi = integer(now, "european_aqi", 0, 10000);
    info.fine = read(now, "pm2_5", 0, 10000);
    info.coarse = read(now, "pm10", 0, 10000);
    return info;
}

std::vector<Place> parseCities(const std::string& body) {
    const auto root = json::parse(body, nullptr, false);
    const auto& rows = field(root, "results");
    std::vector<Place> result;
    if (rows.is_array())
        for (auto& item : rows) {
            auto region = text(item, "admin1");
            const auto country = text(item, "country");
            if (region == text(item, "name") || region == country)
                region.clear();
            if (!region.empty() && !country.empty())
                region += " · ";
            const auto id = integer(item, "id", 1, 2000000000);
            auto p = readPlace(item, "geo-" + number(id), region + country);
            if (id != missing && p.valid())
                result.push_back(std::move(p));
            if (result.size() == 10)
                break;
        }
    return result;
}

Settings parseSettings(const std::string& body) {
    const auto j = json::parse(body, nullptr, false);
    Settings s;
    s.pinned = flag(j, "pinned");
    s.fahrenheit = flag(j, "fahrenheit");
    s.left = integer(j, "left", -80000, 80000);
    s.top = integer(j, "top", -80000, 80000);
    const int size = integer(j, "size", 0, 2);
    if (size != missing)
        s.size = static_cast<Size>(size);
    const auto& city = field(j, "city");
    auto place = readPlace(city, text(city, "id"), text(city, "area"));
    if (place.valid() && !place.device())
        s.manual = std::move(place);
    return s;
}

std::string serializeSettings(const Settings& s) {
    json j = {{"version", 1}, {"pinned", s.pinned}, {"fahrenheit", s.fahrenheit}, {"size", int(s.size)}};
    if (s.left != missing && s.top != missing) {
        j["left"] = s.left;
        j["top"] = s.top;
    }
    if (s.manual.valid() && !s.manual.device()) {
        const auto& p = s.manual;
        j["city"] = {{"id", p.id},
                     {"name", p.name},
                     {"area", p.area},
                     {"latitude", p.latitude},
                     {"longitude", p.longitude}};
        if (!p.countryCode.empty())
            j["city"]["country_code"] = p.countryCode;
    }
    return j.dump();
}
} // namespace rayn
