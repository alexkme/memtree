#pragma once

#include "settings.h"

#include <windows.h>

#include <functional>
#include <memory>
#include <optional>

namespace memtree {

class SettingsWindow {
public:
    struct State {
        AppSettings settings;
        std::optional<HotKeyCombo> hotkey;
        bool hotkey_conflict = false;
        bool startup = false;
        double canvas_area = 0;
        std::vector<GroupWatch> watches;
    };

    SettingsWindow();
    ~SettingsWindow();

    SettingsWindow(const SettingsWindow&) = delete;
    SettingsWindow& operator=(const SettingsWindow&) = delete;

    void show(HINSTANCE instance, HWND anchor, const State& state);
    void set_canvas_area(double area);
    void set_hotkey_conflict(bool conflict);
    void set_startup(bool enabled);
    void set_watches(const std::vector<GroupWatch>& watches);
    void destroy();
    bool visible() const;
    HWND hwnd() const { return hwnd_; }

    std::function<void(const AppSettings&)> on_change;
    std::function<void(const std::optional<HotKeyCombo>&)> on_hotkey;
    std::function<bool(bool)> on_startup;
    std::function<void()> on_closed;
    std::function<void(const std::vector<GroupWatch>&)> on_watches;

private:
    enum Control : int {
        kNone = 0,
        kShow,
        kRefresh,
        kIconToggle,
        kIcon,
        kTiles,
        kDynamic,
        kFactor,
        kArea,
        kShortcut,
        kClear,
        kAnimation,
        kUpdates,
        kNotify,
        kStartup,
        kCoffee,
        kTab,
        kPalette,
        kColorMode,
        kWatchColor,
        kWatchDelete,
    };

    struct Gfx;

    static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    LRESULT handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    void ensure_created(HINSTANCE instance);
    void ensure_device();
    void release_device();
    void load_coffee();
    void layout();
    void fit_window(UINT dpi, bool place, HWND anchor);
    void paint();
    void invalidate();
    void click(float x, float y, bool press);
    void drag_slider(float x);
    void set_focus(Control control, int index);
    void move_focus(int direction);
    void activate_focus();
    void change_segment(int delta);
    void change_slider(double delta);
    void capture_shortcut(unsigned short key);
    Control pick(float view_x, float view_y, int& index) const;
    void track_tooltip(float view_x, float view_y);
    void open_coffee() const;
    void emit();
    void emit_hotkey();
    void clamp_scroll();
    void reveal_focus();
    float scale() const;
    float viewport() const;
    void set_tab(int tab);
    void choose_watch_color(int index);
    bool enabled(Control control) const;
    std::wstring preview_text() const;

    HWND hwnd_ = nullptr;
    HWND tooltip_ = nullptr;
    HINSTANCE instance_ = nullptr;
    std::unique_ptr<Gfx> gfx_;
    AppSettings settings_{};
    std::optional<HotKeyCombo> hotkey_;
    bool hotkey_conflict_ = false;
    bool startup_ = false;
    double canvas_area_ = 0;
    std::vector<GroupWatch> watches_;
    int tab_ = 0;
    float scroll_ = 0;
    Control focus_ = kNone;
    int focus_index_ = 0;
    Control pressed_ = kNone;
    int pressed_index_ = 0;
    bool dragging_ = false;
    bool scroll_drag_ = false;
    float scroll_anchor_y_ = 0;
    float scroll_anchor_ = 0;
    bool recording_ = false;
    bool applying_ = false;
    bool closing_ = false;
    bool coffee_tried_ = false;
    std::wstring tooltip_text_;
};
}  // namespace memtree
