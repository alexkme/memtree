#pragma once

#include "grouping.h"

#include <windows.h>

#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace memtree {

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
    void set_groups(std::vector<ProcessGroup> groups);
    void set_mode(TreemapMode mode);
    TreemapMode mode() const { return mode_; }
    void set_initial_size(int width, int height);
    HWND hwnd() const { return hwnd_; }

    std::function<void(TreemapMode)> on_mode;
    std::function<void(bool)> on_visibility;
    std::function<void(int, int)> on_resized;
    std::function<bool()> hits_tray;

private:
    struct Gfx;

    static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    LRESULT handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    void ensure_created(HINSTANCE instance);
    void ensure_device();
    void release_device();
    void relayout();
    void paint();
    void invalidate();
    void go_back();
    void page_forward();
    void choose_mode(TreemapMode mode);
    void set_filter(std::wstring text);
    void paste_filter();
    void report_size();
    float dpi_scale() const;
    std::wstring total_label() const;

    HWND hwnd_ = nullptr;
    HINSTANCE instance_ = nullptr;
    std::unique_ptr<Gfx> gfx_;
    std::vector<ProcessGroup> groups_;
    TreemapMode mode_ = TreemapMode::Memory;
    int page_offset_ = 0;
    bool drilled_ = false;
    std::wstring drilled_id_;
    bool search_ = false;
    std::wstring filter_;
    int width_ = 0;
    int height_ = 0;
    unsigned long long last_page_ms_ = 0;
    bool hiding_ = false;
};

}  // namespace memtree
