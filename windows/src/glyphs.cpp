#include "glyphs.h"

#include "com_ptr.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <string_view>
#include <vector>

namespace memtree {
namespace {

struct Point {
    float x;
    float y;
};

template <typename Canvas>
void paint_glyph(Canvas& canvas, std::wstring_view id) {
    auto poly = [&](std::initializer_list<Point> points) {
        canvas.fill_polygon(points.begin(), static_cast<int>(points.size()));
    };
    auto line = [&](std::initializer_list<Point> points) {
        canvas.stroke_polyline(points.begin(), static_cast<int>(points.size()));
    };
    if (id == L"cpu") {
        canvas.stroke_round_rect(30.f, 30.f, 40.f, 40.f, 3.f);
        canvas.stroke_round_rect(42.f, 42.f, 16.f, 16.f, 2.f);
        for (int index = 0; index < 3; ++index) {
            const float offset = 36.f + static_cast<float>(index) * 10.f;
            canvas.fill_rect(offset, 18.f, 5.f, 12.f);
            canvas.fill_rect(offset, 70.f, 5.f, 12.f);
            canvas.fill_rect(18.f, offset, 12.f, 5.f);
            canvas.fill_rect(70.f, offset, 12.f, 5.f);
        }
        return;
    }
    if (id == L"speedometer") {
        std::vector<Point> arc;
        for (int step = 0; step <= 16; ++step) {
            const float degrees = 200.f + 140.f * static_cast<float>(step) / 16.f;
            const float radians = degrees * 3.14159265f / 180.f;
            arc.push_back({50.f + std::cos(radians) * 32.f, 58.f + std::sin(radians) * 32.f});
        }
        canvas.stroke_polyline(arc.data(), static_cast<int>(arc.size()));
        line({{50.f, 58.f}, {70.f, 36.f}});
        canvas.fill_ellipse(44.f, 52.f, 12.f, 12.f);
        return;
    }
    if (id == L"chart") {
        canvas.fill_round_rect(16.f, 52.f, 16.f, 32.f, 3.f);
        canvas.fill_round_rect(42.f, 24.f, 16.f, 60.f, 3.f);
        canvas.fill_round_rect(68.f, 38.f, 16.f, 46.f, 3.f);
        return;
    }
    if (id == L"waveform") {
        line({{6.f, 52.f}, {24.f, 52.f}, {34.f, 22.f}, {46.f, 80.f}, {58.f, 36.f}, {70.f, 52.f}, {94.f, 52.f}});
        return;
    }
    if (id == L"bolt") {
        poly({{54.f, 6.f}, {24.f, 54.f}, {44.f, 54.f}, {36.f, 94.f}, {78.f, 40.f}, {56.f, 40.f}});
        return;
    }
    if (id == L"leaf") {
        poly({{50.f, 8.f}, {82.f, 36.f}, {74.f, 72.f}, {50.f, 92.f}, {26.f, 72.f}, {18.f, 36.f}});
        return;
    }
    if (id == L"flame") {
        poly({{50.f, 4.f}, {74.f, 36.f}, {64.f, 42.f}, {80.f, 70.f}, {62.f, 66.f}, {68.f, 94.f}, {50.f, 78.f}, {32.f, 94.f}, {38.f, 66.f}, {20.f, 70.f}, {36.f, 42.f}, {26.f, 36.f}});
        return;
    }
    if (id == L"drop") {
        poly({{50.f, 6.f}, {80.f, 52.f}, {74.f, 78.f}, {50.f, 94.f}, {26.f, 78.f}, {20.f, 52.f}});
        return;
    }
    if (id == L"heart") {
        poly({{50.f, 86.f}, {14.f, 48.f}, {14.f, 34.f}, {26.f, 18.f}, {40.f, 18.f}, {50.f, 30.f}, {60.f, 18.f}, {74.f, 18.f}, {86.f, 34.f}, {86.f, 48.f}});
        return;
    }
    if (id == L"star") {
        Point points[10];
        for (int index = 0; index < 10; ++index) {
            const float radius = (index % 2 == 0) ? 44.f : 18.f;
            const float radians = (-90.f + static_cast<float>(index) * 36.f) * 3.14159265f / 180.f;
            points[index] = {50.f + std::cos(radians) * radius, 52.f + std::sin(radians) * radius};
        }
        canvas.fill_polygon(points, 10);
        return;
    }
    if (id == L"grid") {
        const Point centers[] = {{50.f, 18.f}, {28.f, 32.f}, {72.f, 32.f}, {18.f, 54.f}, {50.f, 50.f}, {82.f, 54.f}, {32.f, 74.f}, {68.f, 74.f}};
        for (const Point& center : centers) {
            canvas.fill_ellipse(center.x - 8.f, center.y - 8.f, 16.f, 16.f);
        }
        return;
    }
    if (id == L"gauge") {
        canvas.stroke_ellipse(16.f, 16.f, 68.f, 68.f);
        for (int step = 0; step < 8; ++step) {
            const float radians = (-90.f + static_cast<float>(step) * 45.f) * 3.14159265f / 180.f;
            const float cosine = std::cos(radians);
            const float sine = std::sin(radians);
            line({{50.f + cosine * 22.f, 50.f + sine * 22.f}, {50.f + cosine * 32.f, 50.f + sine * 32.f}});
        }
        line({{50.f, 50.f}, {70.f, 30.f}});
        canvas.fill_ellipse(45.f, 45.f, 10.f, 10.f);
        return;
    }
    if (id == L"chart.pie.fill") {
        Point wedge[14];
        wedge[0] = {50.f, 50.f};
        for (int step = 0; step <= 12; ++step) {
            const float radians = (-90.f + 270.f * static_cast<float>(step) / 12.f) * 3.14159265f / 180.f;
            wedge[step + 1] = {50.f + std::cos(radians) * 34.f, 50.f + std::sin(radians) * 34.f};
        }
        canvas.fill_polygon(wedge, 14);
        return;
    }
    if (id == L"chart.xyaxis.line") {
        line({{18.f, 18.f}, {18.f, 82.f}, {86.f, 82.f}});
        line({{18.f, 68.f}, {34.f, 58.f}, {50.f, 62.f}, {66.f, 36.f}, {84.f, 28.f}});
        return;
    }
    if (id == L"square.stack.3d.up.fill") {
        canvas.fill_round_rect(14.f, 46.f, 40.f, 36.f, 4.f);
        canvas.fill_round_rect(30.f, 32.f, 40.f, 36.f, 4.f);
        canvas.fill_round_rect(46.f, 18.f, 40.f, 36.f, 4.f);
        return;
    }
    if (id == L"thermometer.medium") {
        canvas.stroke_round_rect(42.f, 12.f, 16.f, 50.f, 8.f);
        canvas.fill_round_rect(46.f, 40.f, 8.f, 20.f, 3.f);
        canvas.fill_ellipse(34.f, 54.f, 32.f, 32.f);
        return;
    }
    if (id == L"fan.fill") {
        auto blade = [&](float degrees) {
            const float radians = degrees * 3.14159265f / 180.f;
            const float side = radians + 1.5707963f;
            const Point points[4] = {
                {50.f + std::cos(radians) * 36.f, 50.f + std::sin(radians) * 36.f},
                {50.f + std::cos(side) * 11.f + std::cos(radians) * 10.f, 50.f + std::sin(side) * 11.f + std::sin(radians) * 10.f},
                {50.f, 50.f},
                {50.f - std::cos(side) * 11.f + std::cos(radians) * 10.f, 50.f - std::sin(side) * 11.f + std::sin(radians) * 10.f},
            };
            canvas.fill_polygon(points, 4);
        };
        blade(-90.f);
        blade(30.f);
        blade(150.f);
        canvas.fill_ellipse(43.f, 43.f, 14.f, 14.f);
        return;
    }
    if (id == L"battery.100percent") {
        canvas.stroke_round_rect(12.f, 32.f, 66.f, 36.f, 6.f);
        canvas.fill_round_rect(78.f, 42.f, 8.f, 16.f, 2.f);
        canvas.fill_round_rect(18.f, 38.f, 54.f, 24.f, 3.f);
        return;
    }
    if (id == L"hourglass") {
        poly({{28.f, 16.f}, {72.f, 16.f}, {50.f, 50.f}});
        poly({{50.f, 50.f}, {72.f, 84.f}, {28.f, 84.f}});
        return;
    }
    if (id == L"timer") {
        canvas.fill_round_rect(44.f, 10.f, 12.f, 12.f, 2.f);
        canvas.stroke_ellipse(22.f, 22.f, 56.f, 56.f);
        line({{50.f, 50.f}, {50.f, 32.f}});
        canvas.fill_ellipse(46.f, 46.f, 8.f, 8.f);
        return;
    }
    if (id == L"display") {
        canvas.stroke_round_rect(12.f, 14.f, 76.f, 48.f, 4.f);
        canvas.fill_rect(44.f, 62.f, 12.f, 10.f);
        canvas.fill_round_rect(28.f, 72.f, 44.f, 8.f, 2.f);
        return;
    }
    if (id == L"desktopcomputer") {
        canvas.stroke_round_rect(18.f, 8.f, 64.f, 46.f, 4.f);
        canvas.fill_rect(18.f, 46.f, 64.f, 10.f);
        canvas.fill_rect(46.f, 56.f, 8.f, 12.f);
        canvas.fill_round_rect(30.f, 68.f, 40.f, 8.f, 2.f);
        return;
    }
    if (id == L"internaldrive") {
        canvas.stroke_round_rect(16.f, 28.f, 68.f, 44.f, 6.f);
        canvas.fill_ellipse(36.f, 36.f, 28.f, 28.f);
        return;
    }
    canvas.stroke_round_rect(32.f, 26.f, 36.f, 48.f, 5.f);
    canvas.stroke_round_rect(42.f, 40.f, 16.f, 20.f, 2.f);
    for (int index = 0; index < 3; ++index) {
        const float offset = 34.f + static_cast<float>(index) * 14.f;
        canvas.fill_rect(18.f, offset, 14.f, 5.f);
        canvas.fill_rect(68.f, offset, 14.f, 5.f);
    }
}

struct D2DCanvas {
    ID2D1RenderTarget* target = nullptr;
    ID2D1SolidColorBrush* brush = nullptr;
    D2D1_RECT_F bounds{};
    float stroke = 1.6f;

