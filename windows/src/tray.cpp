#include "tray.h"

#include "glyphs.h"
#include "log.h"

#include <shellapi.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace memtree {
namespace {

#ifndef NIF_SHOWTIP
#define NIF_SHOWTIP 0x00000080
#endif

struct Pixel {
    unsigned char b;
    unsigned char g;
    unsigned char r;
    unsigned char a;
};

bool in_round_rect(int x, int y, int width, int height, int radius) {
    if (x < 0 || y < 0 || x >= width || y >= height) {
        return false;
    }
    int dx = 0;
    int dy = 0;
    if (x < radius && y < radius) {
        dx = radius - 1 - x;
        dy = radius - 1 - y;
    } else if (x >= width - radius && y < radius) {
        dx = x - (width - radius);
        dy = radius - 1 - y;
    } else if (x < radius && y >= height - radius) {
        dx = radius - 1 - x;
        dy = y - (height - radius);
    } else if (x >= width - radius && y >= height - radius) {
        dx = x - (width - radius);
        dy = y - (height - radius);
    } else {
        return true;
    }
    return dx * dx + dy * dy <= radius * radius;
}

HBITMAP make_dib(int size, void** bits) {
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = size;
    info.bmiHeader.biHeight = -size;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    return CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, bits, nullptr, 0);
}

HICON make_usage_icon(const wchar_t* text, const wchar_t* secondary, const wchar_t* glyph, int size) {
    if (text == nullptr || size < 8) {
        return nullptr;
    }
    void* color_bits = nullptr;
    void* mask_bits = nullptr;
    HBITMAP color = make_dib(size, &color_bits);
    HBITMAP mask = make_dib(size, &mask_bits);
    if (color == nullptr || mask == nullptr || color_bits == nullptr || mask_bits == nullptr) {
        if (color != nullptr) {
            DeleteObject(color);
        }
        if (mask != nullptr) {
            DeleteObject(mask);
        }
        return nullptr;
    }

    auto* pixels = static_cast<Pixel*>(color_bits);
    const int radius = std::max(2, size / 5);
    const Pixel background{180, 92, 36, 255};
    for (int y = 0; y < size; ++y) {
        for (int x = 0; x < size; ++x) {
            pixels[y * size + x] = in_round_rect(x, y, size, size, radius) ? background : Pixel{0, 0, 0, 0};
        }
    }

    auto* text_pixels = static_cast<Pixel*>(mask_bits);
    std::fill(text_pixels, text_pixels + static_cast<size_t>(size) * static_cast<size_t>(size), Pixel{0, 0, 0, 255});

    const bool has_glyph = glyph != nullptr && glyph[0] != L'\0';
    const int glyph_w = has_glyph ? std::max(8, size * 42 / 100) : 0;
    RECT text_bounds{glyph_w, 0, size, size};
    HDC dc = CreateCompatibleDC(nullptr);
    HGDIOBJ previous_bitmap = SelectObject(dc, mask);
    int font_px = std::max(8, size * 3 / 5);
    if (secondary != nullptr || has_glyph || wcslen(text) >= 3) {
        font_px = std::max(7, secondary != nullptr ? size * 2 / 5 : size / 2);
    }
    HFONT font = CreateFontW(
        -font_px,
        0,
        0,
        0,
        FW_BOLD,
        FALSE,
        FALSE,
        FALSE,
        DEFAULT_CHARSET,
        OUT_DEFAULT_PRECIS,
        CLIP_DEFAULT_PRECIS,
        ANTIALIASED_QUALITY,
        DEFAULT_PITCH | FF_DONTCARE,
        L"Segoe UI");
    HGDIOBJ previous_font = SelectObject(dc, font);
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, RGB(255, 255, 255));
    if (secondary == nullptr) {
        DrawTextW(dc, text, -1, &text_bounds, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    } else {
        RECT top = text_bounds;
        top.bottom = text_bounds.top + (text_bounds.bottom - text_bounds.top) / 2;
        RECT bottom = text_bounds;
        bottom.top = top.bottom;
        DrawTextW(dc, text, -1, &top, DT_CENTER | DT_BOTTOM | DT_SINGLELINE | DT_NOPREFIX);
        DrawTextW(dc, secondary, -1, &bottom, DT_CENTER | DT_TOP | DT_SINGLELINE | DT_NOPREFIX);
    }
    SelectObject(dc, previous_font);
    SelectObject(dc, previous_bitmap);
    DeleteObject(font);
    DeleteDC(dc);

    for (int index = 0; index < size * size; ++index) {
        const unsigned coverage = text_pixels[index].r;
        if (coverage == 0 || pixels[index].a == 0) {
            continue;
        }
        const unsigned inverse = 255 - coverage;
        pixels[index].b = static_cast<unsigned char>(coverage + pixels[index].b * inverse / 255);
        pixels[index].g = static_cast<unsigned char>(coverage + pixels[index].g * inverse / 255);
        pixels[index].r = static_cast<unsigned char>(coverage + pixels[index].r * inverse / 255);
        pixels[index].a = static_cast<unsigned char>(coverage + pixels[index].a * inverse / 255);
    }

    if (has_glyph) {
        HDC glyph_dc = CreateCompatibleDC(nullptr);
        HGDIOBJ previous = SelectObject(glyph_dc, color);
        RECT glyph_rect{1, 1, glyph_w - 1, size - 1};
        draw_menu_glyph(glyph_dc, glyph_rect, glyph, RGB(255, 255, 255));
        SelectObject(glyph_dc, previous);
        DeleteDC(glyph_dc);
    }

    HBITMAP mono = CreateBitmap(size, size, 1, 1, nullptr);
    ICONINFO icon_info{};
    icon_info.fIcon = TRUE;
    icon_info.hbmColor = color;
    icon_info.hbmMask = mono;
    HICON icon = CreateIconIndirect(&icon_info);
    DeleteObject(color);
    DeleteObject(mask);
    if (mono != nullptr) {
        DeleteObject(mono);
    }
    return icon;
}

