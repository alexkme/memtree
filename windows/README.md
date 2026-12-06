# memtree for Windows

Native Windows port of memtree 0.2.0. One static `memtree.exe` draws a tray icon and a squarified process treemap with Win32, Direct2D, and DirectWrite. There is no shared code with the macOS app.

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

## Installer

`build-installer.cmd` builds `memtree.exe` and packages it with [Inno Setup 6](https://jrsoftware.org/isinfo.php) (`winget install JRSoftware.InnoSetup`) using `installer\memtree.iss`. The result is `build\installer\memtree-0.2.0-setup.exe`. Stop a running source build first (`schtasks /End /TN memtree`) so the exe is not locked.

The setup installs to `Program Files\memtree` (admin, x64, Windows 10 or later) and adds a Start menu shortcut. Two tasks are checked by default: **Start memtree at login**, which runs `memtree install-autostart` so the elevated logon task points at the installed exe (unchecking it removes any older task), and **Add memtree to PATH** for the CLI in new terminals. The finish page can launch it with `memtree start`. Setup and uninstall stop a running memtree first (`schtasks /End`, then `taskkill`). Uninstall also runs `uninstall-autostart` and removes the PATH entry. Settings in `HKCU\Software\memtree` and history in `%LOCALAPPDATA%\memtree` are kept. Upgrades reuse the same AppId.

Silent install: `memtree-0.2.0-setup.exe /VERYSILENT /SUPPRESSMSGBOXES`. Silent uninstall: `"%ProgramFiles%\memtree\unins000.exe" /VERYSILENT /SUPPRESSMSGBOXES`.
## Usage

Launch `memtree.exe` with no arguments to run the tray app. A second launch opens the treemap in the instance that is already running.

Windows 11 hides new tray icons. If the icon does not appear, turn it on under Settings, Personalization, Taskbar, Other system tray icons, memtree.

Left-click the tray icon to toggle the treemap. It always opens in Memory mode. **Show** (Memory, or Memory + CPU) only changes the number on the tray icon. The optional tray glyph is drawn in that same icon; hiding it leaves the number, so the icon stays clickable. Right-click for Update Available (when a newer release was found), Open Treemap, Refresh Now, Show: Memory or Memory + CPU, Refresh every 5s / 8s / 10s, Settings, Check for Updates, Start at login, About, and Quit. The treemap is a borderless popup anchored to the tray icon. It closes on Esc or when it loses focus. Double-click an app tile for its process list. Double-click **Other** for the next page. Backspace, the mouse back button, or the breadcrumb goes up. That page change animates for a quarter second when Animation is on and Windows client-area animation is enabled. `M` and `C` switch the metric without animating. Ctrl+F filters by name or PID. Double-click a process row for its details. Quit asks, then closes the process's windows (or terminates it). Force Quit terminates it immediately. A global shortcut, set in Settings, toggles the treemap the same way a tray click does.

```bat
memtree --version
memtree status
memtree --json status
memtree top [--mem|--cpu] [--count N]
memtree --json top [--include-members]
memtree find <name|pid> [--count N] [--mem|--cpu] [--since <when>]
memtree pressure [--since <when>]
memtree diff [--mem|--cpu] [--count N] [--since <when>]
memtree leak [--count N] [--since <when>]
memtree spike [--count N] [--since <when>]
memtree history --1m|--5m [--count N] [--since <when>]
memtree open treemap [mem|cpu]
memtree open settings
memtree update-check
memtree --json update-check
memtree start
memtree install-autostart
memtree uninstall-autostart
memtree --help
```

`--json` may come before or after the command. It prints one schema v1 object on stdout, including usage errors. This replaces the 0.1.2 JSON. There is no flag that returns the old objects, and process memory is `memoryBytes` rather than a footprint field. Bytes are integers. `--count` is the only size flag (`0` means all). `top` defaults to 20 groups plus an Other row, without process members unless `--include-members` is set. `history` defaults to 60 rows. `--since` is an ISO 8601 time or a duration such as `30m`, `1h`, or `7d`, and it is applied before `--count`. `find` reports current matches. Its JSON adds `coverage` and, for a recorded group, `trend` (default `--since 1h`, 5-minute samples). `pressure` reports unused memory and commit headroom. `diff` compares the first and last group sample in the window (default `--since 1h`, `--count 20`). A group missing at the start is appeared, and one missing at the end is disappeared. `leak` lists groups whose memory rose steadily (default `--since 24h`, `--count 10`). `spike` lists host memory or CPU jumps and the groups that moved with them. There is no `tree`, `top --group`, or `stop` command. `update-check` still exits 1 when a newer release exists. Read `data.status`. That exit is not a failed command.

Exit 0 is success. Exit 1 means the command ran but missed or failed, and also that `update-check` found a newer release (`data.status` is `update_available`; a non-zero exit is not by itself a failure). Exit 2 is a usage error. Exit 3 means `update-check` could not reach GitHub or parse the response.

The executable stays `asInvoker`, so `status`, `top`, `find`, `pressure`, and `history` run in the current console without a UAC prompt. From a normal terminal many system processes are unreadable and count as 0. `top` prints that count only when it is greater than zero.

To read those processes, install a logon task from an elevated terminal:

```bat
memtree install-autostart
```

The task is named `memtree`, runs as the current user at logon with highest privileges, and does not show a UAC prompt at login. `memtree start` runs that task when it exists and memtree is not already running, and prints `Started memtree.` or the failure. If memtree is already running it prints `memtree is already running.` and does not open a window. Otherwise `start` launches this copy normally. `memtree open treemap` and `memtree open settings` ask the running instance over a pipe (`\\.\pipe\memtree-ipc`, NULL DACL), so a normal terminal can open either window on the elevated task. `top` and `status` use that same pipe when an elevated instance is running, so they see the processes the treemap sees. **Start at login** in the tray menu toggles the same task. Any old `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\memtree` value is removed. Creating or deleting the task requires an elevated terminal. If it is not elevated, the command prints the failure and exits 1.

`memtree update-check` asks GitHub for `alexkme/memtree` `releases/latest` and prints the result. Exit 0 means this build is current or no release exists, 1 means a newer release exists, and 3 means the check failed. Nothing is downloaded. `--json update-check` prints the same result inside the schema v1 envelope. A newer release keeps exit 1 with `data.status` set to `update_available`.

Settings are stored in `HKCU\Software\memtree` and applied as they change. The window has four tabs: About, Tray, General, and Treemap. About has a short description, the running version, the daily check, Notify when available, and the coffee button at the bottom (the picture when the `bmc-button` resource is present, otherwise a text button). Tray has the icon toggle and 24 icons. General has Show, Refresh, and Start at login. Treemap has page size, Fit to window, the page coefficient, the area exponent, the shortcut, animation, a palette (Current, Pastel, Vivid, CVD, Mono, Dark), Category or Distinct colors, and the watch list. Right-click a group tile (not Other) to watch it, up to eight, with a preset color and an outline. The Color menu and the watch list show a small disc in that color; None is an empty circle. A watched group past the page cutoff stays on the page. Watches are a JSON string in `groupWatches`. Window size is stored there too. History samples are stored in `%LOCALAPPDATA%\memtree\history.bin`. Group samples are stored in `%LOCALAPPDATA%\memtree\groups.bin` (about every 5 minutes, top 20 groups at or above 32 MiB or 3% CPU, Kmax 25, no 1-minute group ring, 2,016 samples / 7 days). The tray flushes that file about every 10 minutes and on exit. `find`, `diff`, `leak`, and `spike` read the ring from the running tray, then from the file. A missing file does not fail those commands.

The refresh interval (5, 8, or 10 seconds, default 8) is the tray and history timer. History still keeps about one sample a minute. While the treemap is open it refreshes process groups every 4 seconds. Burst, the flame button, refreshes every second only while that window is on screen, and those samples are not written into history. Pause freezes the treemap picture until it is resumed or the window closes. The tray and history timer stays at 5, 8, or 10 seconds. `memtree history` asks the running tray over the pipe when it is up, and otherwise reads `%LOCALAPPDATA%\memtree\history.bin` (MTW2, with MTW1 still accepted). While the treemap, process list, inspector, and settings are all closed, the app releases the Direct2D devices and process caches. Closing Settings releases its Direct2D, WIC, and tooltip resources. The window stays hidden so it can open again.

## Troubleshooting

`%LOCALAPPDATA%\memtree\memtree.log` records startup (pid, session, integrity, elevation, `SeDebugPrivilege`) and every `Shell_NotifyIcon` result. The file is capped at 512 KB.

An elevated logon task can end up with a live `MemtreeTrayWindow` and no tray icon. Explorer runs at medium integrity. After it recreates the notification area (common at the end of logon), it broadcasts `TaskbarCreated`. User Interface Privilege Isolation drops that message, and the tray callback, on the way into the high-integrity window. The first `NIM_ADD` may already have succeeded, so the app keeps calling `NIM_MODIFY` against an icon Explorer no longer has, and the icon stays gone. A fresh `schtasks /Run` after the taskbar is up adds the icon in a few milliseconds; `Shell_NotifyIconGetRect` then returns a rectangle inside the overflow flyout. Windows 11 leaves a new icon in that flyout until it is turned on under Settings, Personalization, Taskbar, Other system tray icons.

The elevated window allows `TaskbarCreated`, the tray callback, `WM_COMMAND`, `WM_COPYDATA`, `memtree.OpenTreemap.v1`, and `memtree.OpenSettings.v1` with `ChangeWindowMessageFilterEx`. If `NIM_ADD` fails, the app deletes a stale icon with the same window and id, then retries. If `NIM_MODIFY` fails, it deletes and adds the icon again. While the shell tray is missing, or an add still fails, a timer retries from 500 ms out to 8 s. `NOTIFYICON_VERSION_4` puts the click in the low word of `lParam` and the anchor point in `wParam`. A fixed `NIF_GUID` is not used: the plain id already registers, and a GUID stays tied to the executable path that first created it.

## What works

- Tray icon with the memory percent, an optional second CPU line, and the selected tray glyph, redrawn for the current small-icon DPI, and restored after Explorer restarts. A newer release appends `Update available` to the tooltip
- Tooltip: `Memory 12.3 / 31.6 GB (39%)  CPU 4%  Commit 18.0 / 36.0 GB`
- Squarified treemap of the top page of groups plus Other, with the shared palettes, hover, tooltips, and a 250 ms page animation. Pause and burst match macOS. Tile area uses the area exponent. Page size is 20, 40, 60, 80, or 100, or Fit to window (`round(sqrt(area) * coefficient)`, clamped to 8...200)
- Process list (Name, PID, User, Memory, CPU, Elapsed) with header sorting, Quit, and Force Quit
- Inspector for one process: general details and a memory tab
- Settings with the macOS controls: show mode, refresh interval, 24 tray glyphs, page size, Fit to window, page coefficient, area exponent, global hotkey, animation, palettes, the watch list, daily update check, start at login, and the coffee button. `RegisterHotKey` uses the shortcut; a conflict stays saved and shows "That shortcut is already in use."
- Daily update check against `https://api.github.com/repos/alexkme/memtree/releases/latest` (User-Agent `memtree/0.2.0`), at most once per 24 hours after a success and again after 6 hours after a failure. A newer version adds **Update Available** to the tray menu and opens the release page. **Notify when available** (on by default; the window is English, so the label is not localized) shows one tray balloon for that version and stays off when the daily check is off. The balloon has not been run on Windows yet. Check for Updates always runs when chosen from the menu
- Private working set (`PrivateWorkingSetSize`, then `PrivateUsage`, then working set) and CPU from `GetProcessTimes` divided by the logical processor count
- `SeDebugPrivilege` when the process is allowed to enable it, so an elevated tray can read nearly every process
- Groups merged by executable name, labeled with the version-info FileDescription when it is available
- In-memory history: 1,440 one-minute samples and 2,016 five-minute averages, saved every 10 minutes and on exit
- Single-instance mutex `Local\memtree-single-instance`, visible across medium and high integrity
- CLI `status`, `top` (text and schema v1 JSON), `history`, `find`, `pressure`, `diff`, `leak`, `spike`, `version`, `open treemap`, `open settings`, `update-check`, `start`, `mcp`, and the autostart task commands

## Gaps compared with macOS

- The process list is flat. It does not indent child processes or show an aggregate such as `727 MB (6.4 GB)`
- The inspector has General and Memory only. There is no Statistics tab, open-files list, or Sample button. Command lines for 32-bit processes are empty
- No `tree`, `stop`, or `top --group`. Use `find` for a name or PID. `history` is implemented
- No history chart. Samples are recorded, but nothing draws them
- No memory pressure or swap. Commit charge is shown instead of Activity Monitor's app, wired, and compressed split
- Grouping is by executable name, with a category for browsers, developer tools, VMs, and system processes. It is not an app-bundle or helper-process grouping
- Search matches the display name and PID only
- Per-process memory is the private working set, not `phys_footprint`. The treemap total is that sum, so it can sit below the system "used" figure, which includes cache
- Without the elevated logon task, protected and other-user processes stay unreadable. Even elevated, a few PPL processes can still fail
- The first tray CPU sample is primed at startup. A brand-new `top` still needs its own second sample, which the command takes before it prints

## AI agents

Follow [skills/memtree/SKILL.md](../skills/memtree/SKILL.md). Pass `--json` and read `ok` before the numbers. Field tables are in [docs/cli-json.md](../docs/cli-json.md). Windows has no `tree` and no `top --group`.

`memtree mcp` speaks MCP on stdio and does not open the tray. Tool results are the same schema v1 envelope. `group` and `tree` are not published. Claude Desktop and Cursor:

```json
{
  "mcpServers": {
    "memtree": {
      "command": "C:\\Program Files\\memtree\\memtree.exe",
      "args": ["mcp"]
    }
  }
}
```

If the installer added `memtree` to `PATH`, `"command": "memtree"` works as well. No environment variables are required.
