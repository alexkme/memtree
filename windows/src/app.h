#pragma once

#include "history.h"
#include "process_collector.h"
#include "sampler.h"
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
    void set_timer();
    void apply_mode(TreemapMode mode);
    void show_treemap();
    void toggle_treemap();
    void show_menu(int x, int y);
    void quit();
    unsigned icon_dpi() const;
    bool cursor_on_tray() const;
    void load_settings();
    void save_mode() const;
    void save_size(int width, int height) const;

    HINSTANCE instance_ = nullptr;
    HWND hwnd_ = nullptr;
    UINT open_message_ = 0;
    UINT taskbar_message_ = 0;
    HostSampler sampler_;
    ProcessCollector collector_;
    HistoryStore history_;
    TrayIcon tray_;
    TreemapWindow treemap_;
    HostMetrics latest_;
    TreemapMode mode_ = TreemapMode::Memory;
    std::int64_t last_save_ms_ = 0;
    bool quitting_ = false;
};

}  // namespace memtree
