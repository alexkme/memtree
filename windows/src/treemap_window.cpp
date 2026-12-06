#include "treemap_window.h"

#include "com_ptr.h"
#include "format.h"
#include "glyphs.h"
#include "treemap_refresh.h"
#include "treemap_style.h"
#include "watch_disc.h"
#include "inspector.h"
#include "process_list.h"
#include "settings.h"
#include "squarify.h"
#include "window_chrome.h"

#include <commctrl.h>
#include <d2d1.h>
#include <dwmapi.h>
#include <dwrite.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cwchar>

namespace memtree {
namespace {

constexpr UINT_PTR kMotionTimer = 7;
constexpr unsigned kMotionMs = 250;
constexpr float kToolbar = 44.f;
constexpr wchar_t kBurstOnTip[] = L"Burst is on. Refreshing every second. Click to stop.";
constexpr wchar_t kBurstOffTip[] = L"Burst. Refresh every second while this window is on screen.";
constexpr wchar_t kPauseTip[] = L"Pause. Freeze this treemap.";
constexpr wchar_t kResumeTip[] = L"Resume. Show the latest sample.";

void draw_pause_bars(ID2D1RenderTarget* target, ID2D1SolidColorBrush* brush, const D2D1_RECT_F& rect) {
    const float cx = (rect.left + rect.right) / 2.f;
    const float cy = (rect.top + rect.bottom) / 2.f;
    const float top = cy - 5.f;
    target->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(cx - 4.4f, top, cx - 2.f, top + 10.f), 1.f, 1.f), brush);
    target->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(cx + 2.f, top, cx + 4.4f, top + 10.f), 1.f, 1.f), brush);
}

void draw_play_triangle(ID2D1RenderTarget* target, ID2D1SolidColorBrush* brush, const D2D1_RECT_F& rect) {
    const float cx = (rect.left + rect.right) / 2.f;
    const float cy = (rect.top + rect.bottom) / 2.f;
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
    sink->BeginFigure(D2D1::Point2F(cx - 3.6f, cy - 5.2f), D2D1_FIGURE_BEGIN_FILLED);
    sink->AddLine(D2D1::Point2F(cx - 3.6f, cy + 5.2f));
    sink->AddLine(D2D1::Point2F(cx + 5.2f, cy));
    sink->EndFigure(D2D1_FIGURE_END_CLOSED);
    sink->Close();
    target->FillGeometry(geometry.get(), brush);
}

bool inside(const D2D1_RECT_F& rect, float x, float y) {
    return x >= rect.left && x < rect.right && y >= rect.top && y < rect.bottom;
}

double ease_out(double t) {
    if (t < 0) {
        t = 0;
    }
    if (t > 1) {
        t = 1;
    }
    const double inverse = 1.0 - t;
    return 1.0 - inverse * inverse * inverse;
}

TreemapRect lerp_rect(const TreemapRect& from, const TreemapRect& to, double t) {
    return {
        from.x + (to.x - from.x) * t,
        from.y + (to.y - from.y) * t,
        from.width + (to.width - from.width) * t,
        from.height + (to.height - from.height) * t,
    };
}

StyleCategory style_category(ProcessCategory category) {
    switch (category) {
    case ProcessCategory::Browser:
        return StyleCategory::Browser;
    case ProcessCategory::Developer:
        return StyleCategory::Developer;
    case ProcessCategory::Vm:
        return StyleCategory::Vm;
    case ProcessCategory::System:
        return StyleCategory::System;
    case ProcessCategory::Other:
        return StyleCategory::Other;
    case ProcessCategory::App:
        break;
    }
    return StyleCategory::App;
}

}  // namespace

struct TreemapWindow::TileVisual {
    std::wstring id;
    std::wstring name;
    std::wstring value_text;
    int process_count = 0;
    bool is_other = false;
    ProcessCategory category = ProcessCategory::App;
    TreemapRect rect{};
    std::uint64_t memory = 0;
    double cpu = 0;
    bool cpu_known = false;
    double share = 0;
    float opacity = 1.f;
    std::vector<std::uint32_t> pids;
};

struct TreemapWindow::Motion {
    std::vector<TileVisual> from;
    std::vector<TileVisual> to;
    double anchor_x = 0;
    double anchor_y = 0;
    double anchor_w = 0;
    double anchor_h = 0;
    bool has_anchor = false;
    bool back = false;
    ULONGLONG started = 0;
};

struct TreemapWindow::Gfx {
    struct Crumb {
        std::wstring title;
        int action = 0;
        D2D1_RECT_F rect{};
        bool visible = false;
    };

    ComPtr<ID2D1Factory> factory;
    ComPtr<IDWriteFactory> write;
    ComPtr<ID2D1HwndRenderTarget> target;
    ComPtr<ID2D1SolidColorBrush> brush;
    ComPtr<IDWriteTextFormat> title;
    ComPtr<IDWriteTextFormat> body;
    ComPtr<IDWriteTextFormat> name12;
    ComPtr<IDWriteTextFormat> name11;
    ComPtr<IDWriteTextFormat> value11;
    ComPtr<IDWriteTextFormat> value10;
    ComPtr<IDWriteTextFormat> button;
    ComPtr<IDWriteTextFormat> icon_font;
    ComPtr<IDWriteInlineObject> ellipsis;
    std::vector<Crumb> crumbs;
    D2D1_RECT_F memory_btn{};
    D2D1_RECT_F cpu_btn{};
    D2D1_RECT_F search_btn{};
    D2D1_RECT_F settings_btn{};
    D2D1_RECT_F pause_btn{};
    D2D1_RECT_F burst_btn{};
    D2D1_RECT_F pause_stamp{};
    bool hover_search = false;
    bool hover_settings = false;
    bool hover_pause = false;
    bool hover_burst = false;
    bool show_stamp = false;
    bool show_total = true;
    D2D1_RECT_F total_rect{};
    float body_top = kToolbar;
    float width = 1.f;
    float height = 1.f;
    float mouse_x = 0;
    float mouse_y = 0;
    std::wstring hover;
    bool tracking = false;
};

std::vector<TreemapWindow::TileVisual> TreemapWindow::current_frames() const {
    if (!motion_) {
        return tiles_;
    }
    double linear = 0;
    if (motion_->started != 0 && GetTickCount64() >= motion_->started) {
        linear = static_cast<double>(GetTickCount64() - motion_->started) / static_cast<double>(kMotionMs);
    }
    if (linear > 1) {
        linear = 1;
    }
    const double eased = ease_out(linear);
    const TreemapRect anchor{motion_->anchor_x, motion_->anchor_y, motion_->anchor_w, motion_->anchor_h};
    std::vector<TileVisual> frames;
    frames.reserve(motion_->from.size() + motion_->to.size());
    for (const TileVisual& tile : motion_->to) {
        const auto previous = std::find_if(motion_->from.begin(), motion_->from.end(), [&](const TileVisual& item) {
            return item.id == tile.id;
        });
        TileVisual frame = tile;
        if (previous != motion_->from.end()) {
            frame.rect = lerp_rect(previous->rect, tile.rect, eased);
            frame.opacity = 1.f;
        } else if (!motion_->back && motion_->has_anchor) {
            frame.rect = lerp_rect(anchor, tile.rect, eased);
            frame.opacity = static_cast<float>(eased);
        } else {
            frame.opacity = static_cast<float>(eased);
        }
        frames.push_back(std::move(frame));
    }
    for (const TileVisual& tile : motion_->from) {
        const bool kept = std::any_of(motion_->to.begin(), motion_->to.end(), [&](const TileVisual& item) {
            return item.id == tile.id;
        });
        if (kept) {
            continue;
        }
        TileVisual frame = tile;
        frame.opacity = static_cast<float>(1.0 - eased);
        if (motion_->back && motion_->has_anchor) {
            frame.rect = lerp_rect(tile.rect, anchor, eased);
        }
        frames.push_back(std::move(frame));
    }
    return frames;
}

TreemapWindow::TreemapWindow() = default;

TreemapWindow::~TreemapWindow() {
    destroy();
}

void TreemapWindow::set_initial_size(int width, int height) {
    if (width >= 360 && height >= 280 && width <= 4000 && height <= 3000) {
        width_ = width;
        height_ = height;
    }
}

bool TreemapWindow::visible() const {
    return hwnd_ != nullptr && IsWindowVisible(hwnd_) != FALSE;
}

bool TreemapWindow::panels_open() const {
    const bool list_open = list_ && list_->visible();
    const bool info_open = inspector_ && inspector_->visible();
    return list_open || info_open;
}

