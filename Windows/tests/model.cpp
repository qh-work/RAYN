#include "model.hpp"
#include "advice.hpp"
#include "official.hpp"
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

void guidance() {
    assert(adviceFor({}).outfit.empty());
    Weather w;
    w.now = {"2026-05-01T22:15", 21, 0, 1, false, 9, 11};
    w.visibility = 12000;
    w.days.emplace_back();
    w.offset = 8 * 3600;
    const auto observation = parseCAPTime("2026-05-01T14:15:00Z");
    assert(freshObservation(w, observation) && freshObservation(w, observation + 7199));
    assert(!freshObservation(w, observation + 7200) && !freshObservation(w, observation - 301));
    auto& d = w.days.front();
    d.low = 11;
    d.high = 21;
    for (const auto& p :
         {std::pair<double, int>{7.9, 0}, {8, 1}, {15.9, 1}, {16, 2}, {23.9, 2}, {24, 3}, {28.9, 3}, {29, 4}}) {
        w.feels = p.first;
        assert(clothingLevel(p.first) == p.second);
        assert(adviceFor(w).outfit == clothingName(p.first));
    }
    w.feels = missing;
    assert(adviceFor(w).grade == "舒适");
    assert(!adviceFor(w).extra.empty());
    d.low = 12;
    assert(adviceFor(w).extra.empty());
    for (const auto* t : {"2026-05-01T23:00", "2026-05-02T00:00", "2026-05-02T01:00", "2026-05-02T02:00",
                          "2026-05-02T03:00", "2026-05-02T04:00", "2026-05-02T05:00"}) {
        w.hours.push_back({t, 21, 0, 0, false, 10, 30, 18, 8000});
    }
    w.hours.back().code = 99;
    const auto quiet = adviceFor(w);
    assert(quiet.risks.empty() && quiet.complete && quiet.hours.size() == 6);
    w.hours[1].rain = 60;
    assert(adviceFor(w).conditions.find("带伞") != std::string::npos);
    w.hours[2].wind = 30;
    assert(adviceFor(w).conditions.find("带伞") == std::string::npos && adviceFor(w).risks.empty());
    w.hours[2].wind = 10;
    w.wind = 50;
    w.now.wind = 49.8;
    assert(adviceFor(w).risks.empty()); // displayed wind rounded up, raw wind below warning level
    w.now.wind = 9;
    w.wind = 9;
    for (int code : {56, 57, 66, 67, 71, 73, 75, 77, 85, 86, 95, 96, 99}) {
        w.hours[1].code = code;
        assert(adviceFor(w).conditions.find("带伞") == std::string::npos);
    }
    w.hours[1].code = 95;
    w.hours[2].code = 95;
    w.hours[3].visibility = 999;
    w.hours[4].gust = 60;
    w.hours[4].temp = 35;
    w.hours[5].temp = -10;
    w.hours[5].code = 75;
    const auto risks = adviceFor(w);
    assert(risks.complete && risks.risks.size() == 6);
    assert(risks.risks.front().title == "雷暴" && risks.risks.front().time == "明天 00:00");
    assert(risks.risks.at(1).title == "低能见度");
    w.hours[1].gust = missing;
    assert(!adviceFor(w).complete);
    w.hours.erase(w.hours.begin() + 1);
    assert(!adviceFor(w).complete && adviceFor(w).hours.size() == 5);
    Place p{"cn-310115001", "Test", "", 31, 121, "CN"};
    assert(mainlandCode(p) == "310115001" && !useNWS(p));
    p.countryCode = "JP";
    assert(mainlandCode(p).empty());
    p.countryCode = "CN";
    p.id = "cn-810000";
    assert(mainlandCode(p).empty());
    p.id = "shanghai";
    assert(mainlandCode(p) == "310000");
    p = {"remote-1", "Example", "", 40, -74, "US"};
    assert(useNWS(p) && useNWS(parseSettings(serializeSettings(Settings{p})).manual));
    p.countryCode = "CA";
    assert(!useNWS(p));
    p = {"device", "Device", "美国", 40, -74, "US"};
    assert(!useNWS(p));
    std::cout
        << "PASS hourly layers, temperature bands, wind, overnight risk, missing data and regional scope\n";
}

int main(int argc, char** argv) {
    guidance();
    static_assert(recent(1000, 7201000) && !recent(1000, 7201001));
    static_assert(!recent(9000, 100) && !recent(0, 100));
    assert(weekdayOf("2024-02-29") == 4 && weekdayOf("2025-02-29") < 0);
    assert(weekdayOf("2026-12-14") == 1 && weekdayOf("2026-13-14") < 0);
    assert(weekdayOf("2026-1x-16") < 0 && weekdayOf("2026-01-2x") < 0);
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
    assert(Directory::count() > 3200);
    assert(Directory::search("").size() == 10);
    for (const char* s : {"广州", "Guang Zhou", "朝阳区", "杭州市", "香港", "上海市浦东新区", "浦东新区",
                          "广东深圳南山", "beijing", "海淀", "上海"}) {
        assert(!Directory::search(s).empty());
    }
    assert(Directory::search("广东深圳南山").at(0).name == "南山区");
    assert(Directory::search("shenzhennanshan").front().name == "南山区");
    assert(Directory::search("ChaoYang").size() > 1);
    assert(Directory::search("not-a-real-name-zzzyy").empty());
    assert(Directory::search("", 0).empty() && Directory::search("市", 0).empty());
    assert(Directory::search("", 3).size() == 3 && Directory::search("市", 3).size() == 3);
    auto shortcuts = Directory::search("");
    assert(shortcuts.front().id == "shanghai" && shortcuts.front().longitude == 121.4737);
    assert(Directory::search("LoN-don").front().longitude == -0.1276);
    auto exact = Directory::search("BEI JING");
    assert(exact.front().id == "beijing");
    assert(std::count_if(exact.begin(), exact.end(), [](const Place& p) { return p.name == "北京"; }) == 1);
    s.manual = Directory::search("北京").front();
    assert(parseSettings(serializeSettings(s)).manual.name == "北京");
    if (argc >= 2) {
        std::string path = argv[1];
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
    std::cout << "PASS weather, calendar, nulls, place lookup, settings and privacy (" << Directory::count()
              << " entries)\n";
}
