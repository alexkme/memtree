#include "window_chrome.h"

#include <dwmapi.h>
#include <psapi.h>

namespace memtree {
namespace {

constexpr DWORD kUseImmersiveDarkMode = 20;
constexpr DWORD kWindowCornerPreference = 33;
constexpr DWORD kBorderColor = 34;
constexpr DWORD kCaptionColor = 35;
constexpr DWORD kTextColor = 36;
constexpr DWORD kSystemBackdropType = 38;
constexpr int kRoundCorners = 2;
constexpr int kBackdropTransient = 3;

void set_color(HWND hwnd, DWORD attribute, COLORREF color) {
    DwmSetWindowAttribute(hwnd, attribute, &color, sizeof(color));
}

}  // namespace

void apply_popup_chrome(HWND hwnd) {
    if (hwnd == nullptr) {
        return;
    }
    const int corners = kRoundCorners;
    DwmSetWindowAttribute(hwnd, kWindowCornerPreference, &corners, sizeof(corners));
    const int backdrop = kBackdropTransient;
    DwmSetWindowAttribute(hwnd, kSystemBackdropType, &backdrop, sizeof(backdrop));
    const BOOL dark = TRUE;
    DwmSetWindowAttribute(hwnd, kUseImmersiveDarkMode, &dark, sizeof(dark));
    const COLORREF background = RGB(28, 28, 31);
    set_color(hwnd, kBorderColor, background);
    set_color(hwnd, kCaptionColor, background);
    set_color(hwnd, kTextColor, RGB(245, 245, 247));
    const int policy = DWMNCRP_ENABLED;
    DwmSetWindowAttribute(hwnd, DWMWA_NCRENDERING_POLICY, &policy, sizeof(policy));
    // A one-pixel extended frame is what gives a borderless thick-frame window its shadow.
    MARGINS margins{1, 1, 1, 1};
    DwmExtendFrameIntoClientArea(hwnd, &margins);
}

void apply_dark_frame(HWND hwnd) {
    if (hwnd == nullptr) {
        return;
    }
    const BOOL dark = TRUE;
    DwmSetWindowAttribute(hwnd, kUseImmersiveDarkMode, &dark, sizeof(dark));
    const int corners = kRoundCorners;
    DwmSetWindowAttribute(hwnd, kWindowCornerPreference, &corners, sizeof(corners));
    const COLORREF background = RGB(28, 28, 31);
    set_color(hwnd, kCaptionColor, background);
    set_color(hwnd, kTextColor, RGB(245, 245, 247));
    set_color(hwnd, kBorderColor, RGB(58, 58, 62));
}

void trim_working_set() {
    const HANDLE process = GetCurrentProcess();
    SetProcessWorkingSetSize(process, static_cast<SIZE_T>(-1), static_cast<SIZE_T>(-1));
    EmptyWorkingSet(process);
}

std::uint64_t current_working_set() {
    PROCESS_MEMORY_COUNTERS_EX counters{};
    counters.cb = sizeof(counters);
    if (!GetProcessMemoryInfo(
            GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&counters), sizeof(counters))) {
        return 0;
    }
    return counters.WorkingSetSize;
}

}  // namespace memtree
