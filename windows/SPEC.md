# memtree for Windows - implementation spec (v0.1.2)

Goal: a native Windows port of memtree 0.1.2 (see `../README.md` and `../macos/Sources` for the
reference macOS behavior). No shared core with macOS; this is an independent implementation.

## Constraints
- Pure Win32 C++20. Direct2D + DirectWrite for drawing. No MFC, ATL, WTL, Qt, or third-party libs.
- CMake (>= 3.25) + Ninja, MSVC 2022 (14.44), Windows SDK 10.0.26100. x64 only.
- Unicode (`UNICODE`, `_UNICODE`), static CRT (`CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded$<$<CONFIG:Debug>:Debug>`),
  `/W4 /permissive- /utf-8`, warnings should be clean.
- App manifest: per-monitor DPI aware v2, Common Controls v6, `asInvoker`.
- Version resource (VERSIONINFO) 0.1.2.0, product name "memtree". Version constant in one header (`version.h`).
- Single executable `memtree.exe`, WIN32 subsystem (GUI). Console output for CLI flags via `AttachConsole(ATTACH_PARENT_PROCESS)`.
- Low idle cost: target < 20 MB working set, ~0% CPU. No fast timers while the treemap is hidden
  (sample every 2 s for the tray, 1 s while the treemap window is visible). Release D2D resources when the window closes.

## Layout
```
windows/
  CMakeLists.txt
  build.cmd            # finds vcvars64.bat via vswhere, cmake -G Ninja -B build -DCMAKE_BUILD_TYPE=Release, cmake --build build
  README.md            # requirements, build steps, usage, feature list, known gaps vs macOS
  src/  main.cpp app.* tray.* treemap_window.* sampler.* process_collector.* grouping.* squarify.* history.* format.* version.h
  res/  memtree.rc  memtree.manifest  (icon optional; the tray icon is rendered at runtime)
```
Output: `windows/build/memtree.exe`. Add `windows/build/` to `.gitignore`.

## Features
1. **Tray icon** (`Shell_NotifyIconW`, NOTIFYICON_VERSION_4, GUID-less id is fine). Render the used-memory percent
   as text into a 32-bit icon at the current DPI size (GetSystemMetricsForDpi SM_CXSMICON) every refresh; destroy old HICONs.
   Re-add the icon on `TaskbarCreated` (explorer restart). Display mode setting: Memory % (default) or CPU %.
2. **Tooltip summary** (szTip, <128 chars): `Memory 12.3 / 31.6 GB (39%)  CPU 4%  Commit 18.0 / 36.0 GB`.
   Memory from `GlobalMemoryStatusEx` (used = total - avail). CPU from `GetSystemTimes` deltas.
3. **Treemap window** opened by left-click on the tray (toggle) and the menu. Popup-style resizable window near the tray,
   remembers size. Esc or losing focus closes it.
   - Processes collected with `CreateToolhelp32Snapshot` + `OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION)`.
     Memory metric: private working set via `PROCESS_MEMORY_COUNTERS_EX2::PrivateWorkingSetSize`
     (fallback: `PROCESS_MEMORY_COUNTERS_EX::PrivateUsage`, then WorkingSetSize). CPU % from `GetProcessTimes` deltas
     between samples divided by logical CPU count. Inaccessible processes still count by name with what is readable.
   - Group by app: exe name without `.exe` (case-insensitive), using the FileDescription from version info as the
     display name when available (cache per path). Children of the same exe are merged (e.g. all chrome.exe).
   - Squarified treemap layout (port `macos/Sources/MemtreeCore/Squarify.swift`). Top 20 groups + "Other" tile.
     Double-click (or click) "Other" pages to groups 21-40 + Other, and so on. Double-click an app tile drills into its
     processes (one tile per PID). Back via Backspace, mouse XButton1, or clicking the breadcrumb at the top
     (`All apps > Other (21-40) > Chrome`).
   - Each tile: rounded rect, color by name hash (stable hues, similar palette to macOS), name + value text
     (DirectWrite, ellipsis trimming, hidden when the tile is too small). Hover highlight + tooltip
     (name, memory, CPU %, process count, PID list for small groups).
   - Header: breadcrumb, mode toggle (Memory | CPU), total. `M` / `C` keys switch mode, `Ctrl+F` optional search filter.
   - Renders via ID2D1HwndRenderTarget (or DXGI swapchain) with WM_SIZE resize and D2DERR_RECREATE_TARGET handling.