bool TreemapWindow::needs_processes() const {
    return visible() || panels_open();
}

bool TreemapWindow::on_screen() const {
    if (hwnd_ == nullptr || !IsWindowVisible(hwnd_) || IsIconic(hwnd_)) {
        return false;
    }
    DWORD cloaked = 0;
    if (SUCCEEDED(DwmGetWindowAttribute(hwnd_, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked != 0) {
        return false;
    }
    return true;
}

int TreemapWindow::refresh_interval_ms() const {
    return TreemapRefresh::sample_interval_ms(needs_processes(), burst_, paused_, on_screen());
}

bool TreemapWindow::wants_sample() const {
    return refresh_interval_ms() > 0;
}

void TreemapWindow::toggle_burst() {
    burst_ = !burst_;
    const bool sample = burst_ && !paused_ && on_screen();
    invalidate();
    if (on_refresh) {
        on_refresh(sample);
    }
}

void TreemapWindow::toggle_pause() {
    paused_ = !paused_;
    if (paused_) {
        SYSTEMTIME local{};
        GetLocalTime(&local);
        const std::string text = TreemapRefresh::format_hhmmss(local.wHour, local.wMinute, local.wSecond);
        pause_stamp_.assign(text.begin(), text.end());
    } else {
        pause_stamp_.clear();
    }
    rebuild();
    invalidate();
    if (on_refresh) {
        on_refresh(!paused_);
    }
}

void TreemapWindow::track_tooltip(const wchar_t* text) {
    if (hwnd_ == nullptr || (text == nullptr && tooltip_ == nullptr)) {
        return;
    }
    if (tooltip_ == nullptr) {
        tooltip_ = CreateWindowExW(
            WS_EX_TOPMOST,
            TOOLTIPS_CLASSW,
            nullptr,
            WS_POPUP | TTS_NOPREFIX | TTS_ALWAYSTIP,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            hwnd_,
            nullptr,
            instance_,
            nullptr);
        if (tooltip_ == nullptr) {
            return;
        }
        TOOLINFOW info{};
        info.cbSize = sizeof(info);
        info.uFlags = TTF_TRACK | TTF_ABSOLUTE | TTF_IDISHWND;
        info.hwnd = hwnd_;
        info.uId = reinterpret_cast<UINT_PTR>(hwnd_);
        SendMessageW(tooltip_, TTM_ADDTOOLW, 0, reinterpret_cast<LPARAM>(&info));
        SendMessageW(tooltip_, TTM_SETMAXTIPWIDTH, 0, 360);
    }
    const std::wstring next = text == nullptr ? L"" : text;
    if (next == tooltip_text_) {
        return;
    }
    tooltip_text_ = next;
    TOOLINFOW info{};
    info.cbSize = sizeof(info);
    info.uFlags = TTF_TRACK | TTF_ABSOLUTE | TTF_IDISHWND;
    info.hwnd = hwnd_;
    info.uId = reinterpret_cast<UINT_PTR>(hwnd_);
    info.lpszText = tooltip_text_.empty() ? const_cast<wchar_t*>(L"") : tooltip_text_.data();
    SendMessageW(tooltip_, TTM_UPDATETIPTEXTW, 0, reinterpret_cast<LPARAM>(&info));
    SendMessageW(tooltip_, TTM_TRACKACTIVATE, tooltip_text_.empty() ? FALSE : TRUE, reinterpret_cast<LPARAM>(&info));
    if (!tooltip_text_.empty()) {
        POINT cursor{};
        GetCursorPos(&cursor);
        SendMessageW(tooltip_, TTM_TRACKPOSITION, 0, MAKELPARAM(cursor.x + 12, cursor.y + 18));
    }
}

void TreemapWindow::set_groups(std::vector<ProcessGroup> groups) {
    if (list_ && list_->visible()) {
        list_->update(groups);
    }
    if (inspector_ && inspector_->visible()) {
        inspector_->update(groups);
    }
    if (!visible()) {
        groups_.clear();
        tiles_.clear();
        return;
    }
    groups_ = std::move(groups);
    if (!motion_) {
        rebuild();
    }
    invalidate();
}

void TreemapWindow::set_mode(TreemapMode mode) {
    if (mode_ == mode) {
        return;
    }
    mode_ = mode;
    page_offset_ = 0;
    stop_motion();
    if (visible()) {
        rebuild();
        invalidate();
    }
}

void TreemapWindow::choose_mode(TreemapMode mode) {
    if (on_mode) {
        on_mode(mode);
    } else {
        set_mode(mode);
    }
}

float TreemapWindow::dpi_scale() const {
    const UINT dpi = hwnd_ != nullptr ? GetDpiForWindow(hwnd_) : 96;
    return (dpi == 0 ? 96.f : static_cast<float>(dpi)) / 96.f;
}

std::wstring TreemapWindow::total_label() const {
    std::uint64_t memory = 0;
    double cpu = 0;
    for (const ProcessGroup& group : groups_) {
        memory += group.memory;
        if (group.cpu_known) {
            cpu += group.cpu;
        }
    }
    std::wstring text = L"Total ";
    text += mode_ == TreemapMode::Memory ? format_bytes(memory) : format_percent_tenths(cpu);
    const int unreadable = unreadable_count(groups_);
    if (unreadable > 0) {
        text += L"  \u00B7  ";
        text += std::to_wstring(unreadable);
        text += L" unreadable";
    }
    return text;
}

void TreemapWindow::invalidate() {
    if (hwnd_ != nullptr) {
        InvalidateRect(hwnd_, nullptr, FALSE);
    }
}

void TreemapWindow::ensure_created(HINSTANCE instance) {
    instance_ = instance;
    if (hwnd_ != nullptr) {
        return;
    }
    if (!gfx_) {
        gfx_ = std::make_unique<Gfx>();
    }
    WNDCLASSEXW window_class{};
    window_class.cbSize = sizeof(window_class);
    window_class.style = CS_DBLCLKS | CS_HREDRAW | CS_VREDRAW;
    window_class.lpfnWndProc = &TreemapWindow::proc;
    window_class.hInstance = instance;
    window_class.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    window_class.lpszClassName = L"MemtreeTreemapWindow";
    if (RegisterClassExW(&window_class) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return;
    }
    const int width = width_ >= 360 ? width_ : 780;
    const int height = height_ >= 280 ? height_ : 540;
    hwnd_ = CreateWindowExW(
        WS_EX_TOOLWINDOW,
        L"MemtreeTreemapWindow",
        L"memtree",
        WS_POPUP | WS_THICKFRAME | WS_CAPTION | WS_SYSMENU,
        0,
        0,
        width,
        height,
        nullptr,
        nullptr,
        instance,
        this);
    if (hwnd_ != nullptr) {
        apply_popup_chrome(hwnd_);
    }
}

void TreemapWindow::ensure_device() {
    if (hwnd_ == nullptr) {
        return;
    }
    if (!gfx_) {
        gfx_ = std::make_unique<Gfx>();
    }
    if (!gfx_->factory) {
        if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, gfx_->factory.put()))) {
            return;
        }
    }
    if (!gfx_->write) {
        if (FAILED(DWriteCreateFactory(
                DWRITE_FACTORY_TYPE_SHARED,
                __uuidof(IDWriteFactory),
                reinterpret_cast<IUnknown**>(gfx_->write.put())))) {
            return;
        }
        auto make_format = [&](ComPtr<IDWriteTextFormat>& format, const wchar_t* family, float size, DWRITE_FONT_WEIGHT weight, bool center) {
            gfx_->write->CreateTextFormat(
                family,
                nullptr,
                weight,
                DWRITE_FONT_STYLE_NORMAL,
                DWRITE_FONT_STRETCH_NORMAL,
                size,
                L"en-us",
                format.put());
            if (!format) {
                return;
            }
            format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
            format->SetTextAlignment(center ? DWRITE_TEXT_ALIGNMENT_CENTER : DWRITE_TEXT_ALIGNMENT_LEADING);
            format->SetParagraphAlignment(center ? DWRITE_PARAGRAPH_ALIGNMENT_CENTER : DWRITE_PARAGRAPH_ALIGNMENT_NEAR);
        };
        make_format(gfx_->title, L"Segoe UI", 13.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, false);
        make_format(gfx_->body, L"Segoe UI", 12.f, DWRITE_FONT_WEIGHT_REGULAR, false);
        make_format(gfx_->name12, L"Segoe UI", 12.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, false);
        make_format(gfx_->name11, L"Segoe UI", 11.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, false);
        make_format(gfx_->value11, L"Segoe UI", 11.f, DWRITE_FONT_WEIGHT_REGULAR, false);
        make_format(gfx_->value10, L"Segoe UI", 10.f, DWRITE_FONT_WEIGHT_REGULAR, false);
        make_format(gfx_->button, L"Segoe UI", 12.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, true);
        make_format(gfx_->icon_font, L"Segoe MDL2 Assets", 15.f, DWRITE_FONT_WEIGHT_REGULAR, true);
        if (gfx_->name12) {
            gfx_->write->CreateEllipsisTrimmingSign(gfx_->name12.get(), gfx_->ellipsis.put());
            DWRITE_TRIMMING trimming{};
            trimming.granularity = DWRITE_TRIMMING_GRANULARITY_CHARACTER;
            gfx_->name12->SetTrimming(&trimming, gfx_->ellipsis.get());
            if (gfx_->name11) {
                gfx_->name11->SetTrimming(&trimming, gfx_->ellipsis.get());
            }
            if (gfx_->title) {
                gfx_->title->SetTrimming(&trimming, gfx_->ellipsis.get());
            }
        }
    }
    if (gfx_->target) {
        return;
    }
    RECT client{};
    GetClientRect(hwnd_, &client);
    const UINT width = client.right > 0 ? static_cast<UINT>(client.right) : 1u;
    const UINT height = client.bottom > 0 ? static_cast<UINT>(client.bottom) : 1u;
    float dpi = static_cast<float>(GetDpiForWindow(hwnd_));
    if (dpi < 1.f) {
        dpi = 96.f;
    }
    const D2D1_RENDER_TARGET_PROPERTIES properties = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT,
        D2D1::PixelFormat(DXGI_FORMAT_UNKNOWN, D2D1_ALPHA_MODE_UNKNOWN),
        dpi,
        dpi);
    const D2D1_HWND_RENDER_TARGET_PROPERTIES hwnd_properties =
        D2D1::HwndRenderTargetProperties(hwnd_, D2D1::SizeU(width, height));
    if (FAILED(gfx_->factory->CreateHwndRenderTarget(properties, hwnd_properties, gfx_->target.put()))) {
        return;
    }
    gfx_->target->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    gfx_->target->CreateSolidColorBrush(D2D1::ColorF(1.f, 1.f, 1.f), gfx_->brush.put());
}