    float x(float value) const { return bounds.left + bounds_width() * value / 100.f; }
    float y(float value) const { return bounds.top + bounds_height() * value / 100.f; }
    float w(float value) const { return bounds_width() * value / 100.f; }
    float h(float value) const { return bounds_height() * value / 100.f; }
    float bounds_width() const { return std::max(1.f, bounds.right - bounds.left); }
    float bounds_height() const { return std::max(1.f, bounds.bottom - bounds.top); }

    void fill_rect(float left, float top, float width, float height) { fill_round_rect(left, top, width, height, 0.f); }

    void fill_round_rect(float left, float top, float width, float height, float radius) {
        const D2D1_RECT_F rect = D2D1::RectF(x(left), y(top), x(left + width), y(top + height));
        const float r = std::min(w(radius), h(radius));
        target->FillRoundedRectangle(D2D1::RoundedRect(rect, r, r), brush);
    }

    void stroke_round_rect(float left, float top, float width, float height, float radius) {
        const D2D1_RECT_F rect = D2D1::RectF(x(left), y(top), x(left + width), y(top + height));
        const float r = std::min(w(radius), h(radius));
        target->DrawRoundedRectangle(D2D1::RoundedRect(rect, r, r), brush, stroke);
    }

    void fill_ellipse(float left, float top, float width, float height) {
        const D2D1_ELLIPSE ellipse{
            D2D1::Point2F(x(left) + w(width) / 2.f, y(top) + h(height) / 2.f), w(width) / 2.f, h(height) / 2.f};
        target->FillEllipse(ellipse, brush);
    }

