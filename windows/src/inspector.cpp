#include "inspector.h"

#include "com_ptr.h"
#include "format.h"
#include "process_collector.h"
#include "window_chrome.h"

#include <d2d1.h>
#include <dwrite.h>
#include <windowsx.h>

#include <string>
#include <utility>

namespace memtree {
namespace {

constexpr wchar_t kClass[] = L"MemtreeInspector";

struct Row {
    const wchar_t* label;
    std::wstring value;
};

}  // namespace

struct InspectorWindow::Gfx {
    ComPtr<ID2D1Factory> factory;
    ComPtr<IDWriteFactory> write;
    ComPtr<ID2D1HwndRenderTarget> target;
    ComPtr<ID2D1SolidColorBrush> brush;
    ComPtr<IDWriteTextFormat> label;
    ComPtr<IDWriteTextFormat> value;
    ComPtr<IDWriteTextFormat> tab;
    D2D1_RECT_F general{};
    D2D1_RECT_F memory{};
    float width = 1;
    float height = 1;
};

InspectorWindow::InspectorWindow() = default;

InspectorWindow::~InspectorWindow() {
    destroy();
}

bool InspectorWindow::visible() const {
    return hwnd_ != nullptr && IsWindowVisible(hwnd_) != FALSE;
}

void InspectorWindow::ensure_created(HINSTANCE instance) {
    instance_ = instance;
    if (hwnd_ != nullptr) {
        return;
    }
    WNDCLASSEXW window_class{};
    window_class.cbSize = sizeof(window_class);
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.lpfnWndProc = &InspectorWindow::proc;
    window_class.hInstance = instance;
    window_class.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    window_class.lpszClassName = kClass;
    if (RegisterClassExW(&window_class) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return;
    }
    hwnd_ = CreateWindowExW(
        0,
        kClass,
        L"Process",
        WS_OVERLAPPEDWINDOW,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        640,
        560,
        nullptr,
        nullptr,
        instance,
        this);
    if (hwnd_ != nullptr) {
        apply_dark_frame(hwnd_);
    }
}

void InspectorWindow::ensure_device() {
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
        auto make = [&](ComPtr<IDWriteTextFormat>& format, float size, DWRITE_FONT_WEIGHT weight) {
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
            if (format) {
                format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
                format->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_NEAR);
            }
        };
        make(gfx_->label, 12.f, DWRITE_FONT_WEIGHT_REGULAR);
        make(gfx_->value, 12.f, DWRITE_FONT_WEIGHT_REGULAR);
        make(gfx_->tab, 12.f, DWRITE_FONT_WEIGHT_SEMI_BOLD);
        if (gfx_->label) {
            gfx_->label->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_TRAILING);
        }
        if (gfx_->tab) {
            gfx_->tab->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER);
            gfx_->tab->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER);
        }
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
    const D2D1_RENDER_TARGET_PROPERTIES properties = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_DEFAULT, D2D1::PixelFormat(DXGI_FORMAT_UNKNOWN, D2D1_ALPHA_MODE_UNKNOWN), dpi, dpi);
    const D2D1_HWND_RENDER_TARGET_PROPERTIES hwnd_properties = D2D1::HwndRenderTargetProperties(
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

void InspectorWindow::release_device() {
    if (!gfx_) {
        return;
    }
    gfx_->brush.reset();
    gfx_->target.reset();
    gfx_->tab.reset();
    gfx_->value.reset();
    gfx_->label.reset();
    gfx_->write.reset();
    gfx_->factory.reset();
}

void InspectorWindow::reload_command() {
    command_line_ = query_command_line(record_.pid);
    if (command_line_.empty()) {
        command_line_ = L"—";
    }
}

std::wstring InspectorWindow::parent_text() const {
    if (!parent_label_.empty()) {
        return parent_label_;
    }
    if (record_.parent_pid == 0) {
        return L"—";
    }
    return L"PID " + std::to_wstring(record_.parent_pid);
}

void InspectorWindow::show(HINSTANCE instance, const ProcessRecord& record) {
    ensure_created(instance);
    if (hwnd_ == nullptr) {
        return;
    }
    record_ = record;
    exited_ = false;
    reload_command();
    parent_label_.clear();
    const std::wstring title = (record.name.empty() ? record.exe : record.name) + L"  \u00B7  PID "
        + std::to_wstring(record.pid);
    SetWindowTextW(hwnd_, title.c_str());
    ShowWindow(hwnd_, SW_SHOW);
    SetForegroundWindow(hwnd_);
    ensure_device();
    InvalidateRect(hwnd_, nullptr, FALSE);
}

void InspectorWindow::update(const std::vector<ProcessGroup>& groups) {
    if (!visible()) {
        return;
    }
    const ProcessRecord* found = nullptr;
    std::wstring parent;
    for (const ProcessGroup& group : groups) {
        for (const ProcessRecord& member : group.members) {
            if (member.pid == record_.pid) {
                found = &member;
            }
            if (member.pid == record_.parent_pid) {
                parent = (member.name.empty() ? member.exe : member.name) + L"  (" + std::to_wstring(member.pid) + L")";
            }
        }
    }
    if (!parent.empty()) {
        parent_label_ = std::move(parent);
    }
    if (found == nullptr) {
        exited_ = true;
    } else {
        record_ = *found;
        exited_ = false;
        reload_command();
    }
    InvalidateRect(hwnd_, nullptr, FALSE);
}

void InspectorWindow::paint() {
    ensure_device();
    if (!gfx_ || !gfx_->target || !gfx_->brush || !gfx_->label || !gfx_->value) {
        return;
    }
    RECT client{};
    GetClientRect(hwnd_, &client);
    const float scale = std::max(1.f, static_cast<float>(GetDpiForWindow(hwnd_)) / 96.f);
    gfx_->width = std::max(1.f, static_cast<float>(client.right) / scale);
    gfx_->height = std::max(1.f, static_cast<float>(client.bottom) / scale);
    const float tab_w = 92.f;
    const float tab_h = 26.f;
    const float tab_x = (gfx_->width - tab_w * 2.f - 8.f) / 2.f;
    gfx_->general = D2D1::RectF(tab_x, 16.f, tab_x + tab_w, 16.f + tab_h);
    gfx_->memory = D2D1::RectF(gfx_->general.right + 8.f, 16.f, gfx_->general.right + 8.f + tab_w, 16.f + tab_h);

    ID2D1HwndRenderTarget* target = gfx_->target.get();
    target->BeginDraw();
    gfx_->brush->SetColor(D2D1::ColorF(0.11f, 0.11f, 0.12f));
    target->FillRectangle(D2D1::RectF(0, 0, gfx_->width, gfx_->height), gfx_->brush.get());

    auto draw_tab = [&](const D2D1_RECT_F& rect, const wchar_t* text, bool active) {
        D2D1_ROUNDED_RECT rounded{rect, 6.f, 6.f};
        if (active) {
            gfx_->brush->SetColor(D2D1::ColorF(0.04f, 0.52f, 1.f));
            target->FillRoundedRectangle(rounded, gfx_->brush.get());
            gfx_->brush->SetColor(D2D1::ColorF(1.f, 1.f, 1.f));
        } else {
            gfx_->brush->SetColor(D2D1::ColorF(0.62f, 0.63f, 0.66f));
        }
        target->DrawText(
            text, static_cast<UINT32>(wcslen(text)), gfx_->tab.get(), rect, gfx_->brush.get(), D2D1_DRAW_TEXT_OPTIONS_CLIP);
    };
    draw_tab(gfx_->general, L"General", tab_ == 0);
    draw_tab(gfx_->memory, L"Memory", tab_ == 1);

    std::vector<Row> rows;
    if (tab_ == 0) {
        rows.push_back({L"Name", record_.name.empty() ? record_.exe : record_.name});
        rows.push_back({L"PID", std::to_wstring(record_.pid)});
        rows.push_back({L"Parent", parent_text()});
        rows.push_back({L"Path", record_.path.empty() ? L"—" : record_.path});
        rows.push_back({L"Command line", command_line_.empty() ? L"—" : command_line_});
        rows.push_back({L"User", record_.user.empty() ? L"—" : record_.user});
        rows.push_back({L"Start time", format_filetime(record_.start_time)});
        rows.push_back({L"Memory", format_bytes(record_.memory)});
        rows.push_back({L"CPU", record_.cpu_known ? format_percent_tenths(record_.cpu) : L"—"});
        rows.push_back({L"Threads", std::to_wstring(record_.threads)});
        rows.push_back({L"Handles", record_.handles > 0 ? std::to_wstring(record_.handles) : L"—"});
    } else {
        rows.push_back({L"Private working set", format_bytes(record_.memory)});
        rows.push_back({L"Working set", format_bytes(record_.working_set)});
        rows.push_back({L"Private bytes", format_bytes(record_.private_bytes)});
        rows.push_back({L"Threads", std::to_wstring(record_.threads)});
        rows.push_back({L"Handles", record_.handles > 0 ? std::to_wstring(record_.handles) : L"—"});
    }
    if (exited_) {
        rows.insert(rows.begin(), Row{L"Status", L"This process has exited"});
    }

    float y = 58.f;
    const float label_w = 120.f;
    for (const Row& row : rows) {
        const bool wrap = wcscmp(row.label, L"Command line") == 0 || wcscmp(row.label, L"Path") == 0;
        const float row_h = wrap ? 36.f : 22.f;
        gfx_->brush->SetColor(D2D1::ColorF(0.62f, 0.63f, 0.66f));
        const D2D1_RECT_F label_rect{16.f, y, 16.f + label_w, y + row_h};
        target->DrawText(
            row.label,
            static_cast<UINT32>(wcslen(row.label)),
            gfx_->label.get(),
            label_rect,
            gfx_->brush.get(),
            D2D1_DRAW_TEXT_OPTIONS_CLIP);
        gfx_->brush->SetColor(D2D1::ColorF(0.95f, 0.95f, 0.96f));
        const D2D1_RECT_F value_rect{16.f + label_w + 12.f, y, gfx_->width - 16.f, y + row_h};
        if (wrap && gfx_->value) {
            gfx_->value->SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP);
        }
        target->DrawText(
            row.value.c_str(),
            static_cast<UINT32>(row.value.size()),
            gfx_->value.get(),
            value_rect,
            gfx_->brush.get(),
            D2D1_DRAW_TEXT_OPTIONS_CLIP);
        if (wrap && gfx_->value) {
            gfx_->value->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
        }
        y += row_h + 4.f;
    }

    const HRESULT result = target->EndDraw();
    if (result == D2DERR_RECREATE_TARGET) {
        gfx_->brush.reset();
        gfx_->target.reset();
    }
}

