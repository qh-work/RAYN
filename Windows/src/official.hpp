#pragma once

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace rayn {

struct Bulletin {
    std::string title, detail, instruction, source;
    int severity = 0;
    // UTC seconds. A zero end means the issuer did not supply an expiry.
    int64_t start = 0, end = 0;
    std::string id;
    // CAP issue time can precede the effective time. A cancellation is a
    // recent message for reference, never an active warning.
    int64_t issued = 0;
    bool cancelled = false;
    std::string headline{};
};

struct Official {
    // Only a checked response can establish that no active alerts were found.
    bool valid = false;
    std::vector<Bulletin> items;
    bool partial = false;
};

// Whole UTC Unix seconds. Reject missing offsets and dates before 2000 with zero.
int64_t parseCAPTime(std::string_view iso);
Official parseNWS(const std::string& body, int64_t now);

} // namespace rayn
