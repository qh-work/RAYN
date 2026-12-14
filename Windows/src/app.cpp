#include "paint.hpp"
#include <windowsx.h>
#include <commctrl.h>
#include <shellapi.h>
#include <dwmapi.h>
#include <objidl.h>
#include <gdiplus.h>
#include <ctime>
#include <memory>

namespace rayn {
namespace {
constexpr wchar_t widgetClass[] = L"RAYN.Weather.Card.1";
constexpr wchar_t forecastClass[] = L"RAYN.Weather.Forecast.1";
constexpr UINT trayCallback = WM_APP + 11, reopenMessage = WM_APP + 12, repairMessage = WM_APP + 13;
constexpr UINT refreshTimer = 81, searchTimer = 82;
constexpr ULONGLONG fifteenMinutes = 15 * 60 * 1000;
constexpr DWORD popupStyle = WS_POPUP;
constexpr DWORD windowStyle = WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN;
constexpr int editID = 910;
enum MenuItem : int {
    Open = 501,
    Change,
    Reload,
    Small,
    Medium,
    Large,
    AlwaysOnTop,
    Fahrenheit,
    Reposition,
    Toggle,
    Quit
};

RECT desktop(POINT p) {
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    GetMonitorInfoW(MonitorFromPoint(p, MONITOR_DEFAULTTONEAREST), &info);
    return info.rcWork;
}
float dpiScale(HWND window) {
    const UINT dpi = GetDpiForWindow(window);
    return (dpi ? dpi : 96) / 96.f;
}
PageScale geometry(HWND win) {
    RECT r{};
    GetClientRect(win, &r);
    return PageScale(r.right, r.bottom);
}
HICON icon(int size) {
    return static_cast<HICON>(
        LoadImageW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(101), IMAGE_ICON, size, size, LR_SHARED));
}
BOOL CALLBACK hasTypeface(const LOGFONTW*, const TEXTMETRICW*, DWORD, LPARAM destination) {
    *reinterpret_cast<bool*>(destination) = true;
    return FALSE;
}
const wchar_t* editTypeface(HDC dc) {
    for (const auto* name : {L"Microsoft YaHei UI", L"Microsoft YaHei", L"Noto Sans CJK SC", L"SimSun"}) {
        LOGFONTW font{};
        font.lfCharSet = DEFAULT_CHARSET;
        lstrcpynW(font.lfFaceName, name, LF_FACESIZE);
        bool ok = false;
        EnumFontFamiliesExW(dc, &font, hasTypeface, reinterpret_cast<LPARAM>(&ok), 0);
        if (ok)
            return name;
    }
    return L"Segoe UI";
}

struct Application {
    HINSTANCE instance = GetModuleHandleW(nullptr);
    HWND widget = nullptr, viewer = nullptr, edit = nullptr, notice = nullptr;
    HFONT editFont = nullptr, noticeFont = nullptr;
    HBRUSH inputBrush = CreateSolidBrush(RGB(244, 248, 252));
    HBRUSH noticeBrush = CreateSolidBrush(RGB(29, 55, 82));
    HICON trayIcon = icon(GetSystemMetrics(SM_CXSMICON));
    UINT taskbarRestart = RegisterWindowMessageW(L"TaskbarCreated");
    bool visible = true, trayPresent = false, repositioning = false, pressed = false, moving = false;
    bool shuttingDown = false, polling = false;
    int pressedAction = 0, editHeight = 0, noticeHeight = 0;
    POINT down{}, original{};
    View view;
    PageCache cache;
    bool sizing = false, minimized = false;
    Token weatherRequest, airRequest, actionRequest, bulletinRequest;
    ULONGLONG lastCheck = 0;
    ULONGLONG lastAttempt = 0, lastAir = 0, weatherReceived = 0, airReceived = 0;
    ~Application() {
        if (noticeFont)
            DeleteObject(noticeFont);
        if (noticeBrush)
            DeleteObject(noticeBrush);
        if (editFont)
            DeleteObject(editFont);
        if (inputBrush)
            DeleteObject(inputBrush);
    }

    static LRESULT CALLBACK widgetProc(HWND window, UINT msg, WPARAM wp, LPARAM lp) {
        if (msg == WM_NCCREATE) {
            auto self = static_cast<Application*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
            self->widget = window;
            SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        }
        auto a = reinterpret_cast<Application*>(GetWindowLongPtrW(window, GWLP_USERDATA));
        return a ? a->widgetMessage(window, msg, wp, lp) : DefWindowProcW(window, msg, wp, lp);
    }
    static LRESULT CALLBACK viewerProc(HWND window, UINT msg, WPARAM wp, LPARAM lp) {
        if (msg == WM_NCCREATE) {
            auto self = static_cast<Application*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
            self->viewer = window;
            SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        }
        auto a = reinterpret_cast<Application*>(GetWindowLongPtrW(window, GWLP_USERDATA));
        return a ? a->viewerMessage(window, msg, wp, lp) : DefWindowProcW(window, msg, wp, lp);
    }

    void start() {
        view.settings = loadSettings();
        view.place = view.settings.manual.valid() ? view.settings.manual
                                                  : Place{"shanghai", "上海", "中国", 31.2304, 121.4737};
        WNDCLASSW type{};
        type.style = CS_DBLCLKS;
        type.lpfnWndProc = widgetProc;
        type.hInstance = instance;
        type.hIcon = icon(GetSystemMetrics(SM_CXICON));
        type.hCursor = LoadCursorW(nullptr, IDC_ARROW);
        type.lpszClassName = widgetClass;
        if (!RegisterClassW(&type))
            return;
        type.style = CS_HREDRAW | CS_VREDRAW;
        type.lpfnWndProc = viewerProc;
        type.lpszClassName = forecastClass;
        if (!RegisterClassW(&type))
            return;
        const bool initial = view.settings.left == missing || view.settings.top == missing;
        const auto p = placeWidget(initial, 1.f);
        if (!CreateWindowExW(WS_EX_LAYERED | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, widgetClass, L"RAYN 桌面天气",
                             popupStyle, p.x, p.y, 1, 1, nullptr, nullptr, instance, this))
            return;
        // Submit the first request before drawing. The initial refresh paints
        // the loading state once and positions the card at its actual DPI.
        refresh(true, initial);
        ShowWindow(widget, SW_SHOWNOACTIVATE);
        zOrder();
        tray(NIM_ADD);
    }

