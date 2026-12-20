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
    const auto& epoch = field(row, "epoch", i);
    if (epoch.is_number_integer())
        h.epoch = epoch.get<int64_t>();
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
        const int order = h.epoch && w.now.epoch ? (h.epoch > w.now.epoch) - (h.epoch < w.now.epoch)
                                                : h.time.compare(0, 13, currentHour);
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

namespace {
using std::string;
using Places = std::vector<Place>;
string area(string region, const string& country) {
    if (region.empty() || region == country)
        return country;
    return country.empty() ? region : region + " · " + country;
}
bool has(const json& list, const string& value) {
    return list.is_array() && std::find(list.begin(), list.end(), value) != list.end();
}

void addCity(Places& result, const json& row, bool& small) {
    const auto kind = text(row, "feature_code");
    // A state, airport or hospital isn't a city forecast.
    if (kind.compare(0, 3, "PPL") &&
        !(kind.size() == 4 && !kind.compare(0, 3, "ADM") && kind[3] >= '2' && kind[3] <= '5'))
        return;
    const auto id = integer(row, "id", 1, 2000000000);
    auto p = readPlace(row, "geo-" + number(id), area(text(row, "admin1"), text(row, "country")));
    if (id == missing || !field(row, "id").is_number_integer() || !p.valid() || p.area.size() > 256 ||
        std::any_of(result.begin(), result.end(), [&](const Place& other) { return p.id == other.id; }))
        return;
    if (result.empty())
        small = integer(row, "population", 0, 2000000000) < 50000;
    result.push_back(std::move(p));
}

Places geocoded(const string& body, bool& valid, bool& small) {
    const auto root = json::parse(body, nullptr, false);
    const auto& rows = field(root, "results");
    Places result;
    // A successful empty reply may contain only generationtime_ms.
    valid = rows.is_array() || (!root.contains("results") && field(root, "generationtime_ms").is_number());
    if (rows.is_array())
        for (const auto& row : rows) {
            addCity(result, row, small);
            if (result.size() == 10)
                break;
        }
    return result;
}

constexpr auto wiki = "/w/api.php?action=";
string alternate(const string& term, const GeoFetch& get) {
    const auto data =
        json::parse(get(GeoSource::wikidata, string(wiki) + "wbsearchentities&language=zh&uselang=en&search=" +
                                                 encode(term) + "&limit=8&format=json&origin=*"),
                    nullptr, false);
    const auto& matches = field(data, "search");
    if (matches.is_array()) {
        for (const auto& row : matches) {
            const auto matched = text(field(row, "match"), "text");
            const auto name = text(row, "label");
            if ((matched == term || matched == term + "市") && !name.empty() && name != term &&
                name.size() <= 96)
                return name;
        }
    }
    return {};
}

// Prefer the Chinese spelling closest to the user's text. Score whole UTF-8
// characters, not shared bytes. A missing translation keeps ROR's display name.
int schoolName(const json& labels, const string& term, const json& names, string& name) {
    int rank = 0;
    const auto key = compact(term);
    for (const auto& row : names) {
        const auto value = text(row, "value");
        if (has(field(row, "types"), "ror_display"))
            name = value;
        const auto alias = compact(value);
        if (alias.find(key) != string::npos)
            rank = std::max(rank, alias == key ? 4 : 3);
    }
    if (name.empty())
        return 0;
    int best = -1;
    const auto base = text(field(labels, "zh"), "value");
    for (const char* lang : {"zh-cn", "zh-hans", "zh"}) {
        const auto label = text(field(labels, lang), "value");
        if (label.empty())
            continue;
        int common = 0, chars = 0;
        for (size_t i = 0; i + 2 < term.size(); ++i) {
            if ((static_cast<unsigned char>(term[i]) & 0xf0) != 0xe0)
                continue;
            ++chars;
            if (label.find(term.data() + i, 0, 3) != string::npos)
                ++common;
        }
        const bool contains = label.find(term) != string::npos;
        // Break equal scores in favor of a simplified form also used as zh.
        const int score = (contains ? 1000 : 0) + 2 * common + (label == base && lang[2] == '-');
        if (score > best) {
            name = label;
            best = score;
        }
        if (contains)
            rank = std::max(rank, label == term ? 4 : 3);
        else if (common >= 2 && common * 2 >= chars)
            rank = std::max(rank, 2);
    }
    // Without translations the search index is the only Chinese signal.
    if (!rank && best < 0 &&
        std::any_of(term.begin(), term.end(), [](unsigned char c) { return c >= 0xe4 && c <= 0xe9; }))
        return 1;
    return rank;
}

std::vector<string> entities(const string& term, const GeoFetch& get, size_t localLimit, bool& valid) {
    const auto data =
        json::parse(get(GeoSource::wikidata,
                        string(wiki) + "query&list=search&srsearch=" +
                            encode(term + (localLimit ? " haswbstatement:P1566" : " haswbstatement:P6782")) +
                            "&srnamespace=0&srlimit=10&uselang=zh&srprop=snippet&format=json&origin=*"),
                    nullptr, false);
    const auto& hits = field(field(data, "query"), "search");
    if (!hits.is_array()) {
        valid = false;
        return {};
    }
    // Only opaque, well-formed item IDs are passed to ROR. Never forward
    // search snippets, arbitrary search syntax, or the user's raw query.
    std::vector<string> ids;
    for (const auto& hit : hits) {
        const auto id = text(hit, "title");
        if (id.size() < 2 || id.size() > 19 || id.front() != 'Q' ||
            id.find_first_not_of("0123456789", 1) != string::npos ||
            std::find(ids.begin(), ids.end(), id) != ids.end())
            continue;
        ids.push_back(id);
        if (ids.size() == (localLimit ? localLimit : 10u))
            break;
    }
    return ids;
}

Places localities(const std::vector<string>& ids, const GeoFetch& get, bool& valid) {
    Places result;
    for (const auto& id : ids) {
        const auto data = json::parse(get(GeoSource::wikidata, string(wiki) + "wbgetclaims&entity=" + id +
                                                                   "&property=P1566&format=json&origin=*"),
                                      nullptr, false);
        const auto& claims = field(data, "claims");
        const auto& codes = field(claims, "P1566");
        if (!claims.is_object())
            valid = false;
        if (!codes.is_array())
            continue;
        for (const auto& claim : codes) {
            const auto& snak = field(claim, "mainsnak");
            const auto value = text(field(snak, "datavalue"), "value");
            if (text(claim, "rank") == "deprecated" ||
                (snak.contains("property") && text(snak, "property") != "P1566") || value.empty() ||
                value.size() > 10 || value.find_first_not_of("0123456789") != string::npos)
                continue;
            const auto city =
                json::parse(get(GeoSource::meteo, "/v1/get?id=" + value + "&language=zh"), nullptr, false);
            bool small = false;
            if (number(integer(city, "id", 1, 2000000000)) == value)
                addCity(result, city, small);
            else
                valid = false;
            break;
        }
    }
    return result;
}

Places campuses(const string& term, const std::vector<string>& ids, const GeoFetch& get, bool& valid) {
    string filter, keys;
    for (const auto& id : ids) {
        if (!keys.empty()) {
            filter += " OR ";
            keys += "|";
        }
        filter += id;
        keys += id;
    }
    const auto response = json::parse(
        get(GeoSource::ror, "/v2/organizations?query.advanced=" + encode("external_ids.all:(" + filter + ")") +
                                "&filter=types:education"),
        nullptr, false);
    const auto& items = field(response, "items");
    if (!items.is_array()) {
        valid = false;
        return {};
    }
    if (items.empty())
        return {};
    const auto aliases = json::parse(
        get(GeoSource::wikidata, string(wiki) + "wbgetentities&ids=" + encode(keys) +
                                     "&languages=zh%7Czh-hans%7Czh-cn%7Cen&props=labels&format=json&origin=*"),
        nullptr, false);
    std::array<Places, 5> ranked;
    for (const auto& id : ids) {
        for (const auto& org : items) {
            const auto& external = field(org, "external_ids");
            if (text(org, "status") != "active" || !has(field(org, "types"), "education") ||
                !field(org, "names").is_array() || !field(org, "locations").is_array() ||
                !external.is_array() || std::none_of(external.begin(), external.end(), [&](const json& entry) {
                    return text(entry, "type") == "wikidata" && has(field(entry, "all"), id);
                }))
                continue;
            string name;
            const auto& labels = field(field(field(aliases, "entities"), id.c_str()), "labels");
            const int score = schoolName(labels, term, field(org, "names"), name);
            if (!score)
                continue;
            auto& result = ranked[score];
            for (const auto& loc : field(org, "locations")) {
                const auto geo = integer(loc, "geonames_id", 1, 2000000000);
                const auto& detail = field(loc, "geonames_details");
                Place p{"geo-" + number(geo),
                        text(detail, "name"),
                        area(text(detail, "country_subdivision_name"), text(detail, "country_name")),
                        read(detail, "lat", -90, 90),
                        read(detail, "lng", -180, 180),
                        text(detail, "country_code"),
                        name};
                if (geo == missing || !field(loc, "geonames_id").is_number_integer() || !p.valid() ||
                    p.countryCode.size() != 2 ||
                    p.countryCode.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZ") != string::npos ||
                    p.area.empty() || p.area.size() > 256 ||
                    std::any_of(result.begin(), result.end(),
                                [&](const Place& other) { return other.id == p.id && other.school == name; }))
                    continue;
                result.push_back(std::move(p));
                break;
            }
        }
    }
    // Do not let weaker suggestions bury an exact school, or let a list
    // of loosely related institutions crowd out the original city results.
    Places result;
    for (int rank = 4; rank > 0; --rank) {
        for (auto& p : ranked[rank]) {
            result.push_back(std::move(p));
            if (result.size() == 2)
                return result;
        }
        if (!result.empty())
            break;
    }
    return result;
}
} // namespace

