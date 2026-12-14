#pragma once
#include "official.hpp"

namespace rayn {
// The geographic selection never leaves the device. The RSS is an index,
// not a list of currently active warnings.
struct CmaLink {
    std::string id, path;
    int64_t sent = 0; // UTC publication in the RSS index, not CAP issue time.
};
struct CmaIndex {
    std::vector<CmaLink> matches;
    bool valid = false, partial = false;
};
struct CmaRecord {
    Bulletin notice;
    std::vector<std::string> replaces;
    // A verified update can withdraw an earlier edition even if its new
    // area does not cover this place. Only matching notices have a source.
    bool valid = false, partial = false;
};
CmaIndex readIndex(const std::string& xml, const std::string& code, int64_t now);
CmaRecord readRecord(const std::string& xml, const std::string& code, const std::string& expectedId);
// Pass one row per attempted detail, including failures. An empty vector
// means the verified national index had no candidates for this place.
Official recentCMA(std::vector<CmaRecord> records, bool partial, int64_t now);
} // namespace rayn
