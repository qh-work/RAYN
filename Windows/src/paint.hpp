#pragma once
#include "services.hpp"
#include "advice.hpp"
#include <string>
#include <vector>

namespace rayn {
constexpr float pageW = 960, pageH = 706;
constexpr float shadow = 9;
constexpr int columns = 12;
struct Box {
    float x, y, w, h;
    bool contains(float px, float py) const { return x <= px && px < x + w && y <= py && py < y + h; }
};
constexpr Box cityButton{20, 12, 340, 44};
constexpr Box reloadButton{788, 22, 44, 40};
constexpr Box changeButton{838, 22, 100, 40};
constexpr Box wearButton{501, 67, 209, 55};
constexpr Box warningButton{721, 67, 217, 55};
constexpr Box closeAdvice{795, 149, 123, 36};
constexpr Box moreRisks{635, 149, 144, 36};
constexpr Box noticeLeft{813, 355, 42, 36};
constexpr Box noticeRight{866, 355, 42, 36};
constexpr Box recheck{605, 355, 92, 36};
constexpr Box noticeText{55, 472, 850, 134};
constexpr Box wearTop{22, 137, 916, 277};
constexpr Box wearBottom{22, 428, 916, 240};
constexpr Box riskTop{22, 137, 916, 194};
constexpr Box riskBottom{22, 345, 916, 323};
constexpr Box previousButton{848, 137, 38, 36};
constexpr Box nextButton{892, 137, 38, 36};
constexpr Box closePicker{686, 48, 48, 44};
constexpr Box searchBox{243, 104, 366, 42};
constexpr Box onlineButton{618, 104, 104, 42};
constexpr Box hereButton{243, 158, 479, 43};
constexpr Box listRows{243, 244, 479, 410};
constexpr Box daysPanel{22, 300, 478, 368};
constexpr Box allHours{22, 137, 916, 149};
constexpr Box returnButton{799, 310, 123, 36};
constexpr Box largeCard{515, 300, 423, 368};

struct Layout {
    float width, height;
    explicit Layout(Size size)
        : width(size == Size::small ? 168 : 356), height(size == Size::large ? 356 : 168) {}
    int pixelsW(float dpi) const { return int(std::lround((width + 2 * shadow) * dpi)); }
    int pixelsH(float dpi) const { return int(std::lround((height + 2 * shadow) * dpi)); }
};

enum class Guide { none, clothing, warnings };
struct View {
    Settings settings;
    Place place;
    Weather weather;
    Air air;
    Guide guide = Guide::none;
    Advice advice;
    Official official;
    bool checking = false;
    std::string officialIssue;
    int64_t checked = 0;
    size_t bulletin = 0, risk = 0;
    const Bulletin* currentNotice() const {
        return official.valid && bulletin < official.items.size() ? &official.items[bulletin] : nullptr;
    }
    std::string problem, airIssue;
    bool updating = false, airUpdating = false;
    bool picker = false, searching = false, positioning = false, composing = false;
    uint64_t searchDue = 0;
    std::string query, searchMessage;
    std::vector<Place> choices;
    int selected = 0, hourPage = 0, dayIndex = -1, hover = 0;
};

enum Action {
    None,
    ChooseCity,
    Refresh,
    FindCities,
    Previous,
    Next,
    CloseSearch,
    SearchWorld,
    UseDevice,
    BackToNow,
    Clothing,
    Warnings,
    BackToForecast,
    CycleRisk,
    PrevNotice,
    NextNotice,
    CheckWarnings,
    RowBase = 100,
    DayBase = 200
};
struct PageScale {
    float scale, x, y;
    PageScale(int w, int h)
        : scale(std::max(.1f, std::min(w / pageW, h / pageH))), x((w - scale * pageW) / 2),
          y((h - scale * pageH) / 2) {}
    float virtualX(int px) const { return (px - x) / scale; }
    float virtualY(int py) const { return (py - y) / scale; }
};
int hitTest(const View&, float x, float y);
COLORREF headerColor(const View&);
bool drawWidget(HWND, const View&, float dpi, POINT origin);
enum class PagePart { clean, all, hours, days, air, results };
// A single cached background exists only while the detail window is open.
// Pointer movement repaints the two affected controls, never the weather grid.
class PageCache {
    struct Image;
    std::unique_ptr<Image> image;
    PagePart dirty = PagePart::all;

public:
    PageCache();
    ~PageCache();
    void reset();
    void invalidate(PagePart part = PagePart::all) {
        // A coalesced paint covering two independent changes must include both.
        dirty = dirty == PagePart::clean || dirty == part ? part : PagePart::all;
    }
    void hover(HWND window, int& current, int next);
    void draw(HDC target, int width, int height, const View& view, bool sizing = false);
};
} // namespace rayn
