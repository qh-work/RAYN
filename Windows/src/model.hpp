#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace rayn {

constexpr int missing = -99999;
// Keep a successful response only in the running process. Match the web
// client's two-hour expiry even after suspend or a connection failure.
constexpr bool recent(uint64_t received, uint64_t now) {
    return received && received <= now && now - received <= 2ULL * 60 * 60 * 1000;
}
enum class Size { small, medium, large };
struct Place {
    std::string id, name, area;
    double latitude = 0, longitude = 0;
    std::string countryCode{};
    std::string school{}; // Search hint only. The ID and coordinates always belong to a city.
    bool device() const { return id == "device"; }
    bool valid() const {
        return !id.empty() && !name.empty() && std::abs(latitude) <= 90 && std::abs(longitude) <= 180;
    }
};

struct Settings {
    Place manual;
    Size size = Size::medium;
    int left = missing, top = missing;
    bool pinned = false;
    bool fahrenheit = false;
};

struct Hour {
    std::string time;
    double temp = missing;
    int code = -1, rain = missing;
    bool day = true;
    double wind = missing, gust = missing;
    double apparent = missing, visibility = missing, uv = missing;
    int64_t epoch = 0; // UTC instant when available, including repeated local hours at DST.
};

struct Day {
    std::string date, sunrise, sunset;
    double low = missing, high = missing;
    int weekday = 0, code = -1;
    int rain = missing, uv = missing, maxWind = missing;
    double precipitation = missing;
    std::vector<Hour> trend;
};

struct Weather {
    bool fromQWeather = false;
    Hour now;
    double feels = missing;
    int humidity = missing, wind = missing, direction = missing;
    int pressure = missing, visibility = missing;
    std::vector<Hour> hours;
    std::vector<Day> days;
    int offset = 0;
    bool valid() const { return !now.time.empty() && now.temp != missing && !days.empty(); }
};

struct Air {
    int aqi = missing;
    double fine = missing, coarse = missing;
    std::string time;
    bool valid() const { return aqi != missing || fine != missing || coarse != missing; }
};

enum class Condition {
    unknown,
    sun,
    part,
    cloud,
    overcast,
    fog,
    drizzle,
    rain,
    ice,
    showers,
    snow,
    thunder,
    hail
};
Condition condition(int code);
const char* caption(int code, bool day);
const char* airGrade(int value);
const char* windDirection(int degrees);
std::string weekday(int index);
int weekdayOf(const std::string& iso);
std::string temperature(double celsius, bool fahrenheit);
std::string percent(int value);
std::string number(int value);
std::string clockTime(const std::string& iso);

std::string queryWeather(const Place&);
std::string queryAir(const Place&);
std::string queryCities(const std::string& term);
Weather parseWeather(const std::string&);
Air parseAir(const std::string&);
std::vector<Place> parseCities(const std::string&);
enum class GeoSource { meteo, wikidata, ror };
using GeoFetch = std::function<std::string(GeoSource, const std::string&)>;
std::vector<Place> findCities(std::string term, const GeoFetch& get, bool& valid);
Settings parseSettings(const std::string&);
std::string serializeSettings(const Settings&);

namespace Directory {
size_t count();
std::vector<Place> search(const std::string& term, size_t limit = 10, bool* exactDomestic = nullptr);
} // namespace Directory

std::string compact(const std::string& name);
std::string encode(const std::string& value);
} // namespace rayn
