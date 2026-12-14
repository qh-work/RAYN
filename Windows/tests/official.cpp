#include "official.hpp"
#include <nlohmann/json.hpp>
#include <cassert>
#include <fstream>
#include <iostream>
#include <sstream>

using namespace rayn;
namespace {
using Json = nlohmann::json;
constexpr int64_t now = 1709251200; // 2024-03-01 00:00:00 UTC

Json alert(const std::string& id = "sample", const std::string& severity = "Moderate") {
    const Json properties = {{"status", "Actual"},
                             {"messageType", "Alert"},
                             {"severity", severity},
                             {"event", "Wind Advisory"},
                             {"headline", "Wind Advisory issued for the test area"},
                             {"description", "Strong winds.\r\n\r\n* Gusts < 60 mph & falling branches."},
                             {"instruction", "Stay indoors.\n注意安全。🌧️"},
                             {"senderName", "NWS Test Office"},
                             {"effective", "2024-02-29T18:45:00-05:00"},
                             {"expires", "2024-03-01T06:15:00+05:45"},
                             {"onset", "2024-03-01T02:00:00Z"},
                             {"ends", "2024-03-01T04:00:00Z"}};
    return {{"type", "Feature"}, {"id", id}, {"properties", properties}};
}

Official parse(const std::vector<Json>& features, int64_t at = now) {
    return parseNWS(Json{{"type", "FeatureCollection"}, {"features", features}}.dump(), at);
}

void rejected(const std::string& raw) {
    const auto result = parseNWS(raw, now);
    assert(!result.valid && !result.partial && result.items.empty());
}

void invalidFeature(const Json& feature) {
    // No bad row may turn into an all-clear or a partially trusted result.
    const auto one = parse({feature});
    const auto mixed = parse({alert(), feature});
    assert(!one.valid && one.items.empty());
    assert(!mixed.valid && mixed.items.empty());
}

void times() {
    for (const auto* same :
         {"2024-03-01T00:00:00Z", "2024-03-01T00:00:00.001+00:00", "2024-03-01T08:00:00+08:00",
          "2024-02-29T14:30:00-09:30", "2024-03-01T14:00:00+14:00", "2024-03-01T05:45:00.123456789+05:45"})
        assert(parseCAPTime(same) == now);
    assert(parseCAPTime("2000-02-29T00:00:00Z") == 951782400);
    assert(parseCAPTime("2100-03-01T00:00:00Z") == 4107542400LL);
    for (const auto* bad : {"",
                            "2024-03-01T00:00:00",
                            "2024-03-01 00:00:00Z",
                            "2024-03-01T00:00Z",
                            "2024-03-01T00:00:00+0800",
                            "2024-03-01T00:00:00Z ",
                            "2024-03-01T00:00:00.Z",
                            "2024-03-01T00:00:00.1234567890Z",
                            "2024-03-01T24:00:00Z",
                            "2024-03-01T00:60:00Z",
                            "2024-03-01T00:00:60Z",
                            "2024-03-01T00:xx:00Z",
                            "2024-03-01T00:00:00+14:01",
                            "2024-03-01T00:00:00-01:60",
                            "2024-03-01T00:00:00-18:00",
                            "2024-03-01T00:00:00+01:0x",
                            "2024-02-30T00:00:00Z",
                            "2100-02-29T00:00:00Z",
                            "2024-00-01T00:00:00Z",
                            "2024-04-31T00:00:00Z",
                            "2024-12-00T00:00:00Z",
                            "1999-12-31T23:59:59Z"})
        assert(parseCAPTime(bad) == 0);
}

void validity() {
    auto row = alert();
    const auto before = parse({row}, now - 901);
    assert(before.valid && before.items.empty());
    const auto started = parse({row}, now - 900);
    assert(started.valid && !started.partial && started.items.size() == 1);
    const auto& item = started.items.front();
    assert(item.severity == 2 && item.start == now - 900 && item.end == now + 1800);
    assert(item.title == "Wind Advisory" && item.source == "NWS Test Office" && item.id == "sample");
    assert(item.detail == "Strong winds.\r\n\r\n* Gusts < 60 mph & falling branches.");
    assert(item.instruction == "Stay indoors.\n注意安全。🌧️");
    const auto expired = parse({row}, item.end);
    assert(expired.valid && expired.items.empty());
    auto& fields = row["properties"];
    fields["effective"] = "2024-03-01T00:00:00.500Z";
    fields["expires"] = "2024-03-01T00:00:01.100Z";
    assert(parse({row}, now).items.empty());
    const auto fractional = parse({row}, now + 1);
    assert(fractional.valid && fractional.items.size() == 1);
    assert(fractional.items.front().start == now + 1 && fractional.items.front().end == now + 2);
    assert(parse({row}, now + 2).items.empty());
    fields["expires"] = "2024-03-01T00:00:00.400Z";
    invalidFeature(row);
}

void filters() {
    auto empty = parseNWS(R"({"features":[]})", now);
    assert(empty.valid && !empty.partial && empty.items.empty());
    std::vector<Json> ignored;
    for (const auto* status : {"Exercise", "System", "Test", "Draft"})
        ignored.push_back({{"id", status}, {"properties", {{"status", status}}}});
    for (const auto* type : {"Cancel", "Ack"})
        ignored.push_back({{"id", type}, {"properties", {{"status", "Actual"}, {"messageType", type}}}});
    empty = parse(ignored);
    assert(empty.valid && empty.items.empty());

    auto update = alert("update", "Severe");
    auto& p = update["properties"];
    p["messageType"] = "Update";
    p["effective"] = nullptr;
    p["sent"] = "2024-02-29T23:59:00Z";
    p["event"] = nullptr;
    p["headline"] = "Updated warning";
    p["description"] = p["instruction"] = p["senderName"] = nullptr;
    auto old = alert("update", "Severe");
    auto unknown = alert("unknown");
    unknown["properties"].erase("severity");
    auto result = parse({alert("low", "Minor"), alert("repeat", "Minor"), old, unknown, alert("mid"),
                         alert("high", "Severe"), alert("repeat", "Extreme"), update, old, alert("repeat")});
    assert(result.valid && result.items.size() == 6);
    const auto& rows = result.items;
    assert(rows[0].id == "repeat" && rows[0].severity == 4);
    assert(rows[1].id == "update" && rows[1].title == "Updated warning" && rows[1].start == now - 60);
    assert(rows[1].detail.empty() && rows[1].instruction.empty() &&
           rows[1].source == "National Weather Service");
    assert(rows[2].id == "high" && rows[2].severity == 3);
    assert(rows[3].id == "mid" && rows[4].id == "low" && rows[5].severity == 0);
}

void invalid() {
    for (const auto* bad :
         {"", "null", "{", "[]", "{}", R"({"features":null})", R"({"features":{}})",
          R"({"features":[],"type":"Feature"})", R"({"features":[null]})", R"({"features":[{"id":"x"}]})",
          R"({"features":[{}],"features":[]})", R"({"features":[]}x)"})
        rejected(bad);
    const std::string clean = R"({"features":[]})";
    rejected(clean + '\0' + "trailing");
    rejected(clean + std::string(1024 * 1024, ' '));
    rejected(std::string(R"({"features":[],"invalid":")") + '\xff' + R"("})");
    rejected(std::string(1000, '[') + std::string(1000, ']'));
    invalidFeature(alert("  "));
    invalidFeature(alert("\u3000\u202f\u200b"));
    invalidFeature(alert(std::string(1025, 'x')));
    auto wrongType = alert();
    wrongType["type"] = "FeatureCollection";
    invalidFeature(wrongType);
    auto broken = alert();
    broken["properties"].erase("status");
    invalidFeature(broken);
    broken = alert();
    broken["properties"].erase("event");
    broken["properties"]["headline"] = " ";
    invalidFeature(broken);
    for (const auto& change : Json::array({{"status", "Invalid"},
                                           {"messageType", "Other"},
                                           {"event", false},
                                           {"expires", nullptr},
                                           {"severity", 7},
                                           {"description", 5},
                                           {"senderName", true},
                                           {"instruction", Json::object()},
                                           {"expires", "2024-02-29T23:45:00Z"},
                                           {"effective", "2024-02-30T01:00:00Z"},
                                           {"effective", "2024-02-28T01:00:00"},
                                           {"description", std::string(65537, 'x')},
                                           {"instruction", std::string("stop\0now", 8)}})) {
        auto row = alert();
        row["properties"][change[0].get<std::string>()] = change[1];
        invalidFeature(row);
    }
}

void captured(const char* path) {
    std::ifstream file(path, std::ios::binary);
    assert(file.good());
    std::ostringstream data;
    data << file.rdbuf();
    const auto fixture = Json::parse(data.str());
    const auto at = parseCAPTime(fixture.at("updated").get<std::string>());
    assert(at != 0);
    const auto result = parseNWS(data.str(), at);
    assert(result.valid && !result.partial);
    for (const auto& item : result.items)
        assert(!item.title.empty() && item.start <= at && at < item.end);
    std::cout << "PASS captured NWS response (" << result.items.size() << " active)\n";
}
} // namespace

int main(int argc, char** argv) {
    times();
    validity();
    filters();
    invalid();
    if (argc > 1)
        captured(argv[1]);
    std::cout << "PASS NWS times, text, expiry, controls, deduplication and invalid data\n";
}
