// Offline Windows regression. Each partial repaint must produce the same
// pixels as rendering the identical state from scratch, including at odd DPI.
#include "paint.hpp"
#include <objidl.h>
#include <gdiplus.h>
#include <cstdio>
#include <cstring>

using namespace rayn;

namespace {
struct Frame {
    HDC dc = CreateCompatibleDC(nullptr);
    HBITMAP bitmap{};
    HGDIOBJ old{};
    void* pixels{};
    Frame(int w, int h) {
        BITMAPINFO info{};
        info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        info.bmiHeader.biWidth = w;
        info.bmiHeader.biHeight = -h;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
        if (dc && bitmap)
            old = SelectObject(dc, bitmap);
    }
    ~Frame() {
        if (old)
            SelectObject(dc, old);
        DeleteObject(bitmap);
        DeleteDC(dc);
    }
};

View sample() {
    View v;
    v.place = {"shanghai", "上海", "中国", 31.2304, 121.4737};
    v.weather.now = {"2026-04-10T08:00", 14, 1, 10, true};
    for (int i = 0; i <= 24; ++i)
        v.weather.hours.push_back({i < 12 ? "2026-04-10T10:00" : "2026-04-10T22:00", 15. + i % 10,
                                   i % 2 ? 1 : 63, i % 2 ? 0 : 75, i < 12});
    for (int i = 0; i < 10; ++i) {
        Day d;
        d.date = "2026-04-" + number(10 + i);
        d.weekday = weekdayOf(d.date);
        d.low = 5 + i;
        d.high = 17 + i;
        d.code = i % 2 ? 1 : 63;
        d.rain = 12 * i % 100;
        d.trend = v.weather.hours;
        v.weather.days.push_back(std::move(d));
    }
    v.advice = adviceFor(v.weather);
    return v;
}

bool check(int width, int height) {
    View v = sample();
    Frame a(width, height), b(width, height);
    if (!a.old || !b.old || !a.pixels || !b.pixels)
        return false;
    PageCache cache;
    const auto bytes = size_t(width) * height * 4;
    const auto verify = [&](PagePart part, const char* step) {
        cache.invalidate(part);
        cache.draw(a.dc, width, height, v);
        PageCache fresh;
        fresh.draw(b.dc, width, height, v);
        GdiFlush();
        if (!std::memcmp(a.pixels, b.pixels, bytes) && static_cast<uint32_t*>(a.pixels)[0] != 0)
            return true;
        std::fprintf(stderr, "Mismatch at %dx%d during %s\n", width, height, step);
        return false;
    };
    if (!verify(PagePart::all, "initial forecast"))
        return false;
    if (hitTest(v, 540, 93) != Clothing || hitTest(v, 850, 92) != Warnings)
        return false;
    v.guide = Guide::clothing;
    if (!verify(PagePart::all, "clothing") || hitTest(v, 827, 165) != BackToForecast ||
        hitTest(v, 200, 352) != None || hitTest(v, 889, 154) != BackToForecast)
        return false;
    v.guide = Guide::warnings;
    v.official.valid = true;
    v.official.items.resize(2);
    v.official.items[0].title = "测试通报";
    v.official.items[0].issued = 1776000000;
    v.official.items[0].source = "测试区域";
    if (!verify(PagePart::air, "warning details") || hitTest(v, 886, 369) != NextNotice ||
        hitTest(v, 830, 370) != None || hitTest(v, 633, 369) != CheckWarnings)
        return false;
    v.checking = true;
    if (hitTest(v, 633, 369) != None)
        return false;
    v.checking = false;
    v.guide = Guide::none;
    v.official = {};
    if (!verify(PagePart::all, "back from advice"))
        return false;
    v.hourPage = 1;
    if (!verify(PagePart::hours, "second hourly page"))
        return false;
    v.air = {45, 5.2, 11.0, "2026-04-10T08:00"};
    if (!verify(PagePart::air, "air arriving after forecast"))
        return false;
    for (int i : {0, 9, -1}) {
        v.dayIndex = i;
        if (!verify(PagePart::days, "day and back"))
            return false;
    }
    v.hourPage = 0;
    cache.invalidate(PagePart::hours);
    v.dayIndex = 2;
    if (!verify(PagePart::days, "coalesced changes"))
        return false;
    v.picker = true;
    v.choices = Directory::search("");
    if (!verify(PagePart::all, "picker"))
        return false;
    v.selected = 9;
    if (!verify(PagePart::results, "selection"))
        return false;
    v.query = "nanshan";
    v.selected = 0;
    v.choices = Directory::search(v.query);
    if (!verify(PagePart::results, "shorter list"))
        return false;
    v.choices.clear();
    v.composing = true;
    if (!verify(PagePart::results, "composing"))
        return false;
    v.composing = false;
    if (!verify(PagePart::results, "no results"))
        return false;
    v.searchDue = 1;
    if (!verify(PagePart::results, "waiting for suggestions"))
        return false;
    v.searchDue = 0;
    v.choices = {{"geo-71", "Columbus", "Ohio · United States", 40, -83, "US", "俄亥俄州立大学"}};
    if (!verify(PagePart::results, "school and city"))
        return false;
    v.choices.clear();
    v.searchMessage = "暂时无法联网，请稍后重试。";
    if (!verify(PagePart::results, "retry"))
        return false;
    v.choices = Directory::search("");
    v.query.clear();
    v.searchMessage.clear();
    return verify(PagePart::results, "restored list");
}
} // namespace

int main() {
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR token{};
    if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok)
        return 1;
    const bool pass = check(611, 463) && check(960, 706) && check(1200, 883) && check(1440, 1059) &&
                      check(1553, 905) && check(1920, 1412);
    Gdiplus::GdiplusShutdown(token);
    if (!pass)
        return 2;
    std::puts("PASS partial and complete forecast frames match for all six sizes");
}
