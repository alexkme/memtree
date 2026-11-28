#pragma once

#include "format.h"

#include <windows.h>

#include <string>

namespace memtree {

class TrayIcon {
public:
    TrayIcon() = default;
    ~TrayIcon();

    TrayIcon(const TrayIcon&) = delete;
    TrayIcon& operator=(const TrayIcon&) = delete;

    void attach(HWND window, UINT callback);
    void update(const HostMetrics& metrics, bool cpu_mode, unsigned dpi);
    void reset_added();
    void remove();
    bool icon_rect(RECT& out) const;

private:
    bool apply(DWORD message, HICON icon, const std::wstring& tip, bool include_icon);

    HWND window_ = nullptr;
    UINT callback_ = 0;
    bool added_ = false;
    HICON icon_ = nullptr;
    unsigned dpi_ = 0;
    std::wstring label_;
};

}  // namespace memtree
