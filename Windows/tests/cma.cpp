#include "cma.hpp"
#include <cstdio>
#include <cstdlib>

using namespace rayn;
using std::string;

// All identifiers, messages, dates and links here are synthetic. No network,
// external files or real people's names are needed for this regression test.
namespace {
int checks = 0;
#define CHECK(x)                                                                                               \
    do {                                                                                                       \
        ++checks;                                                                                              \
        if (!(x)) {                                                                                            \
            std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, #x);                                          \
            std::exit(1);                                                                                      \
        }                                                                                                      \
    } while (0)

const string county = "330106", street = county + "001", city = "330100", province = "330000";
const auto now = parseCAPTime("2030-01-08T12:00:00Z");
const string sent = "2030-01-08T19:55:00+08:00", published = "Tue, 8 Jan 2030 12:00:00 GMT";
const string itemTime = "Tue, 08 Jan 2030 11:56:10 +0000";
const string archive =
    "https://alert-hub-hko.s3.amazonaws.com/cn-cma-xx/2030/01/08/11/58/2030-01-08-11-58-02-354-0cafe.xml";
string id(int n, const string& agency = county) {
    return agency + "99999999_2030010800" + std::to_string(10000 + n).substr(1);
}
string change(string s, const string& a, const string& b) {
    s.replace(s.find(a), a.size(), b);
    return s;
}
string row(const string& key, const string& time = itemTime, const string& url = archive) {
    return "<item><guid>" + key + "</guid><link>" + url + "</link><pubDate>" + time +
           "</pubDate><dc:date>2008-01-01T10:00:00Z</dc:date></item>";
}
string feed(const string& items, const string& clock = published) {
    return "<?xml version='1.0' encoding='UTF-8'?><rss version='2.0' "
           "xmlns:dc='http://purl.org/dc/elements/1.1/'><channel>"
           "<lastBuildDate>Mon, 01 Jan 2001 00:00:00 GMT</lastBuildDate><pubDate>" +
           clock + "</pubDate>" + items + "</channel></rss>";
}
string area(const string& code, const string& name = "甲区") {
    return "<area><areaDesc>" + name + "</areaDesc><geocode><value>" + code +
           "</value><valueName>CPEAS Geographic Code</valueName></geocode></area>";
}
const string whole = area(county + "000000");
string info(const string& areas = whole, const string& extra = "") {
    return "<info><language>zh-CN</language><severity>Severe</severity><senderName>操作员代号</senderName>"
           "<headline>示例气象台发布测试通报</headline><description><![CDATA[测试第一行\n]]>第二行 &amp; "
           "第三行</description>"
           "<instruction>测试提示</instruction>" +
           areas + extra + "</info>";
}
string cap(int n = 1, const string& type = "Alert", const string& ref = "", const string& body = info()) {
    return "<alert xmlns='urn:oasis:names:tc:emergency:cap:1.2'><identifier>" + id(n) + "</identifier><sent>" +
           sent + "</sent><status>Actual</status><msgType>" + type + "</msgType><scope>Public</scope>" +
           (ref.empty() ? "" : "<references>test,station," + ref + ",2030-01-08T19:57:00+08:00</references>") +
           body + "</alert>";
}
CmaRecord record(const string& xml, int n = 1, const string& code = county) {
    return readRecord(xml, code, id(n));
}

void directory() {
    const string exact = row(id(1)), related = row(id(2, city)) + row(id(3, province));
    const auto xml =
        feed(related + exact + exact + row(id(4, "330108")) + row(id(5, "330200")) + row(id(6, "320000")));
    const auto hits = readIndex(xml, street, now);
    CHECK(hits.valid && !hits.partial && hits.matches.size() == 3);
    CHECK(hits.matches[0].id == id(1) && hits.matches[1].id == id(2, city) &&
          hits.matches[2].id == id(3, province));
    CHECK(hits.matches[0].path == archive.substr(archive.find("/cn-cma-xx/")) &&
          hits.matches[0].sent == now - 230);
    CHECK(readIndex(xml, county, now).matches.size() == 3);
    CHECK(readIndex(xml, city, now).matches.size() == 4);
    CHECK(readIndex(xml, province, now).matches.size() == 1);
    CHECK(readIndex(xml, "110000", now).matches.empty());
    for (const auto* bad : {"", "33010", "3301060", "33010600", "330106xxxx", "33010600x", "810000"})
        CHECK(!readIndex(xml, bad, now).valid);

    string crowded;
    for (int j = 0; j < 10; ++j)
        crowded += row(id(j, city), "Tue, 08 Jan 2030 11:59:0" + std::to_string(j) + " GMT");
    const auto chosen = readIndex(feed(crowded + exact), street, now);
    CHECK(chosen.valid && chosen.partial && chosen.matches.size() == 8);
    CHECK(chosen.matches[0].id == id(1) && chosen.matches[1].id == id(9, city) &&
          chosen.matches[7].id == id(3, city));
    string national;
    for (int j = 1; j <= 999; ++j)
        national += row(id(j, "320100"));
    const auto full = readIndex(feed(national + row(id(1000, "320100"))), county, now);
    CHECK(full.valid && full.partial && full.matches.empty());
    const auto bounded =
        readIndex(feed(national + row(id(1000, "320100"), "Mon, 07 Jan 2030 12:00:00 GMT")), county, now);
    CHECK(bounded.valid && !bounded.partial && bounded.matches.empty());
    const auto future = readIndex(feed(row(id(1), "Tue, 08 Jan 2030 12:01:00 GMT")), county, now);
    CHECK(future.valid && future.partial && future.matches.empty());

    const auto legacy = readIndex(feed(row(id(1, "110229"))), "110000", now);
    CHECK(legacy.valid && legacy.matches.size() == 1);
    CHECK(readIndex(feed(row(id(1, "110229"))), "110108", now).matches.empty());
}

void invalidDirectory() {
    auto invalid = [](const string& xml) { return !readIndex(xml, county, now).valid; };
    const auto item = row(id(1)), xml = feed(item);
    for (const auto& url : {change(archive, "https:", "http:"), change(archive, "hko.", "hko.fake."),
                            change(archive, ".com/", ".com@outside.invalid/"),
                            change(archive, "/2030/", "/2029/"), change(archive, "/01/", "/%2f01/"),
                            archive + "?x=1", archive + "#fragment", change(archive, "0cafe", "0CAFE"),
                            change(archive, "0cafe", "../af"), change(archive, "58-02", "58-60"),
                            change(archive, "01/08/11/58/2030-01-08", "02/30/11/58/2030-02-30")})
        CHECK(invalid(feed(row(id(1), itemTime, url))));
    CHECK(invalid("") && invalid("<html/>") && invalid(feed("")));
    CHECK(invalid(feed(item + row(id(1), itemTime, change(archive, "0cafe", "0abcd")))));
    CHECK(invalid(feed(item, "Tue, 08 Jan 2030 10:59:59 GMT")));
    CHECK(invalid(feed(item, "Tue, 08 Jan 2030 12:05:01 GMT")));
    CHECK(invalid(feed(row(id(1), "Mon, 07 Jan 2030 11:59:59 GMT"))));
    CHECK(invalid(feed(row(id(1), "Tue, 08 Jan 2030 12:05:01 GMT"))));
    CHECK(invalid(feed(row(id(1), "Thu, 08 Jan 2030 11:56:10 GMT"))));
    CHECK(invalid(feed(row(id(1), "Tue, 08 Jan 2030 11:56:10 +0800"))));
    CHECK(invalid(change(xml, id(1), "invalid")));
    CHECK(invalid(change(xml, "<rss ", "<rss xmlns='urn:other' ")));
    CHECK(invalid(change(xml, "xmlns:dc", "xmlns:other")));
    CHECK(invalid(change(xml, "version='2.0'", "version='2.0' version='2.0'")));
    CHECK(invalid(change(xml, "<rss ", "<!DOCTYPE rss [<!ENTITY x 'bad'>]><rss ")));
    CHECK(invalid(change(xml, "</channel>", "<pubDate>" + published + "</pubDate></channel>")));
    CHECK(invalid(change(xml, "</guid>", "</guid><guid>" + id(1) + "</guid>")));
    CHECK(invalid(change(xml, "</channel>", "</x>")));
    CHECK(invalid(change(xml, "</rss>", "")));
    CHECK(invalid(change(xml, "<item>", "<item><category>&#0;</category>")));
    CHECK(invalid(change(xml, "<item>", "<item><category>&#xD800;</category>")));
    CHECK(invalid(change(xml, "<item>", "<item><category>&#x110000;</category>")));
    CHECK(invalid(change(xml, "<item>", "<item><?test unsupported?>")));
    CHECK(invalid(change(xml, "<guid>", "<guid xmlns='urn:bad'>")));
    CHECK(invalid(change(xml, id(1), string("\xc3\x28", 2))));
    CHECK(invalid(change(xml, "<item>", "<item><category>\x01</category>")));
    CHECK(invalid(xml + string(1, '\0')));
    CHECK(invalid(xml + string(2 * 1024 * 1024, ' ')));
}

void coverage() {
    const auto english = "<info><language>en-US</language>" + whole + "</info>";
    const auto local = area(street + "999", "甲街道"), other = area(county + "002000", "乙街道");
    const auto xml = cap(1, "Alert", "", english + info(local + other + local));
    const auto hit = record(xml, 1, street);
    CHECK(hit.valid && !hit.partial && hit.notice.source == "甲街道");
    CHECK(hit.notice.title == "示例气象台发布测试通报" && hit.notice.instruction == "测试提示");
    CHECK(hit.notice.detail == "测试第一行\n第二行 & 第三行");
    CHECK(record(change(xml, "测试提示", "&#x4E2D;&#25991;<![CDATA[ &unknown;]]>")).notice.instruction ==
          "中文 &unknown;");
    CHECK(hit.notice.issued == now - 300 && hit.notice.start == hit.notice.issued && !hit.notice.end);
    CHECK(hit.notice.severity == 3 && !hit.notice.cancelled);
    CHECK(record(xml).notice.source == "甲街道、乙街道");
    CHECK(record(xml, 1, city).notice.source == "甲街道、乙街道");
    CHECK(record(cap(), 1, street).notice.source == "甲区");
    const auto neighbor = record(cap(1, "Alert", "", english + info(other)), 1, street);
    CHECK(neighbor.valid && neighbor.notice.source.empty());
    CHECK(recentCMA({neighbor}, false, now).valid && recentCMA({neighbor}, false, now).items.empty());
    const auto broader =
        cap(1, "Alert", "", info(area(city + "000000", "甲市") + area(province + "000000", "甲省")));
    CHECK(record(broader, 1, street).notice.source == "甲市、甲省");
    auto legacy = cap(1, "Alert", "", info(area("110229000000", "市域")));
    CHECK(record(legacy, 1, "110000").notice.source == "市域");
    CHECK(record(legacy, 1, "110108").notice.source.empty());
}

void lifecycle() {
    const auto old = record(cap());
    const auto update = record(change(cap(2, "Update", id(1)), sent, "2030-01-08T11:56:00Z"), 2);
    CHECK(update.valid && update.replaces.size() == 1 && update.replaces[0] == old.notice.id);
    auto current = recentCMA({update, old}, false, now);
    CHECK(current.valid && !current.partial && current.items.size() == 1 && current.items[0].id == id(2));
    const auto shifted = record(cap(2, "Update", id(1), info(area("330108000000"))), 2);
    CHECK(shifted.valid && shifted.notice.source.empty());
    CHECK(recentCMA({old, shifted}, false, now).items.empty());
    const auto expired =
        record(cap(2, "Update", id(1), info(whole, "<expires>2030-01-08T12:00:00Z</expires>")), 2);
    CHECK(expired.valid && recentCMA({expired, old}, false, now).items.empty());
    const auto pending =
        record(cap(2, "Update", id(1), info(whole, "<effective>2030-01-08T12:01:00Z</effective>")), 2);
    CHECK(pending.valid && recentCMA({old, pending}, false, now).items.empty());
    const auto premature = record(change(cap(2, "Update", id(1)), sent, "2030-01-08T12:00:01Z"), 2);
    const auto stillValid = recentCMA({old, premature}, false, now);
    CHECK(stillValid.partial && stillValid.items.size() == 1 && stillValid.items.front().id == id(1));

    auto withdrawal = cap(3, "Cancel", id(2), info(whole, "<expires>2030-01-08T11:59:59Z</expires>"));
    withdrawal = change(withdrawal, "发布", "解除");
    const auto cancel = record(change(withdrawal, sent, "2030-01-08T11:59:00Z"), 3);
    const auto chain = recentCMA({old, cancel, update}, false, now);
    CHECK(chain.valid && !chain.partial && chain.items.size() == 1);
    const auto& removed = chain.items[0];
    CHECK(removed.id == id(3) && removed.severity == 0 && removed.cancelled && removed.end == now - 1);
    CHECK(removed.title == "示例气象台解除测试通报" && removed.detail == old.notice.detail);
    const auto control = record(cap(3, "Cancel", id(2), ""), 3);
    const auto onlyRefs = recentCMA({old, control, update}, false, now);
    CHECK(onlyRefs.valid && onlyRefs.partial && onlyRefs.items.empty());
    CHECK(record(cap(3, "Cancel"), 3).partial);
    CHECK(!record(cap(3, "Update", id(3)), 3).valid);

    CHECK(recentCMA({}, false, now).valid);
    const auto noHits = recentCMA({}, true, now);
    CHECK(noHits.valid && noHits.partial && noHits.items.empty());
    const auto failed = recentCMA({{}, {}}, false, now);
    CHECK(!failed.valid && failed.partial);
    const auto incomplete = recentCMA({old, {}, old}, false, now);
    CHECK(incomplete.valid && incomplete.partial && incomplete.items.size() == 1);
    const auto lesser = record(change(cap(4), "Severe", "Minor"), 4);
    const auto severe = record(change(cap(5), "Severe", "Extreme"), 5);
    current = recentCMA({lesser, old, severe}, false, now);
    CHECK(current.items.size() == 3 && current.items[0].id == id(5) && current.items[2].id == id(4));
    for (const auto* status : {"Test", "Draft", "Exercise", "System"}) {
        const auto ignored = record(change(cap(), "Actual", status));
        CHECK(ignored.valid && recentCMA({ignored}, false, now).items.empty());
    }
    for (const auto* scope : {"Private", "Restricted"}) {
        const auto ignored = record(change(cap(), "Public", scope));
        CHECK(ignored.valid && recentCMA({ignored}, false, now).items.empty());
    }
}

void timesAndStructure() {
    const auto good = cap();
    const auto prefixed =
        change(change(good, "<alert ", "<c:alert xmlns:c='urn:oasis:names:tc:emergency:cap:1.2' "), "</alert>",
               "</c:alert>");
    CHECK(record(prefixed).valid);
    const auto delayed =
        record(cap(1, "Alert", "", info(whole, "<effective>2030-01-08T11:57:00Z</effective>")));
    CHECK(delayed.notice.issued == now - 300 && delayed.notice.start == now - 180);
    CHECK(recentCMA({delayed}, false, now - 300 + 86400 - 1).items.size() == 1);
    CHECK(!recentCMA({delayed}, false, now - 300 + 86400).valid);
    const auto stale = record(cap(1, "Alert", "", info(whole, "<effective>2030-01-07T12:00:00Z</effective>")));
    CHECK(stale.valid && recentCMA({stale}, false, now).items.empty());
    const auto future = record(change(good, sent, "2030-01-08T12:00:00.100Z"));
    CHECK(future.valid && !recentCMA({future}, false, now).valid);
    const auto upcoming =
        record(cap(1, "Alert", "", info(whole, "<effective>2030-01-08T12:01:00Z</effective>")));
    CHECK(upcoming.valid && recentCMA({upcoming}, false, now).items.empty());
    CHECK(recentCMA({upcoming}, false, now + 60).items.size() == 1);
    CHECK(!record(good, 2).valid && !record(good, 1, "bad").valid);
    for (const auto& bad : {change(good, "cap:1.2", "cap:1.1"),
                            change(good, "<info>", "<info xmlns=''>"),
                            change(good, "<value>", "<value xmlns='urn:other'>"),
                            change(good, "zh-CN", "en-US"),
                            change(good, "Actual", "Invalid"),
                            change(good, "Public", "Everyone"),
                            change(good, "Alert", "Unknown"),
                            change(good, "CPEAS Geographic Code", "Other"),
                            change(good, county + "000000", county),
                            change(good, sent, "2030-02-30T12:00:00Z"),
                            change(good, sent, "2030-01-08T19:55:00"),
                            change(good, "</alert>", info() + "</alert>"),
                            change(good, "</alert>", ""),
                            change(good, "</info>", "<expires>2030-01-08T11:55:00Z</expires></info>"),
                            change(good, "</info>", "<effective>invalid</effective></info>"),
                            change(good, "</info>", "<expires/></info>"),
                            change(good, "</info>", "<effective>  </effective></info>"),
                            change(good, "</info>", "<headline>另一个标题</headline></info>"),
                            change(good, "<description>", "<description><b/>"),
                            change(good, "示例气象台发布测试通报", "　"),
                            change(good, "测试提示", "&undefined;"),
                            change(good, "测试提示", string(48001, 'A')),
                            good + string(192 * 1024, ' '),
                            cap(1, "Alert", "", info("")),
                            cap(1, "Alert", "", "")})
        CHECK(!record(bad).valid);
}
} // namespace

int main() {
    directory();
    invalidDirectory();
    coverage();
    lifecycle();
    timesAndStructure();
    std::printf("PASS %d offline CMA checks (RSS, CAP, coverage, timing, cancellation and failures)\n", checks);
}
