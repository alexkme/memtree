#include "settings_window.h"

#include "com_ptr.h"
#include "window_chrome.h"

#include <d2d1.h>
#include <dwrite.h>
#include <windowsx.h>

namespace memtree {
namespace {

constexpr wchar_t kClass[] = L"MemtreeSettings";

bool inside(const D2D1_RECT_F& rect, float x, float y) {
    return x >= rect.left && x < rect.right && y >= rect.top && y < rect.bottom;
}

}  // namespace

struct SettingsWindow::Gfx {
    ComPtr<ID2D1Factory> factory;
    ComPtr<IDWriteFactory> write;
    ComPtr<ID2D1HwndRenderTarget> target;
    ComPtr<ID2D1SolidColorBrush> brush;
    ComPtr<IDWriteTextFormat> heading;
    ComPtr<IDWriteTextFormat> body;
    ComPtr<IDWriteTextFormat> button;
    D2D1_RECT_F memory{};
    D2D1_RECT_F cpu{};
    D2D1_RECT_F startup{};
    D2D1_RECT_F updates{};
    float width = 1;
    float height = 1;
};

SettingsWindow::SettingsWindow() = default;

SettingsWindow::~SettingsWindow() {
    destroy();
}

bool SettingsWindow::visible() const {
    return hwnd_ != nullptr && IsWindowVisible(hwnd_) != FALSE;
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
        360,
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
        auto make = [&](ComPtr<IDWriteTextFormat>& format, float size, DWRITE_FONT_WEIGHT weight, bool center) {
            if (!gfx_->write) {
                return;
            }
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
            format->SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP);
            format->SetTextAlignment(center ? DWRITE_TEXT_ALIGNMENT_CENTER : DWRITE_TEXT_ALIGNMENT_LEADING);
            format->SetParagraphAlignment(center ? DWRITE_PARAGRAPH_ALIGNMENT_CENTER : DWRITE_PARAGRAPH_ALIGNMENT_NEAR);
        };
        make(gfx_->heading, 13.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, false);
        make(gfx_->body, 12.f, DWRITE_FONT_WEIGHT_REGULAR, false);
        make(gfx_->button, 12.f, DWRITE_FONT_WEIGHT_SEMI_BOLD, true);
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
    if (!gfx_) {
        return;
    }
    gfx_->brush.reset();
    gfx_->target.reset();
    gfx_->button.reset();
    gfx_->body.reset();
    gfx_->heading.reset();
    gfx_->write.reset();
    gfx_->factory.reset();
}

