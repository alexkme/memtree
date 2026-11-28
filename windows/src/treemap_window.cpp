#include "treemap_window.h"

#include "format.h"
#include "squarify.h"

#include <d2d1.h>
#include <dwrite.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cwctype>
#include <utility>

namespace memtree {
namespace {

template <typename T>
class ComPtr {
public:
    ComPtr() = default;
    ~ComPtr() { reset(); }
    ComPtr(const ComPtr&) = delete;
    ComPtr& operator=(const ComPtr&) = delete;

    T* get() const { return ptr_; }
    T* operator->() const { return ptr_; }
    explicit operator bool() const { return ptr_ != nullptr; }
    T** put() {
        reset();
        return &ptr_;
    }
    void reset() {
        if (ptr_ != nullptr) {
            ptr_->Release();
            ptr_ = nullptr;
        }
    }

private:
    T* ptr_ = nullptr;
};

struct Rgb {
    float r;
    float g;
    float b;
};

float clampf(float value, float low, float high) {
    return std::max(low, std::min(high, value));
}

void hsl_to_rgb(float h, float s, float l, float& r, float& g, float& b) {
    auto channel = [](float p, float q, float t) {
        if (t < 0) {
            t += 1;
        }
        if (t > 1) {
            t -= 1;
        }
        if (t < 1.f / 6.f) {
            return p + (q - p) * 6.f * t;
        }
        if (t < 0.5f) {
            return q;
        }
        if (t < 2.f / 3.f) {
            return p + (q - p) * (2.f / 3.f - t) * 6.f;
        }
        return p;
    };
    if (s <= 0) {
        r = g = b = l;
        return;
    }
    const float q = l < 0.5f ? l * (1.f + s) : l + s - l * s;
    const float p = 2.f * l - q;
    r = channel(p, q, h + 1.f / 3.f);
    g = channel(p, q, h);
    b = channel(p, q, h - 1.f / 3.f);
}

Rgb color_for(const std::wstring& name, bool other, bool hover) {
    if (other) {
        return hover ? Rgb{0.62f, 0.56f, 0.48f} : Rgb{0.50f, 0.45f, 0.38f};
    }
    unsigned hash = 2166136261u;
    for (wchar_t character : name) {
        const auto folded = static_cast<unsigned>(towlower(character));
        hash ^= folded & 0xffu;
        hash *= 16777619u;
        hash ^= folded >> 8;
        hash *= 16777619u;
    }
    float red = 0;
    float green = 0;
    float blue = 0;
    hsl_to_rgb(static_cast<float>(hash % 18u) / 18.f, 0.50f, hover ? 0.52f : 0.44f, red, green, blue);
    return {red, green, blue};
}

bool contains(const D2D1_RECT_F& rect, float x, float y) {
    return x >= rect.left && x < rect.right && y >= rect.top && y < rect.bottom;
}

bool theme_is_dark() {
    HKEY key = nullptr;
    DWORD light = 1;
    DWORD size = sizeof(light);
    if (RegOpenKeyExW(
            HKEY_CURRENT_USER,
            L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
            0,
            KEY_QUERY_VALUE,
            &key)
        != ERROR_SUCCESS) {
        return false;
    }
    RegQueryValueExW(key, L"AppsUseLightTheme", nullptr, nullptr, reinterpret_cast<BYTE*>(&light), &size);
    RegCloseKey(key);
    return light == 0;
}

const ProcessGroup* find_group(const std::vector<ProcessGroup>& groups, const std::wstring& id) {
    for (const ProcessGroup& group : groups) {
        if (group.id == id) {
            return &group;
        }
    }
    return nullptr;
}

bool matches_filter(const std::wstring& name, const std::vector<std::uint32_t>& pids, const std::wstring& filter) {
    if (filter.empty()) {
        return true;
    }
    if (contains_i(name, filter)) {
        return true;
    }
    for (std::uint32_t pid : pids) {
        if (contains_i(std::to_wstring(pid), filter)) {
            return true;
        }
    }
    return false;
}

}  // namespace

struct TreemapWindow::Gfx {
    struct Visual {
        TreemapItem item;
        D2D1_RECT_F rect{};
    };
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
    ComPtr<IDWriteTextFormat> tile;
    ComPtr<IDWriteTextFormat> value;
    ComPtr<IDWriteTextFormat> button;
    ComPtr<IDWriteInlineObject> ellipsis;
    bool dark = true;
    std::vector<Visual> tiles;
    std::vector<Crumb> crumbs;
    D2D1_RECT_F memory_btn{};
    D2D1_RECT_F cpu_btn{};
    float body_top = 42.f;
    float width = 1.f;
    float height = 1.f;
    std::wstring hover;
    float mouse_x = 0;
    float mouse_y = 0;
    bool tracking = false;
};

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

void TreemapWindow::set_groups(std::vector<ProcessGroup> groups) {
    groups_ = std::move(groups);
    if (drilled_ && find_group(groups_, drilled_id_) == nullptr) {
        drilled_ = false;
    }
    invalidate();
}

void TreemapWindow::set_mode(TreemapMode mode) {
    if (mode_ == mode) {
        return;
    }
    mode_ = mode;
    if (!drilled_) {
        page_offset_ = 0;
    }
    invalidate();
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
    if (drilled_) {
        if (const ProcessGroup* group = find_group(groups_, drilled_id_)) {
            if (mode_ == TreemapMode::Memory) {
                return L"Total " + format_bytes(group->memory);
            }
            return L"Total " + format_percent_tenths(group->cpu_known ? group->cpu : 0);
        }
    }
    std::uint64_t memory = 0;
    double cpu = 0;
    for (const ProcessGroup& group : groups_) {
        memory += group.memory;
        if (group.cpu_known) {
            cpu += group.cpu;
        }
    }
    if (mode_ == TreemapMode::Memory) {
        return L"Total " + format_bytes(memory);
    }
    return L"Total " + format_percent_tenths(cpu);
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
        auto make_format = [&](ComPtr<IDWriteTextFormat>& format, float size, DWRITE_FONT_WEIGHT weight, bool center) {
            gfx_->write->CreateTextFormat(
                L"Segoe UI",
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
        make_format(gfx_->title, 13.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, false);
        make_format(gfx_->body, 12.f, DWRITE_FONT_WEIGHT_REGULAR, false);
        make_format(gfx_->tile, 12.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, false);
        make_format(gfx_->value, 11.f, DWRITE_FONT_WEIGHT_REGULAR, false);
        make_format(gfx_->button, 12.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, true);
        if (gfx_->tile) {
            gfx_->write->CreateEllipsisTrimmingSign(gfx_->tile.get(), gfx_->ellipsis.put());
            DWRITE_TRIMMING trimming{};
            trimming.granularity = DWRITE_TRIMMING_GRANULARITY_CHARACTER;
            gfx_->tile->SetTrimming(&trimming, gfx_->ellipsis.get());
            if (gfx_->value) {
                gfx_->value->SetTrimming(&trimming, gfx_->ellipsis.get());
            }
            if (gfx_->title) {
                gfx_->title->SetTrimming(&trimming, gfx_->ellipsis.get());
            }
        }
        gfx_->dark = theme_is_dark();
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
    gfx_->button.reset();
    gfx_->value.reset();
    gfx_->tile.reset();
    gfx_->body.reset();
    gfx_->title.reset();
    gfx_->write.reset();
    gfx_->factory.reset();
    gfx_->tiles.clear();
    gfx_->crumbs.clear();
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
        width_ = MulDiv(760, static_cast<int>(dpi == 0 ? 96 : dpi), 96);
        height_ = MulDiv(520, static_cast<int>(dpi == 0 ? 96 : dpi), 96);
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
    SetForegroundWindow(hwnd_);
    ensure_device();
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
    ShowWindow(hwnd_, SW_HIDE);
    release_device();
    hiding_ = false;
    if (on_visibility) {
        on_visibility(false);
    }
}

void TreemapWindow::destroy() {
    on_mode = nullptr;
    on_visibility = nullptr;
    on_resized = nullptr;
    hits_tray = nullptr;
    if (hwnd_ != nullptr) {
        HWND hwnd = hwnd_;
        hwnd_ = nullptr;
        DestroyWindow(hwnd);
    }
    release_device();
    gfx_.reset();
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

void TreemapWindow::go_back() {
    if (drilled_) {
        drilled_ = false;
        invalidate();
        return;
    }
    if (page_offset_ >= kTreemapPageSize) {
        page_offset_ -= kTreemapPageSize;
        invalidate();
    }
}

void TreemapWindow::page_forward() {
    const unsigned long long now = GetTickCount64();
    if (last_page_ms_ != 0 && now - last_page_ms_ < static_cast<unsigned long long>(GetDoubleClickTime())) {
        return;
    }
    last_page_ms_ = now;
    page_offset_ += kTreemapPageSize;
    invalidate();
}

void TreemapWindow::set_filter(std::wstring text) {
    if (text.size() > 64) {
        text.resize(64);
    }
    filter_ = std::move(text);
    page_offset_ = 0;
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

void TreemapWindow::relayout() {
    ensure_device();
    if (!gfx_ || !gfx_->write || hwnd_ == nullptr) {
        return;
    }
    RECT client{};
    GetClientRect(hwnd_, &client);
    const float scale = dpi_scale();
    gfx_->width = std::max(1.f, static_cast<float>(client.right) / scale);
    gfx_->height = std::max(1.f, static_cast<float>(client.bottom) / scale);
    gfx_->body_top = search_ ? 74.f : 42.f;

    const float button_w = 72.f;
    const float button_h = 24.f;
    const float button_y = (40.f - button_h) / 2.f;
    const float right = gfx_->width - 10.f;
    gfx_->cpu_btn = D2D1::RectF(right - button_w, button_y, right, button_y + button_h);
    gfx_->memory_btn = D2D1::RectF(gfx_->cpu_btn.left - 4.f - button_w, button_y, gfx_->cpu_btn.left - 4.f, button_y + button_h);

    auto measure = [&](IDWriteTextFormat* format, const std::wstring& text) {
        if (format == nullptr || text.empty()) {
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

    gfx_->crumbs.clear();
    gfx_->crumbs.push_back(Gfx::Crumb{L"All apps", 0, {}, false});
    if (page_offset_ > 0) {
        const int start = page_offset_ + 1;
        const int end = page_offset_ + kTreemapPageSize;
        gfx_->crumbs.push_back(
            Gfx::Crumb{L"Other (" + std::to_wstring(start) + L"-" + std::to_wstring(end) + L")", 1, {}, false});
    }
    if (drilled_) {
        std::wstring name = drilled_id_;
        if (const ProcessGroup* group = find_group(groups_, drilled_id_)) {
            name = group->name;
        }
        gfx_->crumbs.push_back(Gfx::Crumb{name, 2, {}, false});
    }

    const float separator_w = measure(gfx_->title.get(), L"  >  ");
    const float total_w = measure(gfx_->body.get(), total_label());
    const float limit = std::max(12.f, gfx_->memory_btn.left - total_w - 18.f);
    float x = 12.f;
    for (size_t index = 0; index < gfx_->crumbs.size(); ++index) {
        if (index > 0) {
            x += separator_w;
        }
        const float text_w = measure(gfx_->title.get(), gfx_->crumbs[index].title);
        if (x + text_w > limit && index > 0) {
            break;
        }
        gfx_->crumbs[index].rect = D2D1::RectF(x, 0.f, x + text_w, 40.f);
        gfx_->crumbs[index].visible = true;
        x += text_w;
    }

    std::vector<TreemapItem> items;
    if (drilled_) {
        if (const ProcessGroup* group = find_group(groups_, drilled_id_)) {
            for (const ProcessRecord& member : group->members) {
                const double value = mode_ == TreemapMode::Memory ? static_cast<double>(member.memory)
                                                                  : (member.cpu_known ? member.cpu : 0.0);
                if (value <= 0) {
                    continue;
                }
                TreemapItem item;
                item.id = L"pid:" + std::to_wstring(member.pid);
                item.name = member.name + L" (" + std::to_wstring(member.pid) + L")";
                item.pids.push_back(member.pid);
                if (!matches_filter(item.name, item.pids, filter_)) {
                    continue;
                }
                item.value = value;
                item.process_count = 1;
                item.memory = member.memory;
                item.cpu = member.cpu;
                item.cpu_known = member.cpu_known;
                items.push_back(std::move(item));
            }
            std::sort(items.begin(), items.end(), [](const TreemapItem& left, const TreemapItem& right) {
                if (left.value != right.value) {
                    return left.value > right.value;
                }
                return icmp_i(left.name, right.name) < 0;
            });
        }
    } else {
        std::vector<TreemapItem> ranked = items_from_groups(groups_, mode_);
        if (!filter_.empty()) {
            std::vector<TreemapItem> filtered;
            for (TreemapItem& item : ranked) {
                if (matches_filter(item.name, item.pids, filter_)) {
                    filtered.push_back(std::move(item));
                }
            }
            ranked = std::move(filtered);
        }
        if (page_offset_ > 0 && static_cast<size_t>(page_offset_) >= ranked.size()) {
            page_offset_ = 0;
        }
        items = page_items(ranked, page_offset_, kTreemapPageSize);
    }

    gfx_->tiles.clear();
    const float body_height = gfx_->height - gfx_->body_top - 4.f;
    if (body_height < 8.f || items.empty()) {
        return;
    }
    std::vector<std::pair<std::wstring, double>> values;
    values.reserve(items.size());
    for (const TreemapItem& item : items) {
        values.emplace_back(item.id, item.value);
    }
    const TreemapRect bounds{2.0, static_cast<double>(gfx_->body_top), static_cast<double>(gfx_->width - 4.f), static_cast<double>(body_height)};
    const std::vector<LaidOutTile> laid = squarify(values, bounds);
    for (const LaidOutTile& tile : laid) {
        const auto found = std::find_if(items.begin(), items.end(), [&](const TreemapItem& item) { return item.id == tile.id; });
        if (found == items.end()) {
            continue;
        }
        Gfx::Visual visual;
        visual.item = *found;
        visual.rect = D2D1::RectF(
            static_cast<float>(tile.rect.x),
            static_cast<float>(tile.rect.y),
            static_cast<float>(tile.rect.x + tile.rect.width),
            static_cast<float>(tile.rect.y + tile.rect.height));
        gfx_->tiles.push_back(std::move(visual));
    }
}

void TreemapWindow::paint() {
    ensure_device();
    if (!gfx_ || !gfx_->target || !gfx_->brush) {
        return;
    }
    relayout();
    ID2D1HwndRenderTarget* target = gfx_->target.get();
    target->BeginDraw();
    const bool dark = gfx_->dark;
    gfx_->brush->SetColor(dark ? D2D1::ColorF(0.11f, 0.11f, 0.12f) : D2D1::ColorF(0.96f, 0.96f, 0.95f));
    target->FillRectangle(D2D1::RectF(0, 0, gfx_->width, gfx_->height), gfx_->brush.get());
    gfx_->brush->SetColor(dark ? D2D1::ColorF(0.15f, 0.15f, 0.16f) : D2D1::ColorF(0.93f, 0.93f, 0.92f));
    target->FillRectangle(D2D1::RectF(0, 0, gfx_->width, gfx_->body_top), gfx_->brush.get());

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

    const float crumb_r = dark ? 0.55f : 0.38f;
    const float crumb_active = dark ? 0.94f : 0.12f;
    for (size_t index = 0; index < gfx_->crumbs.size(); ++index) {
        const Gfx::Crumb& crumb = gfx_->crumbs[index];
        if (!crumb.visible) {
            continue;
        }
        if (index > 0) {
            gfx_->brush->SetColor(D2D1::ColorF(crumb_r, crumb_r, crumb_r));
            const D2D1_RECT_F separator{
                crumb.rect.left - 28.f,
                0.f,
                crumb.rect.left,
                40.f};
            draw(gfx_->title.get(), L"  >  ", separator);
        }
        const bool current = index + 1 == gfx_->crumbs.size();
        const float tone = current ? crumb_active : crumb_r;
        gfx_->brush->SetColor(D2D1::ColorF(tone, tone, tone));
        draw(gfx_->title.get(), crumb.title, crumb.rect);
    }

    const std::wstring total = total_label();
    gfx_->brush->SetColor(dark ? D2D1::ColorF(0.82f, 0.84f, 0.86f) : D2D1::ColorF(0.20f, 0.22f, 0.24f));
    draw(
        gfx_->body.get(),
        total,
        D2D1::RectF(gfx_->memory_btn.left - 220.f, 8.f, gfx_->memory_btn.left - 10.f, 32.f));

    auto draw_button = [&](const D2D1_RECT_F& rect, const wchar_t* label, bool active) {
        D2D1_ROUNDED_RECT rounded{rect, 5.f, 5.f};
        if (active) {
            gfx_->brush->SetColor(D2D1::ColorF(0.24f, 0.45f, 0.78f));
            target->FillRoundedRectangle(rounded, gfx_->brush.get());
            gfx_->brush->SetColor(D2D1::ColorF(1.f, 1.f, 1.f));
        } else {
            gfx_->brush->SetColor(dark ? D2D1::ColorF(0.30f, 0.32f, 0.34f) : D2D1::ColorF(0.82f, 0.82f, 0.80f));
            target->FillRoundedRectangle(rounded, gfx_->brush.get());
            gfx_->brush->SetColor(dark ? D2D1::ColorF(0.86f, 0.86f, 0.88f) : D2D1::ColorF(0.20f, 0.20f, 0.22f));
        }
        draw(gfx_->button.get(), label, rect);
    };
    draw_button(gfx_->memory_btn, L"Memory", mode_ == TreemapMode::Memory);
    draw_button(gfx_->cpu_btn, L"CPU", mode_ == TreemapMode::Cpu);

    if (search_) {
        const D2D1_RECT_F box{10.f, 44.f, gfx_->width - 10.f, 70.f};
        D2D1_ROUNDED_RECT rounded{box, 5.f, 5.f};
        gfx_->brush->SetColor(dark ? D2D1::ColorF(0.20f, 0.21f, 0.23f) : D2D1::ColorF(1.f, 1.f, 1.f));
        target->FillRoundedRectangle(rounded, gfx_->brush.get());
        gfx_->brush->SetColor(dark ? D2D1::ColorF(0.45f, 0.48f, 0.52f) : D2D1::ColorF(0.70f, 0.72f, 0.74f));
        target->DrawRoundedRectangle(rounded, gfx_->brush.get(), 1.f);
        const std::wstring shown = filter_.empty() ? L"Filter apps and PIDs" : filter_;
        gfx_->brush->SetColor(
            filter_.empty() ? D2D1::ColorF(0.55f, 0.57f, 0.60f)
                            : (dark ? D2D1::ColorF(0.95f, 0.95f, 0.96f) : D2D1::ColorF(0.10f, 0.10f, 0.12f)));
        draw(gfx_->body.get(), shown, D2D1::RectF(box.left + 8.f, box.top + 2.f, box.right - 8.f, box.bottom - 2.f));
    }

    if (gfx_->tiles.empty()) {
        const wchar_t* message = L"No processes to show";
        if (!filter_.empty()) {
            message = L"No matching apps";
        } else if (mode_ == TreemapMode::Cpu && !groups_.empty()) {
            message = L"Collecting CPU samples...";
        }
        gfx_->brush->SetColor(dark ? D2D1::ColorF(0.75f, 0.76f, 0.78f) : D2D1::ColorF(0.30f, 0.32f, 0.34f));
        draw(
            gfx_->body.get(),
            message,
            D2D1::RectF(16.f, gfx_->body_top + 16.f, gfx_->width - 16.f, gfx_->body_top + 48.f));
    }

    for (const Gfx::Visual& visual : gfx_->tiles) {
        D2D1_RECT_F cell = visual.rect;
        cell.left += 1.f;
        cell.top += 1.f;
        cell.right -= 1.f;
        cell.bottom -= 1.f;
        const float cell_w = cell.right - cell.left;
        const float cell_h = cell.bottom - cell.top;
        if (cell_w < 1.f || cell_h < 1.f) {
            continue;
        }
        const bool hover = visual.item.id == gfx_->hover;
        const Rgb rgb = color_for(visual.item.name, visual.item.is_other, hover);
        const float radius = clampf(std::min(cell_w, cell_h) / 5.f, 1.f, 6.f);
        D2D1_ROUNDED_RECT rounded{cell, radius, radius};
        gfx_->brush->SetColor(D2D1::ColorF(rgb.r, rgb.g, rgb.b));
        target->FillRoundedRectangle(rounded, gfx_->brush.get());
        if (hover) {
            gfx_->brush->SetColor(D2D1::ColorF(1.f, 1.f, 1.f, 0.85f));
            target->DrawRoundedRectangle(rounded, gfx_->brush.get(), 1.5f);
        }
        if (cell_w < 36.f || cell_h < 20.f) {
            continue;
        }
        std::wstring name = visual.item.name;
        if (visual.item.process_count > 1) {
            name += L" \u00B7 ";
            name += std::to_wstring(visual.item.process_count);
        }
        gfx_->brush->SetColor(D2D1::ColorF(1.f, 1.f, 1.f));
        draw(gfx_->tile.get(), name, D2D1::RectF(cell.left + 6.f, cell.top + 4.f, cell.right - 6.f, cell.top + 22.f));
        if (cell_h >= 38.f && cell_w >= 40.f) {
            const std::wstring value = mode_ == TreemapMode::Memory ? format_bytes(visual.item.memory)
                                                                    : format_percent_tenths(visual.item.value);
            gfx_->brush->SetColor(D2D1::ColorF(1.f, 1.f, 1.f, 0.88f));
            draw(gfx_->value.get(), value, D2D1::RectF(cell.left + 6.f, cell.top + 20.f, cell.right - 6.f, cell.bottom - 4.f));
        }
    }

    if (!gfx_->hover.empty()) {
        const Gfx::Visual* hovered = nullptr;
        for (const Gfx::Visual& visual : gfx_->tiles) {
            if (visual.item.id == gfx_->hover) {
                hovered = &visual;
            }
        }
        if (hovered != nullptr) {
            std::wstring tip = hovered->item.name;
            tip += L"\n";
            tip += format_bytes(hovered->item.memory);
            tip += L"    CPU ";
            tip += hovered->item.cpu_known ? format_percent_tenths(hovered->item.cpu) : L"--";
            if (hovered->item.process_count > 1) {
                tip += L"\n";
                tip += std::to_wstring(hovered->item.process_count);
                tip += L" processes";
            }
            if (!hovered->item.is_other && !hovered->item.pids.empty() && hovered->item.pids.size() <= 8) {
                tip += hovered->item.pids.size() == 1 ? L"\nPID " : L"\nPIDs: ";
                for (size_t index = 0; index < hovered->item.pids.size(); ++index) {
                    if (index > 0) {
                        tip += L", ";
                    }
                    tip += std::to_wstring(hovered->item.pids[index]);
                }
            }
            ComPtr<IDWriteTextLayout> layout;
            if (gfx_->body
                && SUCCEEDED(gfx_->write->CreateTextLayout(
                    tip.c_str(), static_cast<UINT32>(tip.size()), gfx_->body.get(), 280.f, 220.f, layout.put()))) {
                layout->SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP);
                DWRITE_TEXT_METRICS metrics{};
                layout->GetMetrics(&metrics);
                const float tip_w = metrics.width + 16.f;
                const float tip_h = metrics.height + 12.f;
                float left = gfx_->mouse_x + 14.f;
                float top = gfx_->mouse_y + 18.f;
                if (left + tip_w > gfx_->width - 6.f) {
                    left = std::max(6.f, gfx_->mouse_x - tip_w - 8.f);
                }
                if (top + tip_h > gfx_->height - 6.f) {
                    top = std::max(gfx_->body_top, gfx_->mouse_y - tip_h - 8.f);
                }
                const D2D1_RECT_F bubble{left, top, left + tip_w, top + tip_h};
                D2D1_ROUNDED_RECT rounded{bubble, 5.f, 5.f};
                gfx_->brush->SetColor(D2D1::ColorF(0.08f, 0.08f, 0.09f, 0.94f));
                target->FillRoundedRectangle(rounded, gfx_->brush.get());
                gfx_->brush->SetColor(D2D1::ColorF(0.95f, 0.95f, 0.96f));
                target->DrawTextLayout(
                    D2D1::Point2F(left + 8.f, top + 5.f), layout.get(), gfx_->brush.get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
            }
        }
    }

    const HRESULT result = target->EndDraw();
    if (result == D2DERR_RECREATE_TARGET) {
        gfx_->brush.reset();
        gfx_->target.reset();
    }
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
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT:
        paint();
        ValidateRect(hwnd, nullptr);
        return 0;
    case WM_SIZE:
        if (gfx_ && gfx_->target && LOWORD(lp) > 0 && HIWORD(lp) > 0) {
            gfx_->target->Resize(D2D1::SizeU(LOWORD(lp), HIWORD(lp)));
        }
        invalidate();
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
        invalidate();
        return 0;
    }
    case WM_GETMINMAXINFO: {
        auto* info = reinterpret_cast<MINMAXINFO*>(lp);
        const UINT dpi = GetDpiForWindow(hwnd);
        info->ptMinTrackSize.x = MulDiv(360, static_cast<int>(dpi == 0 ? 96 : dpi), 96);
        info->ptMinTrackSize.y = MulDiv(280, static_cast<int>(dpi == 0 ? 96 : dpi), 96);
        return 0;
    }
    case WM_EXITSIZEMOVE:
        report_size();
        return 0;
    case WM_CLOSE:
        hide();
        return 0;
    case WM_ACTIVATE:
        if (LOWORD(wp) == WA_INACTIVE && !(hits_tray && hits_tray())) {
            hide();
        }
        return 0;
    case WM_MOUSEMOVE:
        if (gfx_) {
            const float scale = dpi_scale();
            gfx_->mouse_x = static_cast<float>(GET_X_LPARAM(lp)) / scale;
            gfx_->mouse_y = static_cast<float>(GET_Y_LPARAM(lp)) / scale;
            relayout();
            std::wstring hover;
            for (auto it = gfx_->tiles.rbegin(); it != gfx_->tiles.rend(); ++it) {
                if (contains(it->rect, gfx_->mouse_x, gfx_->mouse_y)) {
                    hover = it->item.id;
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
            gfx_->tracking = false;
            invalidate();
        }
        return 0;
    case WM_LBUTTONUP:
    case WM_LBUTTONDBLCLK:
        if (gfx_) {
            relayout();
            const float scale = dpi_scale();
            const float x = static_cast<float>(GET_X_LPARAM(lp)) / scale;
            const float y = static_cast<float>(GET_Y_LPARAM(lp)) / scale;
            if (y < gfx_->body_top) {
                if (msg == WM_LBUTTONUP) {
                    if (contains(gfx_->memory_btn, x, y)) {
                        choose_mode(TreemapMode::Memory);
                    } else if (contains(gfx_->cpu_btn, x, y)) {
                        choose_mode(TreemapMode::Cpu);
                    } else {
                        for (const Gfx::Crumb& crumb : gfx_->crumbs) {
                            if (crumb.visible && crumb.action < 2 && contains(crumb.rect, x, y)) {
                                if (crumb.action == 0) {
                                    page_offset_ = 0;
                                    drilled_ = false;
                                } else {
                                    drilled_ = false;
                                }
                                invalidate();
                                break;
                            }
                        }
                    }
                }
                return 0;
            }
            for (auto it = gfx_->tiles.rbegin(); it != gfx_->tiles.rend(); ++it) {
                if (!contains(it->rect, x, y)) {
                    continue;
                }
                if (it->item.is_other) {
                    if (msg == WM_LBUTTONUP) {
                        page_forward();
                    }
                } else if (msg == WM_LBUTTONDBLCLK && !drilled_) {
                    drilled_id_ = it->item.id;
                    drilled_ = true;
                    invalidate();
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