void TreemapWindow::release_device() {
    if (!gfx_) {
        return;
    }
    gfx_->brush.reset();
    gfx_->target.reset();
    gfx_->ellipsis.reset();
    gfx_->icon_font.reset();
    gfx_->button.reset();
    gfx_->value10.reset();
    gfx_->value11.reset();
    gfx_->name11.reset();
    gfx_->name12.reset();
    gfx_->body.reset();
    gfx_->title.reset();
    gfx_->write.reset();
    gfx_->factory.reset();
    gfx_->crumbs.clear();
    gfx_->hover.clear();
}

void TreemapWindow::show_near(HINSTANCE instance, const RECT& anchor) {
    ensure_created(instance);
    if (hwnd_ == nullptr) {
        return;
    }
    const bool was_visible = visible();
    HMONITOR monitor = MonitorFromRect(&anchor, MONITOR_DEFAULTTONEAREST);
    if (anchor.right <= anchor.left || anchor.bottom <= anchor.top) {
        POINT cursor{};
        GetCursorPos(&cursor);
        monitor = MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
    }
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    GetMonitorInfoW(monitor, &info);
    const RECT& work = info.rcWork;
    if (width_ < 360 || height_ < 280) {
        const UINT dpi = GetDpiForWindow(hwnd_);
        width_ = MulDiv(860, static_cast<int>(dpi == 0 ? 96 : dpi), 96);
        height_ = MulDiv(560, static_cast<int>(dpi == 0 ? 96 : dpi), 96);
        const int max_width = (work.right - work.left) * 9 / 10;
        const int max_height = (work.bottom - work.top) * 8 / 10;
        if (width_ > max_width) {
            width_ = max_width;
        }
        if (height_ > max_height) {
            height_ = max_height;
        }
    }
    int x = anchor.right - width_;
    int y = anchor.top - height_ - 8;
    if (anchor.right <= anchor.left) {
        x = work.left + (work.right - work.left - width_) / 2;
        y = work.top + (work.bottom - work.top - height_) / 2;
    }
    if (y < work.top) {
        y = anchor.bottom + 8;
    }
    if (x < work.left) {
        x = work.left;
    }
    if (x + width_ > work.right) {
        x = work.right - width_;
    }
    if (y + height_ > work.bottom) {
        y = work.bottom - height_;
    }
    if (y < work.top) {
        y = work.top;
    }
    SetWindowPos(hwnd_, HWND_TOP, x, y, width_, height_, SWP_SHOWWINDOW);
    apply_popup_chrome(hwnd_);
    SetForegroundWindow(hwnd_);
    ensure_device();
    rebuild();
    invalidate();
    if (!was_visible && on_visibility) {
        on_visibility(true);
    }
}

void TreemapWindow::hide() {
    if (hiding_ || hwnd_ == nullptr || !visible()) {
        return;
    }
    hiding_ = true;
    burst_ = false;
    paused_ = false;
    pause_stamp_.clear();
    track_tooltip(nullptr);
    stop_motion();
    ShowWindow(hwnd_, SW_HIDE);
    release_device();
    groups_.clear();
    tiles_.clear();
    pinned_.clear();
    hiding_ = false;
    if (on_visibility) {
        on_visibility(false);
    }
}

void TreemapWindow::destroy() {
    on_mode = nullptr;
    on_visibility = nullptr;
    on_refresh = nullptr;
    on_screen_changed = nullptr;
    on_panels = nullptr;
    on_settings = nullptr;
    on_resized = nullptr;
    on_canvas = nullptr;
    hits_tray = nullptr;
    is_companion = nullptr;
    stop_motion();
    if (list_) {
        list_->on_closed = nullptr;
        list_->on_inspect = nullptr;
        list_->destroy();
        list_.reset();
    }
    if (inspector_) {
        inspector_->on_closed = nullptr;
        inspector_->destroy();
        inspector_.reset();
    }
    if (tooltip_ != nullptr) {
        DestroyWindow(tooltip_);
        tooltip_ = nullptr;
    }
    tooltip_text_.clear();
    if (hwnd_ != nullptr) {
        HWND hwnd = hwnd_;
        hwnd_ = nullptr;
        DestroyWindow(hwnd);
    }
    release_device();
    gfx_.reset();
    groups_.clear();
    tiles_.clear();
}

void TreemapWindow::report_size() {
    if (hwnd_ == nullptr || !visible()) {
        return;
    }
    RECT bounds{};
    GetWindowRect(hwnd_, &bounds);
    const int width = bounds.right - bounds.left;
    const int height = bounds.bottom - bounds.top;
    if (width < 360 || height < 280) {
        return;
    }
    width_ = width;
    height_ = height;
    if (on_resized) {
        on_resized(width, height);
    }
}

void TreemapWindow::stop_motion() {
    motion_.reset();
    if (hwnd_ != nullptr) {
        KillTimer(hwnd_, kMotionTimer);
    }
}

void TreemapWindow::begin_motion(
    std::vector<TileVisual> from,
    bool back,
    bool has_anchor,
    double ax,
    double ay,
    double aw,
    double ah) {
    motion_ = std::make_unique<Motion>();
    motion_->from = std::move(from);
    motion_->to = tiles_;
    motion_->back = back;
    motion_->has_anchor = has_anchor;
    motion_->anchor_x = ax;
    motion_->anchor_y = ay;
    motion_->anchor_w = aw;
    motion_->anchor_h = ah;
    motion_->started = GetTickCount64();
    if (hwnd_ != nullptr) {
        SetTimer(hwnd_, kMotionTimer, 16, nullptr);
    }
    invalidate();
}

void TreemapWindow::set_watches(const std::vector<GroupWatch>& watches) {
    watches_ = watches;
    if (visible()) {
        stop_motion();
        rebuild();
        invalidate();
    }
}

Rgb TreemapWindow::tile_color(const TileVisual& tile) const {
    const std::string id = to_utf8(tile.id);
    std::string watch_color;
    if (const GroupWatch* watch = watch_find(watches_, id)) {
        watch_color = watch->color;
    }
    return resolve_fill(
        palette_from_id(palette_id_),
        color_mode_,
        style_category(tile.category),
        tile.is_other,
        id,
        watch_color);
}