void SettingsWindow::fit_dpi(UINT dpi) {
    if (hwnd_ == nullptr) {
        return;
    }
    if (dpi < 96) {
        dpi = 96;
    }
    const DWORD style = static_cast<DWORD>(GetWindowLongPtrW(hwnd_, GWL_STYLE));
    const DWORD extended = static_cast<DWORD>(GetWindowLongPtrW(hwnd_, GWL_EXSTYLE));
    RECT rect{0, 0, MulDiv(480, static_cast<int>(dpi), 96), MulDiv(360, static_cast<int>(dpi), 96)};
    AdjustWindowRectExForDpi(&rect, style, FALSE, extended, dpi);
    SetWindowPos(
        hwnd_,
        nullptr,
        0,
        0,
        rect.right - rect.left,
        rect.bottom - rect.top,
        SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
}

void SettingsWindow::show(HINSTANCE instance, HWND anchor, TreemapMode mode, bool startup, bool updates) {
    ensure_created(instance);
    if (hwnd_ == nullptr) {
        return;
    }
    UINT dpi = anchor != nullptr ? GetDpiForWindow(anchor) : GetDpiForSystem();
    if (dpi == 0) {
        dpi = GetDpiForSystem();
    }
    fit_dpi(dpi);
    mode_ = mode;
    startup_ = startup;
    updates_ = updates;
    if (!IsWindowVisible(hwnd_)) {
        RECT frame{};
        GetWindowRect(hwnd_, &frame);
        const int width = frame.right - frame.left;
        const int height = frame.bottom - frame.top;
        RECT anchor_rect{};
        if (anchor != nullptr && GetWindowRect(anchor, &anchor_rect)) {
            int x = anchor_rect.left + ((anchor_rect.right - anchor_rect.left) - width) / 2;
            int y = anchor_rect.top + 48;
            HMONITOR monitor = MonitorFromWindow(anchor, MONITOR_DEFAULTTONEAREST);
            MONITORINFO info{};
            info.cbSize = sizeof(info);
            if (GetMonitorInfoW(monitor, &info)) {
                const RECT& work = info.rcWork;
                if (x < work.left) {
                    x = work.left;
                }
                if (y < work.top) {
                    y = work.top;
                }
                if (x + width > work.right) {
                    x = work.right - width;
                }
                if (y + height > work.bottom) {
                    y = work.bottom - height;
                }
            }
            SetWindowPos(hwnd_, HWND_TOP, x, y, 0, 0, SWP_NOSIZE | SWP_SHOWWINDOW);
        } else {
            ShowWindow(hwnd_, SW_SHOW);
        }
    }
    SetForegroundWindow(hwnd_);
    ensure_device();
    InvalidateRect(hwnd_, nullptr, FALSE);
}

void SettingsWindow::paint() {
    ensure_device();
    if (!gfx_ || !gfx_->target || !gfx_->brush || !gfx_->body || !gfx_->heading || !gfx_->button) {
        return;
    }
    RECT client{};
    GetClientRect(hwnd_, &client);
    const float scale = std::max(1.f, static_cast<float>(GetDpiForWindow(hwnd_)) / 96.f);
    gfx_->width = std::max(1.f, static_cast<float>(client.right) / scale);
    gfx_->height = std::max(1.f, static_cast<float>(client.bottom) / scale);
    const float right = gfx_->width - 24.f;
    gfx_->memory = D2D1::RectF(128.f, 56.f, 216.f, 88.f);
    gfx_->cpu = D2D1::RectF(224.f, 56.f, 292.f, 88.f);
    gfx_->startup = D2D1::RectF(24.f, 112.f, right, 204.f);
    gfx_->updates = D2D1::RectF(24.f, 216.f, right, 308.f);

    ID2D1HwndRenderTarget* target = gfx_->target.get();
    target->BeginDraw();
    gfx_->brush->SetColor(D2D1::ColorF(0.11f, 0.11f, 0.12f));
    target->FillRectangle(D2D1::RectF(0, 0, gfx_->width, gfx_->height), gfx_->brush.get());

    auto text = [&](IDWriteTextFormat* format, const std::wstring& value, const D2D1_RECT_F& rect, D2D1_COLOR_F color) {
        gfx_->brush->SetColor(color);
        target->DrawText(
            value.c_str(),
            static_cast<UINT32>(value.size()),
            format,
            rect,
            gfx_->brush.get(),
            D2D1_DRAW_TEXT_OPTIONS_CLIP);
    };
    const D2D1_COLOR_F primary = D2D1::ColorF(0.95f, 0.95f, 0.96f);
    const D2D1_COLOR_F secondary = D2D1::ColorF(0.62f, 0.63f, 0.66f);
    text(gfx_->heading.get(), L"Tray", D2D1::RectF(24.f, 18.f, gfx_->width - 24.f, 44.f), primary);
    text(gfx_->body.get(), L"Display", D2D1::RectF(24.f, 64.f, 120.f, 88.f), secondary);

    auto segment = [&](const D2D1_RECT_F& rect, const wchar_t* label, bool active) {
        D2D1_ROUNDED_RECT rounded{rect, 6.f, 6.f};
        if (active) {
            gfx_->brush->SetColor(D2D1::ColorF(0.04f, 0.52f, 1.f));
            target->FillRoundedRectangle(rounded, gfx_->brush.get());
            gfx_->brush->SetColor(D2D1::ColorF(1.f, 1.f, 1.f));
        } else {
            gfx_->brush->SetColor(D2D1::ColorF(0.75f, 0.76f, 0.78f));
        }
        target->DrawText(
            label, static_cast<UINT32>(wcslen(label)), gfx_->button.get(), rect, gfx_->brush.get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
    };
    segment(gfx_->memory, L"Memory", mode_ == TreemapMode::Memory);
    segment(gfx_->cpu, L"CPU", mode_ == TreemapMode::Cpu);

    auto checkbox = [&](const D2D1_RECT_F& rect, const wchar_t* title, const wchar_t* note, bool on) {
        D2D1_RECT_F box{rect.left, rect.top + 2.f, rect.left + 16.f, rect.top + 18.f};
        D2D1_ROUNDED_RECT rounded{box, 3.f, 3.f};
        gfx_->brush->SetColor(on ? D2D1::ColorF(0.04f, 0.52f, 1.f) : D2D1::ColorF(0.25f, 0.26f, 0.28f));
        target->FillRoundedRectangle(rounded, gfx_->brush.get());
        if (on) {
            gfx_->brush->SetColor(D2D1::ColorF(1.f, 1.f, 1.f));
            target->DrawLine(D2D1::Point2F(box.left + 3.f, box.top + 8.f), D2D1::Point2F(box.left + 6.f, box.top + 12.f), gfx_->brush.get(), 1.6f);
            target->DrawLine(D2D1::Point2F(box.left + 6.f, box.top + 12.f), D2D1::Point2F(box.left + 13.f, box.top + 4.f), gfx_->brush.get(), 1.6f);
        }
        text(gfx_->body.get(), title, D2D1::RectF(rect.left + 24.f, rect.top, rect.right, rect.top + 20.f), primary);
        text(
            gfx_->body.get(),
            note,
            D2D1::RectF(rect.left + 24.f, rect.top + 22.f, rect.right, rect.bottom),
            secondary);
    };
    checkbox(
        gfx_->startup,
        L"Start at login",
        L"Registers a logon task that runs elevated, with no UAC prompt.",
        startup_);
    checkbox(
        gfx_->updates,
        L"Check for updates",
        L"Placeholder. Nothing is downloaded or contacted.",
        updates_);

    const HRESULT result = target->EndDraw();
    if (result == D2DERR_RECREATE_TARGET) {
        gfx_->brush.reset();
        gfx_->target.reset();
    }
}

void SettingsWindow::click(float x, float y) {
    if (!gfx_) {
        return;
    }
    if (inside(gfx_->memory, x, y)) {
        if (mode_ != TreemapMode::Memory) {
            mode_ = TreemapMode::Memory;
            if (on_mode) {
                on_mode(mode_);
            }
        }
    } else if (inside(gfx_->cpu, x, y)) {
        if (mode_ != TreemapMode::Cpu) {
            mode_ = TreemapMode::Cpu;
            if (on_mode) {
                on_mode(mode_);
            }
        }
    } else if (inside(gfx_->startup, x, y)) {
        const bool next = !startup_;
        if (!on_startup || on_startup(next)) {
            startup_ = next;
        }
    } else if (inside(gfx_->updates, x, y)) {
        updates_ = !updates_;
        if (on_updates) {
            on_updates(updates_);
        }
    } else {
        return;
    }
    if (hwnd_ != nullptr) {
        InvalidateRect(hwnd_, nullptr, FALSE);
    }
}

void SettingsWindow::destroy() {
    on_startup = nullptr;
    on_mode = nullptr;
    on_updates = nullptr;
    on_closed = nullptr;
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
        const UINT dpi = HIWORD(wp) != 0 ? HIWORD(wp) : LOWORD(wp);
        fit_dpi(dpi);
        release_device();
        InvalidateRect(hwnd, nullptr, FALSE);
        return 0;
    }
    case WM_SIZE:
        if (gfx_ && gfx_->target && LOWORD(lp) > 0 && HIWORD(lp) > 0) {
            gfx_->target->Resize(D2D1::SizeU(LOWORD(lp), HIWORD(lp)));
        }
        InvalidateRect(hwnd, nullptr, FALSE);
        return 0;
    case WM_LBUTTONUP:
        if (gfx_) {
            const float scale = std::max(1.f, static_cast<float>(GetDpiForWindow(hwnd)) / 96.f);
            click(static_cast<float>(GET_X_LPARAM(lp)) / scale, static_cast<float>(GET_Y_LPARAM(lp)) / scale);
        }
        return 0;
    case WM_KEYDOWN:
        if (wp == VK_ESCAPE || ((GetKeyState(VK_CONTROL) & 0x8000) && (wp == 'W' || wp == 'w'))) {
            SendMessageW(hwnd, WM_CLOSE, 0, 0);
            return 0;
        }
        break;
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
