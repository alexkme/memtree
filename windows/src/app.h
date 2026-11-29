#pragma once

#include "history.h"
#include "ipc.h"
#include "process_collector.h"
#include "sampler.h"
#include "settings_window.h"
#include "tray.h"
#include "treemap_window.h"

#include <windows.h>

#include <cstdint>

namespace memtree {

struct LaunchOptions {
    bool open_treemap = false;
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
    void refresh_tray();
    void set_timer();
    void set_tray_mode(TreemapMode mode);
    void show_treemap(TreemapMode view);
    void toggle_treemap();
    void show_menu(int x, int y);
    void quit();
    unsigned icon_dpi() const;
    bool cursor_on_tray() const;
    void note_ui();
    void load_settings();
    void save_mode() const;
    void save_updates() const;
    void save_size(int width, int height) const;
    void show_settings();
    bool set_startup(bool enabled);

    HINSTANCE instance_ = nullptr;
    HWND hwnd_ = nullptr;
    UINT open_message_ = 0;
    UINT taskbar_message_ = 0;
    IpcServer ipc_;
    HostSampler sampler_;
    ProcessCollector collector_;
    HistoryStore history_;
    TrayIcon tray_;
    TreemapWindow treemap_;
    SettingsWindow settings_;
    HostMetrics latest_;
    bool tray_cpu_ = false;
    bool updates_ = true;
    std::int64_t last_save_ms_ = 0;
    bool quitting_ = false;
    unsigned tray_retry_ms_ = 500;
};

}  // namespace memtree
