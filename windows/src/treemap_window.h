#pragma once

#include "grouping.h"
#include "settings.h"

#include <windows.h>

#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace memtree {

class ProcessListWindow;
class InspectorWindow;

class TreemapWindow {
public:
    TreemapWindow();
    ~TreemapWindow();

    TreemapWindow(const TreemapWindow&) = delete;
    TreemapWindow& operator=(const TreemapWindow&) = delete;

    void show_near(HINSTANCE instance, const RECT& anchor);
    void hide();
    void destroy();
    bool visible() const;
    bool needs_processes() const;
    bool paused() const { return paused_; }
    bool burst_enabled() const { return burst_; }
    bool wants_sample() const;
    int refresh_interval_ms() const;
    bool on_screen() const;
    const std::vector<ProcessGroup>& groups() const { return groups_; }
    bool panels_open() const;
    void set_groups(std::vector<ProcessGroup> groups);
    void set_mode(TreemapMode mode);
    TreemapMode mode() const { return mode_; }
    void set_initial_size(int width, int height);
    void apply_layout(const AppSettings& settings, bool reset_page);
    void set_watches(const std::vector<GroupWatch>& watches);
    double canvas_area() const;
    HWND hwnd() const { return hwnd_; }

    std::function<void(TreemapMode)> on_mode;
    std::function<void(bool)> on_visibility;
    std::function<void(bool sample_now)> on_refresh;
    std::function<void()> on_screen_changed;
    std::function<void()> on_panels;
    std::function<void()> on_settings;
    std::function<void(const std::vector<GroupWatch>&)> on_watches;
    std::function<void(int, int)> on_resized;
    std::function<void(double)> on_canvas;
    std::function<bool()> hits_tray;
    std::function<bool(HWND)> is_companion;

private:
    struct Gfx;
    struct TileVisual;
    struct Motion;

    static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    LRESULT handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    void ensure_created(HINSTANCE instance);
    void ensure_device();
    void release_device();
    void rebuild();
    void paint();
    void invalidate();
    void go_back();
    void set_page(int offset, bool forward);
    void open_group(const std::wstring& id);
    void choose_mode(TreemapMode mode);
    void toggle_burst();
    void toggle_pause();
    void track_tooltip(const wchar_t* text);
    void set_filter(std::wstring text);
    void paste_filter();
    void report_size();
    void begin_motion(std::vector<TileVisual> from, bool back, bool has_anchor, double ax, double ay, double aw, double ah);
    void stop_motion();
    void sync_page_size();
    bool motion_allowed() const;
    float dpi_scale() const;
    bool is_family(HWND hwnd) const;
    std::wstring total_label() const;
    std::vector<TileVisual> layout_tiles();
    std::vector<TileVisual> current_frames() const;
    Rgb tile_color(const TileVisual& tile) const;
    WatchOutline tile_outline(const TileVisual& tile) const;
    void show_watch_menu(const TileVisual& tile, int screen_x, int screen_y);

    HWND hwnd_ = nullptr;
    HINSTANCE instance_ = nullptr;
    std::unique_ptr<Gfx> gfx_;
    std::unique_ptr<ProcessListWindow> list_;
    std::unique_ptr<InspectorWindow> inspector_;
    std::unique_ptr<Motion> motion_;
    std::vector<ProcessGroup> groups_;
    std::vector<TileVisual> tiles_;
    TreemapMode mode_ = TreemapMode::Memory;
    int page_offset_ = 0;
    int page_size_ = 20;
    int fixed_page_size_ = 20;
    bool dynamic_page_ = false;
    double page_coefficient_ = 0.04;
    double area_exponent_ = 0.85;
    bool animate_ = true;
    std::string palette_id_ = "current";
    ColorMode color_mode_ = ColorMode::Category;
    std::vector<GroupWatch> watches_;
    double reported_area_ = -1;
    bool search_ = false;
    bool burst_ = false;
    bool paused_ = false;
    std::wstring pause_stamp_;
    HWND tooltip_ = nullptr;
    std::wstring tooltip_text_;
    std::wstring filter_;
    std::wstring pinned_;
    int width_ = 0;
    int height_ = 0;
    bool hiding_ = false;
};

}  // namespace memtree
