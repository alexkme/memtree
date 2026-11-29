#include "app.h"

#include "autostart.h"
#include "grouping.h"
#include "ipc.h"
#include "log.h"
#include "version.h"
#include "window_chrome.h"

#include <commctrl.h>
#include <shellapi.h>
#include <windowsx.h>

namespace memtree {
namespace {

constexpr UINT kTrayCallback = WM_APP + 1;
constexpr UINT_PTR kSampleTimer = 1;
constexpr UINT_PTR kTrayRetryTimer = 2;

void allow_shell_message(HWND hwnd, UINT message, const wchar_t* name) {
    if (hwnd == nullptr || message == 0 || name == nullptr) {
        return;
    }
    CHANGEFILTERSTRUCT change{};
    change.cbSize = sizeof(change);
    SetLastError(0);
    const BOOL ok = ChangeWindowMessageFilterEx(hwnd, message, MSGFLT_ALLOW, &change);
    logf(
        L"ChangeWindowMessageFilterEx %s msg=%u ok=%d error=%lu status=%lu",
        name,
        message,
        ok ? 1 : 0,
        GetLastError(),
        change.ExtStatus);
}
constexpr wchar_t kSettingsKey[] = L"Software\\memtree";

enum MenuId : UINT {
    kOpen = 1,
    kRefresh = 2,
    kMemory = 3,
    kCpu = 4,
    kSettings = 5,
    kStartup = 6,
    kAbout = 7,
    kQuit = 8,
};

DWORD read_dword(HKEY key, const wchar_t* name, DWORD fallback) {
    DWORD value = fallback;
    DWORD size = sizeof(value);
    DWORD type = 0;
    if (RegQueryValueExW(key, name, nullptr, &type, reinterpret_cast<BYTE*>(&value), &size) != ERROR_SUCCESS || type != REG_DWORD) {
        return fallback;
    }
    return value;
}

void write_dword(const wchar_t* name, DWORD value) {
    HKEY key = nullptr;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, kSettingsKey, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
        return;
    }
    RegSetValueExW(key, name, 0, REG_DWORD, reinterpret_cast<const BYTE*>(&value), sizeof(value));
    RegCloseKey(key);
}

}  // namespace

