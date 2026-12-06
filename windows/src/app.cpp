#include "app.h"

#include "autostart.h"
#include "cli_adapt.h"
#include "cli_contract.h"
#include "grouping.h"
#include "log.h"
#include "series_analysis.h"
#include "treemap_refresh.h"
#include "update_check.h"
#include "version.h"
#include "window_chrome.h"

#include <commctrl.h>
#include <shellapi.h>
#include <windowsx.h>

#include <algorithm>

namespace memtree {
namespace {

constexpr UINT kTrayCallback = WM_APP + 1;
constexpr UINT kUpdateDone = WM_APP + 21;
constexpr UINT_PTR kSampleTimer = 1;
constexpr UINT_PTR kTrayRetryTimer = 2;
constexpr UINT_PTR kTreemapTimer = 3;
constexpr UINT_PTR kUpdateTimer = 4;
constexpr UINT kDesktopSwitch = WM_APP + 22;

HWND desktop_hook_hwnd = nullptr;

void CALLBACK on_desktop_switch(HWINEVENTHOOK, DWORD, HWND, LONG, LONG, DWORD, DWORD) {
    if (desktop_hook_hwnd != nullptr) {
        PostMessageW(desktop_hook_hwnd, kDesktopSwitch, 0, 0);
    }
}
constexpr int kHotKeyId = 1;
constexpr unsigned long long kUpdateIntervalSec = 24ull * 60ull * 60ull;
constexpr unsigned long long kUpdateRetrySec = 6ull * 60ull * 60ull;

enum MenuId : UINT {
    kOpen = 1,
    kRefreshNow = 2,
    kMemory = 3,
    kMemoryCpu = 4,
    kSettings = 5,
    kStartup = 6,
    kAbout = 7,
    kQuit = 8,
    kUpdate = 9,
    kCheckUpdates = 10,
    kEvery5 = 11,
    kEvery8 = 12,
    kEvery10 = 13,
};

struct UpdateRequest {
    HWND hwnd = nullptr;
    bool manual = false;
};

DWORD WINAPI update_thread_main(void* param) {
    auto* request = static_cast<UpdateRequest*>(param);
    UpdateStatus status = check_for_update();
    auto* box = new UpdateStatus(std::move(status));
    if (request->hwnd == nullptr || !PostMessageW(request->hwnd, kUpdateDone, request->manual ? 1 : 0, reinterpret_cast<LPARAM>(box))) {
        delete box;
    }
    delete request;
    return 0;
}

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
    settings_message_ = RegisterWindowMessageW(L"memtree.OpenSettings.v1");
    taskbar_message_ = RegisterWindowMessageW(L"TaskbarCreated");
    load_state();

    INITCOMMONCONTROLSEX controls{sizeof(controls), ICC_STANDARD_CLASSES | ICC_TAB_CLASSES};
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
    desktop_hook_hwnd = hwnd_;
    desktop_hook_ = SetWinEventHook(
        EVENT_SYSTEM_DESKTOPSWITCH,
        EVENT_SYSTEM_DESKTOPSWITCH,
        nullptr,
        on_desktop_switch,
        0,
        0,
        WINEVENT_OUTOFCONTEXT);

    tray_.attach(hwnd_, kTrayCallback);
    logf(
        L"tray window hwnd=%p callback=%u open_message=%u settings_message=%u taskbar_message=%u",
        static_cast<void*>(hwnd_),
        kTrayCallback,
        open_message_,
        settings_message_,
        taskbar_message_);
    treemap_.on_visibility = [this](bool) { note_ui(); };
    treemap_.on_refresh = [this](bool sample_now) {
        sync_treemap_timer();
        if (sample_now) {
            sample_processes();
        }
    };
    treemap_.on_screen_changed = [this]() { note_treemap_screen(); };
    treemap_.on_panels = [this]() { note_ui(); };
    treemap_.on_settings = [this]() { show_settings(); };
    treemap_.on_watches = [this](const std::vector<GroupWatch>& next) { apply_watches(next); };
    treemap_.on_resized = [this](int width, int height) { save_size(width, height); };
    treemap_.on_canvas = [this](double area) {
        if (settings_window_.visible()) {
            settings_window_.set_canvas_area(area);
        }
    };
    treemap_.hits_tray = [this]() { return cursor_on_tray(); };
    treemap_.is_companion = [this](HWND other) {
        return other == settings_window_.hwnd() || (settings_window_.hwnd() != nullptr && IsChild(settings_window_.hwnd(), other));
    };
    treemap_.set_watches(watches_);
    treemap_.apply_layout(settings_, true);
    settings_window_.on_change = [this](const AppSettings& next) { apply_settings(next); };
    settings_window_.on_watches = [this](const std::vector<GroupWatch>& next) { apply_watches(next); };
    settings_window_.on_hotkey = [this](const std::optional<HotKeyCombo>& combo) { apply_hotkey(combo); };
    settings_window_.on_startup = [this](bool enabled) { return set_startup(enabled); };
    settings_window_.on_closed = [this]() { note_ui(); };

