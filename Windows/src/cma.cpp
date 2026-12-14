#include "cma.hpp"
#include "services.hpp"
#include <shlwapi.h>
#include <wrl/client.h>
#include <xmllite.h>
#include <algorithm>
#include <charconv>
#include <map>
#include <set>

namespace rayn {
namespace {
using Microsoft::WRL::ComPtr;
using std::string;
using std::string_view;
using std::wstring_view;
constexpr int64_t day = 86400;
constexpr size_t maxResults = 8;
constexpr wstring_view capNamespace = L"urn:oasis:names:tc:emergency:cap:1.2";

struct Invalid {};
void require(bool ok) {
    if (!ok)
        throw Invalid{};
}

// Some XmlLite implementations preserve unknown references as literal text.
// Accept only XML's five predefined names and valid Unicode references.
void checkReferences(string_view xml) {
    for (size_t i = xml.find_first_of("<&"); i != string_view::npos; i = xml.find_first_of("<&", i + 1)) {
        if (xml[i] == '<') {
            const bool comment = xml.substr(i, 4) == "<!--";
            if (comment || xml.substr(i, 9) == "<![CDATA[") {
                const auto end = xml.find(comment ? "-->" : "]]>", i + (comment ? 4 : 9));
                require(end != string_view::npos);
                i = end + 2;
            }
            continue;
        }
        const auto semicolon = xml.find(';', i + 1);
        require(semicolon != string_view::npos && semicolon <= i + 9);
        auto ref = xml.substr(i + 1, semicolon - i - 1);
        if (ref == "amp" || ref == "lt" || ref == "gt" || ref == "apos" || ref == "quot")
            continue;
        require(!ref.empty() && ref.front() == '#');
        const bool hex = ref.substr(0, 2) == "#x";
        ref.remove_prefix(hex ? 2 : 1);
        unsigned value = 0;
        const auto end = ref.data() + ref.size();
        const auto parsed = std::from_chars(ref.data(), end, value, hex ? 16 : 10);
        require(parsed.ec == std::errc{} && parsed.ptr == end &&
                (value == 9 || value == 10 || value == 13 || (value >= 32 && value <= 0xd7ff) ||
                 (value >= 0xe000 && value <= 0xfffd) || (value >= 0x10000 && value <= 0x10ffff)));
    }
}

// XmlLite resolves the namespace of every element, including nested changes.
// Keep duplicate fields visible so no second identifier or timestamp can win.
struct Element {
    std::wstring name, text;
    std::vector<Element> children;

    string field(wstring_view key, bool optional = false) const {
        const Element* found = nullptr;
        for (const auto& child : children) {
            if (child.name == key) {
                require(!found && child.children.empty());
                found = &child;
            }
        }
        if (!found && optional)
            return {};
        // Only missing timestamps may use the CAP defaults. An explicitly
        // empty timestamp is not a verified open-ended warning.
        require(found && (!found->text.empty() || (optional && key != L"effective" && key != L"expires")));
        return utf8(found->text);
    }
};

void checkAttributes(IXmlReader* reader) {
    UINT count = 0;
    require(SUCCEEDED(reader->GetAttributeCount(&count)) && count <= 64);
    if (!count)
        return;
    std::set<std::wstring> seen;
    for (UINT i = 0; i < count; ++i) {
        const wchar_t* ptr = nullptr;
        UINT n = 0;
        require((i ? reader->MoveToNextAttribute() : reader->MoveToFirstAttribute()) == S_OK &&
                SUCCEEDED(reader->GetQualifiedName(&ptr, &n)) && ptr && n && n <= 64 &&
                seen.emplace(ptr, n).second);
    }
    require(reader->MoveToElement() == S_OK);
}

Element document(const string& xml, bool cap) {
    require(!xml.empty() && xml.size() <= (cap ? 192U : 2048U) * 1024 &&
            std::none_of(xml.begin(), xml.end(),
                         [](unsigned char c) { return c < 32 && c != '\t' && c != '\r' && c != '\n'; }) &&
            xml.find("\xef\xbf\xbe") == string::npos && xml.find("\xef\xbf\xbf") == string::npos &&
            MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, xml.data(), int(xml.size()), nullptr, 0) > 0);
    checkReferences(xml);
    // Require a token outside the closed root. Wine's XmlLite otherwise
    // synthesizes missing end tags at EOF for a truncated response.
    const string input = xml + "<!--end-->";
    ComPtr<IStream> stream;
    stream.Attach(SHCreateMemStream(reinterpret_cast<const BYTE*>(input.data()), UINT(input.size())));
    ComPtr<IXmlReader> reader;
    require(stream &&
            SUCCEEDED(CreateXmlReader(__uuidof(IXmlReader), reinterpret_cast<void**>(reader.GetAddressOf()),
                                      nullptr)) &&
            SUCCEEDED(reader->SetProperty(XmlReaderProperty_DtdProcessing, DtdProcessing_Prohibit)) &&
            SUCCEEDED(reader->SetInput(stream.Get())));