const wchar_t* notify_message_name(DWORD message) {
    switch (message) {
    case NIM_ADD:
        return L"NIM_ADD";
    case NIM_MODIFY:
        return L"NIM_MODIFY";
    case NIM_DELETE:
        return L"NIM_DELETE";
    case NIM_SETVERSION:
        return L"NIM_SETVERSION";
    default:
        return L"NIM_OTHER";
    }
}

const wchar_t* notify_error_name(DWORD error) {
    switch (error) {
    case ERROR_SUCCESS:
        return L"ERROR_SUCCESS";
    case ERROR_FILE_NOT_FOUND:
        return L"ERROR_FILE_NOT_FOUND";
    case ERROR_ACCESS_DENIED:
        return L"ERROR_ACCESS_DENIED";
    case ERROR_INVALID_PARAMETER:
        return L"ERROR_INVALID_PARAMETER";
    case ERROR_TIMEOUT:
        return L"ERROR_TIMEOUT";
    default:
        return L"";
    }
}

bool notify(DWORD message, NOTIFYICONDATAW& data) {
    SetLastError(0);
    const ULONGLONG started = GetTickCount64();
    const BOOL ok = Shell_NotifyIconW(message, &data);
    const DWORD error = GetLastError();
    logf(
        L"Shell_NotifyIcon %s hwnd=%p uID=%u cbSize=%u flags=0x%lX ok=%d error=%lu %s elapsed=%llums",
        notify_message_name(message),
        static_cast<void*>(data.hWnd),
        data.uID,
        data.cbSize,
        data.uFlags,
        ok ? 1 : 0,
        error,
        notify_error_name(error),
        static_cast<unsigned long long>(GetTickCount64() - started));
    return ok != FALSE;
}

std::wstring icon_key(const HostMetrics& metrics, const TrayMark& mark, int size) {
    std::wstring key = std::to_wstring(metrics.mem_percent);
    key += mark.show_cpu ? L"/c" : L"/m";
    if (mark.show_cpu) {
        key += metrics.cpu_known ? std::to_wstring(static_cast<int>(std::lround(metrics.cpu_percent))) : L"-";
    }
    key += L"|";
    key += mark.show_glyph ? mark.glyph : L"";
    key += L"|";
    key += std::to_wstring(size);
    return key;
}

std::wstring with_update_tip(const HostMetrics& metrics, const std::wstring& version) {
    std::wstring tip = tooltip_text(metrics);
    if (version.empty()) {
        return tip;
    }
    const std::wstring extra = L"\nUpdate available: " + version;
    if (tip.size() + extra.size() <= 127) {
        tip += extra;
        return tip;
    }
    if (extra.size() < 127) {
        tip.resize(127 - extra.size());
        tip += extra;
    }
    return tip;
}

}  // namespace

TrayIcon::~TrayIcon() {
    remove();
}

void TrayIcon::attach(HWND window, UINT callback) {
    window_ = window;
    callback_ = callback;
}

bool TrayIcon::apply(DWORD message, HICON icon, const std::wstring& tip, bool include_icon) {
    if (window_ == nullptr) {
        return false;
    }
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = 1;
    data.uFlags = NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
    data.uCallbackMessage = callback_;
    wcsncpy_s(data.szTip, tip.c_str(), _TRUNCATE);
    if (include_icon && icon != nullptr) {
        data.uFlags |= NIF_ICON;
        data.hIcon = icon;
    }
    return notify(message, data);
}

void TrayIcon::delete_registration() {
    if (window_ == nullptr) {
        added_ = false;
        return;
    }
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = 1;
    notify(NIM_DELETE, data);
    added_ = false;
}