int App::run(HINSTANCE instance, const LaunchOptions& options) {
    instance_ = instance;
    open_message_ = RegisterWindowMessageW(L"memtree.OpenTreemap.v1");
    taskbar_message_ = RegisterWindowMessageW(L"TaskbarCreated");
    load_settings();
    if (options.set_mode) {
        mode_ = options.cpu ? TreemapMode::Cpu : TreemapMode::Memory;
    }
    treemap_.set_mode(mode_);

    INITCOMMONCONTROLSEX controls{sizeof(controls), ICC_STANDARD_CLASSES};
    InitCommonControlsEx(&controls);

    WNDCLASSEXW window_class{};
    window_class.cbSize = sizeof(window_class);
    window_class.lpfnWndProc = &App::proc;
    window_class.hInstance = instance;
    window_class.lpszClassName = L"MemtreeTrayWindow";
    if (RegisterClassExW(&window_class) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return 1;
    }
    hwnd_ = CreateWindowExW(
        WS_EX_TOOLWINDOW,
        L"MemtreeTrayWindow",
        L"memtree",
        WS_POPUP,
        0,
        0,
        0,
        0,
        nullptr,
        nullptr,
        instance,
        this);
    if (hwnd_ == nullptr) {
        return 1;
    }

    tray_.attach(hwnd_, kTrayCallback);
    HWND shell_tray = FindWindowW(L"Shell_TrayWnd", nullptr);
    logf(
        L"tray window hwnd=%p callback=%u open_message=%u taskbar_message=%u Shell_TrayWnd=%p",
        static_cast<void*>(hwnd_),
        kTrayCallback,
        open_message_,
        taskbar_message_,
        static_cast<void*>(shell_tray));
    treemap_.on_mode = [this](TreemapMode mode) { apply_mode(mode); };
    treemap_.on_visibility = [this](bool) { note_ui(); };
    treemap_.on_panels = [this]() { note_ui(); };
    treemap_.on_settings = [this]() { show_settings(); };
    treemap_.on_resized = [this](int width, int height) { save_size(width, height); };
    treemap_.hits_tray = [this]() { return cursor_on_tray(); };
    treemap_.is_companion = [this](HWND other) {
        return other == settings_.hwnd() || (settings_.hwnd() != nullptr && IsChild(settings_.hwnd(), other));
    };
    settings_.on_mode = [this](TreemapMode mode) { apply_mode(mode); };
    settings_.on_startup = [this](bool enabled) { return set_startup(enabled); };
    settings_.on_updates = [this](bool enabled) {
        updates_ = enabled;
        save_updates();
    };
    settings_.on_closed = [this]() { note_ui(); };

    // Explorer is medium integrity. Without these, TaskbarCreated and the tray
    // callback never reach an elevated window, so a logon race leaves no icon
    // and clicks do nothing.
    allow_shell_message(hwnd_, taskbar_message_, L"TaskbarCreated");
    allow_shell_message(hwnd_, kTrayCallback, L"tray-callback");
    allow_shell_message(hwnd_, WM_COMMAND, L"WM_COMMAND");
    allow_shell_message(hwnd_, WM_COPYDATA, L"WM_COPYDATA");
    allow_shell_message(hwnd_, open_message_, L"open");
    ipc_.start(hwnd_, open_message_);
    clear_run_key();

    // Two samples with a short gap so the first tray tooltip already has a CPU percent.
    log_line(L"startup sample begin");
    sampler_.sample();
    collector_.sample();
    log_line(L"startup sample end");
    Sleep(200);
    last_save_ms_ = current_time_ms();
    tick();
    set_timer();
    if (options.open_treemap) {
        show_treemap();
    }

    MSG message{};
    while (GetMessageW(&message, nullptr, 0, 0) > 0) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
    if (!quitting_) {
        quit();
    }
    return static_cast<int>(message.wParam);
}

LRESULT CALLBACK App::proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    App* self = nullptr;
    if (msg == WM_NCCREATE) {
        auto* created = reinterpret_cast<CREATESTRUCTW*>(lp);
        self = static_cast<App*>(created->lpCreateParams);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        if (self != nullptr) {
            self->hwnd_ = hwnd;
        }
    } else {
        self = reinterpret_cast<App*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    }
    if (self == nullptr) {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
    return self->handle(hwnd, msg, wp, lp);
}