std::vector<Place> parseCities(const std::string& body) {
    bool valid = false, small = false;
    return geocoded(body, valid, small);
}

std::vector<Place> findCities(std::string term, const GeoFetch& get, bool& valid) {
    valid = false;
    term.erase(0, term.find_first_not_of(" \t\r\n"));
    term.erase(term.find_last_not_of(" \t\r\n") + 1);
    if (term.empty() || term.size() > 384)
        return {};
    const auto key = compact(term);
    if (key.empty())
        return {};
    bool small = false;
    auto places = geocoded(get(GeoSource::meteo, queryCities(term)), valid, small);
    const auto ends = [&](const string& suffix) {
        return key.size() >= suffix.size() &&
               key.compare(key.size() - suffix.size(), suffix.size(), suffix) == 0;
    };
    bool university = false;
    for (const char* part :
         {"大学", "大學", "学院", "學院", "学校", "學校", "university", "college", "institute", "school"})
        university |= key.find(part) != string::npos;
    const bool city = ends("市") || ends("城") || ends("city");
    const bool district = ends("县") || ends("縣") || ends("郡") || ends("区") || ends("區") ||
                          ends("county") || ends("district");
    const size_t locality = university ? 0 : city ? 1 : district ? 2 : 0;
    if (locality && !places.empty())
        return places;
    const bool region = ends("州") || ends("省") || ends("state") || ends("province");
    if (!locality && places.empty() && !region && !university &&
        std::any_of(term.begin(), term.end(), [](unsigned char c) { return c >= 0xe4 && c <= 0xe9; })) {
        const auto name = alternate(term, get);
        if (!name.empty())
            places = geocoded(get(GeoSource::meteo, queryCities(name)), valid, small);
    }
    if (!places.empty() && !small && !region && !university)
        return places;
    const auto ids = entities(term, get, locality, valid);
    Places suggested;
    if (!ids.empty())
        suggested = locality ? localities(ids, get, valid) : campuses(term, ids, get, valid);
    valid |= !suggested.empty() || !places.empty();
    if (suggested.empty())
        return places;
    for (auto& p : places)
        if (suggested.size() < 10 &&
            std::none_of(suggested.begin(), suggested.end(), [&](const Place& s) { return s.id == p.id; }))
            suggested.push_back(std::move(p));
    return suggested;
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