    allow_shell_message(hwnd_, taskbar_message_, L"TaskbarCreated");
    allow_shell_message(hwnd_, kTrayCallback, L"tray-callback");
    allow_shell_message(hwnd_, WM_COMMAND, L"WM_COMMAND");
    allow_shell_message(hwnd_, WM_COPYDATA, L"WM_COPYDATA");
    allow_shell_message(hwnd_, open_message_, L"open");
    allow_shell_message(hwnd_, settings_message_, L"settings");
    ipc_.start(hwnd_, open_message_, settings_message_, &App::ipc_thunk, this);
    clear_run_key();
    register_hotkey();

    log_line(L"startup sample begin");
    sampler_.sample();
    collector_.sample();
    log_line(L"startup sample end");
    Sleep(200);
    last_save_ms_ = current_time_ms();
    tick();
    set_timer();
    schedule_update();
    deliver_update_notice(UpdateNoticeOccasion::Launch);
    if (options.open_treemap) {
        show_treemap(options.set_mode && options.cpu ? TreemapMode::Cpu : TreemapMode::Memory);
    }
    if (options.open_settings) {
        show_settings();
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
        show_treemap(wp == 1 ? TreemapMode::Cpu : TreemapMode::Memory);
        return 0;
    }
    if (msg == settings_message_ && settings_message_ != 0) {
        log_line(L"IPC message received settings");
        show_settings();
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
        } else if (code == NIN_BALLOONUSERCLICK) {
            open_update();
        } else if (code == WM_CONTEXTMENU) {
            show_menu(GET_X_LPARAM(wp), GET_Y_LPARAM(wp));
        }
        return 0;
    }
    case WM_HOTKEY:
        if (wp == kHotKeyId) {
            toggle_treemap();
            return 0;
        }
        break;
    case kUpdateDone: {
        auto* status = reinterpret_cast<UpdateStatus*>(lp);
        const bool manual = wp != 0;
        if (update_thread_ != nullptr) {
            CloseHandle(update_thread_);
            update_thread_ = nullptr;
        }
        if (status != nullptr) {
            if (!quitting_) {
                finish_update(*status, manual);
            }
            delete status;
        }
        return 0;
    }
    case WM_TIMER:
        if (wp == kSampleTimer) {
            sample_host();
            if (treemap_interval_ms_ == 0 && treemap_.burst_enabled()) {
                note_treemap_screen();
            }
        } else if (wp == kTreemapTimer) {
            sample_processes();
        } else if (wp == kTrayRetryTimer) {
            refresh_tray();
        } else if (wp == kUpdateTimer) {
            KillTimer(hwnd_, kUpdateTimer);
            begin_update(false);
        }
        return 0;
    case kDesktopSwitch:
        note_treemap_screen();
        return 0;
    case WM_CLOSE:
        quit();
        return 0;
    case WM_ENDSESSION:
        history_.save();
        groups_.save();
        return 0;
    case WM_QUERYENDSESSION:
        history_.save();
        groups_.save();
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

TrayMark App::tray_mark() const {
    TrayMark mark;
    mark.show_cpu = settings_.show_cpu;
    mark.show_glyph = settings_.show_menu_icon;
    mark.glyph = settings_.menu_icon;
    if (settings_.check_for_updates) {
        mark.update_version = update_version_;
    }
    return mark;
}

void App::refresh_tray() {
    if (hwnd_ == nullptr || quitting_) {
        return;
    }
    if (tray_.update(latest_, tray_mark(), icon_dpi())) {
        tray_retry_ms_ = 500;
        KillTimer(hwnd_, kTrayRetryTimer);
        flush_pending_balloon();
        return;
    }
    SetTimer(hwnd_, kTrayRetryTimer, tray_retry_ms_, nullptr);
    if (tray_retry_ms_ < 8000) {
        tray_retry_ms_ *= 2;
    }
}

std::wstring App::ipc_thunk(void* self, const std::wstring& command) {
    return static_cast<App*>(self)->answer_ipc(command);
}

std::wstring App::answer_ipc(const std::wstring& command) {
    const auto query = parse_ipc_query(to_utf8(command));
    if (!query) {
        return {};
    }
    const std::int64_t now_s = current_time_ms() / 1000;
    int code = 0;
    std::string body;
    switch (query->command) {
    case CliCommand::Status: {
        HostSampler sampler;
        sampler.sample();
        Sleep(250);
        const HostMetrics metrics = sampler.sample();
        body = query->json ? status_json(host_view(metrics), now_s, MEMTREE_VERSION_STRING, now_s)
                           : to_utf8(status_text(metrics));
        break;
    }
    case CliCommand::Top: {
        ProcessCollector collector;
        collector.sample();
        Sleep(300);
        const std::vector<ProcessGroup> groups = group_processes(collector.sample());
        const int count = query->count.value_or(kTopCount);
        if (query->json) {
            body = top_json(
                select_top(top_groups(groups), query->cpu, count, query->include_members),
                MEMTREE_VERSION_STRING,
                now_s);
        } else {
            body = to_utf8(top_text(groups, query->cpu ? TreemapMode::Cpu : TreemapMode::Memory, count));
        }
        break;
    }
    case CliCommand::History: {
        const std::vector<HistorySample> rows =
            history_.samples(query->five_minute ? HistoryBucket::FiveMinute : HistoryBucket::OneMinute);
        const int count = query->count.value_or(kHistoryCount);
        body = query->json
            ? history_json(rows, query->five_minute, query->since_unix_s, count, MEMTREE_VERSION_STRING, now_s)
            : history_text(rows, query->five_minute, query->since_unix_s, count, false);
        break;
    }
    case CliCommand::Find: {
        ProcessCollector collector;
        collector.sample();
        Sleep(300);
        const std::vector<TopGroup> groups = top_groups(group_processes(collector.sample()));
        const int count = query->count.value_or(kFindCount);
        const FindResult found = find_matches(groups, query->query, query->cpu, count);
        code = found.code;
        if (query->json) {
            const GroupBuffer stored = groups_.state();
            std::optional<GroupSeries> decoded;
            FindSeries view;
            view.missing = stored.missing;
            view.corrupt = stored.corrupt;
            view.since_unix_s = query->since_unix_s;
            if (!stored.missing && !stored.corrupt) {
                decoded = decode_groups(stored.packed.data(), stored.packed.size());
                if (!decoded) {
                    view.corrupt = true;
                } else {
                    view.series = &*decoded;
                    view.missing = false;
                }
            }
            body = find_json(found, query->query, query->cpu, count, MEMTREE_VERSION_STRING, now_s, view);
        } else {
            body = found.code == 0 ? found.text : found.message;
        }
        break;
    }
    case CliCommand::Pressure: {
        HostSampler sampler;
        const HostMetrics metrics = sampler.sample();
        std::vector<HistorySample> rows;
        if (query->since_unix_s) {
            rows = pressure_window(
                history_.samples(HistoryBucket::OneMinute),
                history_.samples(HistoryBucket::FiveMinute),
                *query->since_unix_s);
        }
        const HostView view = host_view(metrics);
        body = query->json ? pressure_json(view, now_s, query->since_unix_s, rows, MEMTREE_VERSION_STRING, now_s)
                           : pressure_text(view, query->since_unix_s, rows);
        break;
    }
    case CliCommand::Diff:
    case CliCommand::Leak:
    case CliCommand::Spike: {
        const SeriesCommand series_kind = query->command == CliCommand::Diff
            ? SeriesCommand::Diff
            : (query->command == CliCommand::Leak ? SeriesCommand::Leak : SeriesCommand::Spike);
        const std::int64_t since = resolved_since(query->command, query->since_unix_s, now_s);
        const int count = query->count.value_or(
            series_kind == SeriesCommand::Diff ? kDiffCount : (series_kind == SeriesCommand::Leak ? kLeakCount : kSpikeCount));
        const GroupBuffer stored = groups_.state();
        std::optional<GroupSeries> decoded;
        SeriesQuery series_query;
        series_query.missing = stored.missing;
        series_query.corrupt = stored.corrupt;
        series_query.one_minute_enabled = true;
        series_query.since_ms = since * 1000;
        series_query.now_ms = now_s * 1000;
        series_query.count = count;
        series_query.cpu = series_kind == SeriesCommand::Diff && query->cpu;
        const GroupSeries* series = nullptr;
        if (!stored.missing && !stored.corrupt) {
            decoded = decode_groups(stored.packed.data(), stored.packed.size());
            if (!decoded) {
                series_query.corrupt = true;
            } else {
                series = &*decoded;
                series_query.missing = false;
            }
        }
        SeriesHostRings host;
        if (series_kind != SeriesCommand::Diff) {
            auto convert = [](const std::vector<HistorySample>& rows) {
                std::vector<SeriesHostSample> out;
                out.reserve(rows.size());
                for (const HistorySample& row : rows) {
                    SeriesHostSample sample;
                    sample.timestamp_ms = row.timestamp_ms;
                    sample.used_bytes = row.used_bytes;
                    if (row.total_known) {
                        sample.total_bytes = row.total_bytes;
                    }
                    if (row.cpu_known) {
                        sample.cpu_percent = row.cpu_percent;
                    }
                    out.push_back(sample);
                }
                return out;
            };
            host.one = convert(history_.samples(HistoryBucket::OneMinute));
            host.five = convert(history_.samples(HistoryBucket::FiveMinute));
        }
        body = series_render(series_kind, series, series_query, host, query->json, MEMTREE_VERSION_STRING, now_s);
        break;
    }
    default:
        return {};
    }
    return from_utf8(pack_ipc_result(code, body));
}

void App::sample_host() {
    latest_ = sampler_.sample();
    refresh_tray();
    const std::int64_t now = current_time_ms();
    history_.record(latest_, now);
    if (groups_.due(now)) {
        std::vector<ProcessGroup> snapshot;
        if (treemap_.visible() && TreemapRefresh::reuse_groups_for_history(treemap_.paused()) && !treemap_.groups().empty()) {
            snapshot = treemap_.groups();
        } else {
            snapshot = group_processes(collector_.sample());
        }
        groups_.record(observations_from_groups(snapshot), now);
    }
    if (last_save_ms_ == 0) {
        last_save_ms_ = now;
    }
    if (now - last_save_ms_ >= 10 * 60 * 1000) {
        history_.save();
        groups_.save();
        last_save_ms_ = now;
    }
}

void App::sample_processes() {
    if (!treemap_.wants_sample()) {
        return;
    }
    treemap_.set_groups(group_processes(collector_.sample()));
}

void App::tick() {
    sample_host();
    sample_processes();
}

void App::set_timer() {
    if (hwnd_ == nullptr) {
        return;
    }
    const UINT seconds = static_cast<UINT>(std::max(5, settings_.refresh_seconds));
    SetTimer(hwnd_, kSampleTimer, seconds * 1000u, nullptr);
    sync_treemap_timer();
}

void App::sync_treemap_timer() {
    if (hwnd_ == nullptr) {
        return;
    }
    treemap_interval_ms_ = treemap_.refresh_interval_ms();
    if (treemap_interval_ms_ > 0) {
        SetTimer(hwnd_, kTreemapTimer, static_cast<UINT>(treemap_interval_ms_), nullptr);
    } else {
        KillTimer(hwnd_, kTreemapTimer);
    }
}

void App::note_treemap_screen() {
    const int previous = treemap_interval_ms_;
    sync_treemap_timer();
    if (previous == 0 && treemap_interval_ms_ > 0 && treemap_.burst_enabled()) {
        sample_processes();
    }
}

void App::note_ui() {
    set_timer();
    if (!treemap_.needs_processes() && !settings_window_.visible()) {
        collector_.release_caches();
        trim_working_set();
    }
}

void App::show_treemap(TreemapMode view) {
    treemap_.set_mode(view);
    RECT anchor{};
    if (!tray_.icon_rect(anchor)) {
        anchor = {};
    }
    treemap_.show_near(instance_, anchor);
    sample_processes();
}

void App::toggle_treemap() {
    if (treemap_.visible()) {
        treemap_.hide();
    } else {
        show_treemap(TreemapMode::Memory);
    }
}

void App::show_menu(int x, int y) {
    HMENU menu = CreatePopupMenu();
    if (menu == nullptr) {
        return;
    }
    if (settings_.check_for_updates && !update_version_.empty()) {
        const std::wstring title = L"Update Available: " + update_version_ + L"...";
        AppendMenuW(menu, MF_STRING, kUpdate, title.c_str());
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    }
    AppendMenuW(menu, MF_STRING, kOpen, L"Open Treemap");
    AppendMenuW(menu, MF_STRING, kRefreshNow, L"Refresh Now");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kMemory, L"Show: Memory");
    AppendMenuW(menu, MF_STRING, kMemoryCpu, L"Show: Memory + CPU");
    CheckMenuRadioItem(menu, kMemory, kMemoryCpu, settings_.show_cpu ? kMemoryCpu : kMemory, MF_BYCOMMAND);
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kEvery5, L"Refresh every 5s");
    AppendMenuW(menu, MF_STRING, kEvery8, L"Refresh every 8s");
    AppendMenuW(menu, MF_STRING, kEvery10, L"Refresh every 10s");
    CheckMenuRadioItem(
        menu,
        kEvery5,
        kEvery10,
        settings_.refresh_seconds == 5 ? kEvery5 : (settings_.refresh_seconds == 10 ? kEvery10 : kEvery8),
        MF_BYCOMMAND);
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, kSettings, L"Settings...");
    AppendMenuW(menu, MF_STRING, kCheckUpdates, L"Check for Updates...");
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
        show_treemap(TreemapMode::Memory);
        break;
    case kRefreshNow:
        tick();
        break;
    case kMemory:
    case kMemoryCpu: {
        AppSettings next = settings_;
        next.show_cpu = command == kMemoryCpu;
        apply_settings(next);
        break;
    }
    case kEvery5:
    case kEvery8:
    case kEvery10: {
        AppSettings next = settings_;
        next.refresh_seconds = command == kEvery5 ? 5 : (command == kEvery10 ? 10 : 8);
        apply_settings(next);
        break;
    }
    case kSettings:
        show_settings();
        break;
    case kCheckUpdates:
        begin_update(true);
        break;
    case kUpdate:
        open_update();
        break;
    case kStartup:
        set_startup(!autostart_installed());
        if (settings_window_.visible()) {
            settings_window_.set_startup(autostart_installed());
        }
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
    if (desktop_hook_ != nullptr) {
        UnhookWinEvent(desktop_hook_);
        desktop_hook_ = nullptr;
    }
    desktop_hook_hwnd = nullptr;
    if (hwnd_ != nullptr) {
        UnregisterHotKey(hwnd_, kHotKeyId);
        KillTimer(hwnd_, kSampleTimer);
        KillTimer(hwnd_, kTrayRetryTimer);
        KillTimer(hwnd_, kTreemapTimer);
        KillTimer(hwnd_, kUpdateTimer);
    }
    ipc_.stop();
    if (update_thread_ != nullptr) {
        WaitForSingleObject(update_thread_, 16000);
        CloseHandle(update_thread_);
        update_thread_ = nullptr;
    }
    if (hwnd_ != nullptr) {
        MSG pending{};
        while (PeekMessageW(&pending, hwnd_, kUpdateDone, kUpdateDone, PM_REMOVE)) {
            delete reinterpret_cast<UpdateStatus*>(pending.lParam);
        }
    }
    history_.save();
    groups_.save();
    tray_.remove();
    settings_window_.destroy();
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

