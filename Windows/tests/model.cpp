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

// Exercise the complete request plan without network calls or a bundled
// place table. All IDs, coordinates and API payloads here are synthetic.
void onlineSearch() {
    using std::string;
    bool exact = false, valid = false;
    Directory::search("上海", 10, &exact);
    assert(exact);
    Directory::search("shen zhen", 10, &exact);
    assert(exact);
    Directory::search("Ohio", 10, &exact);
    assert(!exact);
    const string empty = R"({"generationtime_ms":0.5})";
    const string hits =
        R"({"query":{"search":[{"title":"Q1"},{"title":"Q1"},{"title":"Q2 OR Q3"},{"title":"Q2"},{"title":"Q3"}]}})";
    const string state = R"({"results":[
        {"id":1,"name":"State","feature_code":"ADM1","latitude":40,"longitude":-83},
        {"id":2,"name":"Airport","feature_code":"AIRP","latitude":40,"longitude":-83},
        {"id":3,"name":"Hospital","feature_code":"HSP","latitude":40,"longitude":-83},
        {"id":4,"name":"Heliport","feature_code":"AIRH","latitude":40,"longitude":-83},
        {"id":5,"name":"Country","feature_code":"PCLI","latitude":40,"longitude":-83}
    ]})";
    assert(parseCities(state).empty());
    const string big = R"({"results":[
        {"id":11,"name":"Vancouver","feature_code":"PPLA","latitude":49,"longitude":-123,"population":600000,
         "admin1":"British Columbia","country":"Canada","country_code":"CA"},
        {"id":12,"name":"Vancouver","feature_code":"PPLA2","latitude":46,"longitude":-122,
         "admin1":"Washington","country":"United States","country_code":"US"}
    ]})";
    const string small = R"({"results":[{"id":13,"name":"Example","feature_code":"PPL","latitude":30,
                           "longitude":-90,"population":3500,"admin1":"Other","country":"US"}]})";
    const string org = R"({"items":[{"status":"active","types":["education"],
        "external_ids":[{"type":"wikidata","all":["Q1"]}],
        "names":[{"types":["ror_display"],"value":"Ohio State University"}],
        "locations":[{"geonames_id":71,"geonames_details":{"country_code":"US","country_name":"United States",
          "country_subdivision_name":"Ohio","name":"Columbus","lat":40,"lng":-83}}]}]})";
    const string labels =
        R"({"entities":{"Q1":{"labels":{"zh":{"value":"示例大学"},"zh-hans":{"value":"俄亥俄州立大学"}}}}})";
    std::vector<string> paths;
    string first = big, ror = org, names = labels, wiki = hits;
    auto get = [&](GeoSource source, const string& path) -> string {
        paths.push_back(path);
        if (source == GeoSource::meteo)
            return path == queryCities("Vancouver") ? big : first;
        if (source == GeoSource::ror)
            return ror;
        if (path.find("wbsearchentities") != string::npos)
            return R"({"search":[{"match":{"text":"温哥华"},"label":"Vancouver"}]})";
        return path.find("wbgetentities") != string::npos ? names : wiki;
    };
    auto cities = findCities("Vancouver", get, valid);
    assert(valid && paths.size() == 1 && cities.size() == 2 && !useNWS(cities.front()) &&
           useNWS(cities.back()));
    assert(cities.front().area == "British Columbia · Canada");
    first = empty;
    paths.clear();
    assert(findCities("温哥华", get, valid).size() == 2 && valid && paths.size() == 3);
    first = small;
    paths.clear();
    cities = findCities("Ohio", get, valid);
    assert(valid && cities.size() == 2 && cities.front().id == "geo-71" && cities.back().id == "geo-13");
    assert(paths.size() == 4 && paths[1].find("Ohio%20haswbstatement%3AP6782") != string::npos);
    assert(paths[2].find("external_ids.all%3A%28Q1%20OR%20Q2%20OR%20Q3%29") != string::npos);
    assert(paths[2].find("Ohio") == string::npos && paths[3].find("Q1%7CQ2%7CQ3") != string::npos);
    first = state;
    auto school = findCities("俄亥俄州立大学", get, valid).at(0);
    assert(valid && school.school == "俄亥俄州立大学" && school.name == "Columbus");
    assert(school.area == "Ohio · United States" && useNWS(school));
    Settings settings;
    settings.manual = school;
    auto saved = serializeSettings(settings);
    assert(saved.find("大学") == string::npos && parseSettings(saved).manual.school.empty());
    assert(queryWeather(school) == queryWeather(parseSettings(saved).manual));
    names.clear();
    assert(findCities("Ohio State University", get, valid).at(0).school == "Ohio State University");
    for (const auto& part :
         {"active", "education", "wikidata", "Q1", "ror_display", "geonames_id", "locations"}) {
        ror = org;
        ror.replace(ror.find(part), string(part).size(), "other");
        assert(findCities("Ohio State University", get, valid).empty());
    }
    first = small;
    wiki.clear();
    assert(findCities("Example", get, valid).size() == 1 && valid);
    first.clear();
    assert(findCities("Unknown", get, valid).empty() && !valid);
    first = empty;
    wiki = R"({"query":{"search":[]}})";
    assert(findCities("Unknown", get, valid).empty() && valid);

    auto county = [&](GeoSource source, const string& path) -> string {
        paths.push_back(path);
        assert(source != GeoSource::ror);
        if (path.find("/v1/search?") == 0)
            return empty;
        if (path.find("action=query") != string::npos) {
            assert(path.find("P1566") != string::npos);
            return hits;
        }
        if (path.find("wbgetclaims") != string::npos)
            return path.find("Q1&") != string::npos
                       ? R"({"claims":{"P1566":[{"rank":"deprecated","mainsnak":{"datavalue":{"value":"333"}}},{"mainsnak":{"datavalue":{"value":"101"}}}]}})"
                       : R"({"claims":{"P1566":[{"mainsnak":{"datavalue":{"value":"102"}}}]}})";
        if (path == "/v1/get?id=101&language=zh")
            return R"({"id":101,"feature_code":"ADM2","name":"Example","latitude":35,"longitude":-80,"admin1":"A"})";
        assert(path == "/v1/get?id=102&language=zh");
        return R"({"id":102,"feature_code":"ADM3","name":"Example","latitude":40,"longitude":-90,"admin1":"B"})";
    };
    paths.clear();
    cities = findCities("Example County", county, valid);
    assert(valid && paths.size() == 6 && cities.size() == 2 && cities[0].area != cities[1].area);
    paths.clear();
    assert(findCities("示例市", county, valid).size() == 1 && paths.size() == 4);
    std::cout << "PASS city, district and school requests, ranking, privacy and failures\n";
}

int main(int argc, char** argv) {
    onlineSearch();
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
