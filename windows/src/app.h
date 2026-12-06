#pragma once

#include "groups_store.h"
#include "history.h"
#include "ipc.h"
#include "process_collector.h"
#include "sampler.h"
#include "settings.h"
#include "update_check.h"
#include "update_notice.h"
#include "settings_window.h"
#include "tray.h"
#include "treemap_window.h"

#include <windows.h>

#include <cstdint>
#include <optional>
#include <vector>

namespace memtree {

struct LaunchOptions {
    bool open_treemap = false;
    bool open_settings = false;
    bool set_mode = false;
    bool cpu = false;
};

class App {
public:
    int run(HINSTANCE instance, const LaunchOptions& options);

private:
    static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    LRESULT handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    void tick();
    void sample_host();
    void sample_processes();
    void refresh_tray();
    void set_timer();
    void sync_treemap_timer();
    void note_treemap_screen();
    void show_treemap(TreemapMode view);
    void toggle_treemap();
    void show_menu(int x, int y);
    void quit();
    unsigned icon_dpi() const;
    bool cursor_on_tray() const;
    void note_ui();
    void load_state();
    void save_size(int width, int height) const;
    void show_settings();
    void apply_settings(const AppSettings& next);
    void apply_watches(const std::vector<GroupWatch>& next);
    void apply_hotkey(const std::optional<HotKeyCombo>& combo);
    void register_hotkey();
    void schedule_update();
    void begin_update(bool manual);
    void finish_update(const UpdateStatus& status, bool manual);
    void open_update();
    void deliver_update_notice(UpdateNoticeOccasion occasion);
    void remember_notified_version(const std::string& version);
    void flush_pending_balloon();
    bool set_startup(bool enabled);
    TrayMark tray_mark() const;
    static std::wstring ipc_thunk(void* self, const std::wstring& command);
    std::wstring answer_ipc(const std::wstring& command);

    HINSTANCE instance_ = nullptr;
    HWND hwnd_ = nullptr;
    HWINEVENTHOOK desktop_hook_ = nullptr;
    int treemap_interval_ms_ = 0;
    UINT open_message_ = 0;
    UINT settings_message_ = 0;
    UINT taskbar_message_ = 0;
    HostSampler sampler_;
    ProcessCollector collector_;
    HistoryStore history_;
    GroupSeriesStore groups_;
    IpcServer ipc_;
    TrayIcon tray_;
    TreemapWindow treemap_;
    SettingsWindow settings_window_;
    HostMetrics latest_;
    AppSettings settings_{};
    std::vector<GroupWatch> watches_;
    std::optional<HotKeyCombo> hotkey_;
    bool hotkey_conflict_ = false;
    std::wstring update_version_;
    std::wstring update_url_;
    std::string pending_balloon_version_;
    HANDLE update_thread_ = nullptr;
    std::int64_t last_save_ms_ = 0;
    bool quitting_ = false;
    unsigned tray_retry_ms_ = 500;
};

}  // namespace memtree