LRESULT App::handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == open_message_ && open_message_ != 0) {
        logf(L"IPC message received open wp=%llu lp=%lld", static_cast<unsigned long long>(wp), static_cast<long long>(lp));
        if (wp == 0) {
            apply_mode(TreemapMode::Memory);
        } else if (wp == 1) {
            apply_mode(TreemapMode::Cpu);
        }
        show_treemap();
        return 0;
    }
    if (msg == taskbar_message_ && taskbar_message_ != 0) {
        log_line(L"TaskbarCreated");
        tray_.reset_added();
        tray_retry_ms_ = 500;
        refresh_tray();
        return 0;
    }
    switch (msg) {
    case kTrayCallback: {
        const UINT code = LOWORD(lp);
        if (code != WM_MOUSEMOVE) {
            logf(
                L"tray callback code=%u x=%ld y=%ld",
                code,
                static_cast<long>(GET_X_LPARAM(wp)),
                static_cast<long>(GET_Y_LPARAM(wp)));
        }
        if (code == NIN_SELECT || code == NIN_KEYSELECT) {
            toggle_treemap();
        } else if (code == WM_CONTEXTMENU) {
            show_menu(GET_X_LPARAM(wp), GET_Y_LPARAM(wp));
        }
        return 0;
    }
    case WM_TIMER:
        if (wp == kSampleTimer) {
            tick();
        } else if (wp == kTrayRetryTimer) {
            refresh_tray();
        }
        return 0;
    case WM_CLOSE:
        quit();
        return 0;
    case WM_ENDSESSION:
        history_.save();
        return 0;
    case WM_QUERYENDSESSION:
        history_.save();
        return TRUE;
    case WM_DESTROY:
        if (!quitting_) {
            quitting_ = true;
            PostQuitMessage(0);
        }
        return 0;
    default:
        break;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

void App::refresh_tray() {
    if (hwnd_ == nullptr || quitting_) {
        return;
    }
    if (tray_.update(latest_, mode_ == TreemapMode::Cpu, icon_dpi())) {
        tray_retry_ms_ = 500;
        KillTimer(hwnd_, kTrayRetryTimer);
        return;
    }
    SetTimer(hwnd_, kTrayRetryTimer, tray_retry_ms_, nullptr);
    if (tray_retry_ms_ < 8000) {
        tray_retry_ms_ *= 2;
    }
}

void App::tick() {
    latest_ = sampler_.sample();
    refresh_tray();
    if (treemap_.needs_processes()) {
        treemap_.set_groups(group_processes(collector_.sample()));
    }
    const std::int64_t now = current_time_ms();
    history_.record(latest_, now);
    if (last_save_ms_ == 0) {
        last_save_ms_ = now;
    }
    if (now - last_save_ms_ >= 10 * 60 * 1000) {
        history_.save();
        last_save_ms_ = now;
    }
}

void App::set_timer() {
    if (hwnd_ == nullptr) {
        return;
    }
    SetTimer(hwnd_, kSampleTimer, treemap_.needs_processes() ? 1000 : 2000, nullptr);
}

void App::note_ui() {
    set_timer();
    if (!treemap_.needs_processes() && !settings_.visible()) {
        collector_.release_caches();
        trim_working_set();
    }
}

void App::apply_mode(TreemapMode mode) {
    mode_ = mode;
    treemap_.set_mode(mode);
    save_mode();
    tray_.update(latest_, mode_ == TreemapMode::Cpu, icon_dpi());
}

void App::show_treemap() {
    RECT anchor{};
    if (!tray_.icon_rect(anchor)) {
        anchor = {};
    }
    treemap_.show_near(instance_, anchor);
    tick();
}

void App::toggle_treemap() {
    if (treemap_.visible()) {
        treemap_.hide();
    } else {
        show_treemap();
    }
}

void App::show_menu(int x, int y) {
    HMENU menu = CreatePopupMenu();
    if (menu == nullptr) {
        return;
    }
    AppendMenuW(menu, MF_STRING, kOpen, L"Open Treemap");
    AppendMenuW(menu, MF_STRING, kRefresh, L"Refresh Now");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kMemory, L"Display: Memory %");
    AppendMenuW(menu, MF_STRING, kCpu, L"Display: CPU %");
    CheckMenuRadioItem(menu, kMemory, kCpu, mode_ == TreemapMode::Cpu ? kCpu : kMemory, MF_BYCOMMAND);
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kSettings, L"Settings...");
    AppendMenuW(menu, MF_STRING | (autostart_installed() ? MF_CHECKED : 0), kStartup, L"Start at login");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kAbout, L"About memtree " MEMTREE_VERSION_WSTRING);
    AppendMenuW(menu, MF_STRING, kQuit, L"Quit");

    POINT cursor{x, y};
    HMONITOR monitor = MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    GetMonitorInfoW(monitor, &info);
    UINT flags = TPM_RIGHTBUTTON | TPM_RETURNCMD | TPM_NONOTIFY;
    if (y > (info.rcWork.top + info.rcWork.bottom) / 2) {
        flags |= TPM_BOTTOMALIGN;
    }
    if (x > (info.rcWork.left + info.rcWork.right) / 2) {
        flags |= TPM_RIGHTALIGN;
    }
    SetForegroundWindow(hwnd_);
    const UINT command = TrackPopupMenu(menu, flags, x, y, 0, hwnd_, nullptr);
    PostMessageW(hwnd_, WM_NULL, 0, 0);
    DestroyMenu(menu);

    switch (command) {
    case kOpen:
        show_treemap();
        break;
    case kRefresh:
        tick();
        break;
    case kMemory:
        apply_mode(TreemapMode::Memory);
        break;
    case kCpu:
        apply_mode(TreemapMode::Cpu);
        break;
    case kSettings:
        show_settings();
        break;
    case kStartup:
        set_startup(!autostart_installed());
        break;
    case kAbout:
        MessageBoxW(
            hwnd_,
            L"memtree " MEMTREE_VERSION_WSTRING L"\n\nA small memory and CPU monitor.",
            L"About memtree",
            MB_OK | MB_ICONINFORMATION);
        break;
    case kQuit:
        quit();
        break;
    default:
        break;
    }
}