    POINT placeWidget(bool reset, float scale) const {
        const Layout dim(view.settings.size);
        const int width = dim.pixelsW(scale), height = dim.pixelsH(scale);
        const auto& prefs = view.settings;
        POINT at{reset ? 0 : prefs.left, reset ? 0 : prefs.top};
        const RECT work = desktop(at);
        if (reset) {
            at.x = work.right - width - LONG(18 * scale);
            at.y = work.top + LONG(18 * scale);
        }
        at.x = std::clamp(at.x, work.left, std::max(work.left, work.right - width));
        at.y = std::clamp(at.y, work.top, std::max(work.top, work.bottom - height));
        return at;
    }
    void zOrder() {
        if (view.settings.pinned)
            SetWindowPos(widget, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        else {
            SetWindowPos(widget, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            SetWindowPos(widget, HWND_BOTTOM, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        }
    }
    void renderWidget(bool reset = false) {
        if (!widget || repositioning || moving || !visible)
            return;
        repositioning = true;
        auto& cfg = view.settings;
        const auto scale = dpiScale(widget);
        const POINT pos = placeWidget(reset, scale);
        cfg.left = pos.x;
        cfg.top = pos.y;
        if (!drawWidget(widget, view, scale, pos)) {
            // Keep the forecast accessible even on an unsupported display driver.
            if (!viewer)
                PostMessageW(widget, reopenMessage, 0, 0);
        }
        repositioning = false;
    }
    void setSize(Size size) {
        if (view.settings.size != size) {
            auto& s = view.settings;
            // Keep the widget attached to the nearest edge as its footprint changes.
            const auto work = desktop({s.left, s.top});
            const auto scale = dpiScale(widget);
            Layout from(s.size), to(size);
            if (s.left - work.left > work.right - s.left - from.pixelsW(scale))
                s.left += from.pixelsW(scale) - to.pixelsW(scale);
            if (s.top - work.top > work.bottom - s.top - from.pixelsH(scale))
                s.top += from.pixelsH(scale) - to.pixelsH(scale);
            s.size = size;
        }
        if (!visible)
            showWidget(true);
        else
            renderWidget();
        saveSettings(view.settings);
    }
    void showWidget(bool show) {
        if (!show && !trayPresent)
            return;
        visible = show;
        if (visible) {
            renderWidget();
            ShowWindow(widget, SW_SHOWNOACTIVATE);
            zOrder();
            refresh(false);
        } else {
            ShowWindow(widget, SW_HIDE);
            if (!viewer || minimized) {
                stopCheck();
                stopPolling();
            }
        }
    }
    void tray(DWORD action) {
        NOTIFYICONDATAW data{};
        data.cbSize = sizeof(data);
        data.hWnd = widget;
        data.uID = 1;
        data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
        data.uCallbackMessage = trayCallback;
        data.hIcon = trayIcon;
        std::string label = "RAYN  ·  " + view.place.name;
        if (view.weather.valid())
            label += "  " + temperature(view.weather.now.temp, view.settings.fahrenheit) + "  " +
                     caption(view.weather.now.code, view.weather.now.day);
        if (!view.problem.empty())
            label += "  ·  更新失败";
        else if (view.weather.valid()) {
            label += "\n" + view.advice.outfit;
            if (view.currentNotice() && useNWS(view.place))
                label += "  ·  官方预警";
            else if (!view.advice.risks.empty())
                label += "  ·  " + view.advice.risks.front().time + " " + view.advice.risks.front().title;
        }
        label += "\n双击查看预报，右键设置组件";
        lstrcpynW(data.szTip, wide(label).c_str(), ARRAYSIZE(data.szTip));
        const BOOL ok = Shell_NotifyIconW(action, &data);
        if (action == NIM_ADD)
            trayPresent = ok;
        if (action == NIM_DELETE)
            trayPresent = false;
    }
    void tint() {
        if (!viewer)
            return;
        BOOL dark = TRUE;
        const COLORREF background = headerColor(view), foreground = RGB(255, 255, 255);
        DwmSetWindowAttribute(viewer, 20, &dark, sizeof(dark));
        DwmSetWindowAttribute(viewer, 35, &background, sizeof(background));
        DwmSetWindowAttribute(viewer, 36, &foreground, sizeof(foreground));
    }
    void repaint(PagePart part = PagePart::all) {
        cache.invalidate(part);
        if (viewer && !IsIconic(viewer))
            InvalidateRect(viewer, nullptr, FALSE);
    }
    void stopPolling() {
        if (polling) {
            KillTimer(widget, refreshTimer);
            polling = false;
        }
    }
    bool wantsBulletins() const {
        if (view.picker)
            return false;
        if (useNWS(view.place))
            return visible || (viewer && !minimized);
        return viewer && !minimized && view.guide == Guide::warnings && !mainlandCode(view.place).empty();
    }
    void updateWarningBadge() {
        if (visible && !shuttingDown && useNWS(view.place)) {
            renderWidget();
            tray(NIM_MODIFY);
        }
    }
    ULONGLONG checkInterval() const { return view.officialIssue.empty() ? 600000 : 180000; }
    int64_t deadline(const Bulletin& item) const {
        const auto limit = std::min(item.issued, item.start) + 86400;
        return useNWS(view.place) ? item.end
                                  : (item.end && !item.cancelled ? std::min(limit, item.end) : limit);
    }
    void clearBulletins() {
        const bool hadNotice = view.currentNotice();
        view.official = {};
        view.checked = 0;
        view.bulletin = 0;
        syncNotice();
        if (hadNotice)
            updateWarningBadge();
    }
    bool expireBulletins() {
        if (!view.official.valid)
            return false;
        const int64_t now = std::time(nullptr);
        if (view.checked > now || now - view.checked >= 600) {
            clearBulletins();
            lastCheck = 0;
            return true;
        }
        auto& items = view.official.items;
        auto end = std::remove_if(items.begin(), items.end(),
                                  [&](const Bulletin& b) { return deadline(b) <= now || b.start > now; });
        if (end == items.end())
            return false;
        items.erase(end, items.end());
        view.bulletin = 0;
        // A previously active alert expiring does not constitute a new
        // successful all-clear. Recheck the point when it is visible.
        if (useNWS(view.place)) {
            lastCheck = 0;
            if (items.empty()) {
                view.official.valid = false;
                view.checked = 0;
            }
        }
        syncNotice();
        if (items.empty())
            updateWarningBadge();
        return true;
    }
    void stopCheck() {
        if (bulletinRequest) {
            cancel(bulletinRequest);
            view.checking = false;
            lastCheck = 0;
        }
    }
    bool checkWarnings(bool force) {
        const bool expired = expireBulletins();
        const auto now = GetTickCount64();
        if (!wantsBulletins() || bulletinRequest ||
            (lastCheck && now - lastCheck < (force ? 2000 : checkInterval())))
            return expired;
        lastCheck = now;
        view.officialIssue.clear();
        view.checking = true;
        clearBulletins();
        bulletinRequest = submit(widget, Request::bulletins, view.place);
        return true;
    }
    // Refresh deadlines are independent: closing a forecast window must
    // neither force a new air request nor postpone the next widget update.
    void schedule() {
        stopPolling();
        if (shuttingDown || (!visible && (!viewer || minimized)))
            return;
        const ULONGLONG now = GetTickCount64();
        ULONGLONG due = now + fifteenMinutes;
        if (!weatherRequest)
            due = std::min(due, lastAttempt + (view.problem.empty() ? fifteenMinutes : 180000));
        if (viewer && !minimized && !airRequest)
            due = std::min(due, lastAir + (view.air.valid() ? fifteenMinutes : 180000));
        if (wantsBulletins() && !bulletinRequest)
            due = std::min(due, lastCheck + checkInterval());
        if (view.official.valid) {
            const int64_t utc = std::time(nullptr);
            auto cutoff = view.checked + 600;
            for (const auto& b : view.official.items)
                cutoff = std::min(cutoff, deadline(b));
            due = std::min(due, now + 1000ULL * std::max<int64_t>(1, cutoff - utc));
        }
        polling = SetTimer(widget, refreshTimer, UINT(due > now ? due - now : 1000), nullptr) != 0;
    }
    void expire(ULONGLONG now) {
        if (view.weather.valid() &&
            (!recent(weatherReceived, now) || !freshObservation(view.weather, std::time(nullptr)))) {
            view.weather = {};
            view.advice = {};
            view.dayIndex = -1;
            view.hourPage = 0;
            lastAttempt = 0;
            tray(NIM_MODIFY);
            renderWidget();
            repaint();
        }
        if (view.air.valid() && !recent(airReceived, now))
            view.air = {};
    }
    void refresh(bool force, bool resetPosition = false) {
        if (!visible && (!viewer || minimized))
            return;
        const auto now = GetTickCount64();
        expire(now);
        const auto interval = view.problem.empty() ? fifteenMinutes : 180000;
        bool changed = checkWarnings(force);
        if (!weatherRequest && (!lastAttempt || now - lastAttempt >= (force ? 2000 : interval))) {
            lastAttempt = now;
            weatherRequest = submit(widget, Request::forecast, view.place);
            view.updating = true;
            if (!view.weather.valid()) {
                view.problem.clear();
                renderWidget(resetPosition);
            }
            changed = true;
        }
        const auto airInterval = view.air.valid() ? fifteenMinutes : 180000;
        if (viewer && !minimized && !airRequest &&
            (!lastAir || now - lastAir >= (force ? 2000 : airInterval))) {
            lastAir = now;
            airRequest = submit(widget, Request::air, view.place);
            view.airUpdating = true;
            changed = true;
        }
        schedule();
        if (changed)
            repaint();
    }
    void select(const Place& p) {
        Place city = p; // May alias view.choices, which is cleared by closePickerView.
        if (!city.valid())
            return;
        city.school.clear();
        closePickerView();
        if (!city.device()) {
            view.settings.manual = city;
            saveSettings(view.settings);
        }
        cancel(weatherRequest);
        cancel(airRequest);
        stopCheck();
        clearBulletins();
        lastCheck = 0;
        view.officialIssue.clear();
        view.risk = 0;
        view.advice = {};
        view.place = std::move(city);
        view.weather = {};
        view.air = {};
        view.problem.clear();
        view.airIssue.clear();
        view.dayIndex = -1;
        view.hourPage = 0;
        lastAttempt = lastAir = weatherReceived = airReceived = 0;
        tray(NIM_MODIFY);
        refresh(true);
    }
    void finish(Token r) {
        if (!r || r->cancelled || shuttingDown)
            return;
        switch (r->kind) {
        case Request::forecast: {
            if (weatherRequest != r)
                return;
            weatherRequest.reset();
            view.updating = false;
            const bool good = r->weather.valid();
            if (good) {
                weatherReceived = GetTickCount64();
                if (view.weather.days.empty() || view.weather.days.front().date != r->weather.days.front().date)
                    view.dayIndex = -1;
                view.weather = std::move(r->weather);
                view.advice = adviceFor(view.weather);
                view.risk = 0;
                if (view.dayIndex >= int(view.weather.days.size()))
                    view.dayIndex = -1;
                if (view.weather.hours.size() <= columns)
                    view.hourPage = 0;
            }
            expire(GetTickCount64());
            view.problem = r->error;
            renderWidget();
            tray(NIM_MODIFY);
            tint();
            break;
        }
        case Request::air:
            if (airRequest != r)
                return;
            airRequest.reset();
            view.airUpdating = false;
            if (r->air.valid()) {
                airReceived = GetTickCount64();
                view.air = std::move(r->air);
            }
            expire(GetTickCount64());
            view.airIssue = r->error;
            break;
        case Request::bulletins:
            if (bulletinRequest != r)
                return;
            bulletinRequest.reset();
            view.checking = false;
            view.official = std::move(r->official);
            view.officialIssue = r->error;
            view.checked = view.official.valid ? std::time(nullptr) : 0;
            view.bulletin = 0;
            if (!expireBulletins())
                syncNotice();
            if (view.currentNotice())
                updateWarningBadge();
            break;
        case Request::lookup:
        case Request::position:
            if (actionRequest != r || !view.picker)
                return;
            actionRequest.reset();
            view.searching = view.positioning = false;
            view.searchMessage = r->error;
            if (r->kind == Request::position && r->error.empty()) {
                select(r->place);
                return;
            }
            if (r->kind == Request::lookup && r->error.empty()) {
                view.choices = std::move(r->cities);
                view.selected = 0;
                view.searchMessage = std::any_of(view.choices.begin(), view.choices.end(),
                                                 [](const Place& p) { return !p.school.empty(); })
                                         ? "联网结果 · 选择学校将查看所在城市的天气"
                                         : "联网结果 · GeoNames";
            }
            break;
        }
        schedule();
        if (r->kind == Request::air && view.weather.valid()) {
            if (!view.picker && view.guide == Guide::none && view.dayIndex < 0)
                repaint(PagePart::air);
        } else {
            repaint();
        }
    }

    void open(bool cities = false) {
        if (!viewer) {
            RECT card{};
            GetWindowRect(widget, &card);
            const auto work = desktop({(card.left + card.right) / 2, (card.top + card.bottom) / 2});
            const auto scale = dpiScale(widget);
            RECT frame{};
            AdjustWindowRectExForDpi(&frame, windowStyle, FALSE, 0, UINT(scale * 96));
            const int borderW = frame.right - frame.left, borderH = frame.bottom - frame.top;
            const auto factor = std::min({scale, (work.right - work.left - borderW - 26) / pageW,
                                          (work.bottom - work.top - borderH - 22) / pageH});
            const int width = int(pageW * factor) + borderW, height = int(pageH * factor) + borderH;
            const int x = work.left + (work.right - work.left - width) / 2,
                      y = work.top + (work.bottom - work.top - height) / 2;
            view.dayIndex = -1;
            view.hourPage = 0;
            view.hover = 0;
            if (!CreateWindowExW(WS_EX_APPWINDOW, forecastClass, L"RAYN 天气预报", windowStyle, x, y, width,
                                 height, nullptr, nullptr, instance, this))
                return;
            tint();
        }
        ShowWindow(viewer, IsIconic(viewer) ? SW_RESTORE : SW_SHOW);
        SetForegroundWindow(viewer);
        refresh(false);
        if (cities)
            cityPicker();
        if (view.picker && edit)
            SetFocus(edit);
        else
            SetFocus(viewer);
    }

    void placeNotice() {
        if (!notice || !viewer)
            return;
        const auto p = geometry(viewer);
        const int h = std::max(12, int(16 * p.scale + .5f));
        if (noticeHeight != h) {
            auto dc = GetDC(notice);
            auto name = editTypeface(dc);
            ReleaseDC(notice, dc);
            auto font = CreateFontW(-h, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_TT_PRECIS,
                                    CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, name);
            SendMessageW(notice, WM_SETFONT, reinterpret_cast<WPARAM>(font), FALSE);
            SendMessageW(notice, EM_SETMARGINS, EC_LEFTMARGIN | EC_RIGHTMARGIN, MAKELPARAM(3, 8));
            if (noticeFont)
                DeleteObject(noticeFont);
            noticeFont = font;
            noticeHeight = h;
        }
        MoveWindow(notice, int(p.x + noticeText.x * p.scale), int(p.y + noticeText.y * p.scale),
                   int(noticeText.w * p.scale), int(noticeText.h * p.scale), TRUE);
    }

    // Keep complete issuer text in a native, scrollable, selectable control.
    // Resizing only reflows it. A new notice always starts on its first line.
    void syncNotice() {
        const auto* item = view.currentNotice();
        if (!viewer || view.guide != Guide::warnings || view.picker || !item) {
            if (notice) {
                if (viewer && GetFocus() == notice)
                    SetFocus(viewer);
                DestroyWindow(notice);
                notice = nullptr;
            }
            if (noticeFont) {
                DeleteObject(noticeFont);
                noticeFont = nullptr;
                noticeHeight = 0;
            }
            return;
        }
        if (!notice)
            notice = CreateWindowExW(0, L"EDIT", L"",
                                     WS_CHILD | ES_MULTILINE | ES_READONLY | WS_VSCROLL | ES_AUTOVSCROLL |
                                         WS_TABSTOP,
                                     0, 0, 1, 1, viewer, nullptr, instance, nullptr);
        if (!notice) {
            view.official = {};
            view.officialIssue = "通报原文暂时无法显示，请查看当地气象台最新消息。";
            return;
        }
        // The panel already displays the short title and area. Long titles
        // and multi-area records also belong in the scrolling text so they
        // remain available when the panel heading is ellipsized.
        std::string body;
        if (!item->headline.empty() && item->headline != item->title)
            body = item->headline + "\n\n";
        else if (item->detail.empty() || wide(item->title).size() > 39)
            body = item->title + "\n\n";
        if (wide(item->source).size() > 24)
            body += item->source + "\n\n";
        body += item->detail;
        if (!item->instruction.empty())
            body += "\n\n" + item->instruction;
        std::string lines;
        lines.reserve(body.size());
        for (size_t i = 0; i < body.size(); ++i) {
            if (body[i] == '\r') {
                if (i + 1 < body.size() && body[i + 1] == '\n')
                    ++i;
                lines += "\r\n";
            } else if (body[i] == '\n')
                lines += "\r\n";
            else
                lines += body[i];
        }
        SetWindowTextW(notice, wide(lines).c_str());
        SendMessageW(notice, EM_SETSEL, 0, 0);
        SendMessageW(notice, EM_SCROLLCARET, 0, 0);
        placeNotice();
        ShowWindow(notice, SW_SHOWNA);
    }

    void placeEdit() {
        if (!edit || !viewer)
            return;
        const auto p = geometry(viewer);
        const int h = std::max(15, int(24 * p.scale + .5f));
        if (editHeight != h) {
            const auto dc = GetDC(edit);
            const auto name = editTypeface(dc);
            ReleaseDC(edit, dc);
            auto font = CreateFontW(-int(h * .69f), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                                    OUT_TT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, name);
            SendMessageW(edit, WM_SETFONT, reinterpret_cast<WPARAM>(font), FALSE);
            if (editFont)
                DeleteObject(editFont);
            editFont = font;
            editHeight = h;
        }
        MoveWindow(edit, int(p.x + (searchBox.x + 13) * p.scale),
                   int(p.y + (searchBox.y + searchBox.h / 2) * p.scale - h / 2.f),
                   int((searchBox.w - 26) * p.scale), h, TRUE);
    }
    void stopSuggestions() {
        if (view.searchDue && viewer)
            KillTimer(viewer, searchTimer);
        view.searchDue = 0;
    }
    void lookupLocal(bool opening = false) {
        if (!view.picker || !edit || view.composing)
            return;
        stopSuggestions();
        const bool full = opening || view.positioning || view.searching;
        cancel(actionRequest);
        view.positioning = view.searching = false;
        wchar_t text[97]{};
        GetWindowTextW(edit, text, ARRAYSIZE(text));
        view.query = utf8(text);
        bool exact = false;
        view.choices = Directory::search(view.query, 10, &exact);
        view.selected = 0;
        view.searchMessage.clear();
        if (!exact && !opening && !minimized) {
            int han = 0, letters = 0;
            for (auto c : text) {
                if (!c)
                    break;
                if (c >= 0x3400 && c <= 0x9fff)
                    ++han;
                else if (IsCharAlphaW(c))
                    ++letters;
            }
            if ((han >= 2 || letters >= 3) && SetTimer(viewer, searchTimer, 500, nullptr))
                view.searchDue = GetTickCount64() + 500;
        }
        repaint(full ? PagePart::all : PagePart::results);
    }
    // IME messages can be sent directly to the edit control, bypassing
    // GetMessage. While composing, Enter and the arrow keys belong to the IME.
    static LRESULT CALLBACK editProc(HWND control, UINT message, WPARAM wp, LPARAM lp, UINT_PTR id,
                                     DWORD_PTR context) {
        auto* self = reinterpret_cast<Application*>(context);
        auto& v = self->view;
        if (message == WM_IME_STARTCOMPOSITION && v.picker) {
            const bool full = v.positioning || v.searching;
            self->stopSuggestions();
            cancel(self->actionRequest);
            v.composing = true;
            v.positioning = v.searching = false;
            v.choices.clear();
            v.searchMessage.clear();
            self->repaint(full ? PagePart::all : PagePart::results);
        }
        if (v.composing && (message == WM_IME_ENDCOMPOSITION || message == WM_KILLFOCUS)) {
            // EN_CHANGE can fire inside the native editor's commit. Read
            // the completed text once, after the candidate has been applied.
            const auto result = DefSubclassProc(control, message, wp, lp);
            v.composing = false;
            self->lookupLocal();
            return result;
        }
        if (message == WM_NCDESTROY)
            RemoveWindowSubclass(control, editProc, id);
        return DefSubclassProc(control, message, wp, lp);
    }
    void cityPicker() {
        if (view.picker) {
            SetFocus(edit);
            return;
        }
        view.picker = true;
        view.guide = Guide::none;
        syncNotice();
        stopCheck();
        schedule();
        view.hover = 0;
        view.query.clear();
        edit = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_TABSTOP | ES_AUTOHSCROLL, 0, 0, 1, 1, viewer,
                               reinterpret_cast<HMENU>(INT_PTR(editID)), instance, nullptr);
        if (!edit) {
            closePickerView();
            return;
        }
        SetWindowSubclass(edit, editProc, 1, reinterpret_cast<DWORD_PTR>(this));
        SendMessageW(edit, EM_SETLIMITTEXT, 96, 0);
        SendMessageW(edit, EM_SETCUEBANNER, TRUE, reinterpret_cast<LPARAM>(L"搜索城市、区县、州或学校"));
        placeEdit();
        ShowWindow(edit, SW_SHOW);
        SetFocus(edit);
        lookupLocal(true);
    }
    void closePickerView() {
        stopSuggestions();
        cancel(actionRequest);
        view.picker = view.searching = view.positioning = view.composing = false;
        view.choices.clear();
        view.query.clear();
        view.searchMessage.clear();
        view.hover = 0;
        if (edit) {
            auto old = edit;
            edit = nullptr;
            DestroyWindow(old);
        }
        if (editFont) {
            DeleteObject(editFont);
            editFont = nullptr;
        }
        editHeight = 0;
        if (viewer)
            SetFocus(viewer);
        repaint();
    }
    void cityAction(bool here) {
        if (!view.picker || view.searching || view.positioning || view.composing)
            return;
        stopSuggestions();
        if (!here && compact(view.query).empty()) {
            view.searchMessage = "请先输入要查找的城市";
            SetFocus(edit);
        } else {
            actionRequest =
                submit(widget, here ? Request::position : Request::lookup, {}, here ? "" : view.query);
            view.positioning = here;
            view.searching = !here;
            view.searchMessage = here ? "正在等待 Windows 返回位置…" : "正在联网搜索…";
        }
        repaint();
    }

    void act(int command) {
        switch (command) {
        case ChooseCity:
        case FindCities:
            cityPicker();
            break;
        case Refresh:
            refresh(true);
            break;
        case Clothing:
        case Warnings:
        case BackToForecast: {
            const Guide next = command == Warnings   ? Guide::warnings
                               : command == Clothing ? Guide::clothing
                                                     : Guide::none;
            if (next == view.guide)
                break;
            view.guide = next;
            view.hover = 0;
            view.risk = view.bulletin = 0;
            if (!wantsBulletins())
                stopCheck();
            checkWarnings(false);
            syncNotice();
            schedule();
            repaint();
            break;
        }
        case CycleRisk:
            view.risk = view.risk + 3 >= view.advice.risks.size() ? 0 : view.risk + 3;
            repaint();
            break;
        case PrevNotice:
        case NextNotice:
            if (view.currentNotice() &&
                (command == PrevNotice ? view.bulletin > 0 : view.bulletin + 1 < view.official.items.size())) {
                if (command == PrevNotice)
                    --view.bulletin;
                else
                    ++view.bulletin;
                view.hover = 0;
                syncNotice();
                repaint();
            }
            break;
        case CheckWarnings:
            if (checkWarnings(true))
                repaint();
            schedule();
            break;
        case Previous:
        case Next: {
            const int page = command == Next && view.weather.hours.size() > columns ? 1 : 0;
            if (view.hourPage != page) {
                view.hourPage = page;
                repaint(PagePart::hours);
            }
            break;
        }
        case CloseSearch:
            closePickerView();
            refresh(false);
            break;
        case SearchWorld:
            cityAction(false);
            break;
        case UseDevice:
            cityAction(true);
            break;
        case BackToNow:
            view.dayIndex = -1;
            repaint(PagePart::days);
            break;
        default:
            if (command >= DayBase && command < DayBase + int(view.weather.days.size())) {
                int i = command - DayBase;
                view.dayIndex = view.dayIndex == i ? -1 : i;
                repaint(PagePart::days);
            } else if (command >= RowBase && command < RowBase + int(view.choices.size())) {
                select(view.choices[command - RowBase]);
            }
        }
    }

    void menu(POINT p) {
        HMENU m = CreatePopupMenu();
        if (!m)
            return;
        const auto flag = [](bool on) { return UINT(on ? MF_CHECKED : MF_UNCHECKED); };
        AppendMenuW(m, MF_STRING, Open, L"打开天气预报\t双击");
        SetMenuDefaultItem(m, Open, FALSE);
        AppendMenuW(m, MF_STRING, Change, L"切换城市…");
        AppendMenuW(m, view.updating ? MF_GRAYED : MF_STRING, Reload,
                    view.updating ? L"正在更新…" : L"刷新天气");
        AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(m, MF_STRING, Small, L"小号　天气实况");
        AppendMenuW(m, MF_STRING, Medium, L"中号　逐小时预报");
        AppendMenuW(m, MF_STRING, Large, L"大号　未来五天");
        CheckMenuRadioItem(m, Small, Large, Small + int(view.settings.size), MF_BYCOMMAND);
        AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(m, flag(view.settings.pinned), AlwaysOnTop, L"始终置顶");
        AppendMenuW(m, flag(view.settings.fahrenheit), Fahrenheit, L"显示华氏度");
        AppendMenuW(m, MF_STRING, Reposition, L"移到主屏幕右上角");
        if (trayPresent)
            AppendMenuW(m, MF_STRING, Toggle, visible ? L"隐藏桌面组件" : L"显示桌面组件");
        AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(m, MF_STRING, Quit, L"退出 RAYN");
        SetForegroundWindow(widget);
        UINT cmd =
            TrackPopupMenuEx(m, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, p.x, p.y, widget, nullptr);
        DestroyMenu(m);
        PostMessageW(widget, WM_NULL, 0, 0);
        switch (cmd) {
        case Open:
            open();
            break;
        case Change:
            open(true);
            break;
        case Reload:
            if (!visible && !viewer)
                showWidget(true);
            refresh(true);
            break;
        case Small:
        case Medium:
        case Large:
            setSize(Size(cmd - Small));
            break;
        case AlwaysOnTop:
            view.settings.pinned = !view.settings.pinned;
            zOrder();
            saveSettings(view.settings);
            break;
        case Fahrenheit:
            view.settings.fahrenheit = !view.settings.fahrenheit;
            saveSettings(view.settings);
            renderWidget();
            tray(NIM_MODIFY);
            repaint();
            break;
        case Reposition:
            if (!visible)
                showWidget(true);
            renderWidget(true);
            saveSettings(view.settings);
            break;
        case Toggle:
            showWidget(!visible);
            break;
        case Quit:
            DestroyWindow(widget);
            break;
        }
    }

    void finishDrag() {
        const bool didMove = moving;
        moving = pressed = false;
        if (GetCapture() == widget)
            ReleaseCapture();
        if (!didMove)
            return;
        RECT r{};
        GetWindowRect(widget, &r);
        view.settings.left = r.left;
        view.settings.top = r.top;
        renderWidget();
        zOrder();
        saveSettings(view.settings);
    }

    LRESULT widgetMessage(HWND win, UINT msg, WPARAM wp, LPARAM lp) {
        if (msg == taskbarRestart && taskbarRestart) {
            tray(NIM_ADD);
            if (!trayPresent && !visible)
                showWidget(true);
            zOrder();
            return 0;
        }
        switch (msg) {
        case WM_MOUSEACTIVATE:
            return MA_NOACTIVATE;
        case WM_LBUTTONDOWN: {
            // Capture starts a potential drag only. A single click never opens the viewer.
            RECT r{};
            GetWindowRect(win, &r);
            original = {r.left, r.top};
            GetCursorPos(&down);
            pressed = true;
            moving = false;
            SetCapture(win);
            return 0;
        }
        case WM_MOUSEMOVE: {
            if (!pressed || !(wp & MK_LBUTTON))
                break;
            POINT p{};
            GetCursorPos(&p);
            const int dx = p.x - down.x, dy = p.y - down.y;
            if (!moving && std::abs(dx) < GetSystemMetrics(SM_CXDRAG) &&
                std::abs(dy) < GetSystemMetrics(SM_CYDRAG))
                return 0;
            moving = true;
            SetWindowPos(win, nullptr, original.x + dx, original.y + dy, 0, 0,
                         SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOSIZE);
            return 0;
        }
        case WM_LBUTTONUP:
        case WM_CANCELMODE:
        case WM_CAPTURECHANGED:
            if (pressed)
                finishDrag();
            return 0;
        case WM_LBUTTONDBLCLK:
            finishDrag();
            open();
            return 0;
        case WM_RBUTTONUP: {
            POINT p{};
            GetCursorPos(&p);
            menu(p);
            return 0;
        }
        case trayCallback:
            if (LOWORD(lp) == WM_LBUTTONDBLCLK)
                open();
            else if (LOWORD(lp) == WM_RBUTTONUP || LOWORD(lp) == WM_CONTEXTMENU) {
                POINT p{};
                GetCursorPos(&p);
                menu(p);
            }
            return 0;
        case reopenMessage:
            open();
            return 0;
        case completeMessage:
            for (const auto& task : {weatherRequest, airRequest, actionRequest, bulletinRequest}) {
                if (task && task->ready.load(std::memory_order_acquire))
                    finish(task);
            }
            return 0;
        case WM_TIMER:
            if (wp == refreshTimer) {
                stopPolling();
                refresh(false);
            }
            return 0;
        case WM_POWERBROADCAST:
            if (wp == PBT_APMRESUMEAUTOMATIC || wp == PBT_APMRESUMESUSPEND)
                refresh(false);
            return TRUE;
        case WM_DPICHANGED: {
            if (!moving && !repositioning) {
                auto r = reinterpret_cast<RECT*>(lp);
                view.settings.left = r->left;
                view.settings.top = r->top;
                PostMessageW(win, repairMessage, 0, 0);
            }
            return 0;
        }
        case WM_DISPLAYCHANGE:
        case WM_SETTINGCHANGE:
            PostMessageW(win, repairMessage, 0, 0);
            return 0;
        case repairMessage:
            renderWidget();
            return 0;
        case WM_CLOSE:
            DestroyWindow(win);
            return 0;
        case WM_DESTROY:
            shuttingDown = true;
            cancel(weatherRequest);
            cancel(airRequest);
            cancel(actionRequest);
            stopCheck();
            stopPolling();
            if (viewer)
                DestroyWindow(viewer);
            if (trayPresent)
                tray(NIM_DELETE);
            PostQuitMessage(0);
            return 0;
        }
        return DefWindowProcW(win, msg, wp, lp);
    }

    int targetAt(HWND window, LPARAM lp) const {
        auto p = geometry(window);
        return hitTest(view, p.virtualX(GET_X_LPARAM(lp)), p.virtualY(GET_Y_LPARAM(lp)));
    }
    bool keyboard(MSG& m) {
        if (!viewer || (m.hwnd != viewer && m.hwnd != edit && m.hwnd != notice))
            return false;
        if (m.message != WM_KEYDOWN || view.composing)
            return false;
        const WPARAM key = m.wParam;
        const bool ctrl = GetKeyState(VK_CONTROL) < 0;
        if (key == VK_ESCAPE) {
            if (view.picker)
                act(CloseSearch);
            else if (view.guide != Guide::none)
                act(BackToForecast);
            else if (view.dayIndex >= 0)
                act(BackToNow);
            else
                DestroyWindow(viewer);
            return true;
        }
        if (ctrl && key == 'F') {
            cityPicker();
            return true;
        }
        if (view.picker) {
            if (ctrl && key == 'A') {
                SendMessageW(edit, EM_SETSEL, 0, -1);
                return true;
            }
            if (key == VK_UP || key == VK_DOWN) {
                view.selected = std::clamp(view.selected + (key == VK_UP ? -1 : 1), 0,
                                           std::max(0, int(view.choices.size()) - 1));
                repaint(PagePart::results);
                return true;
            }
            if (key == VK_RETURN) {
                if (ctrl || view.choices.empty())
                    cityAction(false);
                else if (view.selected >= 0 && view.selected < int(view.choices.size()))
                    select(view.choices[view.selected]);
                return true;
            }
            return false;
        }
        if (ctrl && (key == 'W' || key == 'J')) {
            act(key == 'W' ? Clothing : Warnings);
            return true;
        }
        if (view.guide != Guide::none) {
            if (view.guide == Guide::warnings && (key == VK_LEFT || key == VK_RIGHT) &&
                !(GetKeyState(VK_SHIFT) < 0)) {
                act(key == VK_LEFT ? PrevNotice : NextNotice);
                return true;
            }
            if (key == VK_TAB && notice) {
                SetFocus(m.hwnd == notice ? viewer : notice);
                return true;
            }
            if (ctrl && key == 'A' && notice) {
                SetFocus(notice);
                SendMessageW(notice, EM_SETSEL, 0, -1);
                return true;
            }
            if (key == VK_UP || key == VK_DOWN || key == VK_PRIOR || key == VK_NEXT) {
                if (notice && m.hwnd != notice) {
                    SendMessageW(notice, WM_VSCROLL,
                                 key == VK_UP      ? SB_LINEUP
                                 : key == VK_DOWN  ? SB_LINEDOWN
                                 : key == VK_PRIOR ? SB_PAGEUP
                                                   : SB_PAGEDOWN,
                                 0);
                    return true;
                }
                return false;
            }
        } else if (key == VK_LEFT || key == VK_RIGHT) {
            act(key == VK_LEFT ? Previous : Next);
            return true;
        }
        if (key == VK_UP || key == VK_DOWN) {
            if (!view.weather.days.empty()) {
                view.dayIndex =
                    std::clamp(view.dayIndex + (key == VK_UP ? -1 : 1), -1, int(view.weather.days.size()) - 1);
                repaint(PagePart::days);
            }
            return true;
        }
        if (key == VK_F5 || (ctrl && key == 'R')) {
            refresh(true);
            return true;
        }
        if (ctrl && key >= '1' && key <= '3') {
            setSize(Size(key - '1'));
            return true;
        }
        return false;
    }
    LRESULT viewerMessage(HWND win, UINT msg, WPARAM wp, LPARAM lp) {
        switch (msg) {
        case WM_TIMER:
            if (wp == searchTimer && view.searchDue && GetTickCount64() >= view.searchDue)
                cityAction(false);
            return 0;
        case WM_ERASEBKGND:
            return 1;
        case WM_PAINT: {
            PAINTSTRUCT ps{};
            auto hdc = BeginPaint(win, &ps);
            RECT r{};
            GetClientRect(win, &r);
            if (!IsIconic(win))
                cache.draw(hdc, r.right, r.bottom, view, sizing);
            EndPaint(win, &ps);
            return 0;
        }
        case WM_ENTERSIZEMOVE:
            sizing = true;
            return 0;
        case WM_EXITSIZEMOVE:
            sizing = false;
            placeEdit();
            placeNotice();
            repaint();
            return 0;
        case WM_SIZE: {
            bool wasMinimized = minimized;
            minimized = wp == SIZE_MINIMIZED;
            if (minimized) {
                stopSuggestions();
                if (!wantsBulletins())
                    stopCheck();
                cache.reset();
                schedule();
            } else {
                placeEdit();
                placeNotice();
                if (wasMinimized)
                    refresh(false);
                repaint();
            }
            return 0;
        }
        case WM_GETMINMAXINFO: {
            auto* info = reinterpret_cast<MINMAXINFO*>(lp);
            info->ptMinTrackSize = {620, 490};
            return 0;
        }
        case WM_DPICHANGED: {
            auto* p = reinterpret_cast<RECT*>(lp);
            SetWindowPos(win, nullptr, p->left, p->top, p->right - p->left, p->bottom - p->top,
                         SWP_NOZORDER | SWP_NOACTIVATE);
            placeEdit();
            placeNotice();
            repaint();
            return 0;
        }
        case WM_MOUSEMOVE: {
            const int target = targetAt(win, lp);
            if (target != view.hover) {
                cache.hover(win, view.hover, target);
                TRACKMOUSEEVENT t{sizeof(t), TME_LEAVE, win, 0};
                TrackMouseEvent(&t);
            }
            return 0;
        }
        case WM_MOUSELEAVE:
            cache.hover(win, view.hover, None);
            return 0;
        case WM_SETCURSOR:
            if (LOWORD(lp) == HTCLIENT) {
                POINT pt{};
                GetCursorPos(&pt);
                ScreenToClient(win, &pt);
                int hit = targetAt(win, MAKELPARAM(pt.x, pt.y));
                SetCursor(LoadCursorW(nullptr, hit ? IDC_HAND : IDC_ARROW));
                return TRUE;
            }
            break;
        case WM_LBUTTONDOWN:
            pressedAction = targetAt(win, lp);
            SetCapture(win);
            return 0;
        case WM_LBUTTONUP: {
            const int target = targetAt(win, lp);
            bool same = target && target == pressedAction;
            pressedAction = 0;
            if (GetCapture() == win)
                ReleaseCapture();
            if (same)
                act(target);
            else if (view.picker && edit)
                SetFocus(edit);
            return 0;
        }
        case WM_CAPTURECHANGED:
            pressedAction = 0;
            return 0;
        case WM_MOUSEWHEEL:
        case WM_MOUSEHWHEEL: {
            if (notice && msg == WM_MOUSEWHEEL) {
                const auto amount = GET_WHEEL_DELTA_WPARAM(wp);
                SendMessageW(notice, EM_LINESCROLL, 0, amount > 0 ? -3 : 3);
                return 0;
            }
            if (view.picker || view.guide != Guide::none)
                break;
            POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
            ScreenToClient(win, &pt);
            auto p = geometry(win);
            if (allHours.contains(p.virtualX(pt.x), p.virtualY(pt.y))) {
                auto delta = GET_WHEEL_DELTA_WPARAM(wp);
                act((msg == WM_MOUSEWHEEL ? delta : -delta) > 0 ? Previous : Next);
            }
            return 0;
        }
        case WM_COMMAND:
            if (LOWORD(wp) == editID && HIWORD(wp) == EN_CHANGE && view.picker)
                lookupLocal();
            return 0;
        case WM_CTLCOLORSTATIC:
            if (reinterpret_cast<HWND>(lp) != notice)
                break;
            SetTextColor(reinterpret_cast<HDC>(wp), RGB(244, 248, 252));
            SetBkColor(reinterpret_cast<HDC>(wp), RGB(29, 55, 82));
            return reinterpret_cast<LRESULT>(noticeBrush);
        case WM_CTLCOLOREDIT:
            SetTextColor(reinterpret_cast<HDC>(wp), RGB(21, 49, 78));
            SetBkColor(reinterpret_cast<HDC>(wp), RGB(244, 248, 252));
            return reinterpret_cast<LRESULT>(inputBrush);
        case WM_CLOSE:
            DestroyWindow(win);
            return 0;
        case WM_DESTROY:
            viewer = nullptr;
            view.guide = Guide::none;
            if (!wantsBulletins())
                stopCheck();
            syncNotice();
            cache.reset();
            sizing = minimized = false;
            if (view.picker)
                closePickerView();
            cancel(airRequest);
            view.airUpdating = false;
            if (!view.air.valid())
                lastAir = 0;
            schedule();
            return 0;
        }
        return DefWindowProcW(win, msg, wp, lp);
    }
};
} // namespace

int run() {
    HANDLE instance = CreateMutexW(nullptr, FALSE, L"Local\\RAYN.Weather.Win32.v1");
    if (instance && GetLastError() == ERROR_ALREADY_EXISTS) {
        if (HWND w = FindWindowW(widgetClass, nullptr)) {
            DWORD pid = 0;
            GetWindowThreadProcessId(w, &pid);
            AllowSetForegroundWindow(pid);
            PostMessageW(w, reopenMessage, 0, 0);
        }
        CloseHandle(instance);
        return 0;
    }
    INITCOMMONCONTROLSEX initial{sizeof(initial), ICC_STANDARD_CLASSES};
    InitCommonControlsEx(&initial);
    const HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    Gdiplus::GdiplusStartupInput gd;
    ULONG_PTR token{};
    if (Gdiplus::GdiplusStartup(&token, &gd, nullptr) != Gdiplus::Ok) {
        MessageBoxW(nullptr, L"无法启动 Windows 图形组件。", L"RAYN", MB_OK | MB_ICONERROR);
        return 1;
    }
    int result = 0;
    {
        Application app;
        app.start();
        if (!app.widget) {
            MessageBoxW(nullptr, L"无法创建桌面组件。", L"RAYN", MB_OK | MB_ICONERROR);
            result = 2;
        } else {
            MSG m{};
            while (GetMessageW(&m, nullptr, 0, 0) > 0) {
                if (app.keyboard(m))
                    continue;
                TranslateMessage(&m);
                DispatchMessageW(&m);
            }
        }
    }
    Gdiplus::GdiplusShutdown(token);
    if (SUCCEEDED(com))
        CoUninitialize();
    if (instance)
        CloseHandle(instance);
    return result;
}
} // namespace rayn

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
    return rayn::run();
}