void InspectorWindow::destroy() {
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
    command_line_.clear();
}

LRESULT CALLBACK InspectorWindow::proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    InspectorWindow* self = nullptr;
    if (msg == WM_NCCREATE) {
        auto* created = reinterpret_cast<CREATESTRUCTW*>(lp);
        self = static_cast<InspectorWindow*>(created->lpCreateParams);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        if (self != nullptr) {
            self->hwnd_ = hwnd;
        }
    } else {
        self = reinterpret_cast<InspectorWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    }
    if (self == nullptr) {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
    return self->handle(hwnd, msg, wp, lp);
}

LRESULT InspectorWindow::handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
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
        InvalidateRect(hwnd, nullptr, FALSE);
        return 0;
    case WM_LBUTTONUP:
        if (gfx_) {
            const float scale = std::max(1.f, static_cast<float>(GetDpiForWindow(hwnd)) / 96.f);
            const float x = static_cast<float>(GET_X_LPARAM(lp)) / scale;
            const float y = static_cast<float>(GET_Y_LPARAM(lp)) / scale;
            auto inside = [](const D2D1_RECT_F& rect, float px, float py) {
                return px >= rect.left && px < rect.right && py >= rect.top && py < rect.bottom;
            };
            if (inside(gfx_->general, x, y)) {
                tab_ = 0;
                InvalidateRect(hwnd, nullptr, FALSE);
            } else if (inside(gfx_->memory, x, y)) {
                tab_ = 1;
                InvalidateRect(hwnd, nullptr, FALSE);
            }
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
