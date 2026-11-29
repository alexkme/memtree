#pragma once

#include "grouping.h"

#include <windows.h>

#include <functional>
#include <memory>

namespace memtree {

class SettingsWindow {
public:
    SettingsWindow();
    ~SettingsWindow();

    SettingsWindow(const SettingsWindow&) = delete;
    SettingsWindow& operator=(const SettingsWindow&) = delete;

    void show(HINSTANCE instance, HWND anchor, TreemapMode mode, bool startup, bool updates);
    void destroy();
    bool visible() const;
    HWND hwnd() const { return hwnd_; }

    // Return false to leave Start at login unchanged.
    std::function<bool(bool)> on_startup;
    std::function<void(TreemapMode)> on_mode;
    std::function<void(bool)> on_updates;
    std::function<void()> on_closed;

private:
    struct Gfx;

    static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    LRESULT handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    void ensure_created(HINSTANCE instance);
    void fit_dpi(UINT dpi);
    void ensure_device();
    void release_device();
    void paint();
    void click(float x, float y);

    HWND hwnd_ = nullptr;
    HINSTANCE instance_ = nullptr;
    std::unique_ptr<Gfx> gfx_;
    TreemapMode mode_ = TreemapMode::Memory;
    bool startup_ = false;
    bool updates_ = true;
    bool closing_ = false;
};

}  // namespace memtree