WatchOutline TreemapWindow::tile_outline(const TileVisual& tile) const {
    const GroupWatch* watch = watch_find(watches_, to_utf8(tile.id));
    return watch == nullptr ? WatchOutline::None : watch_outline(watch->outline);
}

void TreemapWindow::show_watch_menu(const TileVisual& tile, int screen_x, int screen_y) {
    if (tile.is_other || tile.id == L"other" || hwnd_ == nullptr) {
        return;
    }
    const std::string id = to_utf8(tile.id);
    const GroupWatch* existing = watch_find(watches_, id);
    HMENU menu = CreatePopupMenu();
    HMENU colors = CreatePopupMenu();
    HMENU outlines = CreatePopupMenu();
    if (existing == nullptr) {
        AppendMenuW(menu, MF_STRING, 1, L"Watch");
    }
    AppendMenuW(colors, MF_STRING | (existing != nullptr && existing->color == "none" ? MF_CHECKED : 0), 10, L"None");
    int preset_count = 0;
    const WatchPreset* presets = watch_presets(preset_count);
    for (int index = 0; index < preset_count; ++index) {
        UINT flags = MF_STRING;
        if (existing != nullptr && existing->color == presets[index].id) {
            flags |= MF_CHECKED;
        }
        const std::wstring label = from_utf8(presets[index].label);
        AppendMenuW(colors, flags, static_cast<UINT_PTR>(11 + index), label.c_str());
    }
    AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(colors), L"Color");
    const wchar_t* outline_labels[] = {L"None", L"Stroke", L"Thick"};
    const char* outline_ids[] = {"none", "stroke", "thick"};
    for (int index = 0; index < 3; ++index) {
        UINT flags = MF_STRING;
        if (existing != nullptr && existing->outline == outline_ids[index]) {
            flags |= MF_CHECKED;
        }
        AppendMenuW(outlines, flags, static_cast<UINT_PTR>(20 + index), outline_labels[index]);
    }
    AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(outlines), L"Outline");
    if (existing != nullptr) {
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING, 30, L"Remove");
    }
    MenuBitmaps discs;
    const UINT dpi = GetDpiForWindow(hwnd_);
    discs.add(colors, 10, "none", dpi);
    for (int index = 0; index < preset_count; ++index) {
        discs.add(colors, static_cast<UINT>(11 + index), presets[index].id, dpi);
    }
    const int command = TrackPopupMenu(
        menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, screen_x, screen_y, 0, hwnd_, nullptr);
    DestroyMenu(menu);
    if (command == 0) {
        return;
    }
    std::vector<GroupWatch> next = watches_;
    if (command == 30) {
        watch_remove(next, id);
    } else {
        GroupWatch watch;
        watch.id = id;
        watch.name = to_utf8(tile.name);
        watch.color = existing != nullptr ? existing->color : "none";
        watch.outline = existing != nullptr ? existing->outline : "stroke";
        if (command == 1) {
            watch.color = "none";
            watch.outline = "stroke";
        } else if (command == 10) {
            watch.color = "none";
        } else if (command >= 11 && command < 11 + preset_count) {
            watch.color = presets[command - 11].id;
        } else if (command >= 20 && command <= 22) {
            watch.outline = outline_ids[command - 20];
        } else {
            return;
        }
        if (watch_upsert(next, watch) == WatchWrite::Full) {
            MessageBoxW(hwnd_, from_utf8(kWatchFullMessage).c_str(), L"memtree", MB_OK | MB_ICONINFORMATION);
            return;
        }
    }
    if (on_watches) {
        on_watches(next);
    }
}

void TreemapWindow::apply_layout(const AppSettings& settings, bool reset_page) {
    animate_ = settings.animate_treemap;
    palette_id_ = to_utf8(settings.treemap_palette);
    color_mode_ = color_mode_from_id(to_utf8(settings.treemap_color_mode));
    area_exponent_ = clamp_exponent(settings.area_exponent);
    dynamic_page_ = settings.dynamic_page_count;
    page_coefficient_ = clamp_coefficient(settings.page_coefficient);
    fixed_page_size_ = normalized_page_size(settings.page_size);
    if (reset_page) {
        page_offset_ = 0;
    }
    if (!animate_) {
        stop_motion();
    }
    sync_page_size();
    if (visible()) {
        stop_motion();
        rebuild();
        invalidate();
    }
}

double TreemapWindow::canvas_area() const {
    if (!visible() || hwnd_ == nullptr) {
        return 0;
    }
    if (gfx_ != nullptr && gfx_->width > 1.f && gfx_->height > gfx_->body_top) {
        return static_cast<double>(gfx_->width) * static_cast<double>(gfx_->height - gfx_->body_top);
    }
    RECT client{};
    GetClientRect(hwnd_, &client);
    const double dip = static_cast<double>(dpi_scale());
    if (dip <= 0 || client.right <= 0 || client.bottom <= 0) {
        return 0;
    }
    const double width = static_cast<double>(client.right) / dip;
    const double height = static_cast<double>(client.bottom) / dip - static_cast<double>(kToolbar);
    if (width <= 0 || height <= 0) {
        return 0;
    }
    return width * height;
}

void TreemapWindow::sync_page_size() {
    int next = fixed_page_size_;
    if (dynamic_page_) {
        next = dynamic_tile_count(canvas_area(), page_coefficient_);
    }
    if (next < 1) {
        next = 20;
    }
    if (next != page_size_) {
        page_offset_ = (page_offset_ / next) * next;
        page_size_ = next;
    }
}

bool TreemapWindow::motion_allowed() const {
    if (!animate_) {
        return false;
    }
    BOOL enabled = TRUE;
    if (SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0) && enabled == FALSE) {
        return false;
    }
    return true;
}

void TreemapWindow::go_back() {
    if (page_offset_ >= page_size_) {
        set_page(page_offset_ - page_size_, false);
    }
}

void TreemapWindow::set_page(int offset, bool forward) {
    if (offset < 0) {
        offset = 0;
    }
    std::vector<TileVisual> from = tiles_;
    page_offset_ = offset;
    stop_motion();
    tiles_ = layout_tiles();
    if (from.empty() || tiles_.empty() || !motion_allowed()) {
        rebuild();
        invalidate();
        return;
    }
    double ax = 0;
    double ay = 0;
    double aw = 0;
    double ah = 0;
    bool has_anchor = false;
    const std::vector<TileVisual>& source = forward ? from : tiles_;
    for (const TileVisual& tile : source) {
        if (tile.is_other) {
            ax = tile.rect.x;
            ay = tile.rect.y;
            aw = tile.rect.width;
            ah = tile.rect.height;
            has_anchor = true;
            break;
        }
    }
    begin_motion(std::move(from), !forward, has_anchor, ax, ay, aw, ah);
    rebuild();
}

void TreemapWindow::open_group(const std::wstring& id) {
    const ProcessGroup* group = nullptr;
    for (const ProcessGroup& candidate : groups_) {
        if (candidate.id == id) {
            group = &candidate;
            break;
        }
    }
    if (group == nullptr || instance_ == nullptr) {
        return;
    }
    if (!list_) {
        list_ = std::make_unique<ProcessListWindow>();
        list_->on_closed = [this]() {
            if (on_panels) {
                on_panels();
            }
        };
        list_->on_inspect = [this](const ProcessRecord& record) {
            if (!inspector_) {
                inspector_ = std::make_unique<InspectorWindow>();
                inspector_->on_closed = [this]() {
                    if (on_panels) {
                        on_panels();
                    }
                };
            }
            inspector_->show(instance_, record);
            if (on_panels) {
                on_panels();
            }
        };
    }
    list_->show(instance_, *group);
    if (on_panels) {
        on_panels();
    }
}

void TreemapWindow::set_filter(std::wstring text) {
    if (text.size() > 64) {
        text.resize(64);
    }
    filter_ = std::move(text);
    page_offset_ = 0;
    stop_motion();
    rebuild();
    invalidate();
}

void TreemapWindow::paste_filter() {
    if (hwnd_ == nullptr || !OpenClipboard(hwnd_)) {
        return;
    }
    std::wstring text = filter_;
    HANDLE data = GetClipboardData(CF_UNICODETEXT);
    if (data != nullptr) {
        const auto* clipboard = static_cast<const wchar_t*>(GlobalLock(data));
        if (clipboard != nullptr) {
            for (const wchar_t* cursor = clipboard; *cursor != L'\0' && text.size() < 64; ++cursor) {
                if (*cursor == L'\r' || *cursor == L'\n' || *cursor == L'\t') {
                    continue;
                }
                text.push_back(*cursor);
            }
            GlobalUnlock(data);
        }
    }
    CloseClipboard();
    set_filter(std::move(text));
}

