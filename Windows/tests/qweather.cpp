// Synthetic v1 responses only. No service configuration or network required.
#include "advice.hpp"
#include "official.hpp"
#include "qweather.hpp"
#include "qweather_options.hpp"
#include <nlohmann/json.hpp>
#include <cassert>
#include <cstdio>
#include <iostream>

using namespace rayn;
using json = nlohmann::json;

static std::string timeAt(int hour) {
    char text[32];
    std::snprintf(text, sizeof(text), "2030-06-%02dT%02d:00:00Z", 1 + hour / 24, hour % 24);
    return text;
}

int main() {
    static_assert(forecastMode(L"", L"") == ForecastMode::standard);
    static_assert(forecastMode(L"example.re.qweatherapi.com", L"sample") == ForecastMode::personal);
    static_assert(forecastMode(L"example.qweatherapi.com", L"") == ForecastMode::invalid);
    static_assert(forecastMode(L"example.qweatherapi.com.evil.test", L"sample") == ForecastMode::invalid);
    static_assert(forecastMode(L"user@example.qweatherapi.com", L"sample") == ForecastMode::invalid);
    static_assert(forecastMode(L"example.qweatherapi.com", L"a\nb") == ForecastMode::invalid);

    const auto current = json::parse(R"({
        "validTime":"2030-06-01T08:37:21Z","temperature":{"value":19},
        "condition":{"code":100},"visibility":{"value":6400,"unit":"m"},
        "wind":{"speed":{"value":2}},"windGust":{"value":3}
    })");
    json hourly, daily;
    for (int i = 1; i <= 48; ++i) {
        hourly["hours"].push_back({{"forecastTime", timeAt(8 + i)},
                                    {"temperature", {{"value", 20 + i % 4}}},
                                    {"condition", {{"code", 101}}},
                                    {"visibility", {{"value", 8200}, {"unit", "m"}}},
                                    {"wind", {{"speed", {{"value", 2}}}}},
                                    {"windGust", {{"value", 4}}},
                                    {"precipitation", {{"probability", 0}}}});
    }
    for (int i = 0; i < 10; ++i)
        daily["days"].push_back({{"forecastStartTime", timeAt(24 * i)},
                                 {"temperatureMin", {{"value", 15}}}, {"temperatureMax", {{"value", 25}}}});

    const auto read = [&] { return parseWeather(qweatherToOpenMeteo(current.dump(), hourly.dump(), daily.dump())); };
    const auto full = read();
    assert(full.valid() && full.now.time == "2030-06-01T08:37");
    const auto instant = parseCAPTime("2030-06-01T08:37:21Z");
    assert(freshObservation(full, instant + 7199) && !freshObservation(full, instant + 7200));
    assert(full.visibility == 6400 && full.hours.at(1).visibility == 8200);
    assert(adviceFor(full).complete && adviceFor(full).risks.empty());

    hourly["hours"].erase(1); // Remove 10:00 without moving the 11:00 prediction.
    const auto partial = read();
    assert(partial.valid() && partial.now.temp == 19);
    const auto& gap = partial.hours.at(2);
    assert(gap.time == "2030-06-01T10:00" && gap.temp == missing && gap.rain == missing && gap.code < 0);
    assert(partial.days.front().trend.at(2).temp == missing);
    assert(partial.hours.at(3).time == "2030-06-01T11:00" && partial.hours.at(3).temp == 23);
    assert(!adviceFor(partial).complete);
    std::cout << "PASS synthetic weather: observation time, visibility and missing hours\n";
}