    void stroke_ellipse(float left, float top, float width, float height) {
        const D2D1_ELLIPSE ellipse{
            D2D1::Point2F(x(left) + w(width) / 2.f, y(top) + h(height) / 2.f), w(width) / 2.f, h(height) / 2.f};
        target->DrawEllipse(ellipse, brush, stroke);
    }

    void fill_polygon(const Point* points, int count) {
        if (count < 3) {
            return;
        }
        ComPtr<ID2D1Factory> factory;
        target->GetFactory(factory.put());
        if (!factory) {
            return;
        }
        ComPtr<ID2D1PathGeometry> geometry;
        if (FAILED(factory->CreatePathGeometry(geometry.put()))) {
            return;
        }
        ComPtr<ID2D1GeometrySink> sink;
        if (FAILED(geometry->Open(sink.put()))) {
            return;
        }
        sink->BeginFigure(D2D1::Point2F(x(points[0].x), y(points[0].y)), D2D1_FIGURE_BEGIN_FILLED);
        for (int index = 1; index < count; ++index) {
            sink->AddLine(D2D1::Point2F(x(points[index].x), y(points[index].y)));
        }
        sink->EndFigure(D2D1_FIGURE_END_CLOSED);
        sink->Close();
        target->FillGeometry(geometry.get(), brush);
    }