std::vector<TreemapWindow::TileVisual> TreemapWindow::layout_tiles() {
    std::vector<TileVisual> tiles;
    if (!gfx_ || hwnd_ == nullptr) {
        return tiles;
    }
    std::vector<TreemapItem> ranked = items_from_groups(groups_, mode_);
    if (!filter_.empty()) {
        std::vector<TreemapItem> filtered;
        for (TreemapItem& item : ranked) {
            bool match = contains_i(item.name, filter_);
            if (!match) {
                for (std::uint32_t pid : item.pids) {
                    if (contains_i(std::to_wstring(pid), filter_)) {
                        match = true;
                        break;
                    }
                }
            }
            if (match) {
                filtered.push_back(std::move(item));
            }
        }
        ranked = std::move(filtered);
    }
    if (page_offset_ > 0 && static_cast<size_t>(page_offset_) >= ranked.size()) {
        page_offset_ = 0;
    }
    double total = 0;
    for (const TreemapItem& item : ranked) {
        total += item.value;
    }
    sync_page_size();
    std::vector<std::wstring> watched_ids;
    watched_ids.reserve(watches_.size());
    for (const GroupWatch& watch : watches_) {
        watched_ids.push_back(from_utf8(watch.id));
    }
    const std::vector<TreemapItem> page = page_items(ranked, page_offset_, page_size_, watched_ids);
    const float body_height = gfx_->height - gfx_->body_top;
    if (body_height < 8.f || page.empty()) {
        return tiles;
    }
    std::vector<std::pair<std::wstring, double>> weights;
    weights.reserve(page.size());
    for (const TreemapItem& item : page) {
        weights.emplace_back(item.id, area_weight(item.value, area_exponent_));
    }
    const TreemapRect bounds{
        0,
        static_cast<double>(gfx_->body_top),
        static_cast<double>(gfx_->width),
        static_cast<double>(body_height)};
    const std::vector<LaidOutTile> laid = squarify(weights, bounds);
    for (const LaidOutTile& tile : laid) {
        const auto found = std::find_if(page.begin(), page.end(), [&](const TreemapItem& item) { return item.id == tile.id; });
        if (found == page.end()) {
            continue;
        }
        TileVisual visual;
        visual.id = found->id;
        visual.name = found->name;
        visual.process_count = found->process_count;
        visual.is_other = found->is_other;
        visual.category = found->is_other ? ProcessCategory::Other : found->category;
        visual.rect = tile.rect;
        visual.memory = found->memory;
        visual.cpu = found->cpu;
        visual.cpu_known = found->cpu_known;
        visual.pids = found->pids;
        visual.share = total > 0 ? found->value / total * 100.0 : 0;
        visual.value_text = mode_ == TreemapMode::Memory ? format_bytes(found->memory) : format_percent_tenths(found->value);
        tiles.push_back(std::move(visual));
    }
    return tiles;
}

void TreemapWindow::rebuild() {
    if (!visible() && hwnd_ == nullptr) {
        return;
    }
    ensure_device();
    if (!gfx_ || !gfx_->write || hwnd_ == nullptr) {
        return;
    }
    RECT client{};
    GetClientRect(hwnd_, &client);
    const float scale = dpi_scale();
    gfx_->width = std::max(1.f, static_cast<float>(client.right) / scale);
    gfx_->height = std::max(1.f, static_cast<float>(client.bottom) / scale);
    gfx_->body_top = search_ ? 86.f : kToolbar;

    auto measure = [&](IDWriteTextFormat* format, const std::wstring& text) {
        if (format == nullptr || text.empty() || !gfx_->write) {
            return 0.f;
        }
        ComPtr<IDWriteTextLayout> layout;
        if (FAILED(gfx_->write->CreateTextLayout(
                text.c_str(), static_cast<UINT32>(text.size()), format, 2000.f, 40.f, layout.put()))) {
            return 0.f;
        }
        DWRITE_TEXT_METRICS metrics{};
        layout->GetMetrics(&metrics);
        return metrics.widthIncludingTrailingWhitespace;
    };

    const float icon = 22.f;
    const float margin = 12.f;
    float right = gfx_->width - margin;
    const float icon_y = (kToolbar - icon) / 2.f;
    gfx_->settings_btn = D2D1::RectF(right - icon, icon_y, right, icon_y + icon);
    right = gfx_->settings_btn.left - 6.f;
    gfx_->search_btn = D2D1::RectF(right - icon, icon_y, right, icon_y + icon);
    const float cpu_w = std::max(36.f, measure(gfx_->button.get(), L"CPU") + 16.f);
    const float mem_w = std::max(64.f, measure(gfx_->button.get(), L"Memory") + 18.f);
    right = gfx_->search_btn.left - 14.f;
    gfx_->cpu_btn = D2D1::RectF(right - cpu_w, 11.f, right, 33.f);
    gfx_->memory_btn = D2D1::RectF(gfx_->cpu_btn.left - 4.f - mem_w, 11.f, gfx_->cpu_btn.left - 4.f, 33.f);
    right = gfx_->memory_btn.left - 8.f;
    gfx_->burst_btn = D2D1::RectF(right - icon, icon_y, right, icon_y + icon);
    right = gfx_->burst_btn.left - 6.f;
    gfx_->pause_btn = D2D1::RectF(right - icon, icon_y, right, icon_y + icon);
    float controls_left = gfx_->pause_btn.left;
    gfx_->show_stamp = paused_ && !pause_stamp_.empty();
    if (gfx_->show_stamp) {
        const float stamp_w = std::max(62.f, measure(gfx_->body.get(), pause_stamp_));
        right = gfx_->pause_btn.left - 6.f;
        gfx_->pause_stamp = D2D1::RectF(right - stamp_w, 12.f, right, 32.f);
        controls_left = gfx_->pause_stamp.left;
    } else {
        gfx_->pause_stamp = {};
    }

    gfx_->crumbs.clear();
    gfx_->crumbs.push_back(Gfx::Crumb{L"All apps", 0, {}, false});
    if (page_offset_ > 0) {
        const int start = page_offset_ + 1;
        const int end = page_offset_ + page_size_;
        gfx_->crumbs.push_back(
            Gfx::Crumb{L"Other (" + std::to_wstring(start) + L"-" + std::to_wstring(end) + L")", 1, {}, false});
    }
    const float separator_w = measure(gfx_->title.get(), L"  >  ");
    const float limit = std::max(40.f, controls_left - 16.f);
    float x = 14.f;
    float crumbs_right = 14.f;
    for (size_t index = 0; index < gfx_->crumbs.size(); ++index) {
        if (index > 0) {
            x += separator_w;
        }
        const float text_w = measure(gfx_->title.get(), gfx_->crumbs[index].title);
        if (x + text_w > limit && index > 0) {
            break;
        }
        gfx_->crumbs[index].rect = D2D1::RectF(x, 0.f, x + text_w, kToolbar);
        gfx_->crumbs[index].visible = true;
        x += text_w;
        crumbs_right = x;
    }

    const std::wstring total = total_label();
    const float total_w = measure(gfx_->body.get(), total);
    float total_x = (gfx_->width - total_w) / 2.f;
    gfx_->show_total = true;
    if (total_x < crumbs_right + 10.f) {
        total_x = crumbs_right + 10.f;
    }
    if (total_x + total_w > controls_left - 10.f) {
        total_x = controls_left - 10.f - total_w;
        if (total_x < crumbs_right + 8.f) {
            gfx_->show_total = false;
        }
    }
    gfx_->total_rect = D2D1::RectF(total_x, 12.f, total_x + total_w, 32.f);

    if (!motion_) {
        tiles_ = layout_tiles();
    }
    if (visible()) {
        const double area = canvas_area();
        if (std::abs(area - reported_area_) > 0.5) {
            reported_area_ = area;
            if (on_canvas) {
                on_canvas(area);
            }
        }
    }
}

