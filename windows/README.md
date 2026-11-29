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

Windows 11 hides new tray icons. If the icon does not appear, turn it on under Settings, Personalization, Taskbar, Other system tray icons, memtree.

Left-click the tray icon to toggle the treemap. It always opens in Memory mode. The Display setting, in the tray menu and in Settings, only changes the number drawn on the tray icon. Right-click for Open Treemap, Refresh Now, Display: Memory % or CPU %, Settings, Start at login, About, and Quit. The treemap is a borderless popup anchored to the tray icon. It closes on Esc or when it loses focus. Double-click an app tile for its process list. Double-click **Other** for the next page of 20. Backspace, the mouse back button, or the breadcrumb goes up, with a short zoom. `M` and `C` switch the metric. Ctrl+F filters by name or PID. Double-click a process row for its details. Quit asks, then closes the process's windows (or terminates it). Force Quit terminates it immediately.

```bat
memtree --version
memtree status
memtree --json status
memtree top [--mem|--cpu]
memtree open treemap [mem|cpu]
memtree start
memtree install-autostart
memtree uninstall-autostart
memtree --help
```

The executable stays `asInvoker`, so `status` and `top` run in the current console without a UAC prompt. From a normal terminal many system processes are unreadable and count as 0. `top` prints that count only when it is greater than zero.

To read those processes, install a logon task from an elevated terminal:

```bat
memtree install-autostart
```

The task is named `memtree`, runs as the current user at logon with highest privileges, and does not show a UAC prompt at login. `memtree start` runs that task when it exists and memtree is not already running, and prints `Started memtree.` or the failure. If memtree is already running it prints `memtree is already running.` and does not open a window. Otherwise `start` launches this copy normally. `memtree open treemap` asks the running instance over a pipe (`\\.\pipe\memtree-ipc`, NULL DACL) and prints whether the treemap opened. `top` and `status` use that same pipe when an elevated instance is running, so they see the processes the treemap sees. **Start at login** in the tray menu toggles the same task. Any old `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\memtree` value is removed. Creating or deleting the task requires an elevated terminal. If it is not elevated, the command prints the failure and exits 1.

Settings (display mode, window size, and the update-check placeholder) are stored in `HKCU\Software\memtree`. History samples are stored in `%LOCALAPPDATA%\memtree\history.bin`.

While the treemap, process list, inspector, and settings are all closed, the app samples system memory and CPU every 2 seconds and releases the Direct2D devices and process caches. Opening any of those windows refreshes processes every second.

## Troubleshooting

`%LOCALAPPDATA%\memtree\memtree.log` records startup (pid, session, integrity, elevation, `SeDebugPrivilege`) and every `Shell_NotifyIcon` result. The file is capped at 512 KB.

An elevated logon task can end up with a live `MemtreeTrayWindow` and no tray icon. Explorer runs at medium integrity. After it recreates the notification area (common at the end of logon), it broadcasts `TaskbarCreated`. User Interface Privilege Isolation drops that message, and the tray callback, on the way into the high-integrity window. The first `NIM_ADD` may already have succeeded, so the app keeps calling `NIM_MODIFY` against an icon Explorer no longer has, and the icon stays gone. A fresh `schtasks /Run` after the taskbar is up adds the icon in a few milliseconds; `Shell_NotifyIconGetRect` then returns a rectangle inside the overflow flyout. Windows 11 leaves a new icon in that flyout until it is turned on under Settings, Personalization, Taskbar, Other system tray icons.

The elevated window allows `TaskbarCreated`, the tray callback, `WM_COMMAND`, `WM_COPYDATA`, and `memtree.OpenTreemap.v1` with `ChangeWindowMessageFilterEx`. If `NIM_ADD` fails, the app deletes a stale icon with the same window and id, then retries. If `NIM_MODIFY` fails, it deletes and adds the icon again. While the shell tray is missing, or an add still fails, a timer retries from 500 ms out to 8 s. `NOTIFYICON_VERSION_4` puts the click in the low word of `lParam` and the anchor point in `wParam`. A fixed `NIF_GUID` is not used: the plain id already registers, and a GUID stays tied to the executable path that first created it.

## What works

- Tray icon with the memory or CPU percent, redrawn for the current small-icon DPI, and restored after Explorer restarts
- Tooltip: `Memory 12.3 / 31.6 GB (39%)  CPU 4%  Commit 18.0 / 36.0 GB`
- Squarified treemap of the top 20 groups plus Other, colored like the macOS categories, with hover, tooltips, and a 200 ms drill animation
- Process list (Name, PID, User, Memory, CPU, Elapsed) with header sorting, Quit, and Force Quit
- Inspector for one process: general details and a memory tab
- Settings for the display mode, the logon task, and an update-check placeholder
- Private working set (`PrivateWorkingSetSize`, then `PrivateUsage`, then working set) and CPU from `GetProcessTimes` divided by the logical processor count
- `SeDebugPrivilege` when the process is allowed to enable it, so an elevated tray can read nearly every process
- Groups merged by executable name, labeled with the version-info FileDescription when it is available
- In-memory history: 1,440 one-minute samples and 2,016 five-minute averages, saved every 10 minutes and on exit
- Single-instance mutex `Local\memtree-single-instance`, visible across medium and high integrity
- CLI status, top 20, JSON status, version, `open treemap`, `start`, and the autostart task commands

## Gaps compared with macOS

- The process list is flat. It does not indent child processes or show an aggregate such as `727 MB (6.4 GB)`
- The inspector has General and Memory only. There is no Statistics tab, open-files list, or Sample button. Command lines for 32-bit processes are empty
- Settings is the display mode, the logon task, and an update-check placeholder. There is no tile editor, area curve, shortcut, or animation toggle
- No `tree`, `history`, `stop`, or `top --group` commands. `update-check` is a saved checkbox and does not contact the network
- No history chart. Samples are recorded, but nothing draws them
- No memory pressure or swap. Commit charge is shown instead of Activity Monitor's app, wired, and compressed split
- No global hotkey or dynamic page size
- Grouping is by executable name, with a category for browsers, developer tools, VMs, and system processes. It is not an app-bundle or helper-process grouping
- Search matches the display name and PID only
- Per-process memory is the private working set, not `phys_footprint`. The treemap total is that sum, so it can sit below the system "used" figure, which includes cache
- Without the elevated logon task, protected and other-user processes stay unreadable. Even elevated, a few PPL processes can still fail
- The first tray CPU sample is primed at startup. A brand-new `top` still needs its own second sample, which the command takes before it prints