void App::load_state() {
    settings_ = load_settings();
    watches_ = load_watches();
    hotkey_ = load_hotkey();
    const UpdateRecord record = load_update_record();
    if (settings_.check_for_updates && newer_than_installed(record.latest)) {
        update_version_ = record.latest;
        update_url_ = record.url.empty() ? std::wstring(kReleasesPage) : record.url;
    }
    HKEY key = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kSettingsKey, 0, KEY_QUERY_VALUE, &key) != ERROR_SUCCESS) {
        return;
    }
    const int width = static_cast<int>(read_dword(key, L"WindowWidth", 0));
    const int height = static_cast<int>(read_dword(key, L"WindowHeight", 0));
    treemap_.set_initial_size(width, height);
    RegCloseKey(key);
}

void App::apply_settings(const AppSettings& incoming) {
    const AppSettings next = normalize_settings(incoming);
    const bool interval_changed = next.refresh_seconds != settings_.refresh_seconds;
    const bool updates_changed = next.check_for_updates != settings_.check_for_updates;
    const bool notify_turned_on = next.notify_when_available && !settings_.notify_when_available;
    const bool checks_turned_on = next.check_for_updates && !settings_.check_for_updates;
    const bool reset_page = next.page_size != settings_.page_size || next.dynamic_page_count != settings_.dynamic_page_count;
    const bool layout_changed = reset_page || next.page_coefficient != settings_.page_coefficient || next.area_exponent != settings_.area_exponent
        || next.animate_treemap != settings_.animate_treemap;
    const bool style_changed = next.treemap_palette != settings_.treemap_palette || next.treemap_color_mode != settings_.treemap_color_mode;
    const bool tray_changed = next.show_cpu != settings_.show_cpu || next.show_menu_icon != settings_.show_menu_icon || next.menu_icon != settings_.menu_icon;
    settings_ = next;
    save_settings(settings_);
    if (tray_changed || updates_changed) {
        if (!settings_.check_for_updates) {
            update_version_.clear();
            update_url_.clear();
        } else if (update_version_.empty()) {
            const UpdateRecord record = load_update_record();
            if (newer_than_installed(record.latest)) {
                update_version_ = record.latest;
                update_url_ = record.url.empty() ? std::wstring(kReleasesPage) : record.url;
            }
        }
        refresh_tray();
    }
    if (interval_changed) {
        set_timer();
    }
    if (updates_changed) {
        schedule_update();
    }
    if (notify_turned_on) {
        deliver_update_notice(UpdateNoticeOccasion::ToggleEnabled);
    } else if (checks_turned_on && next.notify_when_available) {
        deliver_update_notice(UpdateNoticeOccasion::Launch);
    }
    if (layout_changed || style_changed) {
        treemap_.apply_layout(settings_, reset_page);
    }
}

