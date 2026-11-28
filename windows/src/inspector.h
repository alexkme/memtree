#pragma once

#include "grouping.h"

#include <windows.h>

#include <functional>
#include <memory>
#include <vector>

namespace memtree {

class InspectorWindow {
public:
    InspectorWindow();
    ~InspectorWindow();

    InspectorWindow(const InspectorWindow&) = delete;
    InspectorWindow& operator=(const InspectorWindow&) = delete;

    void show(HINSTANCE instance, const ProcessRecord& record);
    void update(const std::vector<ProcessGroup>& groups);
    void destroy();
    bool visible() const;
    HWND hwnd() const { return hwnd_; }

    std::function<void()> on_closed;

private:
    struct Gfx;

    static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    LRESULT handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    void ensure_created(HINSTANCE instance);
    void ensure_device();
    void release_device();
    void paint();
    void reload_command();
    std::wstring parent_text() const;

    HWND hwnd_ = nullptr;
    HINSTANCE instance_ = nullptr;
    std::unique_ptr<Gfx> gfx_;
    ProcessRecord record_{};
    std::wstring command_line_;
    std::wstring parent_label_;
    bool exited_ = false;
    int tab_ = 0;
    bool closing_ = false;
};

}  // namespace memtree