    std::vector<Element> stack(1);
    XmlNodeType node;
    HRESULT hr;
    size_t count = 0;
    bool closed = false;
    while ((hr = reader->Read(&node)) == S_OK) {
        require(++count <= 90000 && node != XmlNodeType_DocumentType &&
                node != XmlNodeType_ProcessingInstruction);
        closed = node == XmlNodeType_Comment && stack.size() == 1;
        const wchar_t* ptr = nullptr;
        UINT n = 0;
        if (node == XmlNodeType_Element) {
            require(stack.size() <= 18 && SUCCEEDED(reader->GetNamespaceUri(&ptr, &n)));
            if (cap)
                require(ptr && wstring_view(ptr, n) == capNamespace);
            // The RSS also has prefixed extensions (dc:date etc.). They can
            // never supply an unqualified field such as guid or pubDate.
            const bool extension = !cap && n;
            require(SUCCEEDED(cap ? reader->GetLocalName(&ptr, &n) : reader->GetQualifiedName(&ptr, &n)) &&
                    ptr && n && n <= 64 &&
                    extension == (wstring_view(ptr, n).find(L':') != wstring_view::npos));
            stack.emplace_back();
            stack.back().name.assign(ptr, n);
            checkAttributes(reader.Get());
            if (!reader->IsEmptyElement())
                continue;
        } else if (node == XmlNodeType_Text || node == XmlNodeType_CDATA || node == XmlNodeType_Whitespace) {
            require(SUCCEEDED(reader->GetValue(&ptr, &n)) && stack.back().text.size() + n <= 65536);
            if (n)
                stack.back().text.append(ptr, n);
            continue;
        } else if (node != XmlNodeType_EndElement) {
            continue;
        }
        require(stack.size() > 1);
        auto element = std::move(stack.back());
        stack.pop_back();
        constexpr auto spaces = L" \t\r\n\u00a0\u200b\u3000\ufeff";
        auto& value = element.text;
        value.erase(0, value.find_first_not_of(spaces));
        value.erase(value.find_last_not_of(spaces) + 1);
        require(value.empty() || element.children.empty());
        stack.back().children.push_back(std::move(element));
    }
    require(hr == S_FALSE && closed && stack.size() == 1 &&
            stack[0].text.find_first_not_of(L" \r\n\t") == string::npos && stack[0].children.size() == 1 &&
            stack[0].children[0].name == (cap ? L"alert" : L"rss"));
    return std::move(stack[0].children[0]);
}

bool digits(string_view s) {
    return !s.empty() && s.find_first_not_of("0123456789") == string_view::npos;
}
bool validId(string_view id) {
    return id.size() == 29 && digits(id.substr(0, 14)) && id[14] == '_' && digits(id.substr(15));
}
bool mainland(string_view code) {
    if ((code.size() != 6 && code.size() != 9) || !digits(code))
        return false;
    const int region = 10 * (code[0] - '0') + code[1] - '0';
    return (region >= 11 && region <= 15) || (region >= 21 && region <= 23) || (region >= 31 && region <= 37) ||
           (region >= 41 && region <= 46) || (region >= 50 && region <= 54) || (region >= 61 && region <= 65);
}

// This determines which records to request, not their final coverage.
// Municipality and city views also include subsidiary offices (including
// historical codes), but never infer a district match from an office name.
int priority(string_view code, string_view agency) {
    const auto county = code.substr(0, 6), province = county.substr(0, 2);
    if (province != agency.substr(0, 2))
        return -1;
    if (agency == county)
        return 0;
    const bool sameCity = county.substr(0, 4) == agency.substr(0, 4);
    if (sameCity && agency.substr(4) == "00")
        return 1;
    if (agency.substr(2) == "0000")
        return 2;
    if (county.substr(4) != "00")
        return -1;
    if (county.substr(2) == "0000")
        return (province == "11" || province == "12" || province == "31" || province == "50") ? 3 : -1;
    return sameCity ? 3 : -1;
}
bool covers(string_view target, string_view area) {
    const auto county = area.substr(0, 6);
    if (priority(target, county) < 0)
        return false;
    return target.size() != 9 || target.substr(0, 6) != county || area.substr(6) == "000000" ||
           area.substr(0, 9) == target;
}

// Return just the path. The HTTPS host is fixed independently by the caller.
string pathOf(string_view url) {
    constexpr string_view origin = "https://alert-hub-hko.s3.amazonaws.com";
    constexpr string_view prefix = "/cn-cma-xx/";
    require(url.substr(0, origin.size()) == origin);
    url.remove_prefix(origin.size());
    require(url.substr(0, prefix.size()) == prefix);
    const auto path = url.substr(prefix.size());
    // YYYY/MM/DD/hh/mm/YYYY-MM-DD-hh-mm-ss-mmm-abcde.xml
    require(path.size() == 50 && path[4] == '/' && path[7] == '/' && path[10] == '/' && path[13] == '/' &&
            path[16] == '/' && path[33] == '-' && path[36] == '-' && digits(path.substr(37, 3)) &&
            path[40] == '-' && path.substr(41, 5).find_first_not_of("0123456789abcdef") == string_view::npos &&
            path.substr(46) == ".xml");
    string timestamp(path.substr(17, 19));
    string directory(path.substr(0, 16));
    std::replace(directory.begin(), directory.end(), '/', '-');
    require(timestamp.compare(0, 16, directory) == 0);
    timestamp[10] = 'T';
    timestamp[13] = timestamp[16] = ':';
    require(parseCAPTime(timestamp + "Z") != 0);
    return string(url);
}

// Do not let a permissive date parser normalize invalid calendar dates or
// silently use a local offset. The national feed uses GMT and +0000.
int64_t publication(string stamp) {
    if (stamp.size() >= 6 && stamp.compare(stamp.size() - 6, 6, " +0000") == 0)
        stamp.replace(stamp.size() - 6, 6, " GMT");
    if (stamp.size() == 28 && stamp[6] == ' ')
        stamp.insert(5, "0");
    require(stamp.size() == 29 && stamp.compare(3, 2, ", ") == 0 && stamp[7] == ' ' && stamp[11] == ' ' &&
            stamp[16] == ' ' && stamp.substr(25) == " GMT");
    constexpr string_view months = "JanFebMarAprMayJunJulAugSepOctNovDec";
    constexpr string_view weekdays = "SunMonTueWedThuFriSat";
    const auto m = months.find(stamp.substr(8, 3));
    require(m != string_view::npos && m % 3 == 0);
    const auto month = std::to_string(1 + m / 3);
    const string iso = stamp.substr(12, 4) + (month.size() == 1 ? "-0" : "-") + month + "-" +
                       stamp.substr(5, 2) + "T" + stamp.substr(17, 8) + "Z";
    const auto time = parseCAPTime(iso);
    require(time && weekdays.substr(weekdayOf(iso) * 3, 3) == stamp.substr(0, 3));
    return time;
}

// The suffix in a CMA identifier does not necessarily match the issue time.
int64_t capTime(const string& iso) {
    const auto seconds = parseCAPTime(iso);
    require(seconds);
    // At whole-second clock ticks, a fractional timestamp becomes effective
    // at the next whole second. This also applies to the exclusive expiry.
    return seconds + (iso[19] == '.' && iso.find_first_of("123456789", 20) < iso.find_first_of("Z+-", 20));
}

void references(CmaRecord& record, const string& raw) {
    // Sender names may contain commas and the reference time may repeat
    // the time of the newer message. Only the identifier is stable.
    for (size_t i = raw.find(','); i != string::npos; i = raw.find(',', i + 1)) {
        if (i + 30 >= raw.size() || raw[i + 30] != ',' || !validId(string_view(raw).substr(i + 1, 29)))
            continue;
        const auto old = raw.substr(i + 1, 29);
        require(old != record.notice.id);
        record.replaces.push_back(old);
    }
    record.partial = record.replaces.empty();
}

string matchedAreas(const Element& info, const string& code) {
    string source;
    bool geographic = false;
    std::set<string> labels;
    for (const auto& area : info.children) {
        if (area.name != L"area")
            continue;
        const auto label = area.field(L"areaDesc");
        require(label.size() <= 2048);
        for (const auto& tag : area.children) {
            if (tag.name != L"geocode" || tag.field(L"valueName") != "CPEAS Geographic Code")
                continue;
            const auto value = tag.field(L"value");
            require(value.size() == 12 && digits(value));
            geographic = true;
            if (covers(code, value) && labels.insert(label).second) {
                if (!source.empty())
                    source += "、";
                source += label;
            }
        }
    }
    require(geographic);
    return source;
}
} // namespace