4. **History**: ring buffers in memory, 1-minute samples for 24 h (1440) and 5-minute samples for 7 days (2016),
   each sample = memory used bytes, memory %, CPU %. Persist to `%LOCALAPPDATA%\memtree\history.bin` on exit and every
   10 minutes; load on start (drop stale samples).
5. **Right-click tray menu**: Open Treemap, Display: Memory % / CPU % (radio), Start at login (HKCU Run key, toggle),
   About memtree 0.1.2, Quit.
6. **Single instance**: named mutex `Local\memtree-single-instance`; a second launch tells the first to open the treemap
   (registered window message or WM_COPYDATA) and exits.
7. **CLI** (same exe): `--version` prints `memtree 0.1.2`; `--help`; `status` prints memory/CPU/commit;
   `top [--mem|--cpu]` prints top 20 groups; `--json status`; `open treemap` (opens the window in the running instance,
   or starts the app with the window open). Exit 0.
8. Settings in `HKCU\Software\memtree` (display mode, window size).

## Done criteria
- `windows\build.cmd` builds from a clean tree with zero errors (and ideally zero warnings).
- `windows\build\memtree.exe --version` prints `memtree 0.1.2`.
- Launching it shows the tray icon with memory %, tooltip works, left-click opens the treemap with real data, drill-down and
  back work, right-click menu works, Quit exits cleanly.
- Committed locally with author already configured in the repo, English commit messages. Do not push.

## Round 2

What landed on top of the round 1 app. The manifest stays `asInvoker`. `highestAvailable` would put a UAC prompt on every launch, including `status` and `top`, and the elevated child would not be attached to the caller's console. Elevation is opt-in: enable `SeDebugPrivilege` when the token already has it, and offer a logon task that starts the tray at high integrity with no prompt.

