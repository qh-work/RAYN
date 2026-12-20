#include "services.hpp"
#include "advice.hpp"
#include "cma.hpp"
#include "qweather.hpp"
#include "qweather_options.hpp"
#include <cstdio>
#include <ctime>
#include <iterator>
#include <shlobj.h>
#include <winhttp.h>

namespace rayn {
namespace {
// Read only for a forecast job. Never copy the key into Place, Settings,
// request URLs, error messages or the result sent to the UI.
struct PersonalForecast {
    wchar_t host[254]{};
    wchar_t key[513]{};
    ~PersonalForecast() { SecureZeroMemory(key, sizeof(key)); }
    ForecastMode load() {
        const DWORD h = GetEnvironmentVariableW(L"RAYN_QWEATHER_HOST", host, DWORD(std::size(host)));
        const DWORD k = GetEnvironmentVariableW(L"RAYN_QWEATHER_API_KEY", key, DWORD(std::size(key)));
        if (h >= std::size(host) || k >= std::size(key))
            return ForecastMode::invalid;
        return forecastMode({host, h}, {key, k});
    }
};

struct Connection {
    HINTERNET h;
    explicit Connection(HINTERNET handle) : h(handle) {}
    Connection(const Connection&) = delete;
    ~Connection() {
        if (h)
            WinHttpCloseHandle(h);
    }
    explicit operator bool() const { return h != nullptr; }
};

// One client per worker. Reading multiple CAP documents reuses the same
// HTTPS connection, with a shared deadline for the whole lookup.
struct Client {
    Connection session{nullptr}, connection{nullptr};
    const wchar_t* connected = nullptr;
    Result& task;
    ULONGLONG deadline = GetTickCount64() + 24000;

