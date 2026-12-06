#include "settings_window.h"

#include "com_ptr.h"
#include "format.h"
#include "glyphs.h"
#include "resource.h"
#include "treemap_style.h"
#include "watch_disc.h"
#include "version.h"
#include "window_chrome.h"

#include <commctrl.h>
#include <d2d1.h>
#include <dwrite.h>
#include <objidl.h>
#include <shellapi.h>
#include <wincodec.h>
#include <windowsx.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>

namespace memtree {
namespace {

constexpr wchar_t kClass[] = L"MemtreeSettings";
constexpr float kWidth = 460.f;
constexpr float kMargin = 20.f;
constexpr float kLabelW = 72.f;
constexpr float kControlX = kMargin + kLabelW + 12.f;
constexpr float kNoteW = 320.f;
// Icon above the label, like the macOS toolbar. 36px clips that stack.
constexpr float kTabH = 44.f;
constexpr float kTabPadTop = 4.f;
constexpr float kTabIcon = 18.f;
constexpr float kTabGap = 1.f;
constexpr float kTabLabel = 16.f;
constexpr int kIconColumns = 6;
constexpr wchar_t kWatchEmpty[] = L"No watched groups. Right-click a treemap tile.";

constexpr int kAboutTab = 0;
constexpr int kTrayTab = 1;
constexpr int kGeneralTab = 2;
constexpr int kTreemapTab = 3;

constexpr wchar_t kAboutIntro[] =
    L"A tiny Windows tray memory and CPU monitor, with a per-app treemap and a scriptable CLI.";
constexpr wchar_t kAreaNote[] =
    L"Shown sizes and percents stay the same. Higher values shrink large tiles and grow small ones.";
constexpr wchar_t kShortcutNote[] =
    L"Opens the treemap, like a tray icon click. No shortcut until you set one. Delete or Clear turns it off.";
constexpr wchar_t kAnimationNote[] =
    L"A quarter-second move when drilling, going back, or refreshing. Off when animations are turned off in Windows. Switching Memory and CPU does not move.";
constexpr wchar_t kColorsNote[] =
    L"Category uses one color per kind. Distinct keeps a stable color for each group. Current with Category matches the original colors.";
constexpr wchar_t kUpdateNote[] = L"Asks GitHub for the latest release. Nothing is downloaded or installed.";
constexpr wchar_t kLoginNote[] = L"Registers a logon task that runs elevated, with no UAC prompt.";
constexpr wchar_t kConflictNote[] = L"That shortcut is already in use.";

bool inside(const D2D1_RECT_F& rect, float x, float y) {
    return x >= rect.left && x < rect.right && y >= rect.top && y < rect.bottom;
}

D2D1_RECT_F union_rect(const D2D1_RECT_F* rects, int count) {
    D2D1_RECT_F all = rects[0];
    for (int index = 1; index < count; ++index) {
        all.left = std::min(all.left, rects[index].left);
        all.top = std::min(all.top, rects[index].top);
        all.right = std::max(all.right, rects[index].right);
        all.bottom = std::max(all.bottom, rects[index].bottom);
    }
    return all;
}

double snap_value(double value, double minimum, double maximum) {
    value = std::min(maximum, std::max(minimum, value));
    const double snapped = std::round(value * 100.0) / 100.0;
    return std::min(maximum, std::max(minimum, snapped));
}

// The Area control shows min + max - exponent, so moving right (a bigger shown
// number) shrinks large tiles and grows small ones. The stored exponent is unchanged.
double area_control_value(double exponent) {
    return snap_value(kAreaExponentMin + kAreaExponentMax - exponent, kAreaExponentMin, kAreaExponentMax);
}

double area_exponent_from_control(double value) {
    return snap_value(kAreaExponentMin + kAreaExponentMax - value, kAreaExponentMin, kAreaExponentMax);
}

bool modifier_key(unsigned short key) {
    switch (key) {
    case VK_SHIFT:
    case VK_LSHIFT:
    case VK_RSHIFT:
    case VK_CONTROL:
    case VK_LCONTROL:
    case VK_RCONTROL:
    case VK_MENU:
    case VK_LMENU:
    case VK_RMENU:
    case VK_LWIN:
    case VK_RWIN:
        return true;
    default:
        return false;
    }
}

}  // namespace

struct SettingsWindow::Gfx {
    ComPtr<ID2D1Factory> factory;
    ComPtr<IDWriteFactory> write;
    ComPtr<ID2D1HwndRenderTarget> target;
    ComPtr<ID2D1SolidColorBrush> brush;
    ComPtr<IDWriteTextFormat> heading;
    ComPtr<IDWriteTextFormat> label;
    ComPtr<IDWriteTextFormat> text;
    ComPtr<IDWriteTextFormat> note;
    ComPtr<IDWriteTextFormat> button;
    ComPtr<IDWriteTextFormat> value;
    ComPtr<IDWriteTextFormat> field;
    ComPtr<IDWriteTextFormat> center;
    ComPtr<IDWriteTextFormat> icon;
    ComPtr<ID2D1Bitmap> coffee;
    ComPtr<IWICImagingFactory> imaging;

    D2D1_RECT_F show[2]{};
    D2D1_RECT_F refresh[3]{};
    D2D1_RECT_F tiles[5]{};
    std::array<D2D1_RECT_F, kMenuIconChoiceCount> icons{};
    D2D1_RECT_F icon_toggle{};
    D2D1_RECT_F dynamic{};
    D2D1_RECT_F animation{};
    D2D1_RECT_F updates{};
    D2D1_RECT_F notify{};
    D2D1_RECT_F startup{};
    D2D1_RECT_F factor{};
    D2D1_RECT_F area{};
    D2D1_RECT_F factor_value{};
    D2D1_RECT_F area_value{};
    D2D1_RECT_F shortcut{};
    D2D1_RECT_F clear{};
    D2D1_RECT_F coffee_button{};
    D2D1_RECT_F tabs[4]{};
    D2D1_RECT_F palette[6]{};
    D2D1_RECT_F color_mode[2]{};
    D2D1_RECT_F watch_color[8]{};
    D2D1_RECT_F watch_delete[8]{};
    D2D1_RECT_F area_label{};
    D2D1_RECT_F shortcut_label{};
    D2D1_RECT_F animation_label{};
    D2D1_RECT_F colors_label{};
    D2D1_RECT_F about_title{};
    D2D1_RECT_F about_version{};
    D2D1_RECT_F about_intro{};
    int watch_rows = 0;
    D2D1_RECT_F thumb{};
    float content_height = 0;
    float view_w = kWidth;
    float view_h = 640;
    float note_updates = 32;
    float note_login = 32;
    float about_intro_h = 34;
    float coffee_height = 40;
    bool scrollbar = false;
};

SettingsWindow::SettingsWindow() = default;

SettingsWindow::~SettingsWindow() {
    destroy();
}

bool SettingsWindow::visible() const {
    return hwnd_ != nullptr && IsWindowVisible(hwnd_) != FALSE;
}

float SettingsWindow::viewport() const {
    if (!gfx_) {
        return 1.f;
    }
    return std::max(1.f, gfx_->view_h - kTabH);
}

float SettingsWindow::scale() const {
    const UINT dpi = hwnd_ != nullptr ? GetDpiForWindow(hwnd_) : 96;
    return std::max(1.f, static_cast<float>(dpi == 0 ? 96 : dpi) / 96.f);
}

void SettingsWindow::invalidate() {
    if (hwnd_ != nullptr) {
        InvalidateRect(hwnd_, nullptr, FALSE);
    }
}

void SettingsWindow::ensure_created(HINSTANCE instance) {
    instance_ = instance;
    if (hwnd_ != nullptr) {
        return;
    }
    WNDCLASSEXW window_class{};
    window_class.cbSize = sizeof(window_class);
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.lpfnWndProc = &SettingsWindow::proc;
    window_class.hInstance = instance;
    window_class.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    window_class.lpszClassName = kClass;
    if (RegisterClassExW(&window_class) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return;
    }
    hwnd_ = CreateWindowExW(
        0,
        kClass,
        L"Settings",
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        460,
        720,
        nullptr,
        nullptr,
        instance,
        this);
    if (hwnd_ != nullptr) {
        apply_dark_frame(hwnd_);
    }
}

void SettingsWindow::ensure_device() {
    if (hwnd_ == nullptr) {
        return;
    }
    if (!gfx_) {
        gfx_ = std::make_unique<Gfx>();
    }
    if (!gfx_->factory) {
        D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, gfx_->factory.put());
    }
    if (!gfx_->write && gfx_->factory) {
        DWriteCreateFactory(
            DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), reinterpret_cast<IUnknown**>(gfx_->write.put()));
        auto make = [&](ComPtr<IDWriteTextFormat>& format, const wchar_t* family, float size, DWRITE_FONT_WEIGHT weight, DWRITE_TEXT_ALIGNMENT align, DWRITE_PARAGRAPH_ALIGNMENT paragraph, bool wrap) {
            if (!gfx_->write) {
                return;
            }
            gfx_->write->CreateTextFormat(
                family, nullptr, weight, DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, size, L"en-us", format.put());
            if (!format) {
                return;
            }
            format->SetWordWrapping(wrap ? DWRITE_WORD_WRAPPING_WRAP : DWRITE_WORD_WRAPPING_NO_WRAP);
            format->SetTextAlignment(align);
            format->SetParagraphAlignment(paragraph);
        };
        make(gfx_->heading, L"Segoe UI", 13.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_TEXT_ALIGNMENT_LEADING, DWRITE_PARAGRAPH_ALIGNMENT_NEAR, false);
        make(gfx_->label, L"Segoe UI", 13.f, DWRITE_FONT_WEIGHT_REGULAR, DWRITE_TEXT_ALIGNMENT_TRAILING, DWRITE_PARAGRAPH_ALIGNMENT_CENTER, false);
        make(gfx_->text, L"Segoe UI", 13.f, DWRITE_FONT_WEIGHT_REGULAR, DWRITE_TEXT_ALIGNMENT_LEADING, DWRITE_PARAGRAPH_ALIGNMENT_CENTER, false);
        make(gfx_->note, L"Segoe UI", 12.f, DWRITE_FONT_WEIGHT_REGULAR, DWRITE_TEXT_ALIGNMENT_LEADING, DWRITE_PARAGRAPH_ALIGNMENT_NEAR, true);
        make(gfx_->button, L"Segoe UI", 12.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_TEXT_ALIGNMENT_CENTER, DWRITE_PARAGRAPH_ALIGNMENT_CENTER, false);
        make(gfx_->value, L"Consolas", 12.f, DWRITE_FONT_WEIGHT_REGULAR, DWRITE_TEXT_ALIGNMENT_TRAILING, DWRITE_PARAGRAPH_ALIGNMENT_CENTER, false);
        make(gfx_->field, L"Segoe UI", 12.f, DWRITE_FONT_WEIGHT_REGULAR, DWRITE_TEXT_ALIGNMENT_CENTER, DWRITE_PARAGRAPH_ALIGNMENT_CENTER, false);
        make(gfx_->center, L"Segoe UI", 12.f, DWRITE_FONT_WEIGHT_REGULAR, DWRITE_TEXT_ALIGNMENT_CENTER, DWRITE_PARAGRAPH_ALIGNMENT_NEAR, false);
        make(gfx_->icon, L"Segoe MDL2 Assets", 16.f, DWRITE_FONT_WEIGHT_REGULAR, DWRITE_TEXT_ALIGNMENT_CENTER, DWRITE_PARAGRAPH_ALIGNMENT_CENTER, false);
    }
    if (gfx_->target || !gfx_->factory) {
        return;
    }
    RECT client{};
    GetClientRect(hwnd_, &client);
    float dpi = static_cast<float>(GetDpiForWindow(hwnd_));
    if (dpi < 1.f) {
        dpi = 96.f;
    }
    const auto properties = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT, D2D1::PixelFormat(DXGI_FORMAT_UNKNOWN, D2D1_ALPHA_MODE_UNKNOWN), dpi, dpi);
    const auto hwnd_properties = D2D1::HwndRenderTargetProperties(
        hwnd_,
        D2D1::SizeU(
            client.right > 0 ? static_cast<UINT>(client.right) : 1u,
            client.bottom > 0 ? static_cast<UINT>(client.bottom) : 1u));
    if (FAILED(gfx_->factory->CreateHwndRenderTarget(properties, hwnd_properties, gfx_->target.put()))) {
        return;
    }
    gfx_->target->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    gfx_->target->CreateSolidColorBrush(D2D1::ColorF(1.f, 1.f, 1.f), gfx_->brush.put());
}

