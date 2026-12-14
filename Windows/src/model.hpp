#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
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
Settings parseSettings(const std::string&);
std::string serializeSettings(const Settings&);

class Directory {
    struct Entry {
        Place place;
        std::string key, pinyin, context, aliases;
        bool district;
    };
    std::vector<Entry> entries;
    std::vector<Place> favorites;

public:
    // The directory is only loaded while selecting a city.
    explicit Directory(const std::string& tsv);
    std::vector<Place> search(const std::string& term, size_t limit = 10) const;
    size_t count() const { return entries.size(); }
};

std::string compact(const std::string& name);
std::string encode(const std::string& value);
} // namespace rayn