    explicit Client(Result& r) : task(r) {
        // Respect a manually configured Windows proxy (and its bypass list).
        // For PAC/WPAD use WinHTTP's automatic proxy resolution.
        WINHTTP_CURRENT_USER_IE_PROXY_CONFIG proxy{};
        WinHttpGetIEProxyConfigForCurrentUser(&proxy);
        bool fixedProxy = proxy.lpszProxy && *proxy.lpszProxy && !proxy.lpszAutoConfigUrl;
        session.h =
            WinHttpOpen(L"RAYN-Weather/1.0.6 (https://github.com/qh-work/RAYN)",
                        fixedProxy ? WINHTTP_ACCESS_TYPE_NAMED_PROXY : WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                        fixedProxy ? proxy.lpszProxy : WINHTTP_NO_PROXY_NAME,
                        fixedProxy ? proxy.lpszProxyBypass : WINHTTP_NO_PROXY_BYPASS, 0);
        GlobalFree(proxy.lpszAutoConfigUrl);
        GlobalFree(proxy.lpszProxy);
        GlobalFree(proxy.lpszProxyBypass);
        if (!session && !fixedProxy) {
            session.h = WinHttpOpen(L"RAYN-Weather/1.0.6 (https://github.com/qh-work/RAYN)",
                                    WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, WINHTTP_NO_PROXY_NAME,
                                    WINHTTP_NO_PROXY_BYPASS, 0);
        }
        if (session)
            WinHttpSetTimeouts(session.h, 5000, 5500, 5000, 8500);
    }
    std::string get(const wchar_t* host, const std::string& path, size_t limit = 1024 * 1024) {
        return read(host, path, limit, nullptr);
    }
    std::string forecast(const PersonalForecast& personal, const char* resource) {
        const auto path = qweatherPath(task.place, resource);
        if (path.empty() || forecastMode(personal.host, personal.key) != ForecastMode::personal)
            return {};
        return read(personal.host, path, 1024 * 1024, personal.key);
    }

private:
    std::string read(const wchar_t* host, const std::string& path, size_t limit, const wchar_t* key) {
        if (!session || task.cancelled || GetTickCount64() >= deadline)
            return {};
        if (!connected || lstrcmpW(connected, host)) {
            if (connection)
                WinHttpCloseHandle(connection.h);
            connection.h = WinHttpConnect(session.h, host, INTERNET_DEFAULT_HTTPS_PORT, 0);
            connected = host;
        }
        if (!connection)
            return {};
        Connection request(WinHttpOpenRequest(connection.h, L"GET", wide(path).c_str(), nullptr,
                                              WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
                                              WINHTTP_FLAG_SECURE | WINHTTP_FLAG_REFRESH));
        if (!request)
            return {};
        DWORD disabled = WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_REDIRECTS;
        if (!WinHttpSetOption(request.h, WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled)))
            return {};
        if (key) {
            DWORD compression = WINHTTP_DECOMPRESSION_FLAG_GZIP | WINHTTP_DECOMPRESSION_FLAG_DEFLATE;
            if (!WinHttpSetOption(request.h, WINHTTP_OPTION_DECOMPRESSION, &compression, sizeof(compression))) {
                task.error = "无法启用天气数据解压，请检查 Windows 版本。";
                return {};
            }
            std::wstring header = L"X-QW-Api-Key: ";
            header.reserve(header.size() + std::char_traits<wchar_t>::length(key) + 2);
            header.append(key).append(L"\r\n");
            const BOOL added = WinHttpAddRequestHeaders(request.h, header.c_str(), DWORD(header.size()),
                                                        WINHTTP_ADDREQ_FLAG_ADD);
            SecureZeroMemory(header.data(), header.size() * sizeof(wchar_t));
            if (!added)
                return {};
        }
        if (task.cancelled ||
            !WinHttpSendRequest(request.h, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0,
                                0) ||
            !WinHttpReceiveResponse(request.h, nullptr))
            return {};
        DWORD status = 0, size = sizeof(status);
        if (!WinHttpQueryHeaders(request.h, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                                 WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX))
            return {};
        if (status == 429)
            task.error = "数据服务请求较多，请稍后刷新。";
        else if (key && (status == 401 || status == 403))
            task.error = "和风天气验证失败，请检查个人 API 配置和服务权限。";
        else if (key && status >= 500)
            task.error = "和风天气暂时不可用，请稍后刷新。";
        if (status != 200)
            return {};
        std::string bytes;
        DWORD length = 0;
        size = sizeof(length);
        if (WinHttpQueryHeaders(request.h, WINHTTP_QUERY_CONTENT_LENGTH | WINHTTP_QUERY_FLAG_NUMBER,
                                WINHTTP_HEADER_NAME_BY_INDEX, &length, &size, WINHTTP_NO_HEADER_INDEX)) {
            if (length > limit)
                return {};
            bytes.reserve(length);
        }
        char block[8192];
        while (!task.cancelled && GetTickCount64() < deadline) {
            DWORD n = 0;
            if (!WinHttpReadData(request.h, block, sizeof(block), &n) || n > limit - bytes.size())
                return {};
            if (!n)
                return bytes;
            bytes.append(block, n);
        }
        return {};
    }
};

void lookupForecast(Result& task) {
    PersonalForecast personal;
    switch (personal.load()) {
    case ForecastMode::standard:
        task.weather = parseWeather(Client(task).get(L"api.open-meteo.com", queryWeather(task.place)));
        return;
    case ForecastMode::invalid:
        task.error = "请检查和风天气的 API Host 与 API Key，或清除两项配置。";
        return;
    case ForecastMode::personal:
        break;
    }
    Client client(task);
    const auto current = client.forecast(personal, "current");
    if (current.empty())
        return;
    const auto hourly = client.forecast(personal, "hourly");
    if (hourly.empty())
        return;
    const auto daily = client.forecast(personal, "daily");
    if (daily.empty())
        return;
    task.weather = parseWeather(qweatherToOpenMeteo(current, hourly, daily));
    if (task.weather.valid())
        task.weather.fromQWeather = true;
    else
        task.error = "和风天气资料不完整或格式有误，请稍后刷新。";
}

void lookupWarnings(Result& task) {
    const auto code = mainlandCode(task.place);
    if (!code.empty()) {
        Client client(task);
        const auto index = readIndex(
            client.get(L"alert-feed-worldweather-org.s3.amazonaws.com", "/cn-cma-xx/rss.xml", 2 * 1024 * 1024),
            code, std::time(nullptr));
        if (index.valid) {
            std::vector<CmaRecord> records;
            bool partial = index.partial;
            for (const auto& link : index.matches) {
                if (task.cancelled)
                    return;
                auto row = readRecord(client.get(L"alert-hub-hko.s3.amazonaws.com", link.path, 192 * 1024),
                                      code, link.id);
                // An empty directory selection is distinct from attempts
                // where no CAP response could be verified.
                records.push_back(std::move(row));
            }
            task.official = recentCMA(std::move(records), partial, std::time(nullptr));
        }
    } else if (useNWS(task.place)) {
        char path[112];
        std::snprintf(path, sizeof(path), "/alerts/active?point=%.4f,%.4f&status=actual", task.place.latitude,
                      task.place.longitude);
        auto body = Client(task).get(L"api.weather.gov", path);
        task.official = parseNWS(body, std::time(nullptr));
    }
    if (!task.official.valid && task.error.empty())
        task.error = "暂时无法核实官方预警，请查看当地气象台最新消息。";
}

void process(Result& task) {
    if (task.cancelled)
        return;
    switch (task.kind) {
    case Request::forecast:
        lookupForecast(task);
        if (task.weather.valid() && !freshObservation(task.weather, std::time(nullptr))) {
            task.weather = {};
            task.error = "天气资料时间异常，请检查系统时间或稍后刷新。";
        }
        if (!task.weather.valid() && task.error.empty())
            task.error = "天气更新失败，请检查网络后刷新。";
        break;
    case Request::air:
        task.air = parseAir(Client(task).get(L"air-quality-api.open-meteo.com", queryAir(task.place)));
        if (!task.air.valid() && task.error.empty())
            task.error = "空气质量暂不可用";
        break;
    case Request::lookup: {
        // One cancellable deadline covers geocoding and any suggestions.
        Client client(task);
        bool valid = false;
        task.cities = findCities(
            task.term,
            [&](GeoSource service, const std::string& path) {
                const auto host = service == GeoSource::meteo      ? L"geocoding-api.open-meteo.com"
                                  : service == GeoSource::wikidata ? L"www.wikidata.org"
                                                                   : L"api.ror.org";
                return client.get(host, path, 512 * 1024);
            },
            valid);
        if (!task.cities.empty())
            task.error.clear();
        else if (task.error.empty())
            task.error = valid ? "没有匹配地点，请试试城市名或学校全名。"
                               : "联网搜索暂不可用，请稍后重试或选择本地城市。";
        break;
    }
    case Request::bulletins:
        lookupWarnings(task);
        break;
    case Request::position:
        locate(task);
        break;
    }
}

// The window owns its current requests. A completion message is only a
// wakeup, never an owning pointer. It is safe to close a window or replace a
// request between worker completion and UI dispatch.
void signal(Result& task) {
    if (task.cancelled)
        return;
    task.ready.store(true, std::memory_order_release);
    PostMessageW(task.target, completeMessage, 0, 0);
}
void CALLBACK background(PTP_CALLBACK_INSTANCE, void* raw) {
    std::unique_ptr<Token> owner(static_cast<Token*>(raw));
    auto& task = **owner;
    try {
        process(task);
    } catch (...) {
        task.error = "未能读取数据，请稍后重试。";
    }
    signal(task);
}

std::wstring settingsFile() {
    wchar_t folder[MAX_PATH]{};
    if (FAILED(SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA | CSIDL_FLAG_CREATE, nullptr, 0, folder)))
        return {};
    std::wstring directory = std::wstring(folder) + L"\\RAYN";
    if (!CreateDirectoryW(directory.c_str(), nullptr) && GetLastError() != ERROR_ALREADY_EXISTS)
        return {};
    return directory + L"\\weather.json";
}
} // namespace