CmaIndex readIndex(const string& xml, const string& code, int64_t now) {
    try {
        require(mainland(code) && now > day);
        const auto rss = document(xml, false);
        const Element* channel = nullptr;
        for (const auto& entry : rss.children) {
            if (entry.name == L"channel") {
                require(!channel);
                channel = &entry;
            }
        }
        require(channel);
        // lastBuildDate is fixed in this feed. pubDate describes freshness.
        const auto published = publication(channel->field(L"pubDate"));
        require(published >= now - 3600 && published - 300 <= now);
        CmaIndex result;
        std::map<string, string> seen;
        int64_t newest = 0, oldest = published + 300;
        size_t count = 0;
        for (const auto& entry : channel->children) {
            if (entry.name != L"item")
                continue;
            require(++count <= 2000);
            CmaLink item{entry.field(L"guid"), pathOf(entry.field(L"link")),
                         publication(entry.field(L"pubDate"))};
            require(validId(item.id) && item.sent <= published + 300);
            const auto [it, fresh] = seen.emplace(item.id, item.path);
            require(fresh || it->second == item.path);
            if (!fresh)
                continue;
            newest = std::max(newest, item.sent);
            oldest = std::min(oldest, item.sent);
            if (item.sent <= now - day || priority(code, string_view(item.id).substr(0, 6)) < 0)
                continue;
            if (item.sent > now)
                result.partial = true;
            else
                result.matches.push_back(std::move(item));
        }
        require(count && newest >= now - day);
        if (count >= 1000 && oldest > now - day)
            result.partial = true;
        std::stable_sort(result.matches.begin(), result.matches.end(), [&](const CmaLink& a, const CmaLink& b) {
            const int x = priority(code, string_view(a.id).substr(0, 6)),
                      y = priority(code, string_view(b.id).substr(0, 6));
            return x != y ? x < y : a.sent > b.sent;
        });
        if (result.matches.size() > maxResults) {
            result.matches.resize(maxResults);
            result.partial = true;
        }
        result.valid = true;
        return result;
    } catch (const Invalid&) {
        return {};
    }
}