void SettingsWindow::release_device() {
    if (tooltip_ != nullptr) {
        DestroyWindow(tooltip_);
        tooltip_ = nullptr;
        tooltip_text_.clear();
    }
    coffee_tried_ = false;
    if (!gfx_) {
        return;
    }
    gfx_->coffee.reset();
    gfx_->imaging.reset();
    gfx_->brush.reset();
    gfx_->target.reset();
    gfx_->icon.reset();
    gfx_->center.reset();
    gfx_->field.reset();
    gfx_->value.reset();
    gfx_->button.reset();
    gfx_->note.reset();
    gfx_->text.reset();
    gfx_->label.reset();
    gfx_->heading.reset();
    gfx_->write.reset();
    gfx_->factory.reset();
}

void SettingsWindow::load_coffee() {
    if (coffee_tried_ || !gfx_ || !gfx_->target || instance_ == nullptr) {
        return;
    }
    coffee_tried_ = true;
    HRSRC resource = FindResourceW(instance_, MAKEINTRESOURCEW(IDR_BMC_BUTTON), RT_RCDATA);
    if (resource == nullptr) {
        return;
    }
    HGLOBAL loaded = LoadResource(instance_, resource);
    const DWORD size = SizeofResource(instance_, resource);
    const void* bytes = loaded != nullptr ? LockResource(loaded) : nullptr;
    if (bytes == nullptr || size == 0) {
        return;
    }
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, size);
    if (memory == nullptr) {
        return;
    }
    void* dest = GlobalLock(memory);
    if (dest == nullptr) {
        GlobalFree(memory);
        return;
    }
    std::memcpy(dest, bytes, size);
    GlobalUnlock(memory);
    IStream* stream = nullptr;
    if (FAILED(CreateStreamOnHGlobal(memory, TRUE, &stream))) {
        GlobalFree(memory);
        return;
    }
    IWICImagingFactory* factory = nullptr;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)))) {
        stream->Release();
        return;
    }
    gfx_->imaging.adopt(factory);
    IWICBitmapDecoder* decoder = nullptr;
    const HRESULT decoded = factory->CreateDecoderFromStream(stream, nullptr, WICDecodeMetadataCacheOnLoad, &decoder);
    stream->Release();
    if (FAILED(decoded) || decoder == nullptr) {
        return;
    }
    IWICBitmapFrameDecode* frame = nullptr;
    decoder->GetFrame(0, &frame);
    decoder->Release();
    if (frame == nullptr) {
        return;
    }
    IWICFormatConverter* converter = nullptr;
    if (FAILED(factory->CreateFormatConverter(&converter)) || converter == nullptr) {
        frame->Release();
        return;
    }
    converter->Initialize(frame, GUID_WICPixelFormat32bppPBGRA, WICBitmapDitherTypeNone, nullptr, 0.f, WICBitmapPaletteTypeCustom);
    frame->Release();
    UINT width = 0;
    UINT height = 0;
    converter->GetSize(&width, &height);
    if (width > 0 && height > 0) {
        gfx_->coffee_height = 188.f * static_cast<float>(height) / static_cast<float>(width);
    }
    ID2D1Bitmap* bitmap = nullptr;
    gfx_->target->CreateBitmapFromWicBitmap(converter, nullptr, &bitmap);
    converter->Release();
    if (bitmap != nullptr) {
        gfx_->coffee.adopt(bitmap);
    }
}

float text_width(IDWriteFactory* write, IDWriteTextFormat* format, const wchar_t* text) {
    if (write == nullptr || format == nullptr || text == nullptr) {
        return 40.f;
    }
    ComPtr<IDWriteTextLayout> layout;
    if (FAILED(write->CreateTextLayout(text, static_cast<UINT32>(wcslen(text)), format, 1000.f, 40.f, layout.put()))) {
        return 40.f;
    }
    DWRITE_TEXT_METRICS metrics{};
    layout->GetMetrics(&metrics);
    return metrics.widthIncludingTrailingWhitespace;
}

float text_height(IDWriteFactory* write, IDWriteTextFormat* format, const wchar_t* text, float width, float fallback) {
    if (write == nullptr || format == nullptr || text == nullptr) {
        return fallback;
    }
    ComPtr<IDWriteTextLayout> layout;
    if (FAILED(write->CreateTextLayout(text, static_cast<UINT32>(wcslen(text)), format, width, 400.f, layout.put()))) {
        return fallback;
    }
    DWRITE_TEXT_METRICS metrics{};
    layout->GetMetrics(&metrics);
    return std::max(16.f, metrics.height);
}

