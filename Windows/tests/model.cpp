#include "model.hpp"
#include <cassert>
#include <fstream>
#include <iostream>
#include <sstream>

using namespace rayn;
std::string file(const std::string& path) {
    std::ifstream in(path);
    assert(in.good());
    std::ostringstream buffer;
    buffer << in.rdbuf();
    return buffer.str();
}

int main(int argc, char** argv) {
    assert(argc > 1);
    static_assert(recent(1000, 7201000) && !recent(1000, 7201001));
    static_assert(!recent(9000, 100) && !recent(0, 100));
    assert(weekdayOf("2024-02-29") == 4 && weekdayOf("2025-02-29") < 0);
    assert(weekdayOf("2026-12-14") == 1 && weekdayOf("2026-13-14") < 0);
    assert(weekday(weekdayOf("2023-01-01")) == "周日");
    assert(windDirection(360) == std::string("北"));
    assert(temperature(-1.6, false) == "-2°" && temperature(2.4, true) == "36°");
    assert(temperature(missing, true) == "—");
    assert(std::string(airGrade(20)) == "优" && std::string(airGrade(21)) == "良");
    assert(std::string(airGrade(101)) == "极差");
    assert(condition(86) == Condition::snow && condition(95) == Condition::thunder);
    assert(condition(-1) == Condition::unknown);
    const std::string bad[] = {"null",
                               "{",
                               "[]",
                               "false",
                               R"({"current":null})",
                               R"({"time":"x","current":{"time":"2026-15-16T27:27","temperature_2m":0}})"};
    for (auto& raw : bad) {
        assert(!parseWeather(raw).valid());
        assert(!parseAir(raw).valid());
        assert(parseCities(raw).empty());
        assert(!parseSettings(raw).manual.valid());
    }
    auto partial = parseWeather(R"({
        "current":{"time":"2026-12-31T23:45","weather_code":71,"temperature_2m":-3.1,"is_day":0},
        "hourly":{"time":["2026-12-31T22:00","2026-12-31T23:00","2027-01-01T00:00"],
                  "temperature_2m":[-1,-2,-4],"precipitation_probability":[0,12,18]},
        "daily":{"time":["2026-12-31","2027-01-01"],"temperature_2m_min":[null,0],
                 "temperature_2m_max":[1,-1],"precipitation_probability_max":[null,130]}})");
    assert(partial.valid() && !partial.now.day && partial.now.temp == -3.1);
    assert(partial.days.at(0).trend.size() == 2 && partial.days.at(1).trend.size() == 1);
    assert(partial.hours.size() == 2 && partial.hours.at(0).rain == 12);
    assert(partial.hours.at(1).temp == -4 && clockTime(partial.hours.at(1).time) == "00:00");
    assert(partial.days.at(0).low == missing && partial.days.at(1).low == missing);
    assert(partial.days.at(1).rain == missing && partial.humidity == missing);
    assert(!parseAir(R"({"current":{"time":"2026-09-01T01:00","pm2_5":-5,"european_aqi":null}})").valid());
    assert(parseCities(R"({"results":[{"name":"X","id":1,"latitude":92,"longitude":-88}]})").empty());
    const Place device{"device", "当前位置", "", 34.23, 103.25};
    assert(queryWeather(device).find("latitude=34.23&longitude=103.25&timezone=auto") != std::string::npos);
    assert(queryWeather(device).find("device") == std::string::npos);
    assert(queryAir(device).find("european_aqi") != std::string::npos);
    assert(encode(" a#&北") == "%20a%23%26%E5%8C%97");
    Settings s;
    s.manual = device;
    s.left = -50;
    s.top = 0;
    s.fahrenheit = s.pinned = true;
    s.size = Size::large;
    auto encoded = serializeSettings(s);
    assert(encoded.find("latitude") == std::string::npos);
    assert(encoded.find("device") == std::string::npos);
    const auto restored = parseSettings(encoded);
    assert(restored.left == -50 && !restored.manual.valid());
    assert(restored.size == Size::large && restored.fahrenheit && restored.pinned);
    assert(parseSettings(R"({"size":4,"pinned":"1","left":999999})").left == missing);
    Directory directory(file(argv[1]));
    assert(directory.count() > 3200);
    assert(directory.search("").size() == 10);
    for (const char* s : {"广州", "Guang Zhou", "朝阳区", "杭州市", "香港", "上海市浦东新区", "浦东新区",
                          "广东深圳南山", "beijing", "海淀", "上海"}) {
        assert(!directory.search(s).empty());
    }
    assert(directory.search("广东深圳南山").at(0).name == "南山区");
    assert(directory.search("ChaoYang").size() > 1);
    assert(directory.search("not-a-real-name-zzzyy").empty());
    s.manual = directory.search("北京").front();
    assert(parseSettings(serializeSettings(s)).manual.name == "北京");
    if (argc >= 3) {
        std::string path = argv[2];
        const auto w = parseWeather(file(path + "/res1.json"));
        const auto a = parseAir(file(path + "/res2.json"));
        const auto g = parseCities(file(path + "/res3.json"));
        assert(w.valid() && w.days.size() == 10 && w.hours.size() == 25);
        assert(a.valid() && !g.empty());
        for (auto& d : w.days)
            assert(d.trend.size() >= 23 && d.trend.size() <= 25);
        std::cout << "PASS captured service responses, " << w.days.size() << " days, " << w.hours.size()
                  << " time slots, EAQI " << a.aqi << ", " << g.size() << " cities\n";
    }
    std::cout << "PASS weather, calendar, nulls, place lookup, settings and privacy (" << directory.count()
              << " entries)\n";
}