bool TrayIcon::register_icon(HICON icon, const std::wstring& tip) {
    if (!apply(NIM_ADD, icon, tip, icon != nullptr)) {
        log_line(L"Shell_NotifyIcon NIM_ADD failed; deleting a stale icon with the same hwnd and uID");
        delete_registration();
        if (!apply(NIM_ADD, icon, tip, icon != nullptr)) {
            return false;
        }
    }
    NOTIFYICONDATAW version{};
    version.cbSize = sizeof(version);
    version.hWnd = window_;
    version.uID = 1;
    version.uVersion = NOTIFYICON_VERSION_4;
    notify(NIM_SETVERSION, version);
    added_ = true;
    RECT rect{};
    NOTIFYICONIDENTIFIER id{};
    id.cbSize = sizeof(id);
    id.hWnd = window_;
    id.uID = 1;
    const HRESULT hr = Shell_NotifyIconGetRect(&id, &rect);
    logf(
        L"Shell_NotifyIconGetRect hr=0x%08lX rect=%ld,%ld,%ld,%ld",
        static_cast<unsigned long>(hr),
        rect.left,
        rect.top,
        rect.right,
        rect.bottom);
    return true;
}

bool TrayIcon::update(const HostMetrics& metrics, const TrayMark& mark, unsigned dpi) {
    if (window_ == nullptr) {
        return false;
    }
    if (dpi == 0) {
        dpi = 96;
    }
    if (FindWindowW(L"Shell_TrayWnd", nullptr) == nullptr) {
        log_line(L"Shell_NotifyIcon skipped: Shell_TrayWnd is not ready");
        added_ = false;
        return false;
    }
    const int size = std::max(16, GetSystemMetricsForDpi(SM_CXSMICON, dpi));
    const std::wstring label = icon_key(metrics, mark, size);
    const std::wstring tip = with_update_tip(metrics, mark.update_version);
    const bool label_changed = label != label_ || dpi != dpi_;
    HICON next = nullptr;
    if (!added_ || label_changed) {
        const std::wstring memory = std::to_wstring(metrics.mem_percent);
        std::wstring cpu;
        const wchar_t* secondary = nullptr;
        if (mark.show_cpu) {
            cpu = metrics.cpu_known ? std::to_wstring(static_cast<int>(std::lround(metrics.cpu_percent))) : L"\u2013";
            secondary = cpu.c_str();
        }
        next = make_usage_icon(memory.c_str(), secondary, mark.show_glyph ? mark.glyph.c_str() : nullptr, size);
        if (next == nullptr && icon_ == nullptr) {
            return false;
        }
    }
    HICON shown = next != nullptr ? next : icon_;
    bool ok = false;
    if (!added_) {
        ok = register_icon(shown, tip);
    } else if (!apply(NIM_MODIFY, shown, tip, next != nullptr)) {
        log_line(L"Shell_NotifyIcon NIM_MODIFY failed; re-adding the icon");
        delete_registration();
        ok = register_icon(shown, tip);
    } else {
        ok = true;
    }
    if (!ok) {
        if (next != nullptr) {
            DestroyIcon(next);
        }
        return false;
    }
    if (next != nullptr) {
        if (icon_ != nullptr) {
            DestroyIcon(icon_);
        }
        icon_ = next;
        label_ = label;
        dpi_ = dpi;
    }
    return true;
}

bool TrayIcon::show_update_balloon(const std::wstring& title, const std::wstring& body) {
    if (!added_ || window_ == nullptr || title.empty()) {
        return false;
    }
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = window_;
    data.uID = 1;
    data.uFlags = NIF_INFO;
    data.dwInfoFlags = NIIF_INFO;
    wcsncpy_s(data.szInfoTitle, title.c_str(), _TRUNCATE);
    wcsncpy_s(data.szInfo, body.c_str(), _TRUNCATE);
    return notify(NIM_MODIFY, data);
}

void TrayIcon::reset_added() {
    added_ = false;
}

void TrayIcon::remove() {
    if (added_ && window_ != nullptr) {
        NOTIFYICONDATAW data{};
        data.cbSize = sizeof(data);
        data.hWnd = window_;
        data.uID = 1;
        notify(NIM_DELETE, data);
    }
    added_ = false;
    if (icon_ != nullptr) {
        DestroyIcon(icon_);
        icon_ = nullptr;
    }
    label_.clear();
}

bool TrayIcon::icon_rect(RECT& out) const {
    if (!added_ || window_ == nullptr) {
        return false;
    }
    NOTIFYICONIDENTIFIER id{};
    id.cbSize = sizeof(id);
    id.hWnd = window_;
    id.uID = 1;
    return Shell_NotifyIconGetRect(&id, &out) == S_OK;
}

}  // namespace memtree