void SettingsWindow::layout() {
    ensure_device();
    if (!gfx_ || !gfx_->write) {
        return;
    }
    RECT client{};
    if (hwnd_ != nullptr) {
        GetClientRect(hwnd_, &client);
    }
    const float dip = scale();
    gfx_->view_w = std::max(kWidth, client.right > 0 ? static_cast<float>(client.right) / dip : kWidth);
    gfx_->view_h = std::max(120.f, client.bottom > 0 ? static_cast<float>(client.bottom) / dip : 640.f);
    load_coffee();
    gfx_->about_intro_h = text_height(gfx_->write.get(), gfx_->note.get(), kAboutIntro, kWidth - 2.f * kMargin, 34.f);
    gfx_->note_updates = text_height(gfx_->write.get(), gfx_->note.get(), kUpdateNote, kNoteW, 34.f);
    gfx_->note_login = text_height(gfx_->write.get(), gfx_->note.get(), kLoginNote, kNoteW, 34.f);

    auto segments = [&](D2D1_RECT_F* rects, int count, const wchar_t* const* labels, float y, float height) {
        float x = kControlX;
        for (int index = 0; index < count; ++index) {
            const float width = std::max(36.f, text_width(gfx_->write.get(), gfx_->button.get(), labels[index]) + 18.f);
            rects[index] = D2D1::RectF(x, y, x + width, y + height);
            x += width;
        }
    };
    const wchar_t* show_labels[] = {L"Memory", L"Memory + CPU"};
    const wchar_t* refresh_labels[] = {L"5s", L"8s", L"10s"};
    const wchar_t* tile_labels[] = {L"20", L"40", L"60", L"80", L"100"};
    const wchar_t* mode_labels[] = {L"Category", L"Distinct"};
    const float tab_w = gfx_->view_w / 4.f;
    for (int index = 0; index < 4; ++index) {
        gfx_->tabs[index] = D2D1::RectF(tab_w * static_cast<float>(index), 0.f, tab_w * static_cast<float>(index + 1), kTabH);
    }
    auto clear = [](D2D1_RECT_F& rect) { rect = {}; };
    for (D2D1_RECT_F& rect : gfx_->show) clear(rect);
    for (D2D1_RECT_F& rect : gfx_->refresh) clear(rect);
    for (D2D1_RECT_F& rect : gfx_->tiles) clear(rect);
    for (D2D1_RECT_F& rect : gfx_->icons) clear(rect);
    for (D2D1_RECT_F& rect : gfx_->palette) clear(rect);
    for (D2D1_RECT_F& rect : gfx_->color_mode) clear(rect);
    for (D2D1_RECT_F& rect : gfx_->watch_color) clear(rect);
    for (D2D1_RECT_F& rect : gfx_->watch_delete) clear(rect);
    clear(gfx_->icon_toggle);
    clear(gfx_->dynamic);
    clear(gfx_->factor);
    clear(gfx_->area);
    clear(gfx_->factor_value);
    clear(gfx_->area_value);
    clear(gfx_->shortcut);
    clear(gfx_->clear);
    clear(gfx_->animation);
    clear(gfx_->updates);
    clear(gfx_->notify);
    clear(gfx_->startup);
    clear(gfx_->coffee_button);
    clear(gfx_->area_label);
    clear(gfx_->shortcut_label);
    clear(gfx_->animation_label);
    clear(gfx_->colors_label);
    clear(gfx_->about_title);
    clear(gfx_->about_version);
    clear(gfx_->about_intro);
    gfx_->watch_rows = 0;
    // Hover area for a row label: just the drawn text, which is right-aligned in the label column.
    auto label_rect = [&](const wchar_t* title, float top, float height) {
        const float width = std::min(kLabelW, text_width(gfx_->write.get(), gfx_->label.get(), title));
        return D2D1::RectF(kMargin + kLabelW - width, top, kMargin + kLabelW, top + height);
    };

    float y = 16.f;
    if (tab_ == kGeneralTab) {
        segments(gfx_->show, 2, show_labels, y, 26.f);
        y += 26.f + 10.f;
        segments(gfx_->refresh, 3, refresh_labels, y, 26.f);
        y += 26.f + 16.f;
        gfx_->startup = D2D1::RectF(kControlX, y, kControlX + 180.f, y + 24.f);
        y += 24.f + 4.f;
        y += gfx_->note_login + 16.f;
    } else if (tab_ == kTrayTab) {
        gfx_->icon_toggle = D2D1::RectF(kControlX, y, kControlX + 120.f, y + 24.f);
        y += 24.f + 8.f;
        for (int index = 0; index < kMenuIconChoiceCount; ++index) {
            const int column = index % kIconColumns;
            const int row = index / kIconColumns;
            const float left = kControlX + static_cast<float>(column) * 40.f;
            const float top = y + static_cast<float>(row) * 30.f;
            gfx_->icons[index] = D2D1::RectF(left, top, left + 36.f, top + 26.f);
        }
        const int icon_rows = (kMenuIconChoiceCount + kIconColumns - 1) / kIconColumns;
        y += static_cast<float>(icon_rows) * 30.f + 16.f;
    } else if (tab_ == kTreemapTab) {
        segments(gfx_->tiles, 5, tile_labels, y, 26.f);
        y += 26.f + 10.f;
        gfx_->dynamic = D2D1::RectF(kControlX, y, kControlX + 180.f, y + 24.f);
        y += 24.f + 10.f;
        gfx_->factor = D2D1::RectF(kControlX, y, kControlX + 220.f, y + 26.f);
        gfx_->factor_value = D2D1::RectF(kControlX + 228.f, y, kControlX + 284.f, y + 26.f);
        y += 26.f + 4.f;
        y += 20.f + 8.f;
        gfx_->area = D2D1::RectF(kControlX, y, kControlX + 220.f, y + 26.f);
        gfx_->area_value = D2D1::RectF(kControlX + 228.f, y, kControlX + 284.f, y + 26.f);
        gfx_->area_label = label_rect(L"Area", y, 26.f);
        y += 26.f + 10.f;
        gfx_->shortcut = D2D1::RectF(kControlX, y, kControlX + 168.f, y + 26.f);
        gfx_->shortcut_label = label_rect(L"Shortcut", y, 26.f);
        const float clear_w = std::max(52.f, text_width(gfx_->write.get(), gfx_->button.get(), L"Clear") + 18.f);
        gfx_->clear = D2D1::RectF(gfx_->shortcut.right + 8.f, y, gfx_->shortcut.right + 8.f + clear_w, y + 26.f);
        y += 26.f + 10.f;
        if (hotkey_conflict_) {
            y += 18.f;
        }
        gfx_->animation = D2D1::RectF(kControlX, y, kControlX + 80.f, y + 24.f);
        gfx_->animation_label = label_rect(L"Animation", y, 24.f);
        y += 24.f + 10.f;
        const float palette_w = 56.f;
        for (int index = 0; index < 6; ++index) {
            const float left = kControlX + palette_w * static_cast<float>(index);
            gfx_->palette[index] = D2D1::RectF(left, y, left + palette_w, y + 26.f);
        }
        y += 26.f + 10.f;
        segments(gfx_->color_mode, 2, mode_labels, y, 26.f);
        gfx_->colors_label = label_rect(L"Colors", y, 26.f);
        y += 26.f + 28.f;
        gfx_->watch_rows = std::min(8, static_cast<int>(watches_.size()));
        if (gfx_->watch_rows == 0) {
            y += 36.f;
        }
        for (int index = 0; index < gfx_->watch_rows; ++index) {
            gfx_->watch_color[index] = D2D1::RectF(kControlX + 160.f, y, kControlX + 250.f, y + 24.f);
            gfx_->watch_delete[index] = D2D1::RectF(kControlX + 258.f, y, kControlX + 320.f, y + 24.f);
            y += 28.f;
        }
        if (gfx_->watch_rows >= kWatchLimit) {
            y += 36.f;
        }
        y += 12.f;
    } else {
        gfx_->about_title = D2D1::RectF(kMargin, y, kWidth - kMargin, y + 20.f);
        y += 20.f + 2.f;
        gfx_->about_version = D2D1::RectF(kMargin, y, kWidth - kMargin, y + 18.f);
        y += 18.f + 8.f;
        gfx_->about_intro = D2D1::RectF(kMargin, y, kWidth - kMargin, y + gfx_->about_intro_h);
        y += gfx_->about_intro_h + 18.f;
        gfx_->updates = D2D1::RectF(kControlX, y, kControlX + 160.f, y + 24.f);
        y += 24.f + 4.f;
        y += gfx_->note_updates + 8.f;
        gfx_->notify = D2D1::RectF(kControlX, y, kControlX + 240.f, y + 24.f);
        y += 24.f + 4.f;
        y += 40.f;
        const float coffee_w = 188.f;
        const float coffee_h = gfx_->coffee ? gfx_->coffee_height : 40.f;
        gfx_->coffee_height = coffee_h;
        const float coffee_x = (kWidth - coffee_w) / 2.f;
        gfx_->coffee_button = D2D1::RectF(coffee_x, y, coffee_x + coffee_w, y + coffee_h);
        y += coffee_h + 18.f;
    }
    gfx_->content_height = y;
    clamp_scroll();
}

void SettingsWindow::clamp_scroll() {
    if (!gfx_) {
        scroll_ = 0;
        return;
    }
    const float view = viewport();
    const float max_scroll = std::max(0.f, gfx_->content_height - view);
    scroll_ = std::min(max_scroll, std::max(0.f, scroll_));
    gfx_->scrollbar = max_scroll > 1.f;
    if (!gfx_->scrollbar) {
        gfx_->thumb = {};
        return;
    }
    const float track_h = std::max(1.f, view - 8.f);
    const float thumb_h = std::max(28.f, track_h * view / std::max(view, gfx_->content_height));
    const float travel = std::max(1.f, track_h - thumb_h);
    const float top = kTabH + 4.f + (scroll_ / max_scroll) * travel;
    gfx_->thumb = D2D1::RectF(gfx_->view_w - 10.f, top, gfx_->view_w - 4.f, top + thumb_h);
}

void SettingsWindow::fit_window(UINT dpi, bool place, HWND anchor) {
    if (hwnd_ == nullptr) {
        return;
    }
    if (dpi < 96) {
        dpi = 96;
    }
    if (!gfx_) {
        return;
    }
    const int client_w = MulDiv(static_cast<int>(kWidth), static_cast<int>(dpi), 96);
    int client_h = MulDiv(static_cast<int>(std::ceil(gfx_->content_height + kTabH)), static_cast<int>(dpi), 96);
    HMONITOR monitor = nullptr;
    if (anchor != nullptr) {
        monitor = MonitorFromWindow(anchor, MONITOR_DEFAULTTONEAREST);
    }
    if (monitor == nullptr) {
        monitor = MonitorFromWindow(hwnd_, MONITOR_DEFAULTTONEAREST);
    }
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    GetMonitorInfoW(monitor, &info);
    const int max_h = std::max(200, static_cast<int>(info.rcWork.bottom - info.rcWork.top - 24));
    if (client_h > max_h) {
        client_h = max_h;
    }
    const DWORD style = static_cast<DWORD>(GetWindowLongPtrW(hwnd_, GWL_STYLE));
    const DWORD extended = static_cast<DWORD>(GetWindowLongPtrW(hwnd_, GWL_EXSTYLE));
    RECT rect{0, 0, client_w, client_h};
    AdjustWindowRectExForDpi(&rect, style, FALSE, extended, dpi);
    const int width = rect.right - rect.left;
    const int height = rect.bottom - rect.top;
    int x = 0;
    int y = 0;
    UINT flags = SWP_NOZORDER | SWP_NOACTIVATE;
    if (!place) {
        flags |= SWP_NOMOVE;
    } else {
        RECT frame{};
        GetWindowRect(hwnd_, &frame);
        x = info.rcWork.left + (info.rcWork.right - info.rcWork.left - width) / 2;
        y = info.rcWork.top + (info.rcWork.bottom - info.rcWork.top - height) / 3;
        RECT anchor_rect{};
        if (anchor != nullptr && GetWindowRect(anchor, &anchor_rect) && anchor_rect.right > anchor_rect.left) {
            x = anchor_rect.left + ((anchor_rect.right - anchor_rect.left) - width) / 2;
            y = anchor_rect.top + MulDiv(48, static_cast<int>(dpi), 96);
        }
        if (x < info.rcWork.left) {
            x = info.rcWork.left;
        }
        if (y < info.rcWork.top) {
            y = info.rcWork.top;
        }
        if (x + width > info.rcWork.right) {
            x = info.rcWork.right - width;
        }
        if (y + height > info.rcWork.bottom) {
            y = info.rcWork.bottom - height;
        }
        (void)frame;
    }
    SetWindowPos(hwnd_, nullptr, x, y, width, height, flags);
}

void SettingsWindow::show(HINSTANCE instance, HWND anchor, const State& state) {
    ensure_created(instance);
    if (hwnd_ == nullptr) {
        return;
    }
    applying_ = true;
    settings_ = normalize_settings(state.settings);
    hotkey_ = state.hotkey;
    hotkey_conflict_ = state.hotkey_conflict;
    startup_ = state.startup;
    canvas_area_ = state.canvas_area;
    watches_ = state.watches;
    recording_ = false;
    applying_ = false;
    const bool was_visible = visible();
    if (!was_visible) {
        scroll_ = 0;
        focus_ = kNone;
    }
    UINT dpi = anchor != nullptr ? GetDpiForWindow(anchor) : GetDpiForWindow(hwnd_);
    if (dpi == 0) {
        dpi = GetDpiForSystem();
    }
    ensure_device();
    layout();
    fit_window(dpi, !was_visible, anchor);
    if (!was_visible) {
        ShowWindow(hwnd_, SW_SHOW);
    }
    SetForegroundWindow(hwnd_);
    SetFocus(hwnd_);
    invalidate();
}

