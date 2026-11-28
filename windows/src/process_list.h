#pragma once

#include "grouping.h"

#include <windows.h>

#include <functional>
#include <vector>

namespace memtree {

class ProcessListWindow {
public:
    ProcessListWindow() = default;
    ~ProcessListWindow();

    ProcessListWindow(const ProcessListWindow&) = delete;
    ProcessListWindow& operator=(const ProcessListWindow&) = delete;

    void show(HINSTANCE instance, const ProcessGroup& group);
    void update(const std::vector<ProcessGroup>& groups);
    void destroy();
    bool visible() const;
    HWND hwnd() const { return hwnd_; }

    std::function<void()> on_closed;
    std::function<void(const ProcessRecord&)> on_inspect;

private:
    enum class SortColumn { Name, Pid, User, Memory, Cpu, Elapsed };

    static LRESULT CALLBACK proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    LRESULT handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);
    void ensure_created(HINSTANCE instance);
    void apply_rows();
    void layout();
    void set_vacant(bool vacant);
    void sort_by(int column);
    std::uint32_t selected_pid() const;
    void quit_selected(bool force);
    void refresh_buttons();
    const ProcessRecord* selected_record() const;

    HWND hwnd_ = nullptr;
    HWND list_ = nullptr;
    HWND quit_ = nullptr;
    HWND force_ = nullptr;
    HWND empty_ = nullptr;
    HFONT font_ = nullptr;
    HINSTANCE instance_ = nullptr;
    std::wstring group_id_;
    std::wstring group_name_;
    std::vector<ProcessRecord> rows_;
    SortColumn sort_ = SortColumn::Memory;
    bool ascending_ = false;
    bool vacant_armed_ = false;
    bool closing_ = false;
    bool placed_ = false;
};

}  // namespace memtree
