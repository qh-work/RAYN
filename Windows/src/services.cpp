#include "services.hpp"
#include <shlobj.h>
#include <winhttp.h>

namespace rayn {
namespace {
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

std::string get(const wchar_t* host, const std::string& path, Result& task) {
    if (task.cancelled)
        return {};
    const ULONGLONG deadline = GetTickCount64() + 19000;
    // Respect a manually configured Windows proxy (and its bypass list).
    // For PAC/WPAD use WinHTTP's automatic proxy resolution.
    WINHTTP_CURRENT_USER_IE_PROXY_CONFIG proxy{};
    WinHttpGetIEProxyConfigForCurrentUser(&proxy);
    bool fixedProxy = proxy.lpszProxy && *proxy.lpszProxy && !proxy.lpszAutoConfigUrl;
    Connection session(WinHttpOpen(
        L"RAYN-Weather/1.0", fixedProxy ? WINHTTP_ACCESS_TYPE_NAMED_PROXY : WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
        fixedProxy ? proxy.lpszProxy : WINHTTP_NO_PROXY_NAME,
        fixedProxy ? proxy.lpszProxyBypass : WINHTTP_NO_PROXY_BYPASS, 0));
    GlobalFree(proxy.lpszAutoConfigUrl);
    GlobalFree(proxy.lpszProxy);
    GlobalFree(proxy.lpszProxyBypass);
    if (!session && !fixedProxy) {
        session.h = WinHttpOpen(L"RAYN-Weather/1.0", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, WINHTTP_NO_PROXY_NAME,
                                WINHTTP_NO_PROXY_BYPASS, 0);
    }
    if (!session)
        return {};
    WinHttpSetTimeouts(session.h, 5000, 5500, 5000, 8500);
    Connection connection(WinHttpConnect(session.h, host, INTERNET_DEFAULT_HTTPS_PORT, 0));
    if (!connection)
        return {};
    Connection request(WinHttpOpenRequest(connection.h, L"GET", wide(path).c_str(), nullptr, WINHTTP_NO_REFERER,
                                          WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE));
    if (!request)
        return {};
    DWORD disabled = WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_REDIRECTS;
    if (!WinHttpSetOption(request.h, WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled)))
        return {};
    if (task.cancelled ||
        !WinHttpSendRequest(request.h, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0) ||
        !WinHttpReceiveResponse(request.h, nullptr))
        return {};
    DWORD status = 0, size = sizeof(status);
    if (!WinHttpQueryHeaders(request.h, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                             WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX))
        return {};
    if (status == 429)
        task.error = "数据服务请求较多，请稍后刷新。";
    if (status != 200)
        return {};
    std::string bytes;
    char block[8192];
    while (!task.cancelled && GetTickCount64() < deadline) {
        DWORD n = 0;
        if (!WinHttpReadData(request.h, block, sizeof(block), &n) || bytes.size() + n > 1024 * 1024)
            return {};
        if (!n)
            return bytes;
        bytes.append(block, n);
    }
    return {};
}

void process(Result& task) {
    if (task.cancelled)
        return;
    switch (task.kind) {
    case Request::forecast:
        task.weather = parseWeather(get(L"api.open-meteo.com", queryWeather(task.place), task));
        if (!task.weather.valid() && task.error.empty())
            task.error = "天气更新失败，请检查网络后刷新。";
        break;
    case Request::air:
        task.air = parseAir(get(L"air-quality-api.open-meteo.com", queryAir(task.place), task));
        if (!task.air.valid() && task.error.empty())
            task.error = "空气质量暂不可用";
        break;
    case Request::lookup: {
        const auto body = get(L"geocoding-api.open-meteo.com", queryCities(task.term), task);
        task.cities = parseCities(body);
        if (task.cities.empty() && task.error.empty()) {
            task.error =
                body.empty() ? "联网搜索失败，仍可使用本地城市列表。" : "未找到地点，试试英文或其他拼写。";
        }
        break;
    }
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

std::string directoryResource() {
    auto module = GetModuleHandleW(nullptr);
    auto key = FindResourceW(module, MAKEINTRESOURCEW(102), RT_RCDATA);
    if (!key)
        return {};
    const auto* data = static_cast<const char*>(LockResource(LoadResource(module, key)));
    if (!data)
        return {};
    return {data, SizeofResource(module, key)};
}
} // namespace rayn