CmaRecord readRecord(const string& xml, const string& code, const string& expectedId) {
    try {
        require(mainland(code) && validId(expectedId));
        const auto alert = document(xml, true);
        require(alert.field(L"identifier") == expectedId);
        CmaRecord record;
        record.valid = true;
        const auto status = alert.field(L"status"), scope = alert.field(L"scope");
        if (status == "Test" || status == "Draft" || status == "System" || status == "Exercise" ||
            scope == "Private" || scope == "Restricted")
            return record;
        require(status == "Actual" && scope == "Public");
        const auto type = alert.field(L"msgType");
        require(type == "Alert" || type == "Update" || type == "Cancel");
        auto& item = record.notice;
        item.id = expectedId;
        item.issued = capTime(alert.field(L"sent"));
        item.cancelled = type == "Cancel";
        if (type != "Alert")
            references(record, alert.field(L"references", true));

        const Element* info = nullptr;
        for (const auto& child : alert.children) {
            if (child.name == L"info" && child.field(L"language", true) == "zh-CN") {
                require(!info);
                info = &child;
            }
        }
        // A withdrawal without a Chinese info block can still supersede
        // an older message, but supplies no text suitable for display.
        if (!info && !record.replaces.empty()) {
            record.partial = true;
            return record;
        }
        require(info);
        item.source = matchedAreas(*info, code);
        const auto start = info->field(L"effective", true), end = info->field(L"expires", true);
        item.start = start.empty() ? item.issued : capTime(start);
        item.end = end.empty() ? 0 : capTime(end);
        require(!item.end || item.end > item.start);
        item.title = info->field(L"headline");
        item.detail = info->field(L"description");
        item.instruction = info->field(L"instruction", true);
        require(item.title.size() <= 2048 && item.detail.size() <= 48000 && item.instruction.size() <= 48000);
        const auto rank = info->field(L"severity", true);
        if (!item.cancelled)
            item.severity = rank == "Extreme"    ? 4
                            : rank == "Severe"   ? 3
                            : rank == "Moderate" ? 2
                            : rank == "Minor"    ? 1
                                                 : 0;
        return record;
    } catch (const Invalid&) {
        return {};
    }
}

