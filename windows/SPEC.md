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
