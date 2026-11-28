# memtree for Windows

Native Windows port of memtree 0.1.2. One static `memtree.exe` draws a tray icon and a squarified process treemap with Win32, Direct2D, and DirectWrite. There is no shared code with the macOS app.

## Requirements

- Windows 10 or later, 64-bit
- Visual Studio 2022 (MSVC 14.44 or newer) with the Desktop development with C++ workload
- CMake 3.25 or newer and Ninja (the copies that ship with Visual Studio are used automatically)
- Windows SDK 10.0.26100

No MFC, ATL, or third-party libraries.

## Build

From `windows/`:

```bat
build.cmd
```

`build.cmd` finds `vcvars64.bat` with `vswhere`, then runs:

```bat
cmake -G Ninja -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build
```

The executable is `windows\build\memtree.exe`. The build uses the static CRT, Unicode, `/W4 /permissive- /utf-8`, and a per-monitor DPI v2 manifest.

## Usage

Launch `memtree.exe` with no arguments to run the tray app. A second launch opens the treemap in the instance that is already running.

Left-click the tray icon to toggle the treemap. Right-click for the menu: Open Treemap, Memory % or CPU %, Start at login, About, and Quit. The treemap closes on Esc or when it loses focus. Double-click a tile to open that app's processes. Click **Other** for the next page of 20. Backspace, the mouse back button, or the breadcrumb (`All apps > Other (21-40) > Chrome`) goes up. `M` and `C` switch the metric. Ctrl+F filters by name or PID.

```bat
memtree --version
memtree status
memtree --json status
memtree top [--mem|--cpu]
memtree open treemap [mem|cpu]
memtree --help
```

Settings (display mode and window size) are stored in `HKCU\Software\memtree`. Start at login writes `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\memtree`. History samples are stored in `%LOCALAPPDATA%\memtree\history.bin`.

While the treemap is hidden the app samples system memory and CPU every 2 seconds. While it is visible, process tiles refresh every second. The Direct2D render target is released when the window closes.

## What works

- Tray icon with the memory or CPU percent, redrawn for the current small-icon DPI, and restored after Explorer restarts
- Tooltip: `Memory 12.3 / 31.6 GB (39%)  CPU 4%  Commit 18.0 / 36.0 GB`
- Squarified treemap of the top 20 executable groups plus Other, with drill-down to one tile per PID
- Private working set (`PrivateWorkingSetSize`, then `PrivateUsage`, then working set) and CPU from `GetProcessTimes` divided by the logical processor count
- Groups merged by executable name, labeled with the version-info FileDescription when it is available
- In-memory history: 1,440 one-minute samples and 2,016 five-minute averages, saved every 10 minutes and on exit
- Single-instance mutex `Local\memtree-single-instance`
- CLI status, top 20, JSON status, version, and `open treemap`

## Gaps compared with macOS

- No process tree, inspector, quit or force-quit, arguments, or open-files view
- No `tree`, `history`, `start`/`stop`, `update-check`, or `top --group` commands
- No history chart. Samples are recorded, but nothing draws them
- No memory pressure or swap. Commit charge is shown instead of Activity Monitor's app/wired/compressed split
- No global hotkey, treemap animation, area curve, dynamic page size, or per-column process list
- Grouping is by executable name (`chrome.exe`), not by app bundle, helper, or virtual machine
- Search matches the display name and PID only
- The first CPU sample is blank until a second snapshot arrives
- Per-process memory is the private working set, not `phys_footprint`