void TreemapWindow::paint() {
    ensure_device();
    if (!gfx_ || !gfx_->target || !gfx_->brush) {
        return;
    }
    if (!motion_) {
        rebuild();
    } else {
        RECT client{};
        GetClientRect(hwnd_, &client);
        const float scale = dpi_scale();
        gfx_->width = std::max(1.f, static_cast<float>(client.right) / scale);
        gfx_->height = std::max(1.f, static_cast<float>(client.bottom) / scale);
    }
    ID2D1HwndRenderTarget* target = gfx_->target.get();
    target->BeginDraw();
    gfx_->brush->SetColor(D2D1::ColorF(0.11f, 0.11f, 0.12f));
    target->FillRectangle(D2D1::RectF(0, 0, gfx_->width, gfx_->height), gfx_->brush.get());

    auto draw = [&](IDWriteTextFormat* format, const std::wstring& text, const D2D1_RECT_F& rect) {
        if (format == nullptr || text.empty()) {
            return;
        }
        target->DrawText(
            text.c_str(),
            static_cast<UINT32>(text.size()),
            format,
            rect,
            gfx_->brush.get(),
            D2D1_DRAW_TEXT_OPTIONS_CLIP,
            DWRITE_MEASURING_MODE_NATURAL);
    };

    for (size_t index = 0; index < gfx_->crumbs.size(); ++index) {
        const Gfx::Crumb& crumb = gfx_->crumbs[index];
        if (!crumb.visible) {
            continue;
        }
        if (index > 0) {
            gfx_->brush->SetColor(D2D1::ColorF(0.55f, 0.56f, 0.58f));
            draw(gfx_->title.get(), L"  >  ", D2D1::RectF(crumb.rect.left - 28.f, 0.f, crumb.rect.left, kToolbar));
        }
        const bool current = index + 1 == gfx_->crumbs.size();
        const float tone = current ? 0.94f : 0.62f;
        gfx_->brush->SetColor(D2D1::ColorF(tone, tone, tone));
        draw(gfx_->title.get(), crumb.title, crumb.rect);
    }
    if (gfx_->show_total) {
        gfx_->brush->SetColor(D2D1::ColorF(0.93f, 0.93f, 0.94f));
        draw(gfx_->body.get(), total_label(), gfx_->total_rect);
    }

    auto segment = [&](const D2D1_RECT_F& rect, const wchar_t* label, bool active) {
        if (active) {
            D2D1_ROUNDED_RECT rounded{rect, 6.f, 6.f};
            gfx_->brush->SetColor(D2D1::ColorF(0.04f, 0.52f, 1.f));
            target->FillRoundedRectangle(rounded, gfx_->brush.get());
            gfx_->brush->SetColor(D2D1::ColorF(1.f, 1.f, 1.f));
        } else {
            gfx_->brush->SetColor(D2D1::ColorF(0.72f, 0.73f, 0.76f));
        }
        draw(gfx_->button.get(), label, rect);
    };
    segment(gfx_->memory_btn, L"Memory", mode_ == TreemapMode::Memory);
    segment(gfx_->cpu_btn, L"CPU", mode_ == TreemapMode::Cpu);
    if (gfx_->show_stamp) {
        gfx_->brush->SetColor(D2D1::ColorF(0.78f, 0.79f, 0.82f));
        draw(gfx_->body.get(), pause_stamp_, gfx_->pause_stamp);
    }

    auto icon_chrome = [&](const D2D1_RECT_F& rect, bool hot) {
        if (hot) {
            const float cx = (rect.left + rect.right) / 2.f;
            const float cy = (rect.top + rect.bottom) / 2.f;
            D2D1_ELLIPSE ellipse{D2D1::Point2F(cx, cy), 11.f, 11.f};
            gfx_->brush->SetColor(D2D1::ColorF(1.f, 1.f, 1.f, 0.14f));
            target->FillEllipse(ellipse, gfx_->brush.get());
        }
        gfx_->brush->SetColor(hot ? D2D1::ColorF(0.96f, 0.96f, 0.97f) : D2D1::ColorF(0.70f, 0.71f, 0.74f));
    };
    auto icon_button = [&](const D2D1_RECT_F& rect, const wchar_t* glyph, bool hot) {
        icon_chrome(rect, hot);
        if (gfx_->icon_font) {
            draw(gfx_->icon_font.get(), glyph, rect);
        }
    };
    if (burst_) {
        D2D1_ROUNDED_RECT rounded{gfx_->burst_btn, 6.f, 6.f};
        gfx_->brush->SetColor(D2D1::ColorF(1.f, 0.584f, 0.f, 0.32f));
        target->FillRoundedRectangle(rounded, gfx_->brush.get());
        gfx_->brush->SetColor(D2D1::ColorF(1.f, 0.584f, 0.f));
    } else {
        icon_chrome(gfx_->burst_btn, gfx_->hover_burst);
    }
    draw_menu_glyph(target, gfx_->brush.get(), gfx_->burst_btn, L"flame");
    icon_chrome(gfx_->pause_btn, gfx_->hover_pause);
    if (paused_) {
        draw_play_triangle(target, gfx_->brush.get(), gfx_->pause_btn);
    } else {
        draw_pause_bars(target, gfx_->brush.get(), gfx_->pause_btn);
    }
    icon_button(gfx_->search_btn, L"\uE721", gfx_->hover_search || search_);
    icon_button(gfx_->settings_btn, L"\uE713", gfx_->hover_settings);

    if (search_) {
        const D2D1_RECT_F box{12.f, 48.f, gfx_->width - 12.f, 78.f};
        D2D1_ROUNDED_RECT rounded{box, 8.f, 8.f};
        gfx_->brush->SetColor(D2D1::ColorF(0.18f, 0.18f, 0.20f));
        target->FillRoundedRectangle(rounded, gfx_->brush.get());
        const std::wstring shown = filter_.empty() ? L"Filter apps and PIDs" : filter_;
        gfx_->brush->SetColor(filter_.empty() ? D2D1::ColorF(0.55f, 0.56f, 0.60f) : D2D1::ColorF(0.95f, 0.95f, 0.96f));
        draw(gfx_->body.get(), shown, D2D1::RectF(box.left + 10.f, box.top + 4.f, box.right - 10.f, box.bottom - 4.f));
    }

    const std::vector<TileVisual> frames = current_frames();
    if (frames.empty()) {
        const wchar_t* message = L"No processes to show";
        if (!filter_.empty()) {
            message = L"No matching apps";
        } else if (mode_ == TreemapMode::Cpu && !groups_.empty()) {
            message = L"Collecting CPU samples...";
        }
        gfx_->brush->SetColor(D2D1::ColorF(0.75f, 0.76f, 0.78f));
        draw(gfx_->body.get(), message, D2D1::RectF(16.f, gfx_->body_top + 16.f, gfx_->width - 16.f, gfx_->body_top + 48.f));
    }

    for (const TileVisual& frame : frames) {
        if (frame.opacity <= 0.01f) {
            continue;
        }
        const float left_gap = frame.rect.x <= 0.75 ? 0.f : 1.f;
        const float right_gap = frame.rect.x + frame.rect.width >= static_cast<double>(gfx_->width) - 0.75 ? 0.f : 1.f;
        const float bottom_gap =
            frame.rect.y + frame.rect.height >= static_cast<double>(gfx_->height) - 0.75 ? 0.f : 1.f;
        D2D1_RECT_F cell{
            static_cast<float>(frame.rect.x) + left_gap,
            static_cast<float>(frame.rect.y) + 1.f,
            static_cast<float>(frame.rect.x + frame.rect.width) - right_gap,
            static_cast<float>(frame.rect.y + frame.rect.height) - bottom_gap};
        if (cell.right - cell.left < 1.f || cell.bottom - cell.top < 1.f) {
            continue;
        }
        const Rgb rgb = tile_color(frame);
        gfx_->brush->SetColor(D2D1::ColorF(rgb.r, rgb.g, rgb.b, frame.opacity));
        target->FillRectangle(cell, gfx_->brush.get());
        const WatchOutline outline = tile_outline(frame);
        const float width = outline_width(outline);
        if (width > 0.f && frame.opacity > 0.8f) {
            const Rgb ink = ink_for(rgb);
            gfx_->brush->SetColor(D2D1::ColorF(ink.r, ink.g, ink.b, frame.opacity));
            target->DrawRectangle(cell, gfx_->brush.get(), width);
        }
        const bool hot = frame.id == gfx_->hover || frame.id == pinned_;
        if (hot && frame.opacity > 0.8f) {
            D2D1_RECT_F stroke = cell;
            stroke.left += 1.5f;
            stroke.top += 1.5f;
            stroke.right -= 1.5f;
            stroke.bottom -= 1.5f;
            if (stroke.right > stroke.left && stroke.bottom > stroke.top) {
                gfx_->brush->SetColor(D2D1::ColorF(0.04f, 0.52f, 1.f, 0.28f));
                target->FillRectangle(stroke, gfx_->brush.get());
                gfx_->brush->SetColor(D2D1::ColorF(0.04f, 0.52f, 1.f, 0.95f));
                target->DrawRectangle(stroke, gfx_->brush.get(), 3.f);
            }
        }
        const float content_w = cell.right - cell.left - 10.f;
        const float content_h = cell.bottom - cell.top - 8.f;
        if (content_w < 16.f || content_h < 11.f || frame.opacity < 0.35f) {
            continue;
        }
        IDWriteTextFormat* name_format = content_w >= 120.f ? gfx_->name12.get() : gfx_->name11.get();
        IDWriteTextFormat* value_format = content_w >= 120.f ? gfx_->value11.get() : gfx_->value10.get();
        std::wstring title = frame.name;
        if (frame.process_count > 1 && name_format != nullptr && gfx_->write) {
            const std::wstring counted = frame.name + L"  \u00B7  " + std::to_wstring(frame.process_count);
            ComPtr<IDWriteTextLayout> layout;
            if (SUCCEEDED(gfx_->write->CreateTextLayout(
                    counted.c_str(), static_cast<UINT32>(counted.size()), name_format, 4000.f, 30.f, layout.put()))) {
                DWRITE_TEXT_METRICS metrics{};
                layout->GetMetrics(&metrics);
                if (metrics.width <= content_w) {
                    title = counted;
                }
            }
        }
        const Rgb label = ink_for(rgb);
        const D2D1_COLOR_F ink = D2D1::ColorF(label.r, label.g, label.b, frame.opacity);
        gfx_->brush->SetColor(ink);
        draw(name_format, title, D2D1::RectF(cell.left + 5.f, cell.top + 3.f, cell.right - 5.f, cell.top + 20.f));
        if (content_h >= 26.f && content_w >= 28.f) {
            draw(value_format, frame.value_text, D2D1::RectF(cell.left + 5.f, cell.top + 18.f, cell.right - 5.f, cell.bottom - 3.f));
        }
    }

    if (!gfx_->hover.empty()) {
        const TileVisual* hovered = nullptr;
        for (const TileVisual& frame : frames) {
            if (frame.id == gfx_->hover && frame.opacity > 0.5f) {
                hovered = &frame;
            }
        }
        if (hovered != nullptr && gfx_->body && gfx_->write) {
            std::wstring tip = hovered->name + L"  " + hovered->value_text + L"  \u00B7  "
                + std::to_wstring(static_cast<int>(std::lround(hovered->share))) + L"% of total";
            if (hovered->process_count > 1) {
                tip += L"  \u00B7  ";
                tip += std::to_wstring(hovered->process_count);
                tip += L" processes";
            }
            if (!hovered->is_other && hovered->pids.size() == 1) {
                tip += L"  \u00B7  PID ";
                tip += std::to_wstring(hovered->pids.front());
            }
            ComPtr<IDWriteTextLayout> layout;
            if (SUCCEEDED(gfx_->write->CreateTextLayout(
                    tip.c_str(), static_cast<UINT32>(tip.size()), gfx_->body.get(), 360.f, 80.f, layout.put()))) {
                layout->SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP);
                DWRITE_TEXT_METRICS metrics{};
                layout->GetMetrics(&metrics);
                const float tip_w = metrics.width + 16.f;
                const float tip_h = metrics.height + 12.f;
                float left = gfx_->mouse_x + 14.f;
                float top = gfx_->mouse_y + 16.f;
                if (left + tip_w > gfx_->width - 6.f) {
                    left = std::max(6.f, gfx_->mouse_x - tip_w - 8.f);
                }
                if (top + tip_h > gfx_->height - 6.f) {
                    top = std::max(gfx_->body_top, gfx_->mouse_y - tip_h - 8.f);
                }
                const D2D1_RECT_F bubble{left, top, left + tip_w, top + tip_h};
                D2D1_ROUNDED_RECT rounded{bubble, 6.f, 6.f};
                gfx_->brush->SetColor(D2D1::ColorF(0.08f, 0.08f, 0.09f, 0.94f));
                target->FillRoundedRectangle(rounded, gfx_->brush.get());
                gfx_->brush->SetColor(D2D1::ColorF(0.95f, 0.95f, 0.96f));
                target->DrawTextLayout(D2D1::Point2F(left + 8.f, top + 5.f), layout.get(), gfx_->brush.get());
            }
        }
    }

    const HRESULT result = target->EndDraw();
    if (result == D2DERR_RECREATE_TARGET) {
        gfx_->brush.reset();
        gfx_->target.reset();
    }
}