void SettingsWindow::set_canvas_area(double area) {
    if (std::abs(canvas_area_ - area) < 0.5) {
        return;
    }
    canvas_area_ = area;
    invalidate();
}

void SettingsWindow::set_hotkey_conflict(bool conflict) {
    if (hotkey_conflict_ == conflict) {
        return;
    }
    hotkey_conflict_ = conflict;
    if (visible()) {
        layout();
        UINT dpi = GetDpiForWindow(hwnd_);
        fit_window(dpi == 0 ? 96 : dpi, false, nullptr);
        invalidate();
    }
}

void SettingsWindow::set_startup(bool enabled) {
    startup_ = enabled;
    invalidate();
}

void SettingsWindow::set_watches(const std::vector<GroupWatch>& watches) {
    watches_ = watches;
    if (visible() && tab_ == kTreemapTab) {
        layout();
        invalidate();
    }
}

void SettingsWindow::set_tab(int tab) {
    tab_ = std::clamp(tab, kAboutTab, kTreemapTab);
    scroll_ = 0;
    focus_ = kNone;
    recording_ = false;
    if (!visible()) {
        return;
    }
    layout();
    UINT dpi = hwnd_ != nullptr ? GetDpiForWindow(hwnd_) : 96;
    fit_window(dpi == 0 ? 96 : dpi, false, nullptr);
    invalidate();
}

void SettingsWindow::choose_watch_color(int index) {
    if (index < 0 || index >= 8 || index >= static_cast<int>(watches_.size()) || hwnd_ == nullptr || !gfx_) {
        return;
    }
    HMENU menu = CreatePopupMenu();
    AppendMenuW(menu, MF_STRING | (watches_[static_cast<std::size_t>(index)].color == "none" ? MF_CHECKED : 0), 1, L"None");
    int preset_count = 0;
    const WatchPreset* presets = watch_presets(preset_count);
    for (int preset = 0; preset < preset_count; ++preset) {
        UINT flags = MF_STRING;
        if (watches_[static_cast<std::size_t>(index)].color == presets[preset].id) {
            flags |= MF_CHECKED;
        }
        const std::wstring label = from_utf8(presets[preset].label);
        AppendMenuW(menu, flags, static_cast<UINT_PTR>(2 + preset), label.c_str());
    }
    MenuBitmaps discs;
    const UINT dpi = GetDpiForWindow(hwnd_);
    discs.add(menu, 1, "none", dpi);
    for (int preset = 0; preset < preset_count; ++preset) {
        discs.add(menu, static_cast<UINT>(2 + preset), presets[preset].id, dpi);
    }
    POINT origin{0, 0};
    ClientToScreen(hwnd_, &origin);
    const float dip = scale();
    const D2D1_RECT_F box = gfx_ ? gfx_->watch_color[index] : D2D1::RectF();
    const int x = origin.x + static_cast<int>(box.left * dip);
    const int y = origin.y + static_cast<int>((box.bottom + kTabH - scroll_) * dip);
    const int command = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY, x, y, 0, hwnd_, nullptr);
    DestroyMenu(menu);
    if (command == 0) {
        return;
    }
    std::vector<GroupWatch> next = watches_;
    if (command == 1) {
        next[static_cast<std::size_t>(index)].color = "none";
    } else if (command >= 2 && command < 2 + preset_count) {
        next[static_cast<std::size_t>(index)].color = presets[command - 2].id;
    } else {
        return;
    }
    if (on_watches) {
        on_watches(next);
    }
}

bool SettingsWindow::enabled(Control control) const {
    switch (control) {
    case kTiles:
        return !settings_.dynamic_page_count;
    case kFactor:
        return settings_.dynamic_page_count;
    case kIcon:
        return settings_.show_menu_icon;
    default:
        return true;
    }
}

std::wstring SettingsWindow::preview_text() const {
    if (settings_.dynamic_page_count && canvas_area_ > 0) {
        const int count = dynamic_tile_count(canvas_area_, settings_.page_coefficient);
        wchar_t buffer[160];
        swprintf_s(buffer, L"%d tiles in this window \u00B7 \u221Aarea \u00D7 factor", count);
        return buffer;
    }
    if (settings_.dynamic_page_count) {
        return L"Tile count is \u221Aarea \u00D7 factor when the window opens.";
    }
    return L"Fixed " + std::to_wstring(settings_.page_size);
}

void SettingsWindow::emit() {
    if (applying_ || !on_change) {
        return;
    }
    on_change(settings_);
}

void SettingsWindow::emit_hotkey() {
    if (applying_ || !on_hotkey) {
        return;
    }
    on_hotkey(hotkey_);
}