void App::apply_watches(const std::vector<GroupWatch>& next) {
    watches_ = next;
    save_watches(watches_);
    treemap_.set_watches(watches_);
    settings_window_.set_watches(watches_);
}

void App::apply_hotkey(const std::optional<HotKeyCombo>& combo) {
    hotkey_ = combo && combo->active() ? combo : std::nullopt;
    save_hotkey(hotkey_);
    register_hotkey();
}

void App::register_hotkey() {
    if (hwnd_ != nullptr) {
        UnregisterHotKey(hwnd_, kHotKeyId);
    }
    hotkey_conflict_ = false;
    if (hotkey_ && hwnd_ != nullptr) {
        if (RegisterHotKey(hwnd_, kHotKeyId, hotkey_register_modifiers(*hotkey_), hotkey_->key) == FALSE) {
            hotkey_conflict_ = true;
            logf(L"RegisterHotKey failed error=%lu", GetLastError());
        }
    }
    if (settings_window_.visible()) {
        settings_window_.set_hotkey_conflict(hotkey_conflict_);
    }
}

void App::schedule_update() {
    if (hwnd_ == nullptr) {
        return;
    }
    KillTimer(hwnd_, kUpdateTimer);
    if (!settings_.check_for_updates) {
        return;
    }
    const UpdateRecord record = load_update_record();
    const unsigned long long now = unix_now();
    unsigned long long due = now;
    if (record.last_check > 0 && record.last_check <= now) {
        due = std::max(due, record.last_check + kUpdateIntervalSec);
    }
    if (record.last_attempt > 0 && record.last_attempt <= now) {
        due = std::max(due, record.last_attempt + kUpdateRetrySec);
    }
    unsigned long long delay = due > now ? due - now : 0;
    if (delay < 60) {
        delay = 60;
    }
    SetTimer(hwnd_, kUpdateTimer, static_cast<UINT>(delay * 1000ull), nullptr);
}

