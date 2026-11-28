#include "process_list.h"

#include "format.h"
#include "window_chrome.h"

#include <commctrl.h>
#include <uxtheme.h>
#include <windowsx.h>

#include <algorithm>

namespace memtree {
namespace {

constexpr UINT_PTR kVacancyTimer = 1;
constexpr int kQuitId = 101;
constexpr int kForceId = 102;
constexpr wchar_t kClass[] = L"MemtreeProcessList";
constexpr int kCloseDelayMs = 3000;

const wchar_t* kTitles[] = {L"Name", L"PID", L"User", L"Memory", L"CPU", L"Elapsed"};

HBRUSH dark_brush() {
    static HBRUSH brush = CreateSolidBrush(RGB(28, 28, 31));
    return brush;
}

struct CloseSearch {
    DWORD pid;
    int count;
};

BOOL CALLBACK post_close(HWND hwnd, LPARAM lp) {
    auto* search = reinterpret_cast<CloseSearch*>(lp);
    DWORD window_pid = 0;
    GetWindowThreadProcessId(hwnd, &window_pid);
    if (window_pid == search->pid) {
        PostMessageW(hwnd, WM_CLOSE, 0, 0);
        search->count += 1;
    }
    return TRUE;
}

bool terminate_pid(DWORD pid) {
    HANDLE process = OpenProcess(PROCESS_TERMINATE, FALSE, pid);
    if (process == nullptr) {
        return false;
    }
    const BOOL ok = TerminateProcess(process, 1);
    CloseHandle(process);
    return ok != FALSE;
}

int compare_rows(const ProcessRecord& left, const ProcessRecord& right, int sort, bool ascending) {
    int result = 0;
    switch (sort) {
    case 0:
        result = icmp_i(left.name, right.name);
        break;
    case 1:
        result = left.pid < right.pid ? -1 : (left.pid > right.pid ? 1 : 0);
        break;
    case 2:
        result = icmp_i(left.user, right.user);
        break;
    case 3:
        result = left.memory < right.memory ? -1 : (left.memory > right.memory ? 1 : 0);
        break;
    case 4: {
        const double left_cpu = left.cpu_known ? left.cpu : -1.0;
        const double right_cpu = right.cpu_known ? right.cpu : -1.0;
        result = left_cpu < right_cpu ? -1 : (left_cpu > right_cpu ? 1 : 0);
        break;
    }
    case 5:
        result = left.start_time > right.start_time ? -1 : (left.start_time < right.start_time ? 1 : 0);
        break;
    default:
        break;
    }
    if (result == 0) {
        result = left.pid < right.pid ? -1 : (left.pid > right.pid ? 1 : 0);
    }
    return ascending ? result : -result;
}

}  // namespace

ProcessListWindow::~ProcessListWindow() {
    destroy();
}

bool ProcessListWindow::visible() const {
    return hwnd_ != nullptr && IsWindowVisible(hwnd_) != FALSE;
}

void ProcessListWindow::ensure_created(HINSTANCE instance) {
    instance_ = instance;
    if (hwnd_ != nullptr) {
        return;
    }
    WNDCLASSEXW window_class{};
    window_class.cbSize = sizeof(window_class);
    window_class.style = CS_DBLCLKS | CS_HREDRAW | CS_VREDRAW;
    window_class.lpfnWndProc = &ProcessListWindow::proc;
    window_class.hInstance = instance;
    window_class.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    window_class.hbrBackground = dark_brush();
    window_class.lpszClassName = kClass;
    if (RegisterClassExW(&window_class) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
        return;
    }
    hwnd_ = CreateWindowExW(
        0,
        kClass,
        L"Processes",
        WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        820,
        560,
        nullptr,
        nullptr,
        instance,
        this);
    if (hwnd_ == nullptr) {
        return;
    }
    apply_dark_frame(hwnd_);
    const int dpi = static_cast<int>(GetDpiForWindow(hwnd_));
    const int font_px = -MulDiv(12, dpi == 0 ? 96 : dpi, 96);
    font_ = CreateFontW(
        font_px,
        0,
        0,
        0,
        FW_NORMAL,
        FALSE,
        FALSE,
        FALSE,
        DEFAULT_CHARSET,
        OUT_DEFAULT_PRECIS,
        CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY,
        DEFAULT_PITCH | FF_DONTCARE,
        L"Segoe UI");

    list_ = CreateWindowExW(
        0,
        WC_LISTVIEWW,
        L"",
        WS_CHILD | WS_VISIBLE | LVS_REPORT | LVS_SINGLESEL | LVS_SHOWSELALWAYS,
        0,
        0,
        100,
        100,
        hwnd_,
        nullptr,
        instance,
        nullptr);
    ListView_SetExtendedListViewStyle(list_, LVS_EX_FULLROWSELECT | LVS_EX_DOUBLEBUFFER | LVS_EX_HEADERDRAGDROP);
    SetWindowTheme(list_, L"DarkMode_Explorer", nullptr);
    ListView_SetBkColor(list_, RGB(28, 28, 31));
    ListView_SetTextBkColor(list_, RGB(28, 28, 31));
    ListView_SetTextColor(list_, RGB(245, 245, 247));
    if (font_ != nullptr) {
        SendMessageW(list_, WM_SETFONT, reinterpret_cast<WPARAM>(font_), TRUE);
    }
    const int scale = dpi == 0 ? 96 : dpi;
    const int widths[] = {220, 72, 120, 120, 80, 96};
    for (int column = 0; column < 6; ++column) {
        LVCOLUMNW spec{};
        spec.mask = LVCF_TEXT | LVCF_WIDTH | LVCF_SUBITEM;
        spec.pszText = const_cast<wchar_t*>(kTitles[column]);
        spec.cx = MulDiv(widths[column], scale, 96);
        spec.iSubItem = column;
        ListView_InsertColumn(list_, column, &spec);
    }
    HWND header = ListView_GetHeader(list_);
    if (header != nullptr) {
        SetWindowTheme(header, L"DarkMode_ItemsView", nullptr);
        if (font_ != nullptr) {
            SendMessageW(header, WM_SETFONT, reinterpret_cast<WPARAM>(font_), TRUE);
        }
    }

    quit_ = CreateWindowExW(
        0,
        L"BUTTON",
        L"Quit",
        WS_CHILD | WS_VISIBLE | BS_OWNERDRAW,
        0,
        0,
        72,
        28,
        hwnd_,
        reinterpret_cast<HMENU>(static_cast<INT_PTR>(kQuitId)),
        instance,
        nullptr);
    force_ = CreateWindowExW(
        0,
        L"BUTTON",
        L"Force Quit",
        WS_CHILD | WS_VISIBLE | BS_OWNERDRAW,
        0,
        0,
        110,
        28,
        hwnd_,
        reinterpret_cast<HMENU>(static_cast<INT_PTR>(kForceId)),
        instance,
        nullptr);
    empty_ = CreateWindowExW(
        0,
        L"STATIC",
        L"No processes left",
        WS_CHILD | SS_CENTER | SS_CENTERIMAGE,
        0,
        0,
        100,
        100,
        hwnd_,
        nullptr,
        instance,
        nullptr);
    if (font_ != nullptr) {
        SendMessageW(quit_, WM_SETFONT, reinterpret_cast<WPARAM>(font_), TRUE);
        SendMessageW(force_, WM_SETFONT, reinterpret_cast<WPARAM>(font_), TRUE);
        SendMessageW(empty_, WM_SETFONT, reinterpret_cast<WPARAM>(font_), TRUE);
    }
    layout();
}

void ProcessListWindow::show(HINSTANCE instance, const ProcessGroup& group) {
    ensure_created(instance);
    if (hwnd_ == nullptr) {
        return;
    }
    group_id_ = group.id;
    group_name_ = group.name;
    rows_ = group.members;
    set_vacant(rows_.empty());
    apply_rows();
    const std::wstring title = group.name + L"  \u00B7  " + std::to_wstring(group.process_count)
        + (group.process_count == 1 ? L" process" : L" processes");
    SetWindowTextW(hwnd_, title.c_str());
    if (!placed_) {
        placed_ = true;
        RECT window{};
        GetWindowRect(hwnd_, &window);
        POINT cursor{};
        GetCursorPos(&cursor);
        HMONITOR monitor = MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
        MONITORINFO info{};
        info.cbSize = sizeof(info);
        if (GetMonitorInfoW(monitor, &info)) {
            const int width = window.right - window.left > 640 ? static_cast<int>(window.right - window.left) : 640;
            const int height = window.bottom - window.top > 420 ? static_cast<int>(window.bottom - window.top) : 420;
            const RECT& work = info.rcWork;
            const int work_w = static_cast<int>(work.right - work.left);
            const int work_h = static_cast<int>(work.bottom - work.top);
            const int x = work.left + (work_w > width ? (work_w - width) / 2 : 0);
            const int y = work.top + (work_h > height ? (work_h - height) / 2 : 0);
            SetWindowPos(hwnd_, nullptr, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE);
        }
    }
    ShowWindow(hwnd_, SW_SHOW);
    SetForegroundWindow(hwnd_);
    layout();
}

void ProcessListWindow::update(const std::vector<ProcessGroup>& groups) {
    if (!visible() && !vacant_armed_) {
        return;
    }
    const ProcessGroup* group = nullptr;
    for (const ProcessGroup& candidate : groups) {
        if (candidate.id == group_id_) {
            group = &candidate;
            break;
        }
    }
    if (group == nullptr) {
        rows_.clear();
        group_name_.clear();
    } else {
        group_name_ = group->name;
        rows_ = group->members;
        const std::wstring title = group->name + L"  \u00B7  " + std::to_wstring(group->process_count)
            + (group->process_count == 1 ? L" process" : L" processes");
        SetWindowTextW(hwnd_, title.c_str());
    }
    const bool empty = rows_.empty();
    set_vacant(empty);
    if (!empty) {
        apply_rows();
    }
}

void ProcessListWindow::set_vacant(bool vacant) {
    if (hwnd_ == nullptr) {
        return;
    }
    ShowWindow(list_, vacant ? SW_HIDE : SW_SHOW);
    ShowWindow(quit_, vacant ? SW_HIDE : SW_SHOW);
    ShowWindow(force_, vacant ? SW_HIDE : SW_SHOW);
    ShowWindow(empty_, vacant ? SW_SHOW : SW_HIDE);
    if (!vacant) {
        if (vacant_armed_) {
            KillTimer(hwnd_, kVacancyTimer);
            vacant_armed_ = false;
        }
        return;
    }
    if (!vacant_armed_) {
        vacant_armed_ = true;
        SetTimer(hwnd_, kVacancyTimer, kCloseDelayMs, nullptr);
    }
}

void ProcessListWindow::apply_rows() {
    if (list_ == nullptr) {
        return;
    }
    const std::uint32_t keep = selected_pid();
    std::sort(rows_.begin(), rows_.end(), [&](const ProcessRecord& left, const ProcessRecord& right) {
        return compare_rows(left, right, static_cast<int>(sort_), ascending_) < 0;
    });
    SendMessageW(list_, WM_SETREDRAW, FALSE, 0);
    ListView_DeleteAllItems(list_);
    int select_index = -1;
    for (int index = 0; index < static_cast<int>(rows_.size()); ++index) {
        const ProcessRecord& row = rows_[static_cast<size_t>(index)];
        std::wstring name = row.name.empty() ? row.exe : row.name;
        std::wstring pid = std::to_wstring(row.pid);
        std::wstring user = row.user.empty() ? L"—" : row.user;
        std::wstring memory = format_bytes(row.memory);
        std::wstring cpu = row.cpu_known ? format_percent_tenths(row.cpu) : L"—";
        std::wstring elapsed = format_elapsed(row.start_time);
        LVITEMW item{};
        item.mask = LVIF_TEXT | LVIF_PARAM;
        item.iItem = index;
        item.pszText = name.data();
        item.lParam = static_cast<LPARAM>(row.pid);
        ListView_InsertItem(list_, &item);
        ListView_SetItemText(list_, index, 1, pid.data());
        ListView_SetItemText(list_, index, 2, user.data());
        ListView_SetItemText(list_, index, 3, memory.data());
        ListView_SetItemText(list_, index, 4, cpu.data());
        ListView_SetItemText(list_, index, 5, elapsed.data());
        if (row.pid == keep) {
            select_index = index;
        }
    }
    SendMessageW(list_, WM_SETREDRAW, TRUE, 0);
    if (select_index >= 0) {
        ListView_SetItemState(list_, select_index, LVIS_SELECTED | LVIS_FOCUSED, LVIS_SELECTED | LVIS_FOCUSED);
        ListView_EnsureVisible(list_, select_index, FALSE);
    }
    InvalidateRect(list_, nullptr, TRUE);
    refresh_buttons();
}

void ProcessListWindow::sort_by(int column) {
    if (column < 0 || column > 5) {
        return;
    }
    const auto next = static_cast<SortColumn>(column);
    if (next == sort_) {
        ascending_ = !ascending_;
    } else {
        sort_ = next;
        ascending_ = next == SortColumn::Name || next == SortColumn::User;
    }
    apply_rows();
    HWND header = ListView_GetHeader(list_);
    if (header != nullptr) {
        InvalidateRect(header, nullptr, TRUE);
    }
}

std::uint32_t ProcessListWindow::selected_pid() const {
    if (list_ == nullptr) {
        return 0;
    }
    const int index = ListView_GetNextItem(list_, -1, LVNI_SELECTED);
    if (index < 0) {
        return 0;
    }
    LVITEMW item{};
    item.mask = LVIF_PARAM;
    item.iItem = index;
    if (!ListView_GetItem(list_, &item)) {
        return 0;
    }
    return static_cast<std::uint32_t>(item.lParam);
}

const ProcessRecord* ProcessListWindow::selected_record() const {
    const std::uint32_t pid = selected_pid();
    if (pid == 0) {
        return nullptr;
    }
    for (const ProcessRecord& row : rows_) {
        if (row.pid == pid) {
            return &row;
        }
    }
    return nullptr;
}

void ProcessListWindow::refresh_buttons() {
    if (hwnd_ != nullptr) {
        InvalidateRect(quit_, nullptr, TRUE);
        InvalidateRect(force_, nullptr, TRUE);
    }
}

void ProcessListWindow::quit_selected(bool force) {
    const ProcessRecord* row = selected_record();
    if (row == nullptr || hwnd_ == nullptr) {
        return;
    }
    std::wstring message = force ? L"Force quit " : L"Quit ";
    message += row->name.empty() ? row->exe : row->name;
    message += L" (PID ";
    message += std::to_wstring(row->pid);
    message += L")?";
    if (force) {
        message += L"\n\nThe process is ended immediately. Unsaved work will be lost.";
    }
    const int answer = MessageBoxW(
        hwnd_,
        message.c_str(),
        force ? L"Force Quit" : L"Quit",
        MB_OKCANCEL | MB_ICONWARNING | MB_DEFBUTTON2);
    if (answer != IDOK) {
        return;
    }
    bool ok = false;
    if (!force) {
        CloseSearch search{row->pid, 0};
        EnumWindows(post_close, reinterpret_cast<LPARAM>(&search));
        ok = search.count > 0;
        if (!ok) {
            ok = terminate_pid(row->pid);
        }
    } else {
        ok = terminate_pid(row->pid);
    }
    if (!ok) {
        MessageBoxW(hwnd_, L"This process can't be quit.", force ? L"Force Quit" : L"Quit", MB_OK | MB_ICONERROR);
    }
}

void ProcessListWindow::layout() {
    if (hwnd_ == nullptr) {
        return;
    }
    RECT client{};
    GetClientRect(hwnd_, &client);
    const int dpi = static_cast<int>(GetDpiForWindow(hwnd_));
    const int scale = dpi == 0 ? 96 : dpi;
    const int margin = MulDiv(12, scale, 96);
    const int button_h = MulDiv(28, scale, 96);
    const int quit_w = MulDiv(72, scale, 96);
    const int force_w = MulDiv(110, scale, 96);
    const int top = client.bottom - margin - button_h;
    const int list_bottom = top - margin;
    MoveWindow(list_, 0, 0, client.right, std::max(0, list_bottom), TRUE);
    MoveWindow(empty_, 0, 0, client.right, client.bottom, TRUE);
    const int force_x = client.right - margin - force_w;
    MoveWindow(force_, force_x, top, force_w, button_h, TRUE);
    MoveWindow(quit_, force_x - 8 - quit_w, top, quit_w, button_h, TRUE);
    if (list_ != nullptr) {
        const int fixed_dips[] = {72, 120, 120, 80, 96};
        int fixed = 0;
        for (int dip : fixed_dips) {
            fixed += MulDiv(dip, scale, 96);
        }
        const int name_w = (client.right - fixed) > MulDiv(160, scale, 96) ? static_cast<int>(client.right - fixed)
                                                                            : MulDiv(160, scale, 96);
        ListView_SetColumnWidth(list_, 0, name_w);
        for (int column = 0; column < 5; ++column) {
            ListView_SetColumnWidth(list_, column + 1, MulDiv(fixed_dips[column], scale, 96));
        }
    }
}

void ProcessListWindow::destroy() {
    on_closed = nullptr;
    on_inspect = nullptr;
    if (hwnd_ != nullptr) {
        HWND hwnd = hwnd_;
        hwnd_ = nullptr;
        DestroyWindow(hwnd);
    }
    list_ = nullptr;
    quit_ = nullptr;
    force_ = nullptr;
    empty_ = nullptr;
    if (font_ != nullptr) {
        DeleteObject(font_);
        font_ = nullptr;
    }
    rows_.clear();
    vacant_armed_ = false;
    placed_ = false;
}

LRESULT CALLBACK ProcessListWindow::proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    ProcessListWindow* self = nullptr;
    if (msg == WM_NCCREATE) {
        auto* created = reinterpret_cast<CREATESTRUCTW*>(lp);
        self = static_cast<ProcessListWindow*>(created->lpCreateParams);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        if (self != nullptr) {
            self->hwnd_ = hwnd;
        }
    } else {
        self = reinterpret_cast<ProcessListWindow*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    }
    if (self == nullptr) {
        return DefWindowProcW(hwnd, msg, wp, lp);
    }
    return self->handle(hwnd, msg, wp, lp);
}