void App::quit() {
    if (quitting_) {
        return;
    }
    quitting_ = true;
    ipc_.stop();
    if (hwnd_ != nullptr) {
        KillTimer(hwnd_, kSampleTimer);
        KillTimer(hwnd_, kTrayRetryTimer);
    }
    history_.save();
    save_mode();
    save_updates();
    tray_.remove();
    settings_.destroy();
    treemap_.destroy();
    if (hwnd_ != nullptr) {
        HWND hwnd = hwnd_;
        hwnd_ = nullptr;
        DestroyWindow(hwnd);
    }
    PostQuitMessage(0);
}

unsigned App::icon_dpi() const {
    HWND tray = FindWindowW(L"Shell_TrayWnd", nullptr);
    if (tray != nullptr) {
        const UINT dpi = GetDpiForWindow(tray);
        if (dpi != 0) {
            return dpi;
        }
    }
    return GetDpiForSystem();
}

bool App::cursor_on_tray() const {
    RECT rect{};
    if (!tray_.icon_rect(rect)) {
        return false;
    }
    InflateRect(&rect, 12, 12);
    POINT cursor{};
    if (!GetCursorPos(&cursor)) {
        return false;
    }
    return PtInRect(&rect, cursor) != FALSE;
}

void App::load_settings() {
    HKEY key = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kSettingsKey, 0, KEY_QUERY_VALUE, &key) != ERROR_SUCCESS) {
        return;
    }
    const DWORD mode = read_dword(key, L"DisplayMode", 0);
    mode_ = mode == 1 ? TreemapMode::Cpu : TreemapMode::Memory;
    updates_ = read_dword(key, L"CheckForUpdates", 1) != 0;
    const int width = static_cast<int>(read_dword(key, L"WindowWidth", 0));
    const int height = static_cast<int>(read_dword(key, L"WindowHeight", 0));
    treemap_.set_initial_size(width, height);
    RegCloseKey(key);
}

void App::save_mode() const {
    write_dword(L"DisplayMode", mode_ == TreemapMode::Cpu ? 1u : 0u);
}

void App::save_updates() const {
    write_dword(L"CheckForUpdates", updates_ ? 1u : 0u);
}

void App::show_settings() {
    settings_.show(instance_, treemap_.visible() ? treemap_.hwnd() : hwnd_, mode_, autostart_installed(), updates_);
}

bool App::set_startup(bool enabled) {
    std::wstring error;
    const bool ok = enabled ? autostart_install(error) : autostart_uninstall(error);
    if (!ok && hwnd_ != nullptr) {
        MessageBoxW(hwnd_, error.c_str(), L"Start at login", MB_OK | MB_ICONWARNING);
    }
    return ok;
}

void App::save_size(int width, int height) const {
    if (width < 360 || height < 280) {
        return;
    }
    write_dword(L"WindowWidth", static_cast<DWORD>(width));
    write_dword(L"WindowHeight", static_cast<DWORD>(height));
}

}  // namespace memtree
