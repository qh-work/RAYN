#include "model.hpp"
#include <iterator>
#include <string_view>

namespace rayn {
namespace {
using Text = std::string_view;

// The compiler lays out both tables. All text references are relative to
// read-only pools, with no runtime parsing, pointers or per-entry allocations.
struct Parent {
    uint16_t full, shortened, province, pinyin, area;
};
struct Entry {
    uint32_t code;               // 0 denotes a preset, identified by its spelling
    int32_t latitude, longitude; // exact hundred-thousandths of a degree
    uint16_t name, pinyin, aliases, parent;
    uint8_t keyLength;
    bool district;
};
#include "places.inc"
static_assert(std::size(entries) <= UINT16_MAX && shortcuts <= std::size(entries));

Text word(const char* pool, uint16_t offset) {
    const char* p = pool + offset;
    return {p + 1, static_cast<unsigned char>(*p)};
}
Text label(uint16_t offset) {
    return word(labels, offset);
}
Text spelling(uint16_t offset) {
    return word(spellings, offset);
}
Place place(const Entry& e) {
    return {e.code ? "cn-" + std::to_string(e.code) : std::string(spelling(e.pinyin)),
            std::string(label(e.name)), std::string(label(parents[e.parent].area)), e.latitude / 1e5,
            e.longitude / 1e5};
}

// The caller already checked the suffix by itself. Also consider matches
// crossing the parent boundary, e.g. 广东深圳 + 南山区 and shenzhen + nanshan.
bool withParent(Text prefix, Text suffix, Text term) {
    if (prefix.size() + suffix.size() < term.size())
        return false;
    for (size_t i = prefix.find(term[0]); i != Text::npos; i = prefix.find(term[0], i + 1)) {
        const size_t n = std::min(prefix.size() - i, term.size());
        if (prefix.substr(i, n) == term.substr(0, n) && suffix.substr(0, term.size() - n) == term.substr(n))
            return true;
    }
    return false;
}
int rank(const Entry& e, Text term, Text alias, bool ascii) {
    const auto name = label(e.name);
    const auto key = name.substr(0, e.keyLength);
    const auto pinyin = spelling(e.pinyin);
    if (term == name || term == key || term == pinyin)
        return 0;
    const auto other = label(e.aliases);
    if (!other.empty() && other.find(alias) != Text::npos)
        return 1;
    if (key.substr(0, term.size()) == term || pinyin.substr(0, term.size()) == term)
        return 2;
    if (!other.empty() && other.find(term) != Text::npos)
        return 3;
    const auto& parent = parents[e.parent];
    if (ascii) {
        if (e.code && (pinyin.find(term) != Text::npos ||
                       (e.district && withParent(spelling(parent.pinyin), pinyin, term))))
            return 3;
    } else {
        const Text district = e.district ? name : Text{};
        if (name.find(term) != Text::npos || withParent(label(parent.full), district, term) ||
            withParent(label(parent.shortened), district, term) ||
            (e.district && withParent(label(parent.province), name, term)))
            return 3;
    }
    // A shortcut's spelling is a key, not part of a parent hierarchy.
    if (!e.code && pinyin.find(term) != Text::npos)
        return 4;
    return -1;
}
} // namespace

size_t Directory::count() {
    return std::size(entries);
}

std::vector<Place> Directory::search(const std::string& raw, size_t limit, bool* exactDomestic) {
    if (exactDomestic)
        *exactDomestic = false;
    std::vector<Place> result;
    if (!limit)
        return result;
    const auto term = compact(raw);
    result.reserve(std::min<size_t>(limit, shortcuts));
    if (term.empty()) {
        for (size_t i = 0; i < std::min(limit, shortcuts); ++i)
            result.push_back(place(entries[i]));
        return result;
    }

    const bool ascii = std::all_of(term.begin(), term.end(), [](unsigned char c) { return c < 128; });
    const auto alias = "|" + term + "|";
    // Stable buckets preserve catalog order and put cities before districts
    // at the same match quality, without sorting the entire match list.
    std::array<std::vector<uint16_t>, 10> matches;
    for (size_t i = 0; i < count(); ++i) {
        const auto& e = entries[i];
        const int score = rank(e, term, alias, ascii);
        if (exactDomestic && (score == 0 || score == 1) && (e.code || label(parents[e.parent].area) == "中国"))
            *exactDomestic = true;
        if (score >= 0)
            matches[score * 2 + e.district].push_back(static_cast<uint16_t>(i));
    }
    for (const auto& bucket : matches) {
        for (auto i : bucket) {
            const auto& e = entries[i];
            // Merge the standard shortcut with the equivalent municipality.
            if (std::none_of(result.begin(), result.end(), [&](const Place& p) {
                    return label(e.name) == p.name && std::abs(e.latitude / 1e5 - p.latitude) < .15 &&
                           std::abs(e.longitude / 1e5 - p.longitude) < .15;
                }))
                result.push_back(place(e));
            if (result.size() == limit)
                return result;
        }
    }
    return result;
}
} // namespace rayn