void App::begin_update(bool manual) {
    if (update_thread_ != nullptr || hwnd_ == nullptr || quitting_) {
        return;
    }
    if (!manual && !settings_.check_for_updates) {
        return;
    }
    auto* request = new UpdateRequest{hwnd_, manual};
    update_thread_ = CreateThread(nullptr, 0, update_thread_main, request, 0, nullptr);
    if (update_thread_ == nullptr) {
        delete request;
        if (manual) {
            MessageBoxW(hwnd_, L"Couldn't check for updates: The check could not be started.", L"Check for Updates", MB_OK | MB_ICONWARNING);
        }
    }
}

void App::finish_update(const UpdateStatus& status, bool manual) {
    UpdateRecord record = load_update_record();
    const unsigned long long now = unix_now();
    record.last_attempt = now;
    if (status.kind == UpdateKind::Failed) {
        save_update_record(record);
    } else {
        record.last_check = now;
        if (status.kind == UpdateKind::Available) {
            record.latest = status.latest;
            record.url = status.url.empty() ? std::wstring(kReleasesPage) : status.url;
            update_version_ = record.latest;
            update_url_ = record.url;
        } else {
            record.latest.clear();
            record.url.clear();
            update_version_.clear();
            update_url_.clear();
        }
        save_update_record(record);
    }
    refresh_tray();
    if (manual && hwnd_ != nullptr && !quitting_) {
        if (status.kind == UpdateKind::Available) {
            open_update();
        } else {
            MessageBoxW(hwnd_, update_status_text(status).c_str(), L"Check for Updates", MB_OK | MB_ICONINFORMATION);
        }
    } else if (!manual && status.kind == UpdateKind::Available) {
        deliver_update_notice(UpdateNoticeOccasion::AutomaticCheck);
    }
    schedule_update();
}

