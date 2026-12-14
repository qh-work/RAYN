#include "official.hpp"
#include "model.hpp"
#include <nlohmann/json.hpp>
#include <iterator>
#include <map>
#include <set>
#include <utility>

namespace rayn {
namespace {
using Json = nlohmann::json;
using Instant = std::pair<int64_t, int>; // Whole UTC seconds and fractional nanoseconds.

int64_t daysBeforeYear(int year) {
    const int y = year - 1;
    return 365LL * y + y / 4 - y / 100 + y / 400;
}

// Do not use mktime. CAP offsets belong to the issuing agency and may differ
// from both the selected city's current offset and the computer's time zone.
Instant instant(std::string_view iso) {
    if (iso.size() < 20 || iso.size() > 35 || iso[10] != 'T' || iso[13] != ':' || iso[16] != ':' ||
        weekdayOf(std::string(iso.substr(0, 10))) < 0)
        return {};
    auto two = [&](size_t i) {
        if (iso[i] < '0' || iso[i] > '9' || iso[i + 1] < '0' || iso[i + 1] > '9')
            return -1;
        return (iso[i] - '0') * 10 + iso[i + 1] - '0';
    };
    const int year = 100 * two(0) + two(2), month = two(5), day = two(8);
    const int hour = two(11), minute = two(14), second = two(17);
    if (year < 2000 || hour < 0 || hour > 23 || minute < 0 || minute > 59 || second < 0 || second > 59)
        return {};
    size_t pos = 19;
    int nanos = 0;
    if (iso[pos] == '.') {
        const size_t first = ++pos;
        int place = 100000000;
        while (pos < iso.size() && iso[pos] >= '0' && iso[pos] <= '9') {
            if (!place)
                return {};
            nanos += (iso[pos++] - '0') * place;
            place /= 10;
        }
        if (pos == first)
            return {};
    }
    int offset = 0;
    if (iso.substr(pos) != "Z") {
        if (iso.size() - pos != 6 || (iso[pos] != '+' && iso[pos] != '-') || iso[pos + 3] != ':')
            return {};
        const int hours = two(pos + 1), minutes = two(pos + 4);
        if (hours < 0 || hours > 14 || minutes < 0 || minutes > 59 || (hours == 14 && minutes))
            return {};
        offset = (hours * 60 + minutes) * (iso[pos] == '-' ? -1 : 1);
    }
    // weekdayOf has already validated month lengths and Gregorian leap days.
    constexpr int beforeMonth[] = {0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334};
    const int64_t jan = daysBeforeYear(year);
    const bool leap = daysBeforeYear(year + 1) - jan == 366;
    const int64_t days = jan - daysBeforeYear(1970) + beforeMonth[month - 1] + (leap && month > 2) + day - 1;
    return {((days * 24 + hour) * 60 + minute - offset) * 60 + second, nanos};
}

struct Invalid {};
void require(bool ok) {
    if (!ok)
        throw Invalid{};
}

Json collection(const std::string& body) {
    // Keep the same byte budget as the network layer. Refuse ambiguous keys
    // rather than letting a second "features" replace an active warning list.
    require(body.size() <= 1024 * 1024 && body.find('\0') == std::string::npos);
    std::vector<std::set<std::string>> keys;
    using Event = Json::parse_event_t;
    return Json::parse(body, [&](int depth, Event event, Json& value) {
        require(depth <= 32);
        if (event == Event::object_start)
            keys.emplace_back();
        else if (event == Event::key)
            require(keys.back().insert(value.get_ref<const std::string&>()).second);
        else if (event == Event::object_end)
            keys.pop_back();
        return true;
    });
}

const Json& field(const Json& object, const char* name) {
    static const Json missingField;
    const auto it = object.find(name);
    return it == object.end() ? missingField : *it;
}

std::string text(const Json& object, const char* name, size_t limit, bool multiline = false) {
    const auto& value = field(object, name);
    if (value.is_null())
        return {};
    require(value.is_string());
    const auto& s = value.get_ref<const std::string&>();
    require(s.size() <= limit);
    for (unsigned char c : s)
        require((c >= 32 && c != 127) || (multiline && (c == '\r' || c == '\n' || c == '\t')));
    return s;
}

bool blank(std::string_view s) {
    // JSON decoding has validated UTF-8. Reject invisible IDs and titles
    // even if their only content is Unicode whitespace or a byte order mark.
    constexpr std::string_view spaces[] = {" ",      "\xc2\x85", "\u00a0", "\u1680", "\u2000", "\u2001",
                                           "\u2002", "\u2003",   "\u2004", "\u2005", "\u2006", "\u2007",
                                           "\u2008", "\u2009",   "\u200a", "\u200b", "\u2028", "\u2029",
                                           "\u202f", "\u205f",   "\u3000", "\ufeff"};
    while (!s.empty()) {
        const auto token = std::find_if(std::begin(spaces), std::end(spaces),
                                        [s](auto space) { return s.substr(0, space.size()) == space; });
        if (token == std::end(spaces))
            return false;
        s.remove_prefix(token->size());
    }
    return true;
}

bool priority(const Bulletin& a, const Bulletin& b) {
    return a.severity != b.severity ? a.severity > b.severity : a.start > b.start;
}

Official active(const Json& root, int64_t now) {
    const auto& features = field(root, "features");
    require(features.is_array() && features.size() <= 512);
    require(!root.contains("type") || root.at("type") == "FeatureCollection");
    Official result;
    std::map<std::string, size_t> seen;
    for (const auto& feature : features) {
        const auto& p = field(feature, "properties");
        require(p.is_object() && (!feature.contains("type") || feature.at("type") == "Feature"));
        Bulletin item;
        item.id = text(feature, "id", 1024);
        require(!blank(item.id));
        const auto& status = field(p, "status");
        if (status == "Test" || status == "Exercise" || status == "System" || status == "Draft")
            continue;
        require(status == "Actual");
        const auto& type = field(p, "messageType");
        if (type == "Cancel" || type == "Ack")
            continue;
        require(type == "Alert" || type == "Update");

        // The message validity can precede hazard onset. Never substitute
        // hazard onset/ends for the CAP effective/expires interval.
        const auto start = instant(text(p, field(p, "effective").is_null() ? "sent" : "effective", 35));
        const auto expiry = instant(text(p, "expires", 35));
        require(start.first && expiry.first && start < expiry);
        // At integer clock ticks [start, expiry) is [ceil(start), ceil(expiry)).
        item.start = start.first + (start.second != 0);
        item.end = expiry.first + (expiry.second != 0);
        item.title = text(p, "event", 1024);
        item.headline = text(p, "headline", 4096);
        if (blank(item.title))
            item.title = item.headline;
        require(!blank(item.title));
        item.detail = text(p, "description", 65536, true);
        item.instruction = text(p, "instruction", 32768, true);
        item.source = text(p, "senderName", 1024);
        if (blank(item.source))
            item.source = "National Weather Service";
        const auto severity = text(p, "severity", 64);
        item.severity = severity == "Extreme"    ? 4
                        : severity == "Severe"   ? 3
                        : severity == "Moderate" ? 2
                        : severity == "Minor"    ? 1
                                                 : 0;
        if (item.start > now || item.end <= now)
            continue;
        const auto [it, fresh] = seen.emplace(item.id, result.items.size());
        if (fresh)
            result.items.push_back(std::move(item));
        else if (priority(item, result.items[it->second]))
            result.items[it->second] = std::move(item);
    }
    std::stable_sort(result.items.begin(), result.items.end(), priority);
    result.valid = true;
    return result;
}
} // namespace

int64_t parseCAPTime(std::string_view iso) {
    return instant(iso).first;
}

Official parseNWS(const std::string& body, int64_t now) {
    try {
        return active(collection(body), now);
    } catch (const Invalid&) {
        return {};
    } catch (const Json::exception&) {
        return {};
    }
}
} // namespace rayn
