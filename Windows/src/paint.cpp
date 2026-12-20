#include "paint.hpp"
#include <objidl.h>
#include <gdiplus.h>
#include <cstdio>
#include <cstdlib>
#include <map>

namespace rayn {
namespace {
using namespace Gdiplus;
using std::string;
constexpr unsigned white = 0xffffffffu;
constexpr unsigned subtle = 0xdfffffff;
constexpr unsigned light = 0xbfffffff;
constexpr unsigned soft = 0x25ffffff;
constexpr unsigned sun = 0xffffd250;
constexpr unsigned blue = 0xff97e5ff;
constexpr float pi = 3.141592654f;
enum Align { left, middle, right };
enum Weight { normal, strong, thin };
struct Sky {
    unsigned top, bottom, glass;
};
Sky skyFor(const View& v) {
    const auto& w = v.weather;
    const auto& n = w.now;
    const auto c = condition(n.code);
    if (!n.day) {
        if (c == Condition::sun || c == Condition::part)
            return {0xff101f44, 0xff375481, 0x53223962};
        if (c == Condition::thunder || c == Condition::hail)
            return {0xff1c233b, 0xff58617f, 0x51213152};
        return {0xff202f48, 0xff465d79, 0x45223753};
    }
    if (c == Condition::thunder || c == Condition::hail)
        return {0xff303f5d, 0xff687b97, 0x50223350};
    if (c == Condition::rain || c == Condition::drizzle || c == Condition::showers || c == Condition::ice)
        return {0xff344f6c, 0xff6286a1, 0x59223d59};
    if (c == Condition::fog || c == Condition::snow)
        return {0xff516a85, 0xff65869f, 0x632a445c};
    if (c == Condition::overcast)
        return {0xff455f7b, 0xff6688a3, 0x5f243f5b};
    if (w.valid() && !w.days.front().sunset.empty() &&
        n.time.substr(0, 13) == w.days.front().sunset.substr(0, 13))
        return {0xff345b98, 0xffa1767d, 0x5f3a466e};
    if (c == Condition::cloud)
        return {0xff205c97, 0xff6a9cc6, 0x59214669};
    return {0xff0e4f8f, 0xff538dc1, 0x57204872};
}

void rounded(GraphicsPath& p, Box box, float radius) {
    const float x = box.x, y = box.y, w = box.w, h = box.h;
    const float d = std::min({radius * 2.f, w, h});
    if (d <= 0) {
        p.AddRectangle(RectF(x, y, w, h));
        return;
    }
    p.AddArc(x, y, d, d, 180.f, 90.f);
    p.AddArc(x + w - d, y, d, d, 270.f, 90.f);
    p.AddArc(x + w - d, y + h - d, d, d, 0.f, 90.f);
    p.AddArc(x, y + h - d, d, d, 90.f, 90.f);
    p.CloseFigure();
}

const wchar_t* firstAvailable(std::initializer_list<const wchar_t*> names) {
    for (auto name : names) {
        FontFamily f(name);
        if (f.IsAvailable())
            return name;
    }
    return L"Arial";
}

// Keep high-contrast weather glyphs smooth even on displays where the GDI+
// software backend does not antialias on a transparent DIB. One raster for
// each distinct symbol/size in the current frame is shared across its columns.
struct Glyph {
    std::vector<uint32_t> pixels;
    Bitmap image;
    explicit Glyph(int n)
        : pixels(size_t(n) * n),
          image(n, n, n * 4, PixelFormat32bppPARGB, reinterpret_cast<BYTE*>(pixels.data())) {}
};
struct Canvas {
    Graphics& g;
    float iconScale = 0;
    std::map<int, std::unique_ptr<Glyph>> glyphs;
    std::map<int, std::unique_ptr<Font>> fonts;
    const wchar_t* regular;
    const wchar_t* chs;
    const wchar_t* headline;
    explicit Canvas(Graphics& graphics) : g(graphics) {
        static const auto letters = firstAvailable({L"Segoe UI", L"Arial", L"Liberation Sans"});
        static const auto han = firstAvailable(
            {L"Microsoft YaHei UI", L"Microsoft YaHei", L"Noto Sans CJK SC", L"SimHei", L"SimSun"});
        static const auto numbers = firstAvailable(
            {L"Segoe UI Light", L"Segoe UI Semilight", L"Segoe UI", L"Arial", L"Liberation Sans"});
        regular = letters;
        chs = han;
        headline = numbers;
        g.SetPageUnit(UnitPixel);
        g.SetSmoothingMode(SmoothingModeAntiAlias);
        g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
        g.SetCompositingQuality(CompositingQualityHighQuality);
    }
    void fill(Box b, float r, unsigned color) {
        GraphicsPath p;
        rounded(p, b, r);
        SolidBrush brush{Color(color)};
        g.FillPath(&brush, &p);
    }
    void stroke(Box b, float r, unsigned color, float thickness = 1) {
        GraphicsPath p;
        rounded(p, b, r);
        Pen pen(Color(color), thickness);
        g.DrawPath(&pen, &p);
    }
    void circle(float x, float y, float radius, unsigned color) {
        SolidBrush brush{Color(color)};
        g.FillEllipse(&brush, x - radius, y - radius, radius * 2, radius * 2);
    }
    void line(float x, float y, float ex, float ey, unsigned color, float width = 1) {
        Pen pen(Color(color), width);
        pen.SetStartCap(LineCapRound);
        pen.SetEndCap(LineCapRound);
        g.DrawLine(&pen, x, y, ex, ey);
    }
    void poly(std::initializer_list<PointF> points, unsigned color) {
        SolidBrush brush{Color(color)};
        g.FillPolygon(&brush, points.begin(), int(points.size()));
    }
    void text(const string& value, float x, float cy, float width, float size, Align align = left,
              unsigned color = white, Weight weight = normal) {
        if (value.empty() || width <= 0)
            return;
        const auto s = wide(value);
        const bool cjk = std::any_of(s.begin(), s.end(), [](wchar_t c) { return c >= 0x2e80; });
        int id = int(size * 10 + .5f) * 10 + weight * 2 + int(cjk);
        auto& font = fonts[id];
        if (!font) {
            const auto name = cjk ? chs : weight == thin ? headline : regular;
            font = std::make_unique<Font>(name, size, weight == strong ? FontStyleBold : FontStyleRegular,
                                          UnitPixel);
            if (!font->IsAvailable())
                font = std::make_unique<Font>(name, size, FontStyleRegular, UnitPixel);
        }
        StringFormat format(StringFormat::GenericTypographic());
        format.SetFormatFlags(StringFormatFlagsNoWrap | StringFormatFlagsNoClip);
        format.SetAlignment(align == right    ? StringAlignmentFar
                            : align == middle ? StringAlignmentCenter
                                              : StringAlignmentNear);
        format.SetLineAlignment(StringAlignmentCenter);
        format.SetTrimming(StringTrimmingEllipsisCharacter);
        SolidBrush brush{Color(color)};
        // Chinese system fonts have generous vertical metrics. A common
        // centreline keeps mixed rows stable across DPI settings.
        RectF rect(x, cy - size, width, size * 2);
        g.DrawString(s.c_str(), int(s.size()), font.get(), rect, &format, &brush);
    }
};

void drawSun(Canvas& c, float x, float y, float r) {
    for (int i = 0; i < 8; ++i) {
        const float dx = std::cos(i * pi / 4), dy = std::sin(i * pi / 4);
        c.line(x + dx * r * .74f, y + dy * r * .74f, x + dx * r, y + dy * r, sun, std::max(.85f, .146f * r));
    }
    c.circle(x, y, .54f * r, sun);
}
void drawMoon(Canvas& c, float x, float y, float r) {
    GraphicsPath p;
    p.AddBezier(x + r * .83f, y + r * .38f, x + .12f * r, y + r * 1.61f, x - r * 1.47f, y + .34f * r,
                x - r * .75f, y - r * .60f);
    p.AddBezier(x - r * .75f, y - r * .60f, x - r * .55f, y - r * .84f, x - r * .24f, y - r * .94f,
                x - .08f * r, y - r * .91f);
    p.AddBezier(x - .08f * r, y - r * .91f, x - r * .50f, y - r * .20f, x + .13f * r, y + r * .55f,
                x + r * .83f, y + r * .38f);
    p.CloseFigure();
    SolidBrush fill(Color(255, 247, 244, 222));
    c.g.FillPath(&fill, &p);
    c.circle(x + r * .59f, y - r * .49f, .105f * r, white);
}
void cloud(Canvas& c, float x, float y, float w, unsigned color) {
    c.circle(x - .29f * w, y, w * .20f, color);
    c.circle(x + .23f * w, y - .01f * w, .21f * w, color);
    c.circle(x + .015f * w, y - .12f * w, .315f * w, color);
    c.fill({x - .29f * w, y - .04f * w, .526f * w, .24f * w}, .02f * w, color);
}
void vectorSymbol(Canvas& c, int code, bool day, float x, float y, float w) {
    const auto kind = condition(code);
    if (kind == Condition::unknown) {
        c.text("—", x - w / 2, y, w, w * .65f, middle, light);
        return;
    }
    if (kind == Condition::sun) {
        if (day)
            drawSun(c, x, y, w * .43f);
        else
            drawMoon(c, x, y, w * .47f);
        return;
    }
    if (kind == Condition::part || kind == Condition::cloud) {
        if (day)
            drawSun(c, x + .16f * w, y - .14f * w, w * .329f);
        else
            drawMoon(c, x + .20f * w, y - .14f * w, w * .33f);
        cloud(c, x - .056f * w, y + .17f * w, w * (kind == Condition::part ? .75f : .87f), white);
        return;
    }
    if (kind == Condition::overcast) {
        cloud(c, x + .09f * w, y - .026f * w, w * .86f, 0xffc5d8e6);
        cloud(c, x - .06f * w, y + .165f * w, w * .93f, white);
        return;
    }
    cloud(c, x + .025f * w, y - .075f * w, w * .888f, white);
    if (kind == Condition::fog) {
        c.line(x - .36f * w, y + .24f * w, x + .4f * w, y + .24f * w, 0xffe5eef4, .073f * w);
        c.line(x - .29f * w, y + .41f * w, x + .26f * w, y + .41f * w, 0xffe5eef4, .073f * w);
    } else if (kind == Condition::snow) {
        for (int i = -1; i < 2; i++) {
            c.circle(x + i * w * .25f, y + w * .244f, .06f * w, white);
            if (i < 1)
                c.circle(x + (i + .5f) * w * .25f, y + w * .415f, .058f * w, white);
        }
    } else if (kind == Condition::thunder || kind == Condition::hail) {
        c.poly({{x - .03f * w, y},
                {x - .17f * w, y + .29f * w},
                {x - .02f * w, y + .29f * w},
                {x - .085f * w, y + .53f * w},
                {x + .22f * w, y + .16f * w},
                {x + .054f * w, y + .16f * w},
                {x + .118f * w, y}},
               sun);
    } else {
        for (int i = -1; i < 2; i++) {
            float a = x + (i * .24f + .034f) * w;
            float b = y + (i == 0 ? .25f : .20f) * w;
            if (kind == Condition::drizzle)
                c.circle(a, b + .04f * w, .056f * w, blue);
            else if (kind == Condition::ice && !i)
                c.circle(a, b + .06f * w, .078f * w, white);
            else
                c.line(a, b, a - .082f * w, b + .172f * w, blue, w * .078f);
        }
    }
}

void symbol(Canvas& c, int code, bool day, float x, float y, float w) {
    const float scale = c.iconScale;
    if (scale <= 0 || scale > 2 || code < 0) {
        vectorSymbol(c, code, day, x, y, w);
        return;
    }
    const int n = int(std::ceil(w * scale)) + 4;
    const int key = (n * 128 + int(condition(code))) * 2 + int(day);
    auto& glyph = c.glyphs[key];
    if (!glyph) {
        glyph = std::make_unique<Glyph>(n);
        constexpr int factor = 3;
        int size = n * factor;
        std::vector<uint32_t> large(size_t(size) * size);
        {
            Bitmap img(size, size, size * 4, PixelFormat32bppPARGB, reinterpret_cast<BYTE*>(large.data()));
            Graphics graphics(&img);
            Canvas hi(graphics);
            vectorSymbol(hi, code, day, size * .5f, size * .5f, w * scale * factor);
        }
        for (int j = 0; j < n; j++)
            for (int i = 0; i < n; i++) {
                uint32_t rb = 0, ag = 0;
                for (int dy = 0; dy < factor; dy++)
                    for (int dx = 0; dx < factor; dx++) {
                        const auto c0 = large[(j * factor + dy) * size + i * factor + dx];
                        rb += c0 & 0x00ff00ffu;
                        ag += (c0 >> 8) & 0x00ff00ffu;
                    }
                auto average = [](uint32_t pair) {
                    return ((((pair >> 16) + 4) / 9) << 16) + (((pair & 0xffffu) + 4) / 9);
                };
                glyph->pixels[j * n + i] = average(rb) | (average(ag) << 8);
            }
    }
    float span = n / scale;
    c.g.DrawImage(&glyph->image, x - span / 2, y - span / 2, span, span);
}
void horizon(Canvas& c, float x, float y, float w, bool rising) {
    const float r = w * .235f, b = y + .145f * w;
    Pen pen(Color(sun), w * .08f);
    c.g.DrawArc(&pen, x - r, b - r, 2 * r, 2 * r, 180.f, 180.f);
    c.line(x - .43f * w, b, x + .43f * w, b, sun, .08f * w);
    c.line(x - .275f * w, b + .16f * w, x + .275f * w, b + .16f * w, sun, .066f * w);
    const float tip = y - (rising ? .47f : .19f) * w, dy = w * (rising ? .135f : -.135f);
    c.line(x, tip, x, tip + dy * 2, sun, .067f * w);
    c.line(x, tip, x - .13f * w, tip + dy, sun, .067f * w);
    c.line(x, tip, x + .13f * w, tip + dy, sun, .067f * w);
}

struct Range {
    double lo = 1000, hi = -1000;
    explicit Range(const Weather& w) {
        for (const auto& d : w.days) {
            if (d.low != missing)
                lo = std::min(d.low, lo);
            if (d.high != missing)
                hi = std::max(d.high, hi);
        }
        if (hi <= lo) {
            lo -= 1;
            hi += 1;
        }
    }
};
void tempRange(Canvas& c, const Day& d, const Range& r, float x, float y, float width, float h,
               double current = missing) {
    c.fill({x, y - h / 2, width, h}, h / 2, 0x360c274a);
    if (d.low == missing || d.high == missing || r.hi <= r.lo)
        return;
    const auto project = [&](double t) {
        return x + width * float(std::clamp((t - r.lo) / (r.hi - r.lo), 0., 1.));
    };
    const auto hue = [](double t) -> unsigned {
        return t <= -12 ? 0xffa1bcff
               : t < 1  ? 0xff88d6ff
               : t < 10 ? 0xff72e1ef
               : t < 16 ? 0xff94e8bd
               : t < 22 ? 0xffe4ec8b
               : t < 29 ? 0xfffed171
               : t < 36 ? 0xffffac66
                        : 0xffff8770;
    };
    float a = std::min(x + width - h, project(d.low)), b = std::max(a + h, project(d.high));
    GraphicsPath path;
    rounded(path, {a, y - h / 2, b - a, h}, h / 2);
    LinearGradientBrush bar(PointF(a - 1, y), PointF(b + 1, y), Color(hue(d.low)), Color(hue(d.high)));
    c.g.FillPath(&bar, &path);
    if (current != missing) {
        float cx = project(std::clamp(current, d.low, d.high));
        c.circle(cx, y, h * .95f, 0xff426483);
        c.circle(cx, y, h * .64f, white);
    }
}
void pin(Canvas& c, float x, float y, float size) {
    c.poly({{x - size * .45f, y + .05f * size},
            {x + .44f * size, y - .43f * size},
            {x + .08f * size, y + .5f * size},
            {x - .02f * size, y + .1f * size}},
           white);
}
void dayStrip(Canvas& c, const View& v) {
    const bool f = v.settings.fahrenheit;
    const auto& w = v.weather;
    Range range(w);
    c.line(18, 168, 338, 168, 0x45ffffff, .8f);
    for (int i = 1; i <= 5 && i < int(w.days.size()); i++) {
        const auto& d = w.days[i];
        float y = 157 + i * 33;
        c.text(weekday(d.weekday), 18, y, 60, 14.5f);
        symbol(c, d.code, true, 88, y, 21);
        if (d.rain >= 25)
            c.text(percent(d.rain), 106, y, 45, 12, left, 0xffd2f2ff);
        c.text(temperature(d.low, f), 143, y, 42, 15, right, subtle);
        tempRange(c, d, range, 197, y, 91, 5);
        c.text(temperature(d.high, f), 293, y, 45, 15, right);
    }
}
string hourLabel(const string& time) {
    return time.size() >= 16 && time.compare(14, 2, "00") == 0 ? time.substr(11, 2) + "时" : clockTime(time);
}
void hourStrip(Canvas& c, const View& v) {
    const auto& w = v.weather;
    struct Slot {
        string time;
        const Hour* h;
        bool rising;
    };
    std::vector<Slot> slots;
    for (size_t i = 1; i < w.hours.size() && i <= 6; i++)
        slots.push_back({w.hours[i].time, &w.hours[i], false});
    if (!slots.empty()) {
        const auto lastHour = slots.back().time;
        for (size_t i = 0; i < w.days.size() && i < 2; i++) {
            const auto& d = w.days[i];
            for (auto* event : {&d.sunrise, &d.sunset}) {
                if (*event > w.now.time && *event < lastHour)
                    slots.push_back({*event, nullptr, event == &d.sunrise});
            }
        }
        std::stable_sort(slots.begin(), slots.end(),
                         [](const Slot& a, const Slot& b) { return a.time < b.time; });
    }
    for (size_t i = 0; i < std::min<size_t>(slots.size(), 6); ++i) {
        const float x = 28 + 60 * float(i);
        const auto& t = slots[i];
        if (t.h) {
            c.text(hourLabel(t.time), x - 27, 94, 54, 12.5f, middle, subtle);
            symbol(c, t.h->code, t.h->day, x, 119, 21.5f);
            c.text(temperature(t.h->temp, v.settings.fahrenheit), x - 27, 145, 54, 15, middle, white, strong);
        } else {
            c.text(clockTime(t.time), x - 27, 94, 54, 12.5f, middle, subtle);
            horizon(c, x, 119, 22, t.rising);
            c.text(t.rising ? "日出" : "日落", x - 27, 145, 54, 13, middle, white);
        }
    }
    if (slots.empty())
        c.text("暂无逐小时预报", 16, 118, 324, 14, middle, subtle);
}

// Interpolate premultiplied colors. Rounding each channel independently
// avoids color leaking into the transparent edge of a layered window.
uint32_t blendPixels(uint32_t a, uint32_t b, float t) {
    const unsigned f = unsigned(std::clamp(t, 0.f, 1.f) * 256 + .5f);
    const auto pair = [&](unsigned shift) {
        const unsigned mask = 0x00ff00ff;
        const auto x = (a >> shift) & mask, y = (b >> shift) & mask;
        return ((((x * (256 - f) + y * f + 0x00800080) >> 8) & mask) << shift);
    };
    return pair(0) | pair(8);
}
uint32_t skyRow(const Sky& palette, float t) {
    return blendPixels(palette.top, palette.bottom, t);
}

// An opaque horizontal span with subpixel coverage on its two curves.
// Only the one-pixel boundary needs per-pixel distance calculations.
template <class ColorAt>
void roundedLayer(uint32_t* pixels, int stride, int height, Box b, float radius, ColorAt colorAt) {
    const float left = b.x + radius, right = b.x + b.w - radius;
    const int first = std::max(0, int(std::floor(b.y)));
    const int last = std::min(height, int(std::ceil(b.y + b.h)));
    for (int y = first; y < last; ++y) {
        auto* row = pixels + size_t(y) * stride;
        const uint32_t color = colorAt(y, row);
        const float cy = y + .5f;
        const float dy = std::max({0.f, b.y + radius - cy, cy - (b.y + b.h - radius)});
        auto dx = [&](float r) { return std::sqrt(std::max(0.f, r * r - dy * dy)); };
        const float outer = dx(radius + .5f), inner = dx(radius - .5f);
        const int begin = std::clamp(int(std::floor(left - outer)), 0, stride);
        const int end = std::clamp(int(std::ceil(right + outer)), begin, stride);
        const int lo = dy >= radius - .5f ? end : std::clamp(int(std::ceil(left - inner)), begin, end);
        const int hi = std::clamp(int(std::floor(right + inner)), lo, end);
        auto edge = [&](int i) {
            const float d = std::max({0.f, left - i - .5f, i + .5f - right});
            row[i] = blendPixels(row[i], color, radius + .5f - std::sqrt(d * d + dy * dy));
        };
        for (int i = begin; i < lo; ++i)
            edge(i);
        std::fill(row + lo, row + hi, color);
        for (int i = hi; i < end; ++i)
            edge(i);
    }
}

// The eight shadow contours used to blend over the whole card, most of
// which was then covered by an opaque sky. Paint only their visible bands.
void cardBackground(uint32_t* pixels, int stride, int height, float scale, const Layout& size, const Sky& sky) {
    const float radius = size.width == 168 ? 26 : 24;
    const float right = (size.width + 2 * shadow) * scale;
    uint32_t shade[9]{};
    unsigned opacity = 0;
    for (int i = 8; i >= 1; --i) {
        const unsigned a = unsigned(3 + (8 - i) * 1.3f);
        opacity += a * (255 - opacity) / 255;
        const auto premul = [&](unsigned c) { return (c * opacity + 127) / 255; };
        shade[i] = (opacity << 24) | (premul(9) << 16) | (premul(22) << 8) | premul(38);
    }
    for (int y = 0; y < height; y++) {
        auto* row = pixels + size_t(y) * stride;
        const float cy = (y + .5f) / scale - shadow;
        int l = stride / 2, r = l;
        const auto band = [&](float margin, uint32_t color) {
            const float x = (shadow + margin) * scale;
            const int begin = std::clamp(int(x + .5f), 0, l);
            const int end = std::clamp(int(right - x + .5f), r, stride);
            std::fill(row + begin, row + l, color);
            std::fill(row + r, row + end, color);
            l = begin;
            r = end;
        };
        const auto inset = [](float dy, float radius) {
            return dy <= 0 ? 0.f : radius - std::sqrt(std::max(0.f, radius * radius - dy * dy));
        };
        for (int i = 1; i <= 8; ++i) {
            const float n = i * .93f;
            const float distance = std::min(cy - 2 + n * .7f, size.height + 2 + n * .8f - cy);
            if (distance >= 0)
                band(inset(radius + n - distance, radius + n) - n, shade[i]);
        }
        std::fill(row, row + l, 0);
        std::fill(row + r, row + stride, 0);
    }
    const Box card{shadow * scale, shadow * scale, size.width * scale, size.height * scale};
    roundedLayer(pixels, stride, height, card, radius * scale, [&](int y, const uint32_t*) {
        return skyRow(sky, ((y + .5f) / scale - shadow + 1) / (size.height + 2));
    });
}

void shirt(Canvas& c, float x, float y, float size, unsigned color);
void warningMark(Canvas& c, float x, float y, float width, unsigned color);

void renderCard(Canvas& c, const View& v) {
    const Layout dims(v.settings.size);
    const float w = dims.width, h = dims.height;
    const bool small = v.settings.size == Size::small;
    const float radius = small ? 26 : 24;
    c.stroke({.5f, .5f, w - 1, h - 1}, radius - .4f, 0x3bffffff, .9f);
    const bool f = v.settings.fahrenheit;
    const auto& data = v.weather;
    const auto& n = data.now;
    const float lx = small ? 16 : 17;
    const bool failed = !v.problem.empty();
    const bool official = v.currentNotice() && useNWS(v.place);
    const bool warn = official || (!failed && data.valid() && !v.advice.risks.empty());
    const float titleWidth = small ? (failed ? 107 : 136) : (failed ? 145 : 184);
    const size_t placeLen = wide(v.place.name).size();
    float titleSize = small ? (placeLen > 7 ? 14 : 16.5f) : 17.f;
    c.text(v.place.name, lx, 24, titleWidth, titleSize, left, white, strong);
    if (v.place.device())
        pin(c, lx + titleSize * 4 + 10, 24, 13);
    if (failed && data.valid()) {
        if (small) {
            c.circle(139, 23, 7, 0xffffcf78);
            c.text("!", 133, 23, 12, 12, middle, 0xff453b2b, strong);
        } else {
            c.text("更新失败", 177, 24, 82, 12, left, 0xffffe1a5);
        }
    }
    const auto temp = temperature(n.temp, f);
    float displaySize = small ? 48 : 45;
    if (temp.size() >= 6 && small)
        displaySize = 41;
    c.text(data.valid() ? temp : "—", lx - 2, small ? 59 : 58, small ? 140 : 197, displaySize, left, white,
           thin);
    if (!data.valid()) {
        c.text(failed ? "天气暂不可用" : "正在更新天气", lx, 110, w - 2 * lx, 15);
        c.text(failed ? "双击打开预报" : "请稍候", lx, 138, w - 2 * lx, 13, left, subtle);
        if (v.settings.size == Size::large) {
            c.line(lx, 168, w - lx, 168, 0x30ffffff);
            for (int j = 0; j < 5; j++) {
                c.fill({lx, 190 + 32.f * j, 46, 6}, 3, 0x22ffffff);
                c.fill({w - lx - 139, 190 + 32.f * j, 139, 6}, 3, 0x22ffffff);
            }
        }
        return;
    }
    if (warn || (!failed && !v.advice.outfit.empty())) {
        const float y = small ? 99 : 24;
        const float edge = small ? 152 : 301;
        constexpr const char* outfits[] = {"厚外套", "夹克", "长袖", "短袖", "夏装"};
        const auto band = clothingLevel(data.feels != missing ? data.feels : n.temp);
        const string note = official ? "官方预警" : warn ? v.advice.risks.front().title : outfits[band];
        const float label = 12.5f * wide(note).size() + 3;
        const auto ink = warn ? 0xffffdf95u : subtle;
        if (warn)
            warningMark(c, edge - label - 10, y, 14, ink);
        else
            shirt(c, edge - label - 10, y, 16, ink);
        c.text(note, edge - label, y, label, 12.5f, right, ink, warn ? strong : normal);
    }
    const auto& d = data.days.front();
    const string range = "高 " + temperature(d.high, f) + "  低 " + temperature(d.low, f);
    if (small) {
        symbol(c, n.code, n.day, lx + 11, 99, 23);
        c.text(caption(n.code, n.day), lx, 124, 137, 15, left, white, strong);
        c.text(range, lx, 145, 140, wide(range).size() > 13 ? 12.5f : 14);
    } else {
        symbol(c, n.code, n.day, w - lx - 11, 24, 22.5f);
        c.text(caption(n.code, n.day), w - lx - 154, 47, 154, 14.5f, right, white, strong);
        c.text(range, w - lx - 179, 67, 179, 13.5f, right);
        hourStrip(c, v);
        if (v.settings.size == Size::large)
            dayStrip(c, v);
    }
}

// This buffer exists only for the duration of a paint. Windows retains the
// composed widget; an idle desktop never ticks a rendering loop.
struct Surface {
    HDC dc = nullptr;
    HBITMAP bitmap = nullptr;
    HGDIOBJ old = nullptr;
    void* bits = nullptr;
    Surface(int width, int height) {
        BITMAPINFO bi{};
        bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        bi.bmiHeader.biWidth = width;
        bi.bmiHeader.biHeight = -height;
        bi.bmiHeader.biPlanes = 1;
        bi.bmiHeader.biBitCount = 32;
        bi.bmiHeader.biCompression = BI_RGB;
        dc = CreateCompatibleDC(nullptr);
        bitmap = CreateDIBSection(dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
        if (dc && bitmap)
            old = SelectObject(dc, bitmap);
    }
    ~Surface() {
        if (old)
            SelectObject(dc, old);
        if (bitmap)
            DeleteObject(bitmap);
        if (dc)
            DeleteDC(dc);
    }
    Surface(const Surface&) = delete;
};

} // namespace

bool drawWidget(HWND hw, const View& v, float dpi, POINT origin) {
    Layout dim(v.settings.size);
    SIZE size{dim.pixelsW(dpi), dim.pixelsH(dpi)};
    Surface s(size.cx, size.cy);
    if (!s.old || !s.bits)
        return false;
    // Blend a two-by-two coverage grid once per weather change. This also
    // smooths very fine precipitation marks on low-density LCDs.
    const int aa = dpi <= 2.f ? 2 : 1;
    const int stride = size.cx * aa;
    std::vector<uint32_t> sample;
    if (aa > 1)
        sample.resize(size_t(stride) * size.cy * aa);
    {
        auto* pixels = aa == 1 ? static_cast<uint32_t*>(s.bits) : sample.data();
        cardBackground(pixels, stride, size.cy * aa, dpi * aa, dim, skyFor(v));
        Bitmap img(stride, size.cy * aa, stride * 4, PixelFormat32bppPARGB, reinterpret_cast<BYTE*>(pixels));
        Graphics g(&img);
        Canvas c(g);
        g.ScaleTransform(dpi * aa, dpi * aa);
        g.TranslateTransform(shadow, shadow);
        renderCard(c, v);
    }
    if (aa == 2) {
        auto* out = static_cast<uint32_t*>(s.bits);
        auto mix = [](uint32_t a, uint32_t b) { return (a & b) + (((a ^ b) & 0xfefefefeu) >> 1); };
        for (int y = 0; y < size.cy; ++y) {
            const uint32_t* row = &sample[size_t(y) * 2 * stride];
            for (int x = 0; x < size.cx; ++x, row += 2)
                *out++ = mix(mix(row[0], row[1]), mix(row[stride], row[stride + 1]));
        }
    }
    POINT source{};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    return UpdateLayeredWindow(hw, nullptr, &origin, &size, s.dc, &source, 0, &blend, ULW_ALPHA);
}

COLORREF headerColor(const View& v) {
    const auto top = skyFor(v).top;
    return RGB((top >> 16) & 255, (top >> 8) & 255, top & 255);
}
} // namespace rayn

namespace rayn {
namespace {
void chevron(Canvas& c, float x, float y, int direction, unsigned color = white) {
    c.line(x - direction * 2.5f, y - 5, x + direction * 2.5f, y, color, 1.8f);
    c.line(x + direction * 2.5f, y, x - direction * 2.5f, y + 5, color, 1.8f);
}
void refreshMark(Canvas& c, float x, float y) {
    Pen p(Color(white), 1.9f);
    c.g.DrawArc(&p, x - 8, y - 8, 16.f, 16.f, -4.f, 312.f);
    c.line(x + 6, y - 10, x + 6, y - 5, white, 1.8f);
    c.line(x + 6, y - 5, x + 1, y - 5, white, 1.8f);
}
void clockMark(Canvas& c, float x, float y) {
    Pen p(Color(subtle), 1.4f);
    c.g.DrawEllipse(&p, x - 7.4f, y - 7.4f, 14.8f, 14.8f);
    c.line(x, y, x, y - 4, subtle, 1.4f);
    c.line(x, y, x + 3, y + 2, subtle, 1.4f);
}
void calendarMark(Canvas& c, float x, float y) {
    c.stroke({x - 7.5f, y - 6, 15, 13}, 2.5f, subtle, 1.4f);
    c.line(x - 7, y - 2, x + 7, y - 2, subtle, 1.4f);
    c.line(x - 4, y - 8, x - 4, y - 5, subtle, 1.5f);
    c.line(x + 4, y - 8, x + 4, y - 5, subtle, 1.5f);
    for (int i = 0; i < 3; i++)
        c.circle(x - 4.f + i * 4, y + 2.5f, 1, subtle);
}
void button(Canvas& c, Box b, const string& label) {
    c.fill(b, b.h / 2, 0x21ffffff);
    if (!label.empty())
        c.text(label, b.x, b.y + b.h / 2, b.w, 14, middle, white);
}

string decimal(double value, const string& units = "") {
    if (value == missing)
        return "—";
    char buf[36];
    std::snprintf(buf, sizeof(buf), "%.1f", value);
    return string(buf) + units;
}
string unit(int v, const string& suffix) {
    return v == missing ? "—" : number(v) + suffix;
}
string dateName(const Day& day) {
    return number(std::atoi(day.date.substr(5, 2).c_str())) + "月" +
           number(std::atoi(day.date.substr(8, 2).c_str())) + "日  " + weekday(day.weekday);
}

void shirt(Canvas& c, float x, float y, float size, unsigned color) {
    const auto state = c.g.Save();
    c.g.TranslateTransform(x, y);
    c.g.ScaleTransform(size / 32, size / 32);
    PointF shape[] = {{-6, -12}, {-14, -8}, {-11, 0}, {-7, -2}, {-7, 12},
                      {7, 12},   {7, -2},   {11, 0},  {14, -8}, {6, -12}};
    GraphicsPath path;
    path.AddLines(shape, int(std::size(shape)));
    path.AddBezier(6.f, -12.f, 4.f, -5.f, -4.f, -5.f, -6.f, -12.f);
    path.CloseFigure();
    Pen pen(Color(color), size < 35 ? 2.1f : 1.45f);
    pen.SetLineJoin(LineJoinRound);
    c.g.DrawPath(&pen, &path);
    c.g.Restore(state);
}
void warningMark(Canvas& c, float x, float y, float w, unsigned color) {
    const float a = w * .48f, t = w * .074f;
    c.line(x, y - a, x - a, y + a * .78f, color, t);
    c.line(x - a, y + a * .78f, x + a, y + a * .78f, color, t);
    c.line(x + a, y + a * .78f, x, y - a, color, t);
    c.line(x, y - .13f * w, x, y + .064f * w, color, t);
    c.circle(x, y + w * .208f, w * .046f, color);
}
void adviceButtons(Canvas& c, const View& v) {
    const bool good = v.problem.empty() && v.weather.valid();
    const bool risk = good && !v.advice.risks.empty();
    const bool bulletin = v.currentNotice() != nullptr;
    const bool nws = useNWS(v.place);
    const auto alertColor = risk || (bulletin && nws) ? 0xffffda87u : white;
    const auto item = [&](Box b, bool active, const string& label, const string& note, unsigned color) {
        c.fill(b, 15, active ? 0x38ffffff : 0x1dffffff);
        if (active)
            c.stroke(b, 15, 0x68ffffff, .9f);
        c.text(label, b.x + 42, b.y + 16, b.w - 62, 13, left, color);
        c.text(note, b.x + 42, b.y + 37, b.w - 63, 15, left, white, strong);
        chevron(c, b.x + b.w - 14, b.y + 28, 1, light);
    };
    const string outfit = !good ? (v.updating ? "正在更新" : "实况待更新") : v.advice.outfit;
    item(wearButton, v.guide == Guide::clothing, good ? "穿衣指数  ·  " + v.advice.grade : "穿衣指数", outfit,
         white);
    shirt(c, wearButton.x + 21, wearButton.y + 28, 24, white);
    string shortAlert = "查看风险与来源";
    if (bulletin && (nws || !risk))
        shortAlert = number(int(v.official.items.size())) + (nws ? " 条有效预警" : " 份近期通报");
    else if (risk)
        shortAlert = v.advice.risks.front().time + "  " + v.advice.risks.front().title;
    else if (v.checking)
        shortAlert = "正在核对";
    else if (!v.officialIssue.empty())
        shortAlert = "官方信息待核实";
    else if (v.official.valid && useNWS(v.place))
        shortAlert = "未查到有效预警";
    item(warningButton, v.guide == Guide::warnings, "天气预警", shortAlert, alertColor);
    warningMark(c, warningButton.x + 21, warningButton.y + 28, 20, alertColor);
}

string stamp(int64_t epoch, bool china) {
    FILETIME ft{};
    ULARGE_INTEGER raw{};
    raw.QuadPart = (epoch + 11644473600LL + (china ? 28800 : 0)) * 10000000ULL;
    ft.dwLowDateTime = raw.LowPart;
    ft.dwHighDateTime = raw.HighPart;
    SYSTEMTIME time{};
    if (!FileTimeToSystemTime(&ft, &time))
        return "—";
    auto pad = [](int n) { return (n < 10 ? "0" : "") + number(n); };
    return pad(time.wMonth) + "/" + pad(time.wDay) + " " + pad(time.wHour) + ":" + pad(time.wMinute);
}

void clothingPage(Canvas& c, const View& v) {
    const auto& w = v.weather;
    const auto& a = v.advice;
    const bool f = v.settings.fahrenheit;
    c.text("今日穿衣指数", 47, 167, 240, 18, left, white, strong);
    button(c, closeAdvice, "返回预报");
    if (!w.valid() || !v.problem.empty()) {
        c.text("等待新的天气实况", 60, 274, 840, 23, middle, white, strong);
        c.text("获取最新体感温度后再给出穿衣建议。", 60, 540, 840, 17, middle, subtle);
        return;
    }
    const bool measured = w.feels != missing;
    const double t = measured ? w.feels : w.now.temp;
    const auto& today = w.days.front();
    c.circle(116, 252, 52, 0x22ffffff);
    shirt(c, 116, 252, 65, white);
    c.text(a.outfit, 197, 230, 456, 33, left, white, strong);
    c.text(a.layer, 197, 277, 686, 17, left, subtle);
    c.text(a.grade + "   " + (measured ? "体感 " : "气温 ") + temperature(t, f), 642, 234, 251, 20, right);
    constexpr unsigned colors[] = {0xff9bcafe, 0xff92e5f0, 0xffa6efc6, 0xffffd88c, 0xffffab84};
    constexpr const char* names[] = {"寒冷", "偏凉", "舒适", "温暖", "炎热"};
    const int level = clothingLevel(t);
    for (int i = 0; i < 5; i++) {
        const float x = 54 + 172.f * i;
        c.fill({x, 343, 164, 6}, 3, colors[i]);
        if (i == level) {
            c.circle(x + 82, 346, 8.6f, 0xff345a7c);
            c.circle(x + 82, 346, 5.6f, white);
        }
        c.text(names[i], x, 374, 164, 15, middle, i == level ? white : subtle, i == level ? strong : normal);
    }
    c.text("未来 6 小时", 47, 461, 168, 18, left, white, strong);
    c.text(a.complete ? "优先用体感温度，缺测时用气温" : "部分时段资料不全，缺测处留空",
           196, 461, 351, 14, left, subtle);
    c.text("最高 " + temperature(today.high, f) + "    最低 " + temperature(today.low, f), 560, 461, 344, 16,
           right, subtle);
    if (a.hours.empty())
        c.text("逐时温度暂不可用，请参考上方的实况建议。", 45, 532, 870, 16, middle, subtle);
    const auto at = [&](size_t i) {
        const auto& h = w.hours[a.hours[i]];
        return h.apparent != missing ? h.apparent : h.temp;
    };
    size_t first = 0;
    for (size_t i = 0; i < a.hours.size(); ++i) {
        const auto& h = w.hours.at(a.hours[i]);
        const double reading = at(i);
        const auto x = 45.f + i * 145.f;
        if (i)
            c.line(x, 496, x, 537, 0x38ffffff, .8f);
        const bool midnight = h.time.compare(0, 10, w.now.time, 0, 10) && (!i || !h.time.compare(11, 2, "00"));
        c.text((midnight ? "明天 " : "") + clockTime(h.time), x, 500, 145, 14, middle, subtle);
        c.text(temperature(reading, f), x, 530, 145, 22, middle, white, strong);
        // A single outfit often spans the entire outlook. Label the span
        // once instead of repeating the same suggestion six times.
        const int band = clothingLevel(reading);
        if (i + 1 == a.hours.size() || band != clothingLevel(at(i + 1))) {
            const float start = 45.f + first * 145.f;
            const float width = (i + 1 - first) * 145.f;
            c.fill({start + 3, 547, width - 6, 25}, 9, 0x19ffffff);
            if (band >= 0)
                c.circle(start + width / 2 - 65, 559.5f, 3, colors[band]);
            c.text(clothingName(reading), start, 559, width, 14.5f, middle);
            first = i + 1;
        }
    }
    c.line(48, 581, 912, 581, 0x38ffffff, .9f);
    const string tip = !a.conditions.empty() ? a.conditions
                       : !a.complete         ? "部分时段缺少天气数据，建议出门前再看一次预报。"
                       : level <= 1          ? "清晨和入夜后注意保暖，外出可带一条围巾。"
                       : level >= 3          ? "尽量选透气、易干的面料，户外活动时记得补水。"
                                             : "活动时可以脱下外套，傍晚转凉再加一层。";
    c.text("出门前", 52, 607, 120, 15, left, subtle);
    c.text(tip, 190, 607, 710, 16);
    const auto range =
        today.low != missing && today.high != missing
            ? number(int(std::round((today.high - today.low) * (f ? 1.8 : 1)))) + (f ? "°F" : "°C")
            : "";
    c.text("日温差" + (range.empty() ? string() : "  " + range), 52, 639, 133, 15, left, subtle);
    c.text(!a.extra.empty() ? a.extra
           : range.empty()  ? "暂缺当天的最高或最低温度。"
                            : "按活动量和个人习惯调整衣物厚度。",
           190, 639, 710, 16);
}

void warningsPage(Canvas& c, const View& v) {
    const bool china = !mainlandCode(v.place).empty();
    const bool usa = useNWS(v.place);
    c.text("天气风险提醒", 47, 167, 203, 18, left, white, strong);
    const bool partial = v.weather.valid() && v.problem.empty() && !v.advice.complete;
    const string summary = partial ? "未来 6 小时资料不全" : "实况与未来 6 小时";
    c.text(summary + (v.weather.fromQWeather ? "  ·  和风天气 QWeather" : "  ·  Open-Meteo 模型估算"),
           213, 167, 412, 14, left, subtle);
    button(c, closeAdvice, "返回预报");
    const auto& risks = v.advice.risks;
    if (!v.weather.valid() || !v.problem.empty())
        c.text("天气实况待更新，暂时无法判断近期风险。", 52, 246, 854, 17, middle, subtle);
    else if (risks.empty() && usa && v.currentNotice()) {
        c.text("当地有生效中的官方预警", 52, 229, 854, 21, middle, 0xffffdf95, strong);
        c.text("预报模型和气象台的覆盖范围、时段与标准可能不同，请先阅读下方的官方预警。", 52, 272, 854, 15,
               middle, subtle);
    } else if (risks.empty()) {
        c.text(v.advice.complete ? "预报中暂未发现明显的短时风险" : "未来 6 小时的预报信息不完整", 52, 229, 854,
               21, middle, white, strong);
        c.text("风险提醒由天气数据估算，不能替代当地气象台的预警。", 52, 272, 854, 15, middle, subtle);
    } else {
        if (risks.size() > 3)
            button(c, moreRisks,
                   "更多风险   " + number(int(v.risk / 3 + 1)) + "/" + number(int((risks.size() + 2) / 3)));
        for (size_t i = v.risk; i < std::min(v.risk + 3, risks.size()); ++i) {
            const auto& r = risks[i];
            const float y = 212 + float(i - v.risk) * 43;
            warningMark(c, 61, y, 17, 0xffffdb82);
            c.text(r.time, 88, y, 130, 16, left, subtle);
            c.text(r.title, 228, y, 169, 17, left, white, strong);
            c.text(r.action, 402, y, 507, 16);
        }
    }
    c.text(china ? "近期官方通报" : "官方预警", 47, 373, 194, 18, left, white, strong);
    c.text(china ? "中国气象局  ·  近 24 小时"
           : usa ? "美国国家气象局  ·  NWS"
                 : "",
           212, 373, 372, 14, left, subtle);
    if (china || usa)
        button(c, recheck, v.checking ? "查询中" : "重新查询");
    const auto* current = v.currentNotice();
    if (current) {
        const auto n = v.official.items.size();
        c.text(number(int(v.bulletin + 1)) + " / " + number(int(n)), 710, 373, 94, 15, middle);
        chevron(c, 833, 373, -1, v.bulletin > 0 ? white : 0x67ffffff);
        chevron(c, 887, 373, 1, v.bulletin + 1 < n ? white : 0x67ffffff);
        c.text(current->title, 48, 414, 856, 18, left, white, strong);
        const auto label = china ? stamp(current->issued, true) + " 发布" +
                                       (current->cancelled ? "  ·  解除通报"
                                        : current->end     ? "  ·  截止 " + stamp(current->end, true)
                                                           : "  ·  未注明截止时间") +
                                       "    北京时间    " + current->source
                                 : stamp(current->start, false) + " — " + stamp(current->end, false) +
                                       "  UTC    " + current->source;
        c.text(label, 49, 443, 858, 14, left, subtle);
        c.fill({43, 461, 874, 158}, 13, 0xff1d3752);
        string footer = china ? "仅收录近 24 小时的部分通报，不表示当前生效。请以当地气象台最新发布为准。"
                              : "时间采用协调世界时。请按发布机构的最新指引行动。";
        c.text(footer, 48, 643, 860, 14, left, 0xffffe1a5);
        if (v.checked)
            c.text(stamp(v.checked, china).substr(6) + " 查询", 786, 643, 122, 14, right, subtle);
    } else {
        string headline = "该地点暂未接入官方预警";
        string hint = v.place.device() ? "设备定位不推测行政区。选择城市或区县后再查看当地通报。"
                                       : "当地预报仍可提供风险提醒，请同时关注所在地气象部门。";
        if (v.checking) {
            headline = "正在查询官方信息…";
            hint = china ? "正在本机匹配所选地区，通报可能有延迟。" : "正在核对当前生效的预警。";
        } else if (!v.officialIssue.empty()) {
            headline = "暂时无法核实官方预警";
            hint = v.officialIssue;
        } else if (v.official.valid) {
            headline = china ? "近期列表中未找到匹配的通报" : "查询时未发现有效的美国国家气象局预警";
            hint = china ? "列表收录有限，未查到不代表没有预警。请以当地气象台最新发布为准。"
                         : "数据随时可能变化，出发前可重新核实。";
        }
        c.text(headline, 50, 486, 858, 21, middle, white, strong);
        c.text(hint, 50, 532, 858, 15.5f, middle, subtle);
        if (china)
            c.text("中央气象台   www.nmc.cn/publish/alarm.html", 50, 581, 858, 15, middle, blue);
    }
}

void heading(Canvas& c, const View& v) {
    const auto& w = v.weather;
    const bool f = v.settings.fahrenheit;
    c.text(v.place.name, 32, 34, 303, 24, left, white, strong);
    if (v.place.device())
        pin(c, 143, 34, 16);
    button(c, reloadButton, "");
    refreshMark(c, 810, 42);
    button(c, changeButton, "切换城市");
    string status = v.updating ? "正在更新…" : !v.problem.empty() ? v.problem : "";
    if (w.valid() && !v.problem.empty())
        status = "更新失败   ·   上次实况 " + w.now.time.substr(5, 5) + " " + clockTime(w.now.time);
    if (status.empty() && w.valid())
        status = dateName(w.days.front()) + "     " + clockTime(w.now.time) + " 当地实况";
    c.text(status, 356, 41, 414, 14, right, v.problem.empty() ? subtle : 0xffffe2a7);
    adviceButtons(c, v);
    if (!w.valid())
        return;
    const auto& n = w.now;
    const auto& d = w.days.front();
    const string degrees = temperature(n.temp, f);
    c.text(degrees, 28, 87, 197, 68, left, white, thin);
    float nx = degrees.size() <= 3 ? 149 : degrees.size() == 4 ? 185 : degrees.size() == 5 ? 217 : 237;
    symbol(c, n.code, n.day, nx, 87, 44);
    c.text(caption(n.code, n.day), nx + 35, 75, 226, 21, left, white, strong);
    c.text("体感 " + temperature(w.feels, f) + "    高 " + temperature(d.high, f) + "    低 " +
               temperature(d.low, f),
           nx + 35, 105, 459 - nx, nx >= 217 ? 14 : 15, left, subtle);
}

void hours(Canvas& c, const View& v) {
    const auto& w = v.weather;
    const bool f = v.settings.fahrenheit;
    // Only infer a near-term change that is explicitly present in the next six hours.
    string note;
    for (size_t i = 1; i < w.hours.size() && i <= 6; ++i) {
        const auto& h = w.hours[i];
        if (h.rain >= 35) {
            note = clockTime(h.time) + "  降水概率 " + percent(h.rain);
            break;
        }
    }
    if (w.valid() && !v.advice.complete && note.empty())
        note = "部分预报数据暂缺";
    if (note.empty() && w.hours.size() > 6) {
        const auto& h = w.hours[6];
        note = clockTime(h.time) + "  " + caption(h.code, h.day) + "  " + temperature(h.temp, f);
    }
    if (!note.empty() && v.problem.empty()) {
        c.text("未来 6 小时    " + note, 267, 158, 430, 14, middle, subtle);
    }
    const auto& list = v.weather.hours;

    clockMark(c, 48, 158);
    c.text("24 小时预报", 63, 158, 190, 14.5f, left, subtle, strong);
    for (int i = 0; i < 2; ++i) {
        bool enabled = i ? (v.hourPage == 0 && list.size() > columns) : v.hourPage > 0;
        Box box = i ? nextButton : previousButton;
        chevron(c, box.x + box.w / 2, box.y + box.h / 2 + 2, i ? 1 : -1, enabled ? white : 0x5fffffff);
    }
    c.circle(795, 158, 3.1f, v.hourPage == 0 ? white : 0x55ffffff);
    c.circle(810, 158, 3.1f, v.hourPage == 1 ? white : 0x55ffffff);
    if (list.empty()) {
        c.text("暂无逐小时预报", 60, 226, 840, 15, middle, subtle);
        return;
    }
    for (int i = 0; i < columns; ++i) {
        const int k = v.hourPage * columns + i;
        if (k >= int(list.size()))
            break;
        const Hour& h = list[k];
        const float x = 68.f + i * (824.f / 11);
        if (k == 0)
            c.fill({x - 30, 178, 60, 99}, 14, 0x1dffffff);
        c.text(k == 0 ? "现在" : hourLabel(h.time), x - 34, 191, 68, 13.5f, middle, subtle);
        symbol(c, h.code, h.day, x, 218, 26);
        c.text(temperature(h.temp, v.settings.fahrenheit), x - 34, 247, 68, 18, middle, white, strong);
        if (h.rain >= 20)
            c.text(percent(h.rain), x - 32, 267, 64, 11.8f, middle, 0xffa9eaff, strong);
    }
}
void days(Canvas& c, const View& v) {
    const auto& w = v.weather;
    Range range(w);

    calendarMark(c, 48, 323);
    c.text(number(int(w.days.size())) + " 日天气预报", 63, 323, 200, 14.5f, left, subtle, strong);
    c.text("降水", 180, 323, 52, 12.3f, middle, light);
    c.text("最低", 254, 323, 36, 12.3f, right, light);
    c.text("最高", 429, 323, 33, 12.3f, right, light);
    for (size_t i = 0; i < w.days.size() && i < 10; ++i) {
        const auto& d = w.days[i];
        const float y = 355 + i * 31.2f;
        const bool active = v.dayIndex == int(i);
        if (active)
            c.fill({30, y - 15, 462, 30}, 10, soft);
        else if (i > 0)
            c.line(40, y - 15.7f, 481, y - 15.7f, 0x23ffffff, .7f);
        c.text(i == 0 ? "今天" : weekday(d.weekday), 42, y, 62, 15, left, white, i == 0 ? strong : normal);
        symbol(c, d.code, true, 133, y, 22);
        c.text(percent(d.rain), 179, y, 54, 13.5f, middle, d.rain >= 30 ? 0xffb4eeff : light);
        c.text(temperature(d.low, v.settings.fahrenheit), 244, y, 46, 15, right, subtle);
        tempRange(c, d, range, 303, y, 104, 5, i == 0 ? w.now.temp : missing);
        c.text(temperature(d.high, v.settings.fahrenheit), 416, y, 46, 15, right, white, strong);
        if (active)
            chevron(c, 478, y, 1, subtle);
    }
}

void airPanel(Canvas& c, const View& v) {
    const auto& a = v.air;

    c.text("空气质量", 534, 323, 86, 14.5f, left, subtle, strong);
    c.text("欧洲 AQI", 605, 324, 130, 12.5f, left, light);
    if (!a.valid()) {
        c.text(v.airUpdating ? "正在更新空气质量…" : "空气质量暂不可用", 534, 367, 374, 16);
        return;
    }
    const unsigned colors[] = {0xff7ddcb6, 0xffbfdf89, 0xffffd484, 0xffffa26b, 0xfffa817d, 0xffd29bed};
    c.text(number(a.aqi), 533, 359, 74, 33);
    float tx = a.aqi < 100 ? 584 : 603;
    c.text(airGrade(a.aqi), tx, 364, 84, 16, left, white, strong);
    constexpr float x = 535, w = 174, y = 391;
    for (int i = 0; i < 6; ++i)
        c.fill({x + i * (w / 6), y - 2.5f, w / 6 - 1.7f, 5}, 2.5f, colors[i]);
    if (a.aqi != missing) {
        float ix = x + (w - 2) * std::clamp(float(a.aqi) / 120.f, 0.f, 1.f);
        c.circle(ix, y, 5.1f, 0xff2b465d);
        c.circle(ix, y, 3.4f, white);
    }
    c.line(733, 319, 733, 391, 0x34ffffff, .8f);
    const auto row = [&](int cy, const string& label, double n) {
        c.text(label, 753, float(cy), 59, 13, left, subtle);
        c.text(decimal(n), 809, float(cy), 57, 15, right, white, strong);
        c.text("μg/m³", 875, float(cy), 53, 12, left, subtle);
    };
    row(347, "PM2.5", a.fine);
    row(379, "PM10", a.coarse);
    c.text(v.airIssue.empty() ? clockTime(a.time) + " 当地时间" : "上次读数 " + clockTime(a.time), 753, 321,
           168, 12, left, light);
}

void windPanel(Canvas& c, const View& v) {
    const auto& w = v.weather;

    c.text("风速", 534, 445, 70, 14.5f, left, subtle, strong);
    c.text(number(w.wind), 532, 484, 100, 33);
    c.text("km/h", 534, 516, 81, 13.5f, left, subtle);
    const float x = 659, y = 492;
    for (int i = 0; i < 48; ++i) {
        float dx = std::cos(i * pi / 24), dy = std::sin(i * pi / 24);
        const bool major = i % 12 == 0;
        float inner = major ? 31 : 35;
        c.line(x + inner * dx, y + inner * dy, x + 39 * dx, y + 39 * dy, major ? white : 0x69ffffff,
               major ? 1.5f : 1.f);
    }
    c.text("N", x - 10, y - 48, 20, 10, middle, subtle, strong);
    if (w.direction != missing) {
        const float a = (w.direction - 90) * pi / 180, dx = std::cos(a), dy = std::sin(a);
        const auto arrow = [&](float f, float side) {
            return PointF(x + dx * f - dy * side, y + dy * f + dx * side);
        };
        c.poly({arrow(32, 0), arrow(16, -6), arrow(19, 0), arrow(16, 6)}, 0xffabeaff);
        c.text(windDirection(w.direction), x - 20, y, 40, 13, middle, white, strong);
    } else
        c.text("—", x - 20, y, 40, 14, middle);
}

int minutes(const string& s) {
    if (s.size() < 16)
        return -1;
    return 60 * std::atoi(s.substr(11, 2).c_str()) + std::atoi(s.substr(14, 2).c_str());
}
void daylight(Canvas& c, const View& v) {

    const auto& w = v.weather;
    const auto& d = w.days.front();
    const bool beforeSunrise = !d.sunrise.empty() && w.now.time < d.sunrise;
    const bool afterSunset = !d.sunset.empty() && w.now.time >= d.sunset;
    const bool showRise = beforeSunrise || afterSunset;
    const string event = afterSunset ? (w.days.size() > 1 ? w.days[1].sunrise : "")
                         : showRise  ? d.sunrise
                                     : d.sunset;
    const string next = afterSunset ? "明日日出" : beforeSunrise ? "日出" : "日落";
    c.text(next, 750, 445, 134, 14.5f, left, subtle, strong);
    c.text(clockTime(event), 749, 478, 129, 28);
    horizon(c, 900, 461, 30, showRise);
    const int a = minutes(d.sunrise), b = minutes(d.sunset), now = minutes(w.now.time);
    if (a >= 0 && b > a) {
        const float x = 750, y = 519, width = 169;
        const auto point = [&](float t) {
            return PointF(x + t * width, y - 22 * std::sin((t - .105f) / .79f * pi));
        };
        for (int i = 0; i < 50; i++) {
            const auto s = point(i / 50.f), e = point((i + 1) / 50.f);
            c.line(s.X, s.Y, e.X, e.Y, s.Y <= y ? 0xffffd98e : 0x85ffffff, 1.65f);
        }
        c.line(x, y, x + width, y, 0x74ffffff, 1);
        if (now >= a && now <= b) {
            const auto p = point(.105f + .79f * (now - a) / (b - a));
            c.circle(p.X, p.Y, 6, 0x5fffc461);
            c.circle(p.X, p.Y, 3.7f, 0xffffedc2);
        }
    }
    c.text((showRise ? "今日日落  " : "今日日出  ") + clockTime(showRise ? d.sunset : d.sunrise), 750, 539, 178,
           12.5f, left, subtle);
}

void metrics(Canvas& c, const View& v) {

    const auto& w = v.weather;
    const string visibility = w.visibility == missing ? "—"
                              : w.visibility < 1000   ? number(w.visibility) + " m"
                                                      : number(int(std::lround(w.visibility / 1000.))) + " km";
    const auto item = [&](int i, const string& title, const string& value) {
        const float x = 515 + (i + .5f) * 105.75f;
        if (i)
            c.line(x - 53, 592, x - 53, 644, 0x31ffffff, .9f);
        c.text(title, x - 50, 599, 100, 13, middle, subtle);
        c.text(value, x - 51, 633, 102, i == 3 ? 16.5f : 19, middle);
    };
    item(0, "相对湿度", percent(w.humidity));
    item(1, "紫外线最高", number(w.days.front().uv));
    item(2, "能见度", visibility);
    item(3, "地面气压", unit(w.pressure, " hPa"));
}

void dayDetail(Canvas& c, const View& v) {

    const auto& d = v.weather.days[v.dayIndex];
    const bool f = v.settings.fahrenheit;
    c.text(dateName(d), 535, 329, 248, 16, left, white, strong);
    button(c, returnButton, "返回实况");
    symbol(c, d.code, true, 550, 380, 32);
    c.text(caption(d.code, true), 579, 378, 146, 19, left, white, strong);
    c.text("高 " + temperature(d.high, f) + "    低 " + temperature(d.low, f), 700, 380, 215, 15, right);
    double low = 1000, high = -1000;
    size_t readings = 0;
    for (const auto& h : d.trend) {
        if (h.temp == missing)
            continue;
        ++readings;
        low = std::min(low, h.temp);
        high = std::max(high, h.temp);
    }
    if (readings >= 2) {
        const auto& t = d.trend;
        if (high == low) {
            high += 1;
            low -= 1;
        }
        const auto x = [&](int i) {
            const auto span = t.back().epoch - t.front().epoch;
            return 543 + 365.f * (span > 0 ? float(t[i].epoch - t.front().epoch) / span
                                           : float(i) / (t.size() - 1));
        };
        const auto p = [&](int i) {
            return PointF(x(i), 491 - float(61. * (t[i].temp - low) / (high - low)));
        };
        for (int i = 0; i < 3; i++)
            c.line(543, 430 + i * 30.5f, 908, 430 + i * 30.5f, 0x2affffff, .8f);
        for (int i = 1; i < int(t.size()); ++i) {
            if (t[i].temp == missing || t[i - 1].temp == missing)
                continue;
            const auto a = p(i - 1), b = p(i);
            const unsigned color = (a.Y + b.Y) / 2 > 470   ? 0xffabefff
                                   : (a.Y + b.Y) / 2 > 445 ? 0xffd4efd5
                                                           : 0xffffdf91;
            c.line(a.X, a.Y, b.X, b.Y, color, 2.9f);
        }
        float previous = 0;
        for (int k = 0; k < 5; ++k) {
            const int i = int((t.size() - 1) * k + 2) / 4;
            if (x(i) - previous < 48)
                continue;
            previous = x(i);
            if (t[i].temp != missing) {
                const auto pt = p(i);
                c.circle(pt.X, pt.Y, 4.2f, 0xff3e5e7c);
                c.circle(pt.X, pt.Y, 2.8f, white);
                c.text(temperature(t[i].temp, f), pt.X - 24, pt.Y - 14, 48, 12.4f, middle);
            }
            c.text(hourLabel(t[i].time), x(i) - 22, 510, 44, 12, middle, subtle);
        }
    } else
        c.text("暂无当日气温曲线", 535, 455, 382, 15, middle, subtle);
    c.line(534, 530, 916, 530, 0x42ffffff, .8f);
    const auto info = [&](int col, int row, const string& label, const string& val) {
        const float x = 535 + col * 199.f, y = 558 + row * 38.f;
        c.text(label, x, y, 84, 13.5f, left, subtle);
        c.text(val, x + 78, y, 104, 15, right);
    };
    info(0, 0, "降水概率", percent(d.rain));
    info(1, 0, "降水量", decimal(d.precipitation, " mm"));
    info(0, 1, "最大风速", unit(d.maxWind, " km/h"));
    info(1, 1, "紫外线最高", number(d.uv));
    info(0, 2, "日出", clockTime(d.sunrise));
    info(1, 2, "日落", clockTime(d.sunset));
}

void picker(Canvas& c, const View& v) {
    c.text("选择城市", 245, 70, 315, 22, left, white, strong);
    c.line(704, 64, 716, 76, white, 1.8f);
    c.line(704, 76, 716, 64, white, 1.8f);
    c.fill(searchBox, 11, 0xfff4f8fc);
    button(c, onlineButton, v.searching ? "正在查找" : "联网搜索");
    pin(c, 265, 179, 17);
    c.text(v.positioning ? "正在获取位置…" : "使用当前位置", 282, 179, 227, 15, left, white, strong);
    c.text("仅限本次使用", 526, 179, 179, 13, right, subtle);
    c.line(246, 204, 714, 204, 0x35ffffff);
}
void results(Canvas& c, const View& v) {
    string guide = v.searchMessage;
    if (guide.empty())
        guide = v.composing         ? "正在输入，确认候选词后显示结果"
                : v.searchDue       ? "即将联网搜索…"
                : v.query.empty()   ? "常用城市 · 无国内精确匹配时会自动联网搜索"
                : v.choices.empty() ? "本地没有匹配的城市"
                                    : "本地匹配";
    c.text(guide, 249, 225, 469, 13, left, v.searchMessage.empty() ? subtle : 0xffffe2bb);
    for (int i = 0; i < int(v.choices.size()) && i < 10; ++i) {
        const auto& p = v.choices[i];
        const float y = listRows.y + i * 41 + 20.5f;
        if (v.selected == i)
            c.fill({listRows.x, y - 19, listRows.w, 38}, 10, 0x2e9ad8ff);
        if (p.school.empty()) {
            c.text(p.name, 258, y, 184, 15.6f);
            c.text(p.area, 451, y, 235, 13, right, subtle);
        } else {
            c.text(p.school, 258, y - 8, 427, 14.5f);
            c.text(p.name + " · " + p.area, 258, y + 9, 427, 12.5f, left, subtle);
        }
        if (v.place.id == p.id) {
            c.line(694, y, 698, y + 4, blue, 1.8f);
            c.line(698, y + 4, 706, y - 5, blue, 1.8f);
        }
    }
    if (v.choices.empty() && !v.searching && !v.positioning && !v.composing && !v.searchDue) {
        c.text(v.searchMessage.empty() ? "按 Enter 联网搜索" : "换个拼写，或按 Enter 重试", 250, 365, 460, 17,
               middle);
        c.text("可以输入城市、州或区县的中英文名", 250, 401, 460, 14, middle, subtle);
    }
}
void body(Canvas& c, const View& v, bool full) {
    if (full)
        heading(c, v);
    if (v.guide == Guide::clothing)
        clothingPage(c, v);
    else if (v.guide == Guide::warnings)
        warningsPage(c, v);
    else if (v.weather.valid()) {
        if (full)
            hours(c, v);
        days(c, v);
        if (v.dayIndex >= 0 && v.dayIndex < int(v.weather.days.size()))
            dayDetail(c, v);
        else {
            airPanel(c, v);
            windPanel(c, v);
            daylight(c, v);
            metrics(c, v);
        }
    } else {

        symbol(c, v.problem.empty() ? 1 : 3, true, 480, 345, 62);
        c.text(v.problem.empty() ? "正在获取天气预报" : "暂时无法更新天气", 90, 418, 780, 23, middle, white,
               strong);
        if (!v.problem.empty()) {
            c.text(v.problem, 90, 462, 780, 15, middle, subtle);
            c.text("按 F5 重试，或在右上角切换城市", 90, 491, 780, 14, middle, subtle);
        }
    }
    c.text(v.weather.fromQWeather ? "和风天气 QWeather  ·  CAMS  ·  Open-Meteo  ·  GeoNames  ·  Wikidata"
                                  : "Open-Meteo  ·  CAMS  ·  GeoNames  ·  Wikidata",
           28, 686, 505, 12.4f, left, subtle);
    c.text(v.guide != Guide::none ? "Esc  返回预报    Ctrl + W  穿衣    Ctrl + J  预警"
           : v.dayIndex >= 0      ? "Esc  返回实况"
                                  : "选择日期查看详情     Ctrl + F  城市     F5  刷新",
           477, 686, 452, 12.4f, right, subtle);
}
} // namespace

int hitTest(const View& v, float x, float y) {
    if (v.picker) {
        if (closePicker.contains(x, y) || !Box{222, 32, 516, 642}.contains(x, y))
            return CloseSearch;
        if (onlineButton.contains(x, y))
            return SearchWorld;
        if (hereButton.contains(x, y))
            return UseDevice;
        if (listRows.contains(x, y)) {
            int i = int((y - listRows.y) / 41);
            if (i >= 0 && i < int(v.choices.size()))
                return RowBase + i;
        }
        return None;
    }
    if (cityButton.contains(x, y))
        return ChooseCity;
    if (reloadButton.contains(x, y))
        return Refresh;
    if (changeButton.contains(x, y))
        return FindCities;
    if (wearButton.contains(x, y))
        return Clothing;
    if (warningButton.contains(x, y))
        return Warnings;
    if (v.guide != Guide::none) {
        if (closeAdvice.contains(x, y))
            return BackToForecast;
        if (v.guide == Guide::warnings) {
            if (recheck.contains(x, y) && !v.checking && (useNWS(v.place) || !mainlandCode(v.place).empty()))
                return CheckWarnings;
            if (v.advice.risks.size() > 3 && moreRisks.contains(x, y))
                return CycleRisk;
            if (v.currentNotice()) {
                if (v.bulletin > 0 && noticeLeft.contains(x, y))
                    return PrevNotice;
                if (v.bulletin + 1 < v.official.items.size() && noticeRight.contains(x, y))
                    return NextNotice;
            }
        }
        return None;
    }
    if (v.dayIndex >= 0 && returnButton.contains(x, y))
        return BackToNow;
    if (previousButton.contains(x, y) && v.hourPage)
        return Previous;
    if (nextButton.contains(x, y) && !v.hourPage && v.weather.hours.size() > columns)
        return Next;
    if (daysPanel.contains(x, y) && y >= 339.4f) {
        int i = int((y - 339.4f) / 31.2f);
        if (i >= 0 && i < int(v.weather.days.size()))
            return DayBase + i;
    }
    return None;
}

namespace {
struct FocusBox {
    Box box;
    float radius;
};
FocusBox highlight(int hover) {
    switch (hover) {
    case Clothing:
        return {wearButton, 15};
    case Warnings:
        return {warningButton, 15};
    case BackToForecast:
        return {closeAdvice, 18};
    case CheckWarnings:
        return {recheck, 18};
    case CycleRisk:
        return {moreRisks, 18};
    case PrevNotice:
        return {noticeLeft, 18};
    case NextNotice:
        return {noticeRight, 18};
    case ChooseCity:
        return {cityButton, 13};
    case Refresh:
        return {reloadButton, 20};
    case FindCities:
        return {changeButton, 20};
    case Previous:
        return {previousButton, 18};
    case Next:
        return {nextButton, 18};
    case CloseSearch:
        return {{692, 52, 36, 36}, 18};
    case SearchWorld:
        return {onlineButton, 21};
    case UseDevice:
        return {hereButton, 11};
    case BackToNow:
        return {returnButton, 18};
    }
    if (hover >= DayBase && hover < DayBase + 10)
        return {{30, 340 + (hover - DayBase) * 31.2f, 462, 30}, 10};
    if (hover >= RowBase && hover < RowBase + 10)
        return {{listRows.x, listRows.y + (hover - RowBase) * 41.f + 1.5f, listRows.w, 38}, 10};
    return {{0, 0, 0, 0}, 0};
}
// These panels do not overlap. The sky and the translucent fill of each
// panel are constant along a scanline. The stroke and content stay in GDI+.
constexpr Box airCard{515, 300, 423, 110};
constexpr Box pickerCard{222, 32, 516, 642};
constexpr unsigned pickerColor = 0xff253e59;

template <class Paint> void panels(const View& v, PagePart part, Paint paint) {
    if (v.picker) {
        paint(pickerCard);
    } else if (v.guide == Guide::clothing) {
        paint(wearTop);
        paint(wearBottom);
    } else if (v.guide == Guide::warnings) {
        paint(riskTop);
        paint(riskBottom);
    } else if (!v.weather.valid()) {
        paint(Box{22, 137, 916, 531});
    } else if (part == PagePart::air) {
        paint(airCard);
    } else {
        if (part != PagePart::days)
            paint(allHours);
        if (part == PagePart::hours)
            return;
        paint(daysPanel);
        if (v.dayIndex >= 0 && v.dayIndex < int(v.weather.days.size())) {
            paint(largeCard);
        } else {
            paint(airCard);
            paint(Box{515, 422, 205, 134});
            paint(Box{732, 422, 206, 134});
            paint(Box{515, 568, 423, 100});
        }
    }
}

void renderBase(Surface& s, int width, int height, const View& v, PagePart part = PagePart::all) {
    // A partial update is valid only on the matching page. Resize and
    // transitions between pages always request a complete new frame.
    if (part != PagePart::all &&
        (v.guide != Guide::none || v.picker != (part == PagePart::results) ||
         (!v.picker && !v.weather.valid()) || (part == PagePart::air && v.dayIndex >= 0)))
        part = PagePart::all;
    const auto palette = skyFor(v);
    const PageScale p(width, height);
    const auto rect = [&](Box b) {
        return Box{p.x + b.x * p.scale, p.y + b.y * p.scale, b.w * p.scale, b.h * p.scale};
    };
    auto* pixels = static_cast<uint32_t*>(s.bits);
    const auto sky = [&](int y) { return skyRow(palette, (y + 2.5f) / (height + 4)); };
    if (part == PagePart::results) {
        // Erase the previous list without touching the native edit control.
        const Box box = rect({234, 209, 496, 451});
        for (int y = std::max(0, int(box.y)); y < std::min(height, int(box.y + box.h)); ++y) {
            auto* row = pixels + size_t(y) * width;
            std::fill(row + std::clamp(int(box.x), 0, width), row + std::clamp(int(box.x + box.w), 0, width),
                      pickerColor);
        }
    } else {
        Box clear{0, 0, float(width), float(height)};
        if (part == PagePart::hours)
            clear = rect({0, 131, pageW, 161});
        else if (part == PagePart::days)
            clear = rect({0, 294, pageW, pageH - 294});
        else if (part == PagePart::air)
            clear = rect({509, 294, 435, 122});
        for (int y = std::max(0, int(clear.y)); y < std::min(height, int(std::ceil(clear.y + clear.h))); ++y) {
            auto* row = pixels + size_t(y) * width;
            std::fill(row + std::clamp(int(clear.x), 0, width),
                      row + std::clamp(int(std::ceil(clear.x + clear.w)), 0, width), sky(y));
        }
        const float opacity = float(palette.glass >> 24) / 255;
        panels(v, part, [&](Box b) {
            roundedLayer(
                pixels, width, height, rect(b), (v.picker ? 23 : 19) * p.scale, [&](int y, const uint32_t*) {
                    return v.picker ? pickerColor : blendPixels(sky(y), palette.glass | 0xff000000u, opacity);
                });
        });
    }

    Bitmap b(width, height, width * 4, PixelFormat32bppPARGB, static_cast<BYTE*>(s.bits));
    Graphics g(&b);
    Canvas c(g);
    c.iconScale = p.scale;
    g.TranslateTransform(p.x, p.y);
    g.ScaleTransform(p.scale, p.scale);
    if (part == PagePart::results) {
        results(c, v);
        return;
    }
    panels(v, part, [&](Box box) { c.stroke(box, v.picker ? 23 : 19, v.picker ? 0x4cffffff : 0x25ffffff); });
    if (v.picker) {
        picker(c, v);
        results(c, v);
    } else if (part == PagePart::air) {
        airPanel(c, v);
    } else if (part == PagePart::hours) {
        hours(c, v);
    } else {
        body(c, v, part == PagePart::all);
    }
}
} // namespace

struct PageCache::Image : Surface {
    int w, h;
    Image(int x, int y) : Surface(x, y), w(x), h(y) {}
};
PageCache::PageCache() = default;
PageCache::~PageCache() = default;
void PageCache::reset() {
    image.reset();
    dirty = PagePart::all;
}
void PageCache::hover(HWND window, int& current, int next) {
    if (current == next)
        return;
    RECT bounds{};
    GetClientRect(window, &bounds);
    PageScale p(bounds.right, bounds.bottom);
    for (int item : {current, next}) {
        const Box b = highlight(item).box;
        if (b.w <= 0)
            continue;
        RECT patch{LONG(p.x + p.scale * b.x) - 2, LONG(p.y + p.scale * b.y) - 2,
                   LONG(p.x + p.scale * (b.x + b.w)) + 3, LONG(p.y + p.scale * (b.y + b.h)) + 3};
        InvalidateRect(window, &patch, FALSE);
    }
    current = next;
}
void PageCache::draw(HDC target, int width, int height, const View& v, bool sizing) {
    if (width <= 0 || height <= 0)
        return;
    if (sizing && image) {
        // A live resize reuses the last frame. Render at the exact DPI on release.
        SetStretchBltMode(target, COLORONCOLOR);
        StretchBlt(target, 0, 0, width, height, image->dc, 0, 0, image->w, image->h, SRCCOPY);
        return;
    }
    if (!image || image->w != width || image->h != height) {
        reset();
        image = std::make_unique<Image>(width, height);
        if (!image->old || !image->bits) {
            reset();
            return;
        }
    }
    if (dirty != PagePart::clean) {
        renderBase(*image, width, height, v, dirty);
        dirty = PagePart::clean;
    }
    RECT patch{};
    if (GetClipBox(target, &patch) == NULLREGION)
        return;
    BitBlt(target, patch.left, patch.top, patch.right - patch.left, patch.bottom - patch.top, image->dc,
           patch.left, patch.top, SRCCOPY);
    if (v.hover == None)
        return;
    const auto hit = highlight(v.hover);
    if (hit.box.w <= 0)
        return;
    Graphics g(target);
    Canvas c(g);
    PageScale p(width, height);
    g.TranslateTransform(p.x, p.y);
    g.ScaleTransform(p.scale, p.scale);
    c.fill(hit.box, hit.radius, 0x1dffffff);
    if (v.hover >= DayBase && v.hover < DayBase + 10 && v.hover - DayBase != v.dayIndex)
        chevron(c, 478, hit.box.y + 15, 1, subtle);
}
} // namespace rayn
