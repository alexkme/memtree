#pragma once

#include "format.h"

#include <windows.h>

#include <string>

namespace memtree {

struct TrayMark {
    bool show_cpu = false;
    bool show_glyph = true;
    std::wstring glyph = L"memorychip";
    std::wstring update_version;
};

class TrayIcon {
public:
    TrayIcon() = default;
    ~TrayIcon();

    TrayIcon(const TrayIcon&) = delete;
    TrayIcon& operator=(const TrayIcon&) = delete;

    void attach(HWND window, UINT callback);
    // False when the icon is not registered. The caller retries with backoff.
    bool update(const HostMetrics& metrics, const TrayMark& mark, unsigned dpi);
    bool is_added() const { return added_; }
    // Queues one tray balloon. False when the icon is not registered or the shell rejects it.
    bool show_update_balloon(const std::wstring& title, const std::wstring& body);
    void reset_added();
    void remove();
    bool icon_rect(RECT& out) const;

private:
    bool apply(DWORD message, HICON icon, const std::wstring& tip, bool include_icon);
    bool register_icon(HICON icon, const std::wstring& tip);
    void delete_registration();

    HWND window_ = nullptr;
    UINT callback_ = 0;
    bool added_ = false;
    HICON icon_ = nullptr;
    unsigned dpi_ = 0;
    std::wstring label_;
};

}  // namespace memtree