bool TreemapWindow::is_family(HWND hwnd) const {
    const HWND list = list_ ? list_->hwnd() : nullptr;
    const HWND info = inspector_ ? inspector_->hwnd() : nullptr;
    for (int step = 0; hwnd != nullptr && step < 8; ++step) {
        if (hwnd == hwnd_ || hwnd == list || hwnd == info) {
            return true;
        }
        if (is_companion && is_companion(hwnd)) {
            return true;
        }
        HWND next = GetWindow(hwnd, GW_OWNER);
        if (next == nullptr) {
            next = GetParent(hwnd);
        }
        if (next == hwnd) {
            break;
        }
        hwnd = next;
    }
    return false;
}

LRESULT CALLBACK TreemapWindow::proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    TreemapWindow* self = nullptr;
    if (msg == WM_NCCREATE) {
        auto* created = reinterpret_cast<CREATESTRUCTW*>(lp);
        self = static_cast<TreemapWindow*>(created->lpCreateParams);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        if (self != nullptr) {
            self->hwnd_ = hwnd;
        }
    } else {
        self = reinterpret_cast<TreemapWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    }
    if (self == nullptr) {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
    return self->handle(hwnd, msg, wp, lp);
}

LRESULT TreemapWindow::handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
    case WM_NCCALCSIZE:
        if (wp) {
            return 0;
        }
        break;
    case WM_NCHITTEST: {
        POINT point{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        RECT window{};
        GetWindowRect(hwnd, &window);
        const int dpi = static_cast<int>(GetDpiForWindow(hwnd));
        const int scale = dpi == 0 ? 96 : dpi;
        const int border = std::max(6, MulDiv(8, scale, 96));
        const bool left = point.x < window.left + border;
        const bool right = point.x >= window.right - border;
        const bool top = point.y < window.top + border;
        const bool bottom = point.y >= window.bottom - border;
        if (top && left) {
            return HTTOPLEFT;
        }
        if (top && right) {
            return HTTOPRIGHT;
        }
        if (bottom && left) {
            return HTBOTTOMLEFT;
        }
        if (bottom && right) {
            return HTBOTTOMRIGHT;
        }
        if (left) {
            return HTLEFT;
        }
        if (right) {
            return HTRIGHT;
        }
        if (top) {
            return HTTOP;
        }
        if (bottom) {
            return HTBOTTOM;
        }
        POINT client = point;
        ScreenToClient(hwnd, &client);
        const float dip = dpi_scale();
        const float x = static_cast<float>(client.x) / dip;
        const float y = static_cast<float>(client.y) / dip;
        const float toolbar = gfx_ ? gfx_->body_top : kToolbar;
        if (y < toolbar) {
            if (gfx_ != nullptr) {
                if (inside(gfx_->memory_btn, x, y) || inside(gfx_->cpu_btn, x, y) || inside(gfx_->search_btn, x, y)
                    || inside(gfx_->settings_btn, x, y) || inside(gfx_->pause_btn, x, y) || inside(gfx_->burst_btn, x, y)
                    || (gfx_->show_stamp && inside(gfx_->pause_stamp, x, y))) {
                    return HTCLIENT;
                }
                for (const Gfx::Crumb& crumb : gfx_->crumbs) {
                    if (crumb.visible && inside(crumb.rect, x, y)) {
                        return HTCLIENT;
                    }
                }
            }
            if (y < kToolbar) {
                return HTCAPTION;
            }
        }
        return HTCLIENT;
    }
    case WM_NCLBUTTONDBLCLK:
        return 0;
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT:
        paint();
        ValidateRect(hwnd, nullptr);
        return 0;
    case WM_TIMER:
        if (wp == kMotionTimer) {
            if (!motion_ || GetTickCount64() - motion_->started >= kMotionMs) {
                stop_motion();
                rebuild();
            }
            invalidate();
        }
        return 0;
    case WM_SIZE:
        if (gfx_ && gfx_->target && LOWORD(lp) > 0 && HIWORD(lp) > 0) {
            gfx_->target->Resize(D2D1::SizeU(LOWORD(lp), HIWORD(lp)));
        }
        if (!motion_) {
            rebuild();
        }
        invalidate();
        if (!hiding_ && (wp == SIZE_MINIMIZED || wp == SIZE_RESTORED || wp == SIZE_MAXIMIZED) && on_screen_changed) {
            on_screen_changed();
        }
        return 0;
    case WM_DPICHANGED: {
        const auto* suggested = reinterpret_cast<const RECT*>(lp);
        SetWindowPos(
            hwnd,
            nullptr,
            suggested->left,
            suggested->top,
            suggested->right - suggested->left,
            suggested->bottom - suggested->top,
            SWP_NOZORDER | SWP_NOACTIVATE);
        if (gfx_ && gfx_->target) {
            gfx_->target->SetDpi(static_cast<float>(LOWORD(wp)), static_cast<float>(HIWORD(wp)));
        }
        report_size();
        rebuild();
        invalidate();
        return 0;
    }
    case WM_GETMINMAXINFO: {
        auto* info = reinterpret_cast<MINMAXINFO*>(lp);
        const UINT dpi = GetDpiForWindow(hwnd);
        info->ptMinTrackSize.x = MulDiv(520, static_cast<int>(dpi == 0 ? 96 : dpi), 96);
        info->ptMinTrackSize.y = MulDiv(360, static_cast<int>(dpi == 0 ? 96 : dpi), 96);
        return 0;
    }
    case WM_EXITSIZEMOVE:
        report_size();
        return 0;
    case WM_CLOSE:
        hide();
        return 0;
    case WM_ACTIVATE:
        if (LOWORD(wp) == WA_INACTIVE && !(hits_tray && hits_tray()) && !is_family(reinterpret_cast<HWND>(lp))) {
            hide();
        }
        return 0;
    case WM_MOUSEMOVE:
        if (gfx_) {
            const float scale = dpi_scale();
            gfx_->mouse_x = static_cast<float>(GET_X_LPARAM(lp)) / scale;
            gfx_->mouse_y = static_cast<float>(GET_Y_LPARAM(lp)) / scale;
            gfx_->hover_search = inside(gfx_->search_btn, gfx_->mouse_x, gfx_->mouse_y);
            gfx_->hover_settings = inside(gfx_->settings_btn, gfx_->mouse_x, gfx_->mouse_y);
            gfx_->hover_pause = inside(gfx_->pause_btn, gfx_->mouse_x, gfx_->mouse_y);
            gfx_->hover_burst = inside(gfx_->burst_btn, gfx_->mouse_x, gfx_->mouse_y);
            const wchar_t* tip = nullptr;
            if (gfx_->hover_burst) {
                tip = burst_ ? kBurstOnTip : kBurstOffTip;
            } else if (gfx_->hover_pause) {
                tip = paused_ ? kResumeTip : kPauseTip;
            }
            track_tooltip(tip);
            std::wstring hover;
            const std::vector<TileVisual> frames = current_frames();
            for (auto it = frames.rbegin(); it != frames.rend(); ++it) {
                const D2D1_RECT_F rect{
                    static_cast<float>(it->rect.x),
                    static_cast<float>(it->rect.y),
                    static_cast<float>(it->rect.x + it->rect.width),
                    static_cast<float>(it->rect.y + it->rect.height)};
                if (it->opacity > 0.4f && inside(rect, gfx_->mouse_x, gfx_->mouse_y)) {
                    hover = it->id;
                    break;
                }
            }
            gfx_->hover = std::move(hover);
            if (!gfx_->tracking) {
                TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, hwnd, 0};
                TrackMouseEvent(&track);
                gfx_->tracking = true;
            }
            invalidate();
        }
        return 0;
    case WM_MOUSELEAVE:
        if (gfx_) {
            gfx_->hover.clear();
            gfx_->hover_search = false;
            gfx_->hover_settings = false;
            gfx_->hover_pause = false;
            gfx_->hover_burst = false;
            gfx_->tracking = false;
            track_tooltip(nullptr);
            invalidate();
        }
        return 0;
    case WM_RBUTTONUP:
        if (gfx_) {
            const float scale = dpi_scale();
            const float x = static_cast<float>(GET_X_LPARAM(lp)) / scale;
            const float y = static_cast<float>(GET_Y_LPARAM(lp)) / scale;
            const std::vector<TileVisual> frames = current_frames();
            for (auto it = frames.rbegin(); it != frames.rend(); ++it) {
                const D2D1_RECT_F rect{
                    static_cast<float>(it->rect.x),
                    static_cast<float>(it->rect.y),
                    static_cast<float>(it->rect.x + it->rect.width),
                    static_cast<float>(it->rect.y + it->rect.height)};
                if (it->opacity < 0.5f || !inside(rect, x, y)) {
                    continue;
                }
                POINT screen{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
                ClientToScreen(hwnd, &screen);
                show_watch_menu(*it, screen.x, screen.y);
                break;
            }
        }
        return 0;
    case WM_LBUTTONUP:
    case WM_LBUTTONDBLCLK:
        if (gfx_) {
            const float scale = dpi_scale();
            const float x = static_cast<float>(GET_X_LPARAM(lp)) / scale;
            const float y = static_cast<float>(GET_Y_LPARAM(lp)) / scale;
            if (y < gfx_->body_top) {
                if (msg == WM_LBUTTONUP) {
                    if (inside(gfx_->pause_btn, x, y)) {
                        toggle_pause();
                    } else if (inside(gfx_->burst_btn, x, y)) {
                        toggle_burst();
                    } else if (inside(gfx_->memory_btn, x, y)) {
                        choose_mode(TreemapMode::Memory);
                    } else if (inside(gfx_->cpu_btn, x, y)) {
                        choose_mode(TreemapMode::Cpu);
                    } else if (inside(gfx_->search_btn, x, y)) {
                        search_ = !search_;
                        rebuild();
                        invalidate();
                    } else if (inside(gfx_->settings_btn, x, y)) {
                        if (on_settings) {
                            on_settings();
                        }
                    } else {
                        for (const Gfx::Crumb& crumb : gfx_->crumbs) {
                            if (!crumb.visible || !inside(crumb.rect, x, y)) {
                                continue;
                            }
                            if (crumb.action == 0 && page_offset_ > 0) {
                                set_page(0, false);
                            }
                            break;
                        }
                    }
                }
                return 0;
            }
            const std::vector<TileVisual> frames = current_frames();
            for (auto it = frames.rbegin(); it != frames.rend(); ++it) {
                const D2D1_RECT_F rect{
                    static_cast<float>(it->rect.x),
                    static_cast<float>(it->rect.y),
                    static_cast<float>(it->rect.x + it->rect.width),
                    static_cast<float>(it->rect.y + it->rect.height)};
                if (it->opacity < 0.5f || !inside(rect, x, y)) {
                    continue;
                }
                if (msg == WM_LBUTTONUP) {
                    pinned_ = it->id;
                    invalidate();
                } else if (it->is_other) {
                    set_page(page_offset_ + page_size_, true);
                } else if (!motion_) {
                    open_group(it->id);
                }
                break;
            }
        }
        return 0;
    case WM_XBUTTONDOWN:
        if (HIWORD(wp) == XBUTTON1) {
            go_back();
            return TRUE;
        }
        break;
    case WM_KEYDOWN: {
        const bool control = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
        if (search_) {
            if (wp == VK_ESCAPE) {
                search_ = false;
                set_filter(L"");
                return 0;
            }
            if (wp == VK_BACK) {
                if (control) {
                    set_filter(L"");
                } else if (!filter_.empty()) {
                    std::wstring text = filter_;
                    text.pop_back();
                    set_filter(std::move(text));
                }
                return 0;
            }
            if (control && (wp == 'V' || wp == 'v')) {
                paste_filter();
                return 0;
            }
            return 0;
        }
        if (control && (wp == 'F' || wp == 'f')) {
            search_ = true;
            rebuild();
            invalidate();
            return 0;
        }
        if (wp == VK_ESCAPE) {
            hide();
            return 0;
        }
        if (wp == 'M' || wp == 'm') {
            choose_mode(TreemapMode::Memory);
            return 0;
        }
        if ((wp == 'C' || wp == 'c') && !control) {
            choose_mode(TreemapMode::Cpu);
            return 0;
        }
        if (wp == VK_BACK) {
            go_back();
            return 0;
        }
        if (control && (wp == 'W' || wp == 'w')) {
            hide();
            return 0;
        }
        break;
    }
    case WM_CHAR:
        if (search_ && wp >= 32 && filter_.size() < 64) {
            std::wstring text = filter_;
            text.push_back(static_cast<wchar_t>(wp));
            set_filter(std::move(text));
        }
        return 0;
    case WM_DESTROY:
        release_device();
        return 0;
    default:
        break;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

}  // namespace memtree