void SettingsWindow::paint() {
    ensure_device();
    if (!gfx_ || !gfx_->target || !gfx_->brush || !gfx_->heading || !gfx_->label || !gfx_->note || !gfx_->button
        || !gfx_->text || !gfx_->field || !gfx_->center || !gfx_->value) {
        return;
    }
    if (gfx_->content_height < 1.f) {
        layout();
    }
    load_coffee();
    ID2D1HwndRenderTarget* target = gfx_->target.get();
    target->BeginDraw();
    target->SetTransform(D2D1::Matrix3x2F::Identity());
    gfx_->brush->SetColor(D2D1::ColorF(0.11f, 0.11f, 0.12f));
    target->FillRectangle(D2D1::RectF(0, 0, gfx_->view_w, gfx_->view_h), gfx_->brush.get());

    const D2D1_COLOR_F primary = D2D1::ColorF(0.95f, 0.95f, 0.96f);
    const D2D1_COLOR_F secondary = D2D1::ColorF(0.62f, 0.63f, 0.66f);
    const D2D1_COLOR_F tertiary = D2D1::ColorF(0.42f, 0.43f, 0.46f);
    const D2D1_COLOR_F accent = D2D1::ColorF(0.00f, 0.48f, 1.0f);
    const D2D1_COLOR_F track = D2D1::ColorF(0.20f, 0.20f, 0.22f);
    auto text = [&](IDWriteTextFormat* format, const std::wstring& value, const D2D1_RECT_F& rect, D2D1_COLOR_F color) {
        gfx_->brush->SetColor(color);
        target->DrawText(value.c_str(), static_cast<UINT32>(value.size()), format, rect, gfx_->brush.get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
    };
    auto row_label = [&](const wchar_t* title, float top, float height) {
        text(gfx_->label.get(), title, D2D1::RectF(kMargin, top, kMargin + kLabelW, top + height), primary);
    };
    // A label with an underline has a hover tooltip (see track_tooltip).
    auto tip_label = [&](const wchar_t* title, const D2D1_RECT_F& hover) {
        row_label(title, hover.top, hover.bottom - hover.top);
        const float baseline = (hover.top + hover.bottom) / 2.f + 8.5f;
        gfx_->brush->SetColor(secondary);
        target->DrawLine(D2D1::Point2F(hover.left, baseline), D2D1::Point2F(hover.right, baseline), gfx_->brush.get(), 1.f);
    };
    auto segments = [&](const D2D1_RECT_F* rects, int count, const wchar_t* const* labels, int selected, bool on) {
        const D2D1_RECT_F all = union_rect(rects, count);
        D2D1_ROUNDED_RECT background{all, 7.f, 7.f};
        gfx_->brush->SetColor(track);
        target->FillRoundedRectangle(background, gfx_->brush.get());
        if (on && selected >= 0 && selected < count) {
            D2D1_RECT_F pill = rects[selected];
            pill.left += 2.f;
            pill.top += 2.f;
            pill.right -= 2.f;
            pill.bottom -= 2.f;
            gfx_->brush->SetColor(accent);
            target->FillRoundedRectangle(D2D1::RoundedRect(pill, 5.f, 5.f), gfx_->brush.get());
        }
        for (int index = 0; index < count; ++index) {
            const bool chosen = on && index == selected;
            text(gfx_->button.get(), labels[index], rects[index], chosen ? D2D1::ColorF(1.f, 1.f, 1.f) : (on ? secondary : tertiary));
        }
    };
    auto checkbox = [&](const D2D1_RECT_F& rect, const wchar_t* title, bool on) {
        D2D1_RECT_F box{rect.left, rect.top + 4.f, rect.left + 16.f, rect.top + 20.f};
        gfx_->brush->SetColor(on ? accent : D2D1::ColorF(0.23f, 0.24f, 0.26f));
        target->FillRoundedRectangle(D2D1::RoundedRect(box, 3.f, 3.f), gfx_->brush.get());
        if (on) {
            gfx_->brush->SetColor(D2D1::ColorF(1.f, 1.f, 1.f));
            target->DrawLine(D2D1::Point2F(box.left + 3.f, box.top + 8.f), D2D1::Point2F(box.left + 6.5f, box.top + 12.f), gfx_->brush.get(), 1.6f);
            target->DrawLine(D2D1::Point2F(box.left + 6.5f, box.top + 12.f), D2D1::Point2F(box.left + 13.f, box.top + 4.f), gfx_->brush.get(), 1.6f);
        }
        text(gfx_->text.get(), title, D2D1::RectF(rect.left + 22.f, rect.top, rect.right, rect.bottom), primary);
    };
    auto slider = [&](const D2D1_RECT_F& rect, const D2D1_RECT_F& value_rect, double value, double minimum, double maximum, bool on) {
        const float mid = (rect.top + rect.bottom) / 2.f;
        D2D1_RECT_F bar{rect.left, mid - 2.f, rect.right, mid + 2.f};
        gfx_->brush->SetColor(on ? D2D1::ColorF(0.30f, 0.31f, 0.34f) : D2D1::ColorF(0.22f, 0.22f, 0.24f));
        target->FillRoundedRectangle(D2D1::RoundedRect(bar, 2.f, 2.f), gfx_->brush.get());
        const double span = std::max(0.0001, maximum - minimum);
        const float t = static_cast<float>((value - minimum) / span);
        const float thumb = rect.left + t * (rect.right - rect.left);
        if (on) {
            gfx_->brush->SetColor(accent);
            target->FillRoundedRectangle(D2D1::RoundedRect(D2D1::RectF(rect.left, mid - 2.f, thumb, mid + 2.f), 2.f, 2.f), gfx_->brush.get());
        }
        gfx_->brush->SetColor(on ? D2D1::ColorF(0.93f, 0.93f, 0.95f) : tertiary);
        const D2D1_ELLIPSE knob{D2D1::Point2F(thumb, mid), 7.f, 7.f};
        target->FillEllipse(knob, gfx_->brush.get());
        wchar_t buffer[16];
        swprintf_s(buffer, L"%.2f", value);
        text(gfx_->value.get(), buffer, value_rect, on ? primary : tertiary);
    };
    auto ring = [&](const D2D1_RECT_F& rect) {
        D2D1_RECT_F outer{rect.left - 3.f, rect.top - 3.f, rect.right + 3.f, rect.bottom + 3.f};
        gfx_->brush->SetColor(accent);
        target->DrawRoundedRectangle(D2D1::RoundedRect(outer, 6.f, 6.f), gfx_->brush.get(), 1.5f);
    };

    const wchar_t* tab_titles[] = {L"About", L"Tray", L"General", L"Treemap"};
    // Closest Segoe MDL2 glyphs to info.circle, menubar.rectangle, gearshape, and square.grid.3x3.
    const wchar_t* tab_glyphs[] = {L"\uE946", L"\uE90E", L"\uE713", L"\uE80A"};
    for (int index = 0; index < 4; ++index) {
        const bool on = index == tab_;
        const D2D1_RECT_F& tab = gfx_->tabs[index];
        const D2D1_COLOR_F tone = on ? primary : secondary;
        gfx_->brush->SetColor(on ? D2D1::ColorF(0.18f, 0.18f, 0.20f) : D2D1::ColorF(0.14f, 0.14f, 0.15f));
        target->FillRectangle(tab, gfx_->brush.get());
        gfx_->brush->SetColor(on ? accent : D2D1::ColorF(0.28f, 0.28f, 0.30f));
        target->DrawLine(D2D1::Point2F(tab.left + 10.f, tab.bottom - 1.5f), D2D1::Point2F(tab.right - 10.f, tab.bottom - 1.5f), gfx_->brush.get(), on ? 2.f : 1.f);
        if (gfx_->icon) {
            const D2D1_RECT_F icon_rect{tab.left, kTabPadTop, tab.right, kTabPadTop + kTabIcon};
            text(gfx_->icon.get(), tab_glyphs[index], icon_rect, tone);
        }
        const float label_top = kTabPadTop + kTabIcon + kTabGap;
        text(gfx_->center.get(), tab_titles[index], D2D1::RectF(tab.left, label_top, tab.right, label_top + kTabLabel), tone);
    }
    target->PushAxisAlignedClip(D2D1::RectF(0, kTabH, gfx_->view_w, gfx_->view_h), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE);
    target->SetTransform(D2D1::Matrix3x2F::Translation(0, kTabH - scroll_));

    if (tab_ == kGeneralTab) {
        row_label(L"Show", gfx_->show[0].top, 26.f);
        const wchar_t* show_labels[] = {L"Memory", L"Memory + CPU"};
        segments(gfx_->show, 2, show_labels, settings_.show_cpu ? 1 : 0, true);
        if (focus_ == kShow) {
            ring(union_rect(gfx_->show, 2));
        }
        row_label(L"Refresh", gfx_->refresh[0].top, 26.f);
        const wchar_t* refresh_labels[] = {L"5s", L"8s", L"10s"};
        int refresh_index = 1;
        for (int index = 0; index < 3; ++index) {
            if (kRefreshChoices[index] == settings_.refresh_seconds) {
                refresh_index = index;
            }
        }
        segments(gfx_->refresh, 3, refresh_labels, refresh_index, true);
        if (focus_ == kRefresh) {
            ring(union_rect(gfx_->refresh, 3));
        }
        row_label(L"Start", gfx_->startup.top, 24.f);
        checkbox(gfx_->startup, L"Start at login", startup_);
        if (focus_ == kStartup) {
            ring(gfx_->startup);
        }
        text(gfx_->note.get(), kLoginNote, D2D1::RectF(kControlX, gfx_->startup.bottom + 4.f, kControlX + kNoteW, gfx_->startup.bottom + 4.f + gfx_->note_login), secondary);
    } else if (tab_ == kTrayTab) {
        row_label(L"Icon", gfx_->icon_toggle.top, 24.f);
        checkbox(gfx_->icon_toggle, L"Show", settings_.show_menu_icon);
        if (focus_ == kIconToggle) {
            ring(gfx_->icon_toggle);
        }
        const std::wstring selected_icon = resolve_menu_icon(settings_.menu_icon);
        for (int index = 0; index < kMenuIconChoiceCount; ++index) {
            const bool on = settings_.show_menu_icon && selected_icon == kMenuIconChoices[index].id;
            D2D1_RECT_F rect = gfx_->icons[index];
            gfx_->brush->SetColor(on ? D2D1::ColorF(0.10f, 0.28f, 0.48f) : D2D1::ColorF(0.17f, 0.17f, 0.19f));
            target->FillRoundedRectangle(D2D1::RoundedRect(rect, 5.f, 5.f), gfx_->brush.get());
            gfx_->brush->SetColor(on ? accent : (settings_.show_menu_icon ? secondary : tertiary));
            D2D1_RECT_F glyph{rect.left + 8.f, rect.top + 4.f, rect.right - 8.f, rect.bottom - 4.f};
            draw_menu_glyph(target, gfx_->brush.get(), glyph, kMenuIconChoices[index].id);
            if (focus_ == kIcon && focus_index_ == index) {
                ring(rect);
            }
        }
    } else if (tab_ == kTreemapTab) {
    row_label(L"Tiles", gfx_->tiles[0].top, 26.f);
    const wchar_t* tile_labels[] = {L"20", L"40", L"60", L"80", L"100"};
    int tile_index = 0;
    for (int index = 0; index < 5; ++index) {
        if (kPageSizeChoices[index] == settings_.page_size) {
            tile_index = index;
        }
    }
    segments(gfx_->tiles, 5, tile_labels, tile_index, !settings_.dynamic_page_count);
    if (focus_ == kTiles) {
        ring(union_rect(gfx_->tiles, 5));
    }
    row_label(L"Dynamic", gfx_->dynamic.top, 24.f);
    checkbox(gfx_->dynamic, L"Fit to window", settings_.dynamic_page_count);
    if (focus_ == kDynamic) {
        ring(gfx_->dynamic);
    }
    row_label(L"Factor", gfx_->factor.top, 26.f);
    slider(gfx_->factor, gfx_->factor_value, settings_.page_coefficient, kPageCoefficientMin, kPageCoefficientMax, settings_.dynamic_page_count);
    if (focus_ == kFactor) {
        ring(gfx_->factor);
    }
    text(gfx_->note.get(), preview_text(), D2D1::RectF(kControlX, gfx_->factor.bottom + 4.f, kControlX + kNoteW, gfx_->area.top - 4.f), secondary);
    tip_label(L"Area", gfx_->area_label);
    slider(gfx_->area, gfx_->area_value, area_control_value(settings_.area_exponent), kAreaExponentMin, kAreaExponentMax, true);
    if (focus_ == kArea) {
        ring(gfx_->area);
    }
    tip_label(L"Shortcut", gfx_->shortcut_label);
    gfx_->brush->SetColor(D2D1::ColorF(0.16f, 0.16f, 0.18f));
    target->FillRoundedRectangle(D2D1::RoundedRect(gfx_->shortcut, 5.f, 5.f), gfx_->brush.get());
    gfx_->brush->SetColor(hotkey_conflict_ ? D2D1::ColorF(0.95f, 0.55f, 0.28f) : (recording_ ? accent : D2D1::ColorF(0.35f, 0.36f, 0.40f)));
    target->DrawRoundedRectangle(D2D1::RoundedRect(gfx_->shortcut, 5.f, 5.f), gfx_->brush.get(), recording_ ? 2.f : 1.f);
    std::wstring shortcut_text = L"None";
    if (recording_ && !hotkey_) {
        shortcut_text = L"Type a shortcut";
    } else if (hotkey_ && hotkey_->active()) {
        shortcut_text = hotkey_display(*hotkey_);
    }
    text(gfx_->field.get(), shortcut_text, gfx_->shortcut, hotkey_ ? primary : secondary);
    gfx_->brush->SetColor(track);
    target->FillRoundedRectangle(D2D1::RoundedRect(gfx_->clear, 5.f, 5.f), gfx_->brush.get());
    text(gfx_->button.get(), L"Clear", gfx_->clear, primary);
    if (focus_ == kShortcut) {
        ring(gfx_->shortcut);
    }
    if (focus_ == kClear) {
        ring(gfx_->clear);
    }
    if (hotkey_conflict_) {
        const float note_top = gfx_->shortcut.bottom + 4.f;
        text(gfx_->note.get(), kConflictNote, D2D1::RectF(kControlX, note_top, kControlX + kNoteW, note_top + 18.f), D2D1::ColorF(0.95f, 0.55f, 0.28f));
    }
    tip_label(L"Animation", gfx_->animation_label);
    checkbox(gfx_->animation, L"On", settings_.animate_treemap);
    if (focus_ == kAnimation) {
        ring(gfx_->animation);
    }
    row_label(L"Palette", gfx_->palette[0].top, 26.f);
    const wchar_t* palette_labels[] = {L"Current", L"Pastel", L"Vivid", L"CVD", L"Mono", L"Dark"};
    int palette_selected = 0;
    const std::string palette_id = to_utf8(settings_.treemap_palette);
    const std::vector<const Palette*>& palettes = shipped_palettes();
    for (int index = 0; index < static_cast<int>(palettes.size()) && index < 6; ++index) {
        if (palette_id == palettes[index]->id) {
            palette_selected = index;
        }
    }
    segments(gfx_->palette, 6, palette_labels, palette_selected, true);
    if (focus_ == kPalette) {
        ring(union_rect(gfx_->palette, 6));
    }
    tip_label(L"Colors", gfx_->colors_label);
    const wchar_t* mode_labels[] = {L"Category", L"Distinct"};
    segments(gfx_->color_mode, 2, mode_labels, settings_.treemap_color_mode == L"distinct" ? 1 : 0, true);
    if (focus_ == kColorMode) {
        ring(union_rect(gfx_->color_mode, 2));
    }
    text(gfx_->label.get(), L"Watch", D2D1::RectF(kMargin, gfx_->color_mode[0].bottom + 12.f, kMargin + kLabelW, gfx_->color_mode[0].bottom + 32.f), primary);
    if (gfx_->watch_rows == 0) {
        text(gfx_->note.get(), kWatchEmpty, D2D1::RectF(kControlX, gfx_->color_mode[0].bottom + 12.f, kControlX + kNoteW, gfx_->color_mode[0].bottom + 48.f), secondary);
    }
    for (int index = 0; index < gfx_->watch_rows; ++index) {
        const GroupWatch& watch = watches_[static_cast<std::size_t>(index)];
        const std::wstring name = from_utf8(watch.name.empty() ? watch.id : watch.name);
        text(gfx_->text.get(), name, D2D1::RectF(kControlX, gfx_->watch_color[index].top, gfx_->watch_color[index].left - 8.f, gfx_->watch_color[index].bottom), primary);
        gfx_->brush->SetColor(track);
        target->FillRoundedRectangle(D2D1::RoundedRect(gfx_->watch_color[index], 5.f, 5.f), gfx_->brush.get());
        target->FillRoundedRectangle(D2D1::RoundedRect(gfx_->watch_delete[index], 5.f, 5.f), gfx_->brush.get());
        std::wstring color_label = L"None";
        if (const WatchPreset* preset = watch_preset(watch.color)) {
            color_label = from_utf8(preset->label);
        } else if (!watch.color.empty() && watch.color != "none") {
            color_label = from_utf8(watch.color);
        }
        const float disc = kWatchDiscPoints * 96.f / 72.f;
        const float cy = (gfx_->watch_color[index].top + gfx_->watch_color[index].bottom) / 2.f;
        const float cx = gfx_->watch_color[index].left + 4.f + disc / 2.f;
        const float radius = disc / 2.f - 0.6f;
        const D2D1_ELLIPSE mark{D2D1::Point2F(cx, cy), radius, radius};
        if (const Rgb* fill = watch_disc_color(watch.color)) {
            gfx_->brush->SetColor(D2D1::ColorF(fill->r, fill->g, fill->b, 1.f));
            target->FillEllipse(mark, gfx_->brush.get());
        } else {
            gfx_->brush->SetColor(D2D1::ColorF(kWatchDiscOutline.r, kWatchDiscOutline.g, kWatchDiscOutline.b, 1.f));
            target->DrawEllipse(mark, gfx_->brush.get(), 1.25f);
        }
        D2D1_RECT_F label_box = gfx_->watch_color[index];
        label_box.left = cx + radius + 4.f;
        text(gfx_->button.get(), color_label, label_box, primary);
        text(gfx_->button.get(), L"Delete", gfx_->watch_delete[index], primary);
        if (focus_ == kWatchColor && focus_index_ == index) {
            ring(gfx_->watch_color[index]);
        }
        if (focus_ == kWatchDelete && focus_index_ == index) {
            ring(gfx_->watch_delete[index]);
        }
    }
    if (gfx_->watch_rows >= kWatchLimit) {
        const float note_top = gfx_->watch_delete[gfx_->watch_rows - 1].bottom + 8.f;
        text(gfx_->note.get(), from_utf8(kWatchFullMessage), D2D1::RectF(kControlX, note_top, kControlX + kNoteW, note_top + 36.f), secondary);
    }
    } else {
        text(gfx_->heading.get(), L"memtree", gfx_->about_title, primary);
        text(gfx_->text.get(), std::wstring(L"Version ") + MEMTREE_VERSION_WSTRING, gfx_->about_version, secondary);
        text(gfx_->note.get(), kAboutIntro, gfx_->about_intro, primary);
        row_label(L"Check", gfx_->updates.top, 24.f);
        checkbox(gfx_->updates, L"Once a day", settings_.check_for_updates);
        if (focus_ == kUpdates) {
            ring(gfx_->updates);
        }
        text(gfx_->note.get(), kUpdateNote, D2D1::RectF(kControlX, gfx_->updates.bottom + 4.f, kControlX + kNoteW, gfx_->notify.top - 4.f), secondary);
        row_label(L"Notify", gfx_->notify.top, 24.f);
        checkbox(gfx_->notify, L"Notify when available", settings_.notify_when_available);
        if (focus_ == kNotify) {
            ring(gfx_->notify);
        }
        text(
            gfx_->center.get(),
            L"If memtree helps, buy me a coffee :)",
            D2D1::RectF(kMargin, gfx_->coffee_button.top - 30.f, kWidth - kMargin, gfx_->coffee_button.top - 8.f),
            secondary);
        if (gfx_->coffee) {
            target->DrawBitmap(gfx_->coffee.get(), gfx_->coffee_button, 1.f, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
        } else {
            gfx_->brush->SetColor(D2D1::ColorF(1.0f, 0.87f, 0.0f));
            target->FillRoundedRectangle(D2D1::RoundedRect(gfx_->coffee_button, 8.f, 8.f), gfx_->brush.get());
            text(gfx_->button.get(), L"Buy me a coffee", gfx_->coffee_button, D2D1::ColorF(0.12f, 0.10f, 0.08f));
        }
        if (focus_ == kCoffee) {
            ring(gfx_->coffee_button);
        }
    }

    target->PopAxisAlignedClip();
    target->SetTransform(D2D1::Matrix3x2F::Identity());
    if (gfx_->scrollbar) {
        gfx_->brush->SetColor(D2D1::ColorF(0.40f, 0.42f, 0.46f, 0.85f));
        target->FillRoundedRectangle(D2D1::RoundedRect(gfx_->thumb, 3.f, 3.f), gfx_->brush.get());
    }
    const HRESULT result = target->EndDraw();
    if (result == D2DERR_RECREATE_TARGET) {
        gfx_->brush.reset();
        gfx_->target.reset();
        gfx_->coffee.reset();
        coffee_tried_ = false;
    }
}

SettingsWindow::Control SettingsWindow::pick(float view_x, float view_y, int& index) const {
    index = 0;
    if (!gfx_) {
        return kNone;
    }
    if (view_y < kTabH) {
        for (int tab = 0; tab < 4; ++tab) {
            if (inside(gfx_->tabs[tab], view_x, view_y)) {
                index = tab;
                return kTab;
            }
        }
        return kNone;
    }
    const float y = view_y - kTabH + scroll_;
    for (int segment = 0; segment < 2; ++segment) {
        if (inside(gfx_->show[segment], view_x, y)) {
            index = segment;
            return kShow;
        }
    }
    for (int segment = 0; segment < 3; ++segment) {
        if (inside(gfx_->refresh[segment], view_x, y)) {
            index = segment;
            return kRefresh;
        }
    }
    if (inside(gfx_->icon_toggle, view_x, y)) {
        return kIconToggle;
    }
    for (int icon = 0; icon < kMenuIconChoiceCount; ++icon) {
        if (inside(gfx_->icons[icon], view_x, y)) {
            index = icon;
            return kIcon;
        }
    }
    for (int segment = 0; segment < 5; ++segment) {
        if (inside(gfx_->tiles[segment], view_x, y)) {
            index = segment;
            return kTiles;
        }
    }
    if (inside(gfx_->dynamic, view_x, y)) {
        return kDynamic;
    }
    if (inside(gfx_->factor, view_x, y)) {
        return kFactor;
    }
    if (inside(gfx_->area, view_x, y)) {
        return kArea;
    }
    if (inside(gfx_->shortcut, view_x, y)) {
        return kShortcut;
    }
    if (inside(gfx_->clear, view_x, y)) {
        return kClear;
    }
    if (inside(gfx_->animation, view_x, y)) {
        return kAnimation;
    }
    for (int segment = 0; segment < 6; ++segment) {
        if (inside(gfx_->palette[segment], view_x, y)) {
            index = segment;
            return kPalette;
        }
    }
    for (int segment = 0; segment < 2; ++segment) {
        if (inside(gfx_->color_mode[segment], view_x, y)) {
            index = segment;
            return kColorMode;
        }
    }
    for (int row = 0; row < gfx_->watch_rows; ++row) {
        if (inside(gfx_->watch_color[row], view_x, y)) {
            index = row;
            return kWatchColor;
        }
        if (inside(gfx_->watch_delete[row], view_x, y)) {
            index = row;
            return kWatchDelete;
        }
    }
    if (inside(gfx_->updates, view_x, y)) {
        return kUpdates;
    }
    if (inside(gfx_->notify, view_x, y)) {
        return kNotify;
    }
    if (inside(gfx_->startup, view_x, y)) {
        return kStartup;
    }
    if (inside(gfx_->coffee_button, view_x, y)) {
        return kCoffee;
    }
    return kNone;
}

void SettingsWindow::set_focus(Control control, int index) {
    if (!enabled(control) && control != kNone) {
        return;
    }
    focus_ = control;
    focus_index_ = index;
    recording_ = control == kShortcut;
    reveal_focus();
    invalidate();
}

void SettingsWindow::reveal_focus() {
    if (!gfx_ || focus_ == kNone) {
        return;
    }
    D2D1_RECT_F rect{};
    switch (focus_) {
    case kShow:
        rect = union_rect(gfx_->show, 2);
        break;
    case kRefresh:
        rect = union_rect(gfx_->refresh, 3);
        break;
    case kIconToggle:
        rect = gfx_->icon_toggle;
        break;
    case kIcon:
        rect = gfx_->icons[std::clamp(focus_index_, 0, kMenuIconChoiceCount - 1)];
        break;
    case kTiles:
        rect = union_rect(gfx_->tiles, 5);
        break;
    case kDynamic:
        rect = gfx_->dynamic;
        break;
    case kFactor:
        rect = gfx_->factor;
        break;
    case kArea:
        rect = gfx_->area;
        break;
    case kShortcut:
        rect = gfx_->shortcut;
        break;
    case kClear:
        rect = gfx_->clear;
        break;
    case kAnimation:
        rect = gfx_->animation;
        break;
    case kPalette:
        rect = union_rect(gfx_->palette, 6);
        break;
    case kColorMode:
        rect = union_rect(gfx_->color_mode, 2);
        break;
    case kWatchColor:
        rect = gfx_->watch_color[std::clamp(focus_index_, 0, 7)];
        break;
    case kWatchDelete:
        rect = gfx_->watch_delete[std::clamp(focus_index_, 0, 7)];
        break;
    case kTab:
        return;
    case kUpdates:
        rect = gfx_->updates;
        break;
    case kNotify:
        rect = gfx_->notify;
        break;
    case kStartup:
        rect = gfx_->startup;
        break;
    case kCoffee:
        rect = gfx_->coffee_button;
        break;
    case kNone:
        return;
    }
    if (rect.top - 8.f < scroll_) {
        scroll_ = std::max(0.f, rect.top - 8.f);
    }
    if (rect.bottom + 8.f > scroll_ + viewport()) {
        scroll_ = rect.bottom + 8.f - viewport();
    }
    clamp_scroll();
}

void SettingsWindow::move_focus(int direction) {
    if (!gfx_) {
        return;
    }
    struct Stop {
        Control control;
        int index;
    };
    Stop stops[32];
    int count = 0;
    auto add = [&](Control control, int index) {
        if (count < 32 && enabled(control)) {
            stops[count++] = {control, index};
        }
    };
    if (tab_ == kGeneralTab) {
        add(kShow, 0);
        add(kRefresh, 0);
        add(kStartup, 0);
    } else if (tab_ == kTrayTab) {
        add(kIconToggle, 0);
        for (int index = 0; index < kMenuIconChoiceCount; ++index) {
            add(kIcon, index);
        }
    } else if (tab_ == kTreemapTab) {
        add(kTiles, 0);
        add(kDynamic, 0);
        add(kFactor, 0);
        add(kArea, 0);
        add(kShortcut, 0);
        add(kClear, 0);
        add(kAnimation, 0);
        add(kPalette, 0);
        add(kColorMode, 0);
        for (int index = 0; index < gfx_->watch_rows; ++index) {
            add(kWatchColor, index);
            add(kWatchDelete, index);
        }
    } else {
        add(kUpdates, 0);
        add(kNotify, 0);
        add(kCoffee, 0);
    }
    if (count == 0) {
        return;
    }
    int current = -1;
    for (int index = 0; index < count; ++index) {
        const bool indexed = focus_ == kIcon || focus_ == kWatchColor || focus_ == kWatchDelete || focus_ == kPalette;
        if (stops[index].control == focus_ && (!indexed || stops[index].index == focus_index_)) {
            current = index;
            break;
        }
    }
    int next = current < 0 ? (direction > 0 ? 0 : count - 1) : (current + direction + count) % count;
    set_focus(stops[next].control, stops[next].index);
}

void SettingsWindow::change_segment(int delta) {
    if (delta == 0) {
        return;
    }
    if (focus_ == kShow) {
        const int index = std::clamp((settings_.show_cpu ? 1 : 0) + delta, 0, 1);
        settings_.show_cpu = index == 1;
        emit();
    } else if (focus_ == kRefresh) {
        int index = 1;
        for (int choice = 0; choice < 3; ++choice) {
            if (kRefreshChoices[choice] == settings_.refresh_seconds) {
                index = choice;
            }
        }
        index = std::clamp(index + delta, 0, 2);
        settings_.refresh_seconds = kRefreshChoices[index];
        emit();
    } else if (focus_ == kTiles && enabled(kTiles)) {
        int index = 0;
        for (int choice = 0; choice < 5; ++choice) {
            if (kPageSizeChoices[choice] == settings_.page_size) {
                index = choice;
            }
        }
        index = std::clamp(index + delta, 0, 4);
        settings_.page_size = kPageSizeChoices[index];
        emit();
    } else if (focus_ == kIcon && enabled(kIcon)) {
        int index = focus_index_;
        const int column = index % kIconColumns;
        if (delta < 0 && column > 0) {
            index -= 1;
        } else if (delta > 0 && column + 1 < kIconColumns) {
            index += 1;
        }
        focus_index_ = index;
        settings_.menu_icon = kMenuIconChoices[index].id;
        emit();
    } else if (focus_ == kPalette) {
        const std::vector<const Palette*>& palettes = shipped_palettes();
        int index = 0;
        const std::string id = to_utf8(settings_.treemap_palette);
        for (int choice = 0; choice < static_cast<int>(palettes.size()); ++choice) {
            if (id == palettes[choice]->id) {
                index = choice;
            }
        }
        index = std::clamp(index + delta, 0, static_cast<int>(palettes.size()) - 1);
        settings_.treemap_palette = from_utf8(palettes[index]->id);
        focus_index_ = index;
        emit();
    } else if (focus_ == kColorMode) {
        int index = settings_.treemap_color_mode == L"distinct" ? 1 : 0;
        index = std::clamp(index + delta, 0, 1);
        settings_.treemap_color_mode = index == 1 ? L"distinct" : L"category";
        focus_index_ = index;
        emit();
    }
    invalidate();
}

void SettingsWindow::change_slider(double delta) {
    if (focus_ == kFactor && enabled(kFactor)) {
        settings_.page_coefficient = snap_value(settings_.page_coefficient + delta, kPageCoefficientMin, kPageCoefficientMax);
        emit();
    } else if (focus_ == kArea) {
        settings_.area_exponent = area_exponent_from_control(area_control_value(settings_.area_exponent) + delta);
        emit();
    }
    invalidate();
}

void SettingsWindow::drag_slider(float x) {
    if (!gfx_) {
        return;
    }
    const D2D1_RECT_F& rect = dragging_ && focus_ == kFactor ? gfx_->factor : gfx_->area;
    const float width = std::max(1.f, rect.right - rect.left);
    const double t = std::min(1.0, std::max(0.0, static_cast<double>(x - rect.left) / width));
    if (focus_ == kFactor && enabled(kFactor)) {
        settings_.page_coefficient = snap_value(kPageCoefficientMin + t * (kPageCoefficientMax - kPageCoefficientMin), kPageCoefficientMin, kPageCoefficientMax);
        emit();
    } else if (focus_ == kArea) {
        settings_.area_exponent = area_exponent_from_control(kAreaExponentMin + t * (kAreaExponentMax - kAreaExponentMin));
        emit();
    }
    invalidate();
}

void SettingsWindow::activate_focus() {
    switch (focus_) {
    case kIconToggle:
        settings_.show_menu_icon = !settings_.show_menu_icon;
        if (!settings_.show_menu_icon && focus_ == kIcon) {
            focus_ = kIconToggle;
        }
        emit();
        break;
    case kIcon:
        if (enabled(kIcon)) {
            settings_.menu_icon = kMenuIconChoices[std::clamp(focus_index_, 0, kMenuIconChoiceCount - 1)].id;
            emit();
        }
        break;
    case kDynamic:
        settings_.dynamic_page_count = !settings_.dynamic_page_count;
        if (!enabled(focus_)) {
            focus_ = kDynamic;
        }
        emit();
        break;
    case kAnimation:
        settings_.animate_treemap = !settings_.animate_treemap;
        emit();
        break;
    case kUpdates:
        settings_.check_for_updates = !settings_.check_for_updates;
        emit();
        break;
    case kNotify:
        settings_.notify_when_available = !settings_.notify_when_available;
        emit();
        break;
    case kStartup: {
        const bool next = !startup_;
        if (!on_startup || on_startup(next)) {
            startup_ = next;
        }
        break;
    }
    case kClear:
        hotkey_.reset();
        hotkey_conflict_ = false;
        recording_ = false;
        emit_hotkey();
        if (visible()) {
            layout();
            const UINT dpi = hwnd_ != nullptr ? GetDpiForWindow(hwnd_) : 96;
            fit_window(dpi == 0 ? 96 : dpi, false, nullptr);
        }
        break;
    case kCoffee:
        open_coffee();
        break;
    case kTab:
        set_tab(focus_index_);
        break;
    case kPalette: {
        const std::vector<const Palette*>& palettes = shipped_palettes();
        const int index = std::clamp(focus_index_, 0, std::max(0, static_cast<int>(palettes.size()) - 1));
        if (!palettes.empty()) {
            settings_.treemap_palette = from_utf8(palettes[index]->id);
            emit();
        }
        break;
    }
    case kColorMode:
        settings_.treemap_color_mode = focus_index_ == 1 ? L"distinct" : L"category";
        emit();
        break;
    case kWatchColor:
        choose_watch_color(focus_index_);
        break;
    case kWatchDelete:
        if (focus_index_ >= 0 && focus_index_ < static_cast<int>(watches_.size())) {
            std::vector<GroupWatch> next = watches_;
            watch_remove(next, next[static_cast<std::size_t>(focus_index_)].id);
            if (on_watches) {
                on_watches(next);
            }
        }
        break;
    case kShortcut:
        recording_ = true;
        break;
    default:
        break;
    }
    invalidate();
}

void SettingsWindow::capture_shortcut(unsigned short key) {
    if (key == VK_BACK || key == VK_DELETE) {
        hotkey_.reset();
        hotkey_conflict_ = false;
        emit_hotkey();
        invalidate();
        return;
    }
    if (modifier_key(key)) {
        return;
    }
    unsigned modifiers = 0;
    if ((GetKeyState(VK_CONTROL) & 0x8000) != 0) {
        modifiers |= kHotKeyControl;
    }
    if ((GetKeyState(VK_MENU) & 0x8000) != 0) {
        modifiers |= kHotKeyOption;
    }
    if ((GetKeyState(VK_SHIFT) & 0x8000) != 0) {
        modifiers |= kHotKeyShift;
    }
    if ((GetKeyState(VK_LWIN) & 0x8000) != 0 || (GetKeyState(VK_RWIN) & 0x8000) != 0) {
        modifiers |= kHotKeyCommand;
    }
    if (modifiers == 0) {
        return;
    }
    HotKeyCombo combo;
    combo.key = key;
    combo.modifiers = modifiers;
    hotkey_ = combo;
    emit_hotkey();
    invalidate();
}

void SettingsWindow::click(float x, float y, bool press) {
    int index = 0;
    const Control control = pick(x, y, index);
    if (!press) {
        if (pressed_ != kNone && pressed_ == control && pressed_index_ == index && !dragging_ && !scroll_drag_) {
            set_focus(control, index);
            if (control == kShow) {
                settings_.show_cpu = index == 1;
                emit();
            } else if (control == kRefresh) {
                settings_.refresh_seconds = kRefreshChoices[std::clamp(index, 0, 2)];
                emit();
            } else if (control == kTiles && enabled(kTiles)) {
                settings_.page_size = kPageSizeChoices[std::clamp(index, 0, 4)];
                emit();
            } else if (control != kFactor && control != kArea) {
                activate_focus();
            }
        }
        pressed_ = kNone;
        dragging_ = false;
        scroll_drag_ = false;
        if (GetCapture() == hwnd_) {
            ReleaseCapture();
        }
        invalidate();
        return;
    }
    if (gfx_ && gfx_->scrollbar && inside(gfx_->thumb, x, y)) {
        scroll_drag_ = true;
        scroll_anchor_y_ = y;
        scroll_anchor_ = scroll_;
        SetCapture(hwnd_);
        return;
    }
    if (gfx_ && gfx_->scrollbar && x >= gfx_->view_w - 14.f) {
        scroll_ += y < gfx_->thumb.top ? -viewport() * 0.8f : viewport() * 0.8f;
        clamp_scroll();
        invalidate();
        return;
    }
    pressed_ = control;
    pressed_index_ = index;
    if (control == kNone) {
        if (recording_) {
            recording_ = false;
            invalidate();
        }
        return;
    }
    if (!enabled(control)) {
        pressed_ = kNone;
        return;
    }
    set_focus(control, index);
    if (control == kFactor || control == kArea) {
        dragging_ = true;
        SetCapture(hwnd_);
        drag_slider(x);
    }
}

void SettingsWindow::open_coffee() const {
    ShellExecuteW(nullptr, L"open", kCoffeeUrl, nullptr, nullptr, SW_SHOWNORMAL);
}

void SettingsWindow::track_tooltip(float view_x, float view_y) {
    if (hwnd_ == nullptr) {
        return;
    }
    int index = 0;
    const Control control = pick(view_x, view_y, index);
    std::wstring text;
    if (control == kIcon) {
        text = kMenuIconChoices[std::clamp(index, 0, kMenuIconChoiceCount - 1)].label;
    } else if (control == kCoffee) {
        text = L"Buy me a coffee";
    } else if (control == kPalette) {
        const std::vector<const Palette*>& palettes = shipped_palettes();
        if (index >= 0 && index < static_cast<int>(palettes.size())) {
            text = from_utf8(palette_summary(palettes[static_cast<std::size_t>(index)]->id));
        }
    } else if (gfx_ && view_y >= kTabH && tab_ == kTreemapTab) {
        const float y = view_y - kTabH + scroll_;
        if (inside(gfx_->area_label, view_x, y)) {
            text = kAreaNote;
        } else if (inside(gfx_->shortcut_label, view_x, y)) {
            text = kShortcutNote;
        } else if (inside(gfx_->animation_label, view_x, y)) {
            text = kAnimationNote;
        } else if (inside(gfx_->colors_label, view_x, y)) {
            text = kColorsNote;
        }
    }
    if (text == tooltip_text_) {
        return;
    }
    tooltip_text_ = text;
    if (tooltip_ == nullptr) {
        tooltip_ = CreateWindowExW(
            WS_EX_TOPMOST,
            TOOLTIPS_CLASS,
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
        info.lpszText = const_cast<wchar_t*>(L"");
        SendMessageW(tooltip_, TTM_ADDTOOLW, 0, reinterpret_cast<LPARAM>(&info));
        // Wrap long explanations instead of one wide line.
        SendMessageW(tooltip_, TTM_SETMAXTIPWIDTH, 0, static_cast<LPARAM>(std::lround(320.f * scale())));
    }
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

void SettingsWindow::destroy() {
    on_change = nullptr;
    on_hotkey = nullptr;
    on_startup = nullptr;
    on_closed = nullptr;
    on_watches = nullptr;
    if (hwnd_ != nullptr) {
        closing_ = true;
        HWND hwnd = hwnd_;
        hwnd_ = nullptr;
        DestroyWindow(hwnd);
        closing_ = false;
    }
    release_device();
    gfx_.reset();
}

LRESULT CALLBACK SettingsWindow::proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    SettingsWindow* self = nullptr;
    if (msg == WM_NCCREATE) {
        auto* created = reinterpret_cast<CREATESTRUCTW*>(lp);
        self = static_cast<SettingsWindow*>(created->lpCreateParams);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        if (self != nullptr) {
            self->hwnd_ = hwnd;
        }
    } else {
        self = reinterpret_cast<SettingsWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    }
    if (self == nullptr) {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
    return self->handle(hwnd, msg, wp, lp);
}

LRESULT SettingsWindow::handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT:
        paint();
        ValidateRect(hwnd, nullptr);
        return 0;
    case WM_DPICHANGED: {
        release_device();
        const auto* suggested = reinterpret_cast<const RECT*>(lp);
        SetWindowPos(hwnd, nullptr, suggested->left, suggested->top, suggested->right - suggested->left, suggested->bottom - suggested->top, SWP_NOZORDER | SWP_NOACTIVATE);
        ensure_device();
        layout();
        const UINT dpi = HIWORD(wp) != 0 ? HIWORD(wp) : LOWORD(wp);
        fit_window(dpi == 0 ? 96 : dpi, false, nullptr);
        invalidate();
        return 0;
    }
    case WM_SIZE:
        if (gfx_ && gfx_->target && LOWORD(lp) > 0 && HIWORD(lp) > 0) {
            gfx_->target->Resize(D2D1::SizeU(LOWORD(lp), HIWORD(lp)));
        }
        layout();
        invalidate();
        return 0;
    case WM_MOUSEMOVE: {
        const float dip = scale();
        const float x = static_cast<float>(GET_X_LPARAM(lp)) / dip;
        const float y = static_cast<float>(GET_Y_LPARAM(lp)) / dip;
        if (scroll_drag_ && gfx_) {
            const float view = viewport();
            const float max_scroll = std::max(0.f, gfx_->content_height - view);
            const float thumb_h = std::max(28.f, (view - 8.f) * view / std::max(1.f, gfx_->content_height));
            const float travel = std::max(1.f, view - 8.f - thumb_h);
            scroll_ = scroll_anchor_ + (y - scroll_anchor_y_) * max_scroll / travel;
            clamp_scroll();
            invalidate();
        } else if (dragging_) {
            drag_slider(x);
        } else {
            // Tracked tooltips show at once; WM_MOUSELEAVE hides them when the pointer leaves.
            TRACKMOUSEEVENT leave{};
            leave.cbSize = sizeof(leave);
            leave.dwFlags = TME_LEAVE;
            leave.hwndTrack = hwnd;
            TrackMouseEvent(&leave);
            track_tooltip(x, y);
        }
        return 0;
    }
    case WM_MOUSELEAVE:
        track_tooltip(-1.f, -1.f);
        return 0;
    case WM_LBUTTONDOWN: {
        const float dip = scale();
        SetFocus(hwnd);
        click(static_cast<float>(GET_X_LPARAM(lp)) / dip, static_cast<float>(GET_Y_LPARAM(lp)) / dip, true);
        return 0;
    }
    case WM_LBUTTONUP: {
        const float dip = scale();
        click(static_cast<float>(GET_X_LPARAM(lp)) / dip, static_cast<float>(GET_Y_LPARAM(lp)) / dip, false);
        return 0;
    }
    case WM_MOUSEWHEEL: {
        const int delta = GET_WHEEL_DELTA_WPARAM(wp);
        scroll_ -= static_cast<float>(delta) / 120.f * 48.f;
        clamp_scroll();
        invalidate();
        return 0;
    }
    case WM_GETDLGCODE:
        return DLGC_WANTALLKEYS;
    case WM_SYSCHAR:
        if (recording_) {
            return 0;
        }
        break;
    case WM_SYSKEYDOWN:
    case WM_KEYDOWN: {
        const bool shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
        if (recording_ || focus_ == kShortcut) {
            if (wp == VK_TAB) {
                move_focus(shift ? -1 : 1);
                return 0;
            }
            if (wp == VK_ESCAPE) {
                recording_ = false;
                focus_ = kNone;
                invalidate();
                return 0;
            }
            capture_shortcut(static_cast<unsigned short>(wp));
            return 0;
        }
        if (wp == VK_TAB) {
            move_focus(shift ? -1 : 1);
            return 0;
        }
        if (wp == VK_ESCAPE || ((GetKeyState(VK_CONTROL) & 0x8000) != 0 && (wp == 'W'))) {
            SendMessageW(hwnd, WM_CLOSE, 0, 0);
            return 0;
        }
        if (wp == VK_LEFT) {
            if (focus_ == kIcon) {
                change_segment(-1);
            } else if (focus_ == kFactor || focus_ == kArea) {
                change_slider(-0.01);
            } else {
                change_segment(-1);
            }
            return 0;
        }
        if (wp == VK_RIGHT) {
            if (focus_ == kIcon) {
                change_segment(1);
            } else if (focus_ == kFactor || focus_ == kArea) {
                change_slider(0.01);
            } else {
                change_segment(1);
            }
            return 0;
        }
        if (wp == VK_UP) {
            if (focus_ == kIcon && focus_index_ >= kIconColumns) {
                focus_index_ -= kIconColumns;
                reveal_focus();
                invalidate();
            } else if (focus_ == kFactor || focus_ == kArea) {
                change_slider(0.01);
            } else {
                move_focus(-1);
            }
            return 0;
        }
        if (wp == VK_DOWN) {
            if (focus_ == kIcon && focus_index_ + kIconColumns < kMenuIconChoiceCount) {
                focus_index_ += kIconColumns;
                reveal_focus();
                invalidate();
            } else if (focus_ == kFactor || focus_ == kArea) {
                change_slider(-0.01);
            } else {
                move_focus(1);
            }
            return 0;
        }
        if (wp == VK_PRIOR) {
            scroll_ -= viewport() * 0.85f;
            clamp_scroll();
            invalidate();
            return 0;
        }
        if (wp == VK_NEXT) {
            scroll_ += viewport() * 0.85f;
            clamp_scroll();
            invalidate();
            return 0;
        }
        if (wp == VK_SPACE || wp == VK_RETURN) {
            activate_focus();
            return 0;
        }
        break;
    }
    case WM_CLOSE:
        ShowWindow(hwnd, SW_HIDE);
        release_device();
        if (!closing_ && on_closed) {
            on_closed();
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