Official recentCMA(std::vector<CmaRecord> records, bool partial, int64_t now) {
    if (now <= day)
        return {};
    Official result;
    result.partial = partial;
    result.valid = records.empty();
    std::set<string> hidden;
    for (auto& record : records) {
        const auto& item = record.notice;
        // Ignore recognized exercises/private messages (no public identifier).
        if (!record.valid || (!item.id.empty() && (item.issued <= now - day || item.issued > now))) {
            record.valid = false;
            result.partial = true;
            continue;
        }
        result.valid = true;
        result.partial |= record.partial;
        // A newer edition may have different coverage or already be expired.
        // Apply the references before filtering what is visible locally.
        hidden.insert(record.replaces.begin(), record.replaces.end());
    }
    for (auto& record : records) {
        auto& item = record.notice;
        if (!record.valid || item.source.empty() || item.start > now || item.start <= now - day ||
            (!item.cancelled && item.end && item.end <= now) || !hidden.insert(item.id).second)
            continue;
        result.items.push_back(std::move(item));
    }
    std::sort(result.items.begin(), result.items.end(), [](const Bulletin& a, const Bulletin& b) {
        if (a.severity != b.severity)
            return a.severity > b.severity;
        return a.start != b.start ? a.start > b.start : a.id < b.id;
    });
    return result;
}
} // namespace rayn
