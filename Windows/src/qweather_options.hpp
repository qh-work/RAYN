#pragma once
#include <string_view>

namespace rayn {
enum class ForecastMode { standard, personal, invalid };

// Accept a bare, lower-case DNS name only. Each label must be valid, including
// regional labels between the project identifier and the service domain.
constexpr bool validQWeatherHost(std::wstring_view host) {
    constexpr std::wstring_view suffix = L".qweatherapi.com";
    if (host.size() > 253 || host.size() <= suffix.size() ||
        host.substr(host.size() - suffix.size()) != suffix)
        return false;
    unsigned length = 0;
    bool hyphen = false;
    for (wchar_t c : host) {
        if (c == L'.') {
            if (!length || hyphen)
                return false;
            length = 0;
            continue;
        }
        hyphen = c == L'-';
        const bool alphanumeric = (c >= L'a' && c <= L'z') || (c >= L'0' && c <= L'9');
        if (!alphanumeric && !(hyphen && length))
            return false;
        if (++length > 63)
            return false;
    }
    return length && !hyphen;
}

constexpr ForecastMode forecastMode(std::wstring_view host, std::wstring_view key) {
    if (host.empty() && key.empty())
        return ForecastMode::standard;
    if (!validQWeatherHost(host) || key.empty() || key.size() > 512)
        return ForecastMode::invalid;
    for (wchar_t c : key)
        if (c < 0x21 || c > 0x7e)
            return ForecastMode::invalid;
    return ForecastMode::personal;
}
} // namespace rayn