LRESULT ProcessListWindow::handle(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
    case WM_SIZE:
        layout();
        return 0;
    case WM_ERASEBKGND: {
        RECT client{};
        GetClientRect(hwnd, &client);
        FillRect(reinterpret_cast<HDC>(wp), &client, dark_brush());
        return 1;
    }
    case WM_CTLCOLORSTATIC: {
        HDC dc = reinterpret_cast<HDC>(wp);
        SetTextColor(dc, RGB(180, 180, 186));
        SetBkColor(dc, RGB(28, 28, 31));
        return reinterpret_cast<LRESULT>(dark_brush());
    }
    case WM_DRAWITEM: {
        auto* item = reinterpret_cast<DRAWITEMSTRUCT*>(lp);
        if (item == nullptr) {
            break;
        }
        const bool enabled = selected_pid() != 0 && !vacant_armed_;
        RECT rect = item->rcItem;
        HBRUSH fill = CreateSolidBrush(enabled ? RGB(58, 58, 64) : RGB(42, 42, 46));
        FillRect(item->hDC, &rect, fill);
        DeleteObject(fill);
        SetBkMode(item->hDC, TRANSPARENT);
        SetTextColor(item->hDC, enabled ? RGB(245, 245, 247) : RGB(120, 120, 126));
        wchar_t text[64]{};
        GetWindowTextW(item->hwndItem, text, 64);
        DrawTextW(item->hDC, text, -1, &rect, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        return TRUE;
    }
    case WM_COMMAND:
        if (LOWORD(wp) == kQuitId) {
            quit_selected(false);
            return 0;
        }
        if (LOWORD(wp) == kForceId) {
            quit_selected(true);
            return 0;
        }
        break;
    case WM_TIMER:
        if (wp == kVacancyTimer) {
            KillTimer(hwnd, kVacancyTimer);
            vacant_armed_ = false;
            ShowWindow(hwnd, SW_HIDE);
            rows_.clear();
            if (on_closed) {
                on_closed();
            }
        }
        return 0;
    case WM_NOTIFY: {
        auto* header = reinterpret_cast<NMHDR*>(lp);
        if (header == nullptr) {
            break;
        }
        if (header->code == LVN_COLUMNCLICK && header->hwndFrom == list_) {
            auto* click = reinterpret_cast<NMLISTVIEW*>(lp);
            sort_by(click->iSubItem);
            return 0;
        }
        if (header->code == NM_DBLCLK && header->hwndFrom == list_) {
            if (const ProcessRecord* row = selected_record()) {
                if (on_inspect) {
                    on_inspect(*row);
                }
            }
            return 0;
        }
        if (header->code == LVN_ITEMCHANGED && header->hwndFrom == list_) {
            refresh_buttons();
            return 0;
        }
        if (header->code == NM_CUSTOMDRAW) {
            auto* draw = reinterpret_cast<NMLVCUSTOMDRAW*>(lp);
            HWND column_header = ListView_GetHeader(list_);
            if (header->hwndFrom == column_header) {
                if (draw->nmcd.dwDrawStage == CDDS_PREPAINT) {
                    return CDRF_NOTIFYITEMDRAW;
                }
                if (draw->nmcd.dwDrawStage == CDDS_ITEMPREPAINT) {
                    RECT rect = draw->nmcd.rc;
                    HBRUSH fill = CreateSolidBrush(RGB(36, 36, 40));
                    FillRect(draw->nmcd.hdc, &rect, fill);
                    DeleteObject(fill);
                    const auto index = static_cast<int>(draw->nmcd.dwItemSpec);
                    SetBkMode(draw->nmcd.hdc, TRANSPARENT);
                    SetTextColor(draw->nmcd.hdc, RGB(196, 196, 200));
                    RECT text = rect;
                    text.left += 8;
                    text.right -= 16;
                    if (index >= 0 && index < 6) {
                        DrawTextW(
                            draw->nmcd.hdc,
                            kTitles[index],
                            -1,
                            &text,
                            DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
                    }
                    if (index == static_cast<int>(sort_)) {
                        const int mid_y = (rect.top + rect.bottom) / 2;
                        const int x = rect.right - 12;
                        POINT points[3];
                        if (ascending_) {
                            points[0] = {x, mid_y + 3};
                            points[1] = {x + 6, mid_y + 3};
                            points[2] = {x + 3, mid_y - 3};
                        } else {
                            points[0] = {x, mid_y - 3};
                            points[1] = {x + 6, mid_y - 3};
                            points[2] = {x + 3, mid_y + 3};
                        }
                        HBRUSH arrow = CreateSolidBrush(RGB(10, 132, 255));
                        HGDIOBJ previous = SelectObject(draw->nmcd.hdc, arrow);
                        Polygon(draw->nmcd.hdc, points, 3);
                        SelectObject(draw->nmcd.hdc, previous);
                        DeleteObject(arrow);
                    }
                    return CDRF_SKIPDEFAULT;
                }
            }
            if (header->hwndFrom == list_) {
                if (draw->nmcd.dwDrawStage == CDDS_PREPAINT) {
                    return CDRF_NOTIFYITEMDRAW;
                }
                if (draw->nmcd.dwDrawStage == CDDS_ITEMPREPAINT) {
                    return CDRF_NOTIFYSUBITEMDRAW;
                }
                if (draw->nmcd.dwDrawStage == (CDDS_ITEMPREPAINT | CDDS_SUBITEM)) {
                    const int index = static_cast<int>(draw->nmcd.dwItemSpec);
                    const bool selected =
                        (ListView_GetItemState(list_, index, LVIS_SELECTED) & LVIS_SELECTED) != 0;
                    RECT rect = draw->nmcd.rc;
                    HBRUSH fill = CreateSolidBrush(selected ? RGB(10, 132, 255) : RGB(28, 28, 31));
                    FillRect(draw->nmcd.hdc, &rect, fill);
                    DeleteObject(fill);
                    wchar_t text[512]{};
                    ListView_GetItemText(list_, index, draw->iSubItem, text, 512);
                    SetBkMode(draw->nmcd.hdc, TRANSPARENT);
                    SetTextColor(draw->nmcd.hdc, RGB(245, 245, 247));
                    RECT text_rect = rect;
                    text_rect.left += 8;
                    text_rect.right -= 6;
                    DrawTextW(
                        draw->nmcd.hdc,
                        text,
                        -1,
                        &text_rect,
                        DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX);
                    return CDRF_SKIPDEFAULT;
                }
            }
        }
        break;
    }
    case WM_KEYDOWN:
        if (wp == VK_ESCAPE || ((GetKeyState(VK_CONTROL) & 0x8000) && (wp == 'W' || wp == 'w'))) {
            ShowWindow(hwnd, SW_HIDE);
            if (vacant_armed_) {
                KillTimer(hwnd, kVacancyTimer);
                vacant_armed_ = false;
            }
            if (on_closed) {
                on_closed();
            }
            return 0;
        }
        break;
    case WM_CLOSE:
        ShowWindow(hwnd, SW_HIDE);
        if (vacant_armed_) {
            KillTimer(hwnd, kVacancyTimer);
            vacant_armed_ = false;
        }
        rows_.clear();
        if (!closing_ && on_closed) {
            on_closed();
        }
        return 0;
    case WM_DESTROY:
        if (font_ != nullptr) {
            DeleteObject(font_);
            font_ = nullptr;
        }
        return 0;
    default:
        break;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

}  // namespace memtree
