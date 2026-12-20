#include "qweather.hpp"
#include <nlohmann/json.hpp>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <initializer_list>
#include <map>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace rayn {
namespace {
using json = nlohmann::json;

// Calendar helpers. Provider timestamps are local wall-clock time with an
// explicit numeric offset. Keep each timestamp in its own timezone.
// Never consult the PC's timezone.
// ---------------------------------------------------------------------------

int64_t daysFromCivil(int year, unsigned month, unsigned day) {
    const int64_t y = int64_t(year) - (month <= 2);
    const int64_t era = (y >= 0 ? y : y - 399) / 400;
    const unsigned yoe = static_cast<unsigned>(y - era * 400);
    const unsigned doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1;
    const unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + int64_t(doe) - 719468;
}

void civilFromDays(int64_t days, int& year, unsigned& month, unsigned& day) {
    const int64_t z = days + 719468;
    const int64_t era = (z >= 0 ? z : z - 146096) / 146097;
    const unsigned doe = static_cast<unsigned>(z - era * 146097);
    const unsigned yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    int64_t y = int64_t(yoe) + era * 400;
    const unsigned doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    const unsigned mp = (5 * doy + 2) / 153;
    day = doy - (153 * mp + 2) / 5 + 1;
    month = mp + (mp < 10 ? 3 : -9);
    y += (month <= 2);
    year = static_cast<int>(y);
}

bool leapYear(int year) {
    return !(year % 400) || (!(year % 4) && year % 100);
}

bool parseIsoTime(const std::string& s, int64_t& epoch, int& offset) {
    if (s.size() < 16)
        return false;
    for (const size_t i : {size_t(0), size_t(1), size_t(2), size_t(3), size_t(5), size_t(6), size_t(8),
                           size_t(9), size_t(11), size_t(12), size_t(14), size_t(15)})
        if (s[i] < '0' || s[i] > '9')
            return false;
    if (s[4] != '-' || s[7] != '-' || (s[10] != 'T' && s[10] != 't') || s[13] != ':')
        return false;
    const auto two = [&](size_t p) { return (s[p] - '0') * 10 + (s[p + 1] - '0'); };
    const int year = two(0) * 100 + two(2);
    const int month = two(5), day = two(8), hour = two(11), minute = two(14);
    if (month < 1 || month > 12 || day < 1 || hour > 23 || minute > 59)
        return false;
    static const int lengths[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    int limit = lengths[month - 1];
    if (month == 2 && leapYear(year))
        limit = 29;
    if (day > limit)
        return false;
    int second = 0;
    size_t at = 16;
    if (at < s.size() && s[at] == ':') {
        if (at + 3 > s.size() || s[at + 1] < '0' || s[at + 1] > '9' || s[at + 2] < '0' || s[at + 2] > '9')
            return false;
        second = (s[at + 1] - '0') * 10 + (s[at + 2] - '0');
        if (second > 60)
            return false;
        at += 3;
    }
    int zone = 0;
    if (at < s.size()) {
        if (s[at] == 'Z' || s[at] == 'z') {
            ++at;
        } else if (s[at] == '+' || s[at] == '-') {
            if (at + 6 != s.size() || s[at + 3] != ':')
                return false;
            for (const size_t i : {at + 1, at + 2, at + 4, at + 5})
                if (s[i] < '0' || s[i] > '9')
                    return false;
            const int oh = (s[at + 1] - '0') * 10 + (s[at + 2] - '0');
            const int om = (s[at + 4] - '0') * 10 + (s[at + 5] - '0');
            if (oh > 23 || om > 59)
                return false;
            zone = (oh * 60 + om) * 60;
            if (s[at] == '-')
                zone = -zone;
            at += 6;
        } else
            return false;
        if (at != s.size())
            return false;
    }
    epoch = daysFromCivil(year, static_cast<unsigned>(month), static_cast<unsigned>(day)) * 86400 +
            int64_t(hour) * 3600 + int64_t(minute) * 60 + second - zone;
    offset = zone;
    return true;
}

int64_t floorMod(int64_t value, int64_t divisor) {
    const int64_t r = value % divisor;
    return r < 0 ? r + divisor : r;
}

std::string isoLocal(int64_t epoch, int offset) {
    const int64_t local = epoch + offset;
    int64_t days = local / 86400;
    int64_t seconds = local % 86400;
    if (seconds < 0) {
        seconds += 86400;
        --days;
    }
    int year = 0;
    unsigned month = 0, day = 0;
    civilFromDays(days, year, month, day);
    char out[40];
    std::snprintf(out, sizeof(out), "%04d-%02u-%02uT%02d:%02d", year, month, day,
                  int(seconds / 3600), int((seconds % 3600) / 60));
    return out;
}

// ---------------------------------------------------------------------------
// QWeather icon code → WMO code. RAYN's captions, themes and clothing advice
// use WMO codes, so the native adapter normalizes provider codes once here.
// ---------------------------------------------------------------------------

json qwWmo(int q) {
    static const int table[][2] = {
        {100, 0},  {150, 0},  {101, 2},  {151, 2},  {102, 1},  {152, 1},  {103, 1},  {153, 1},  {104, 3},
        {154, 3},  {300, 80}, {350, 80}, {301, 81}, {351, 81}, {302, 95}, {303, 95}, {304, 96}, {305, 61},
        {306, 63}, {307, 65}, {308, 65}, {309, 51}, {310, 65}, {311, 65}, {312, 65}, {313, 66}, {314, 63},
        {315, 65}, {316, 65}, {317, 65}, {318, 65}, {399, 61}, {400, 71}, {401, 73}, {402, 75}, {403, 75},
        {404, 66}, {405, 66}, {406, 66}, {407, 85}, {408, 73}, {409, 75}, {410, 75}, {456, 66}, {457, 85},
        {499, 71}, {500, 45}, {501, 45}, {509, 45}, {510, 45}, {514, 45}, {515, 45}, {502, 2},  {511, 2},
        {512, 2},  {513, 2},  {503, 2},  {504, 2},  {507, 2},  {508, 2},  {900, 0},  {901, 0},
    };
    for (const auto& row : table)
        if (row[0] == q)
            return row[1];
    if (q >= 200 && q <= 213)
        return 2;
    return nullptr;
}

// ---------------------------------------------------------------------------
// JSON helpers
// ---------------------------------------------------------------------------

const json& at(const json& obj, const char* key) {
    static const json none;
    if (!obj.is_object())
        return none;
    const auto it = obj.find(key);
    return it == obj.end() ? none : *it;
}

std::optional<double> asNumber(const json* value) {
    if (!value || !value->is_number())
        return std::nullopt;
    const double number = value->get<double>();
    if (!std::isfinite(number))
        return std::nullopt;
    return number;
}

std::optional<double> numberAt(const json& obj, std::initializer_list<const char*> path) {
    const json* current = &obj;
    for (const char* key : path) {
        if (!current->is_object())
            return std::nullopt;
        const auto it = current->find(key);
        if (it == current->end())
            return std::nullopt;
        current = &*it;
    }
    return asNumber(current);
}

std::string stringOf(const json* value) {
    return value && value->is_string() ? value->get<std::string>() : std::string();
}

int conditionCode(const json& row) {
    const auto it = row.is_object() ? row.find("condition") : row.end();
    if (it == row.end() || !it->is_object())
        return -1;
    const auto code = it->find("code");
    if (code == it->end())
        return -1;
    if (code->is_number_integer())
        return code->get<int>();
    if (code->is_number_float())
        return int(std::lround(code->get<double>()));
    if (!code->is_string())
        return -1;
    const auto& s = code->get_ref<const std::string&>();
    if (s.empty() || s.size() > 5)
        return -1;
    int value = 0;
    for (const char c : s) {
        if (c < '0' || c > '9')
            return -1;
        value = value * 10 + (c - '0');
    }
    return value;
}

std::optional<double> probability(const json& precipitation) {
    const auto value = numberAt(precipitation, {"probability"});
    if (!value || *value < 0 || *value > 1)
        return std::nullopt;
    return double(std::lround(*value * 100.0));
}

// Open-Meteo / RAYN native speed unit is km/h; QWeather returns m/s.
std::optional<double> windKmh(const json& row) {
    const auto value = numberAt(row, {"wind", "speed", "value"});
    if (!value || *value < 0)
        return std::nullopt;
    return *value * 3.6;
}

std::optional<double> gustKmh(const json& row, const char* key) {
    const auto value = numberAt(row, {key, "value"});
    if (!value)
        return std::nullopt;
    return *value * 3.6;
}

void putNumber(json& row, const char* key, const std::optional<double>& value) {
    row[key] = value ? json(*value) : json(nullptr);
}

struct SunTime {
    bool valid = false;
    int64_t sunrise = 0, sunset = 0;
};

bool daytime(const std::vector<SunTime>& sun, int64_t instant) {
    return std::any_of(sun.begin(), sun.end(), [instant](const SunTime& day) {
        return day.valid && instant >= day.sunrise && instant < day.sunset;
    });
}

// Keep display time and UTC instant separate. Native visibility stays in metres.
json makeHour(const json& source, int64_t epoch, int offset, const std::vector<SunTime>& sun) {
    json row = json::object();
    row["time"] = isoLocal(epoch, offset);
    row["epoch"] = epoch;
    putNumber(row, "temperature_2m", numberAt(source, {"temperature", "value"}));
    putNumber(row, "apparent_temperature", numberAt(source, {"feelsLike", "value"}));
    putNumber(row, "wind_speed_10m", windKmh(source));
    putNumber(row, "wind_gusts_10m", gustKmh(source, "windGust"));
    putNumber(row, "visibility", numberAt(source, {"visibility", "value"}));
    putNumber(row, "uv_index", numberAt(source, {"uvIndex"}));
    const auto rainy = probability(at(source, "precipitation"));
    row["precipitation_probability"] = rainy ? json(int(*rainy)) : json(nullptr);
    row["weather_code"] = qwWmo(conditionCode(source));
    row["is_day"] = daytime(sun, epoch) ? 1 : 0;
    return row;
}

template <size_t N>
json tableOf(const std::vector<json>& rows, const char* const (&keys)[N]) {
    json table = json::object();
    for (size_t k = 0; k < N; ++k) {
        json column = json::array();
        for (const auto& row : rows)
            column.push_back(row.at(keys[k]));
        table[keys[k]] = std::move(column);
    }
    return table;
}

} // namespace

std::string qweatherPath(const Place& place, const char* resource) {
    char lat[32], lon[32];
    std::snprintf(lat, sizeof(lat), "%.2f", place.latitude == 0 ? 0.0 : place.latitude);
    std::snprintf(lon, sizeof(lon), "%.2f", place.longitude == 0 ? 0.0 : place.longitude);
    const std::string name = resource ? resource : "";
    const std::string base = "/weather/v1/" + name + "/" + lat + "/" + lon;
    if (name == "current")
        return base + "?lang=zh&localTime=true";
    if (name == "hourly")
        return base + "?hours=48&lang=zh&localTime=true";
    if (name == "daily")
        return base + "?days=10&lang=zh&localTime=true";
    return {};
}

std::string qweatherToOpenMeteo(const std::string& currentBody, const std::string& hourlyBody,
                                const std::string& dailyBody) {
    const json current = json::parse(currentBody, nullptr, false);
    const json hourRoot = json::parse(hourlyBody, nullptr, false);
    const json dayRoot = json::parse(dailyBody, nullptr, false);
    if (current.is_discarded() || !current.is_object() || hourRoot.is_discarded() ||
        !hourRoot.is_object() || dayRoot.is_discarded() || !dayRoot.is_object())
        return {};

    int64_t observed = 0;
    int offset = 0;
    if (!parseIsoTime(stringOf(current.contains("validTime") ? &current.at("validTime") : nullptr), observed,
                      offset))
        return {};
    if (!numberAt(current, {"temperature", "value"}))
        return {};

    const json& hours = at(hourRoot, "hours");
    const json& days = at(dayRoot, "days");
    if (!hours.is_array() || !days.is_array() || days.size() < 10)
        return {};

    struct HourEntry {
        int offset;
        const json* row;
    };
    std::map<int64_t, HourEntry> byEpoch;
    for (const auto& h : hours) {
        if (!h.is_object())
            continue;
        const auto time = h.find("forecastTime");
        if (time == h.end() || !time->is_string())
            continue;
        int64_t epoch = 0;
        int zone = 0;
        if (!parseIsoTime(time->get_ref<const std::string&>(), epoch, zone))
            continue;
        byEpoch.insert_or_assign(epoch, HourEntry{zone, &h});
    }
    if (byEpoch.size() < 24)
        return {};
    // A stray off-grid timestamp must not shift every subsequent forecast.
    // Choose the dominant UTC minute/second phase within this forecast window.
    std::map<int64_t, int> phases;
    int matches = 0;
    int64_t phase = 0;
    for (const auto& entry : byEpoch) {
        const auto delta = entry.first - observed;
        if (delta <= 0 || delta > 48 * 3600 || !numberAt(*entry.second.row, {"temperature", "value"}))
            continue;
        const auto p = floorMod(entry.first, 3600);
        if (++phases[p] > matches) {
            phase = p;
            matches = phases[p];
        }
    }
    if (matches < 24)
        return {};

    std::vector<json> dayRows;
    std::vector<SunTime> sun;
    dayRows.reserve(days.size());
    for (const auto& d : days) {
        if (!d.is_object())
            return {};
        const auto startText = d.find("forecastStartTime");
        if (startText == d.end() || !startText->is_string())
            return {};
        int64_t start = 0;
        int zone = 0;
        if (!parseIsoTime(startText->get_ref<const std::string&>(), start, zone))
            return {};
        json row = json::object();
        row["time"] = isoLocal(start, zone).substr(0, 10);
        putNumber(row, "temperature_2m_max", numberAt(d, {"temperatureMax", "value"}));
        putNumber(row, "temperature_2m_min", numberAt(d, {"temperatureMin", "value"}));
        const json& day = at(d, "daytime");
        const json& night = at(d, "nighttime");
        row["weather_code"] = qwWmo(conditionCode(day));

        const json& rainDay = at(day, "precipitation");
        const json& rainNight = at(night, "precipitation");
        const auto probabilityDay = probability(rainDay), probabilityNight = probability(rainNight);
        // A partial measurement is not a whole-day total or maximum.
        row["precipitation_probability_max"] = probabilityDay && probabilityNight
            ? json(int(std::max(*probabilityDay, *probabilityNight))) : json(nullptr);
        const auto amountDay = numberAt(rainDay, {"amount", "value"});
        const auto amountNight = numberAt(rainNight, {"amount", "value"});
        row["precipitation_sum"] = amountDay && amountNight && *amountDay >= 0 && *amountNight >= 0
            ? json(*amountDay + *amountNight) : json(nullptr);
        const auto windDay = windKmh(day), windNight = windKmh(night);
        row["wind_speed_10m_max"] = windDay && windNight ? json(std::max(*windDay, *windNight)) : json(nullptr);
        putNumber(row, "uv_index_max", numberAt(d, {"uvIndexMax"}));

        SunTime solar;
        int sunriseOffset = 0, sunsetOffset = 0;
        const auto sunriseText = stringOf(d.contains("astro") ? &at(at(d, "astro"), "sunrise") : nullptr);
        const auto sunsetText = stringOf(d.contains("astro") ? &at(at(d, "astro"), "sunset") : nullptr);
        const bool sunriseOk = !sunriseText.empty() &&
                               parseIsoTime(sunriseText, solar.sunrise, sunriseOffset);
        const bool sunsetOk = !sunsetText.empty() && parseIsoTime(sunsetText, solar.sunset, sunsetOffset);
        if (sunriseOk)
            row["sunrise"] = isoLocal(solar.sunrise, sunriseOffset);
        else
            row["sunrise"] = nullptr;
        if (sunsetOk)
            row["sunset"] = isoLocal(solar.sunset, sunsetOffset);
        else
            row["sunset"] = nullptr;
        solar.valid = sunriseOk && sunsetOk;
        if (solar.valid)
            sun.push_back(solar);
        dayRows.push_back(std::move(row));
    }
    if (dayRows.size() < 10)
        return {};

    // A forecast for the current hour must never overwrite the observation.
    // Follow the provider's hourly grid, including fractional-offset zones.
    json currentRow = makeHour(current, observed, offset, sun);
    const int64_t anchor = observed - floorMod(observed - phase, 3600);
    std::vector<json> hourRows;
    hourRows.reserve(48);
    hourRows.push_back(currentRow);
    int zone = offset;
    for (int i = 1; i < 48; ++i) {
        const int64_t epoch = anchor + int64_t(i) * 3600;
        const auto found = byEpoch.find(epoch);
        if (found != byEpoch.end()) {
            zone = found->second.offset;
            hourRows.push_back(makeHour(*found->second.row, epoch, zone, sun));
        } else {
            // Keep an empty time slot. Trends break here and the risk window
            // remains incomplete without shifting any subsequent readings.
            hourRows.push_back(makeHour(nullptr, epoch, zone, sun));
        }
    }

    const auto humidity = numberAt(current, {"humidity"});
    putNumber(currentRow, "relative_humidity_2m", humidity ? std::optional<double>(*humidity * 100.0)
                                                             : std::nullopt);
    putNumber(currentRow, "surface_pressure", numberAt(current, {"pressure", "value"}));
    putNumber(currentRow, "wind_direction_10m", numberAt(current, {"wind", "direction", "degree"}));

    static constexpr const char* hourKeys[] = {
        "time", "temperature_2m", "apparent_temperature", "precipitation_probability", "weather_code",
        "wind_speed_10m", "wind_gusts_10m", "visibility", "uv_index", "is_day", "epoch"};
    static constexpr const char* dayKeys[] = {
        "time", "temperature_2m_min", "temperature_2m_max", "precipitation_probability_max",
        "weather_code", "uv_index_max", "wind_speed_10m_max", "precipitation_sum", "sunrise", "sunset"};

    json data = json::object();
    data["utc_offset_seconds"] = offset;
    data["current"] = std::move(currentRow);
    data["hourly"] = tableOf(hourRows, hourKeys);
    data["daily"] = tableOf(dayRows, dayKeys);
    return data.dump();
}

} // namespace rayn
