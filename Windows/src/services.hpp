#pragma once
#include "model.hpp"
#include "official.hpp"
#include <windows.h>
#include <memory>
#include <atomic>

namespace rayn {
inline std::wstring wide(const std::string& s) {
    int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.data(), int(s.size()), nullptr, 0);
    if (count <= 0)
        return {};
    std::wstring w(count, L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.data(), int(s.size()), w.data(), count);
    return w;
}
inline std::string utf8(const std::wstring& s) {
    int count = WideCharToMultiByte(CP_UTF8, 0, s.data(), int(s.size()), nullptr, 0, nullptr, nullptr);
    if (count <= 0)
        return {};
    std::string value(count, '\0');
    WideCharToMultiByte(CP_UTF8, 0, s.data(), int(s.size()), value.data(), count, nullptr, nullptr);
    return value;
}

constexpr UINT completeMessage = WM_APP + 21;
enum class Request { forecast, air, lookup, position, bulletins };
struct Result;
using Token = std::shared_ptr<Result>;

struct Result {
    HWND target{};
    Request kind{};
    std::atomic_bool cancelled{false}, ready{false};
    Place place;
    std::string term;
    Weather weather;
    Air air;
    Official official;
    std::vector<Place> cities;
    std::string error;
};

void locate(Result& task);
Token submit(HWND window, Request kind, const Place& place, const std::string& term = {});
void cancel(Token& task);
Settings loadSettings();
bool saveSettings(const Settings&);
} // namespace rayn