### Admin rights
- At startup, `AdjustTokenPrivileges` enables `SeDebugPrivilege`. The call counts as success only when `GetLastError()` is `ERROR_SUCCESS` (not `ERROR_NOT_ALL_ASSIGNED`).
- Processes are opened with `PROCESS_QUERY_INFORMATION | PROCESS_VM_READ`, then `PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ`, then `PROCESS_QUERY_LIMITED_INFORMATION`. Memory is `PrivateWorkingSetSize`, then `PrivateUsage`, then the working set. A process counts as readable only when `GetProcessMemoryInfo` succeeds.
- The single-instance mutex `Local\memtree-single-instance` is created with a NULL DACL so a medium-integrity CLI and a high-integrity tray can see each other. The tray calls `ChangeWindowMessageFilterEx` so the medium CLI can still ask it to open the treemap.
- `memtree install-autostart` / `uninstall-autostart` register or remove a Task Scheduler logon task named `memtree` for the current user, in `\`, with `TASK_RUNLEVEL_HIGHEST`, an interactive token, an unlimited execution time, and demand start. Creating the task needs an elevated terminal. Running it does not. Both commands delete `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\memtree` if it is present, and every GUI launch deletes that value too.
- `memtree start` signals the running instance when the mutex exists. Otherwise it runs the logon task when one is installed, and falls through to a normal launch if the task is missing or `Run` fails.
- The tray item **Start at login** checks and toggles that task, not the Run key. Failure shows the scheduler error.
- `top` and the treemap title append `N unreadable` only when N is greater than 0. Unelevated, protected and other-user processes stay unreadable (on the order of a hundred). Elevated, `SeDebugPrivilege` makes almost all of them readable. A few PPL processes can still fail. The treemap total is the sum of readable private working sets, so it lines up with the tiles. It is not `GlobalMemoryStatusEx` used memory, which also includes standby cache and non-process kernel use.

### Look and behavior
- The treemap is a borderless `WS_POPUP | WS_THICKFRAME` tool window. DWM rounds the corners (`DWMWA_WINDOW_CORNER_PREFERENCE`), paints the dark caption colors, and a one-pixel frame extension supplies the shadow. `WM_NCCALCSIZE` removes the caption. The empty toolbar drags; the edges resize. Esc, Ctrl+W, and focus loss close it. Focus loss does not close it when the click is on the tray icon or on the process list, inspector, or settings window.
- It opens anchored to `Shell_NotifyIconGetRect`, above the icon when it fits on the work area. Size is remembered. Minimum track size is 520×360 DIP.
- Toolbar, left to right: breadcrumb, centered total, pause clock when paused, pause, burst (flame), Memory/CPU segmented control (the active side is a blue pill), search and settings glyphs from Segoe MDL2 Assets. Pause and burst are drawn with Direct2D. Search and settings have no chrome until hover, which draws a faint circle. Burst on is a filled flame on an orange background and refreshes every second only while the window is on screen; off refreshes every 4 seconds. Pause freezes that picture. Ctrl+F opens the same filter row.
- Tiles use the macOS category colors (browser, developer, VM, system, app, other). System and Other use dark text. Gaps are 1 DIP, flush on the left, right, and bottom edges that meet the window, and always gapped on top. Labels are the name, `· N` when the count fits, then the value one point smaller. Hover and the pinned tile get a blue wash and a 3px stroke. The tooltip is one line: name, value, share of the total, process count, and PID for a single process.
- Double-click **Other** pages forward and double-click an app opens its process list. One click pins a tile. Backspace, mouse back, and the **All apps** crumb animate back. The animation is the macOS zoom: 200 ms, cubic ease-out, a 16 ms timer only while it runs. Matched tiles move; entering tiles grow from the Other anchor; leaving tiles shrink into it. A data refresh does not animate.
- The process list is a dark report ListView: Name, PID, User, Memory, CPU, Elapsed. The header sorts (text columns start ascending, numeric columns descending; memory is the default, descending). One selected row is blue. **Quit** posts `WM_CLOSE` to that process's windows and falls back to `TerminateProcess`. **Force Quit** calls `TerminateProcess`. Both ask first. An empty list shows "No processes left" and closes after 3 seconds. Esc and Ctrl+W close it. The list is flat, not an outline of child processes.
- Double-click a row for the inspector. **General** shows name, PID, parent, path, command line, user, start time, memory, CPU, threads, and handles. **Memory** repeats the private working set, working set, private bytes, threads, and handles. Command lines come from the PEB and are empty for WOW64 processes. Esc and Ctrl+W close it.
- Settings is a dark window: display mode, start at login (the logon task), and a "Check for updates" checkbox stored as `HKCU\Software\memtree\CheckForUpdates`. The checkbox does not contact the network.
- Tray menu order: Open Treemap, Refresh Now, Display: Memory % / CPU % (radio), Settings..., Start at login, About memtree 0.1.2, Quit.

### Idle memory
- A CPU sample is taken, the thread sleeps 200 ms, and one tick runs before the message loop, so the first tray tooltip has a CPU percent.
- Hiding the treemap releases the Direct2D factory, target, brushes, and text formats and drops the tile cache. Closing the list deletes its font. Closing the inspector or settings releases their Direct2D objects. When no treemap, list, inspector, or settings window is open, process identity and description caches are cleared and the working set is trimmed with `SetProcessWorkingSetSize(-1, -1)` and `EmptyWorkingSet`.
- On the development machine, unelevated: about 11 MB after the startup sample, about 55 MB with the treemap open, about 2 MB immediately after it closed, and about 3 MB once the tray had settled. The sampling timer is 1 s while a process window is open and 2 s otherwise.