    void stroke_polyline(const Point* points, int count) {
        if (count < 2) {
            return;
        }
        for (int index = 1; index < count; ++index) {
            target->DrawLine(
                D2D1::Point2F(x(points[index - 1].x), y(points[index - 1].y)),
                D2D1::Point2F(x(points[index].x), y(points[index].y)),
                brush,
                stroke);
        }
    }
};

struct GdiCanvas {
    HDC dc = nullptr;
    RECT bounds{};
    int stroke = 1;
    COLORREF color = RGB(255, 255, 255);
    HGDIOBJ old_pen = nullptr;
    HGDIOBJ old_brush = nullptr;
    HPEN pen = nullptr;
    HBRUSH brush = nullptr;

    float span_x() const { return static_cast<float>(std::max(1L, bounds.right - bounds.left)); }
    float span_y() const { return static_cast<float>(std::max(1L, bounds.bottom - bounds.top)); }
    int px(float value) const { return bounds.left + static_cast<int>(std::lround(span_x() * value / 100.f)); }
    int py(float value) const { return bounds.top + static_cast<int>(std::lround(span_y() * value / 100.f)); }

    void fill_rect(float left, float top, float width, float height) { fill_round_rect(left, top, width, height, 0.f); }

    void fill_round_rect(float left, float top, float width, float height, float radius) {
        const int r = static_cast<int>(std::lround(std::min(span_x(), span_y()) * radius / 100.f));
        RoundRect(dc, px(left), py(top), px(left + width), py(top + height), r * 2, r * 2);
    }

    void stroke_round_rect(float left, float top, float width, float height, float radius) {
        HGDIOBJ previous = SelectObject(dc, GetStockObject(NULL_BRUSH));
        const int r = static_cast<int>(std::lround(std::min(span_x(), span_y()) * radius / 100.f));
        RoundRect(dc, px(left), py(top), px(left + width), py(top + height), r * 2, r * 2);
        SelectObject(dc, previous);
    }

    void fill_ellipse(float left, float top, float width, float height) {
        Ellipse(dc, px(left), py(top), px(left + width), py(top + height));
    }

    void stroke_ellipse(float left, float top, float width, float height) {
        HGDIOBJ previous = SelectObject(dc, GetStockObject(NULL_BRUSH));
        Ellipse(dc, px(left), py(top), px(left + width), py(top + height));
        SelectObject(dc, previous);
    }

    void fill_polygon(const Point* points, int count) {
        if (count < 3 || count > 16) {
            return;
        }
        POINT pixels[16];
        for (int index = 0; index < count; ++index) {
            pixels[index] = {px(points[index].x), py(points[index].y)};
        }
        Polygon(dc, pixels, count);
    }

    void stroke_polyline(const Point* points, int count) {
        if (count < 2 || count > 24) {
            return;
        }
        POINT pixels[24];
        for (int index = 0; index < count; ++index) {
            pixels[index] = {px(points[index].x), py(points[index].y)};
        }
        Polyline(dc, pixels, count);
    }
};

}  // namespace

void draw_menu_glyph(ID2D1RenderTarget* target, ID2D1SolidColorBrush* brush, const D2D1_RECT_F& rect, const wchar_t* id) {
    if (target == nullptr || brush == nullptr) {
        return;
    }
    D2DCanvas canvas;
    canvas.target = target;
    canvas.brush = brush;
    canvas.bounds = rect;
    const float size = std::min(rect.right - rect.left, rect.bottom - rect.top);
    canvas.stroke = std::max(1.2f, size * 0.09f);
    paint_glyph(canvas, id == nullptr ? L"memorychip" : id);
}

void draw_menu_glyph(HDC dc, const RECT& rect, const wchar_t* id, COLORREF color) {
    if (dc == nullptr) {
        return;
    }
    GdiCanvas canvas;
    canvas.dc = dc;
    canvas.bounds = rect;
    canvas.color = color;
    const int size = std::min(rect.right - rect.left, rect.bottom - rect.top);
    canvas.stroke = std::max(1, size / 10);
    canvas.pen = CreatePen(PS_SOLID, canvas.stroke, color);
    canvas.brush = CreateSolidBrush(color);
    canvas.old_pen = SelectObject(dc, canvas.pen);
    canvas.old_brush = SelectObject(dc, canvas.brush);
    paint_glyph(canvas, id == nullptr ? L"memorychip" : id);
    SelectObject(dc, canvas.old_pen);
    SelectObject(dc, canvas.old_brush);
    DeleteObject(canvas.pen);
    DeleteObject(canvas.brush);
}

}  // namespace memtree