void cancel(Token& task) {
    if (task)
        task->cancelled.store(true);
    task.reset();
}

Token submit(HWND window, Request kind, const Place& place, const std::string& term) {
    auto task = std::make_shared<Result>();
    task->target = window;
    task->kind = kind;
    task->place = place;
    task->term = term;
    auto* holder = new Token(task);
    if (!TrySubmitThreadpoolCallback(background, holder, nullptr)) {
        delete holder;
        task->error = "系统暂时无法开始请求。";
        signal(*task);
    }
    return task;
}

Settings loadSettings() {
    const auto path = settingsFile();
    if (path.empty())
        return {};
    HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                              FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE)
        return {};
    char buf[16384];
    DWORD n = 0;
    bool good = ReadFile(file, buf, sizeof(buf), &n, nullptr);
    CloseHandle(file);
    if (!good || n == 0 || n >= sizeof(buf))
        return {};
    return parseSettings(std::string(buf, n));
}

bool saveSettings(const Settings& state) {
    const auto path = settingsFile();
    if (path.empty())
        return false;
    const auto temp = path + L".tmp";
    auto data = serializeSettings(state);
    HANDLE file =
        CreateFileW(temp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE)
        return false;
    DWORD n = 0;
    bool good = WriteFile(file, data.data(), DWORD(data.size()), &n, nullptr) && n == data.size();
    CloseHandle(file);
    if (good && MoveFileExW(temp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING))
        return true;
    DeleteFileW(temp.c_str());
    return false;
}
} // namespace rayn