void App::deliver_update_notice(UpdateNoticeOccasion occasion) {
    const UpdateRecord record = load_update_record();
    UpdateNoticeRequest request;
    request.installed = MEMTREE_VERSION_STRING;
    const std::wstring latest = update_version_.empty() ? record.latest : update_version_;
    request.latest = to_utf8(latest);
    request.last_notified = to_utf8(record.last_notified);
    request.checks_enabled = settings_.check_for_updates;
    request.notify_enabled = settings_.notify_when_available;
    request.permission = UpdatePermission::Allowed;
    request.occasion = occasion;
    const UpdateNoticeDecision decision = decide_update_notice(request);
    if (decision.kind == UpdateNoticeKind::RecordShown) {
        remember_notified_version(decision.version);
        return;
    }
    if (decision.kind != UpdateNoticeKind::Queue) {
        return;
    }
    pending_balloon_version_ = decision.version;
    flush_pending_balloon();
}

void App::remember_notified_version(const std::string& version) {
    if (version.empty()) {
        return;
    }
    UpdateRecord record = load_update_record();
    record.last_notified = from_utf8(version);
    save_update_record(record);
    if (pending_balloon_version_ == version) {
        pending_balloon_version_.clear();
    }
}

void App::flush_pending_balloon() {
    if (pending_balloon_version_.empty() || !tray_.is_added()) {
        return;
    }
    if (!settings_.check_for_updates || !settings_.notify_when_available) {
        pending_balloon_version_.clear();
        return;
    }
    const std::wstring title = from_utf8(update_notice_title(pending_balloon_version_));
    const std::wstring body = from_utf8(update_notice_body());
    if (!tray_.show_update_balloon(title, body)) {
        return;
    }
    const std::string version = pending_balloon_version_;
    pending_balloon_version_.clear();
    remember_notified_version(version);
}

void App::open_update() {
    std::wstring url = update_url_.empty() ? std::wstring(kReleasesPage) : update_url_;
    if (url.rfind(kTrustedReleasePrefix, 0) != 0 && url != kReleasesPage) {
        url = kReleasesPage;
    }
    ShellExecuteW(nullptr, L"open", url.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
    deliver_update_notice(UpdateNoticeOccasion::ManualGuideShown);
}

void App::show_settings() {
    SettingsWindow::State state;
    state.settings = settings_;
    state.hotkey = hotkey_;
    state.hotkey_conflict = hotkey_conflict_;
    state.startup = autostart_installed();
    state.canvas_area = treemap_.canvas_area();
    state.watches = watches_;
    settings_window_.show(instance_, treemap_.visible() ? treemap_.hwnd() : hwnd_, state);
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
