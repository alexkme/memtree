# memtree

[English](README.md) | [한국어](README.ko.md)

**A tiny macOS menu bar memory and CPU monitor, with a per-app treemap and a scriptable CLI.**

[![Release](https://img.shields.io/github/v/release/alexkme/memtree)](https://github.com/alexkme/memtree/releases)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

<p align="center"><img src="docs/images/treemap.png" alt="memtree treemap showing memory use per app" width="720"></p>

The menu bar shows used memory as one number. Hover for pressure, swap, and CPU. Click to open a treemap of every app, and click a tile to drill down into its processes.

```sh
brew tap alexkme/tap && brew trust alexkme/tap && brew install memtree
memtree start
```

macOS 26 or later, Apple Silicon. Homebrew builds from source, so it needs Xcode 26. No Xcode? Use the [direct download](#direct-download). Windows 10 or 11 (x64): see [Windows](#windows).

## Why it is light

- **Small by design.** The idle target is **under 20 MB of memory and under 0.1% CPU**. These are targets, not a guarantee. See [Measurements](#measurements) for what has actually been measured.
- **Native and minimal.** No Electron, Python, or webview. Collection uses `host_statistics64`, `sysctl`, `libproc`, and `proc_pid_rusage`, and never launches `ps` or `top`.
- **Nothing runs in the background but the menu bar app.** The window releases its memory view when you close it.
- **Network: only the update check.** One request a day to `api.github.com`, with no identifying data. You can turn it off in Settings.

## What you get

- **The same memory number as Activity Monitor.** Memory Used, not a raw RSS sum. Per-app memory is `phys_footprint`, with helpers rolled into their parent app. [Details](#memory-)
- **Treemap drill-down.** The top 20 apps plus an "Other" tile. Double-click "Other" for the next page or an app for its processes, then double-click a process for an Activity Monitor style info window. Quit or force quit after a confirmation. Switch between memory and CPU, and search with ⌘F.
- **24 hours and 7 days of history.** One-minute and five-minute samples are kept on disk, so a spike you missed is still there. [Details](#history)
- **A CLI that shares the same binary, with JSON.** `status`, `top`, `tree`, `history`, `find`, `diff`, `leak`, `spike`, and `pressure`. `--json` prints one schema v1 object. See [AI agents](#ai-agents).

<p align="center"><img src="docs/images/process-list.png" alt="Process list for Google Chrome, opened from a treemap tile" width="720"></p>

```sh
memtree status                 # memory, pressure, swap, CPU
memtree top --mem              # top 20 app groups, plus Other
memtree tree node --depth 2    # matching process subtrees
memtree --json status          # one schema v1 object
```

## Install

### Homebrew (recommended)

Install with one command:

```sh
brew tap alexkme/tap && brew trust alexkme/tap && brew install memtree
```

Then start the app:

```sh
memtree start
```

`memtree start` runs `Memtree.app` in the background, detached from the terminal, and says so if it is already running. `memtree stop` quits it.

Homebrew 6 and later asks you to trust third-party taps, which is what `brew trust alexkme/tap` does. It trusts every formula in the tap, now and later. The formula builds from source, so it needs Xcode 26, and the result carries no download quarantine flag. The `memtree` command is linked onto your PATH.

### Direct download

Download `Memtree.app.zip` from [Releases](https://github.com/alexkme/memtree/releases), unzip it, and move `Memtree.app` to `/Applications`. The app is ad-hoc signed and **not notarized**, so macOS blocks the first launch. Do one of these once:

```sh
xattr -dr com.apple.quarantine /Applications/Memtree.app
```

or right-click the app, choose Open, and confirm. If macOS still refuses, open System Settings, Privacy & Security, and choose Open Anyway. `SHA256SUMS.txt` on the release page has the checksum. To get the CLI on your PATH:

```sh
ln -sfn /Applications/Memtree.app/Contents/MacOS/memtree ~/.local/bin/memtree
```

Then `memtree start` launches the app from a terminal.

### Windows

Windows 10 or 11, x64. Download `memtree-0.2.0-windows-x64-setup.exe` from [Releases](https://github.com/alexkme/memtree/releases) and run it. It installs to `Program Files\memtree`, adds `memtree` to PATH, and registers an elevated logon task so the tray app can read every process without a UAC prompt at login. The build is not code-signed, so SmartScreen may warn on first run: choose More info, then Run anyway. A portable `memtree-0.2.0-windows-x64.zip` is also on the release page. See [windows/README.md](windows/README.md) for features, building, and the differences from the macOS app.

### Updates

memtree checks GitHub for a newer release about once a day. If there is one, the menu gets an "Update Available" item and the tooltip mentions it. Notify when available, on by default under Settings → About, is meant to post one system notification for that version and stays quiet when the daily check is off. On the ad-hoc build measured on this Mac, macOS denied that permission with no dialog and no banner, so the menu and tooltip stay the notice and Settings shows how to allow memtree under System Settings → Notifications. Nothing is downloaded or installed for you. It sends one request to `api.github.com` with no identifying data beyond the version in the User-Agent. Turn it off in Settings, About. For a Homebrew install it points you to `brew upgrade alexkme/tap/memtree`; otherwise it opens the release page.

```sh
memtree --version         # prints the installed version
memtree update-check      # exit 0 up to date, 1 update available, 3 check failed
```

## Build from source

Building needs Swift 6.2 or later (Xcode 26).

```sh
cd macos
swift test
swift build -c release
make app          # Memtree.app, ad-hoc signed
make install      # symlink to ~/.local/bin/memtree
```

If `~/.local/bin` is on your PATH, you can run `memtree` from a terminal.

```sh
memtree start           # start the menu bar app in the background (no-op if running)
memtree stop            # quit the menu bar app
memtree                 # menu bar app, attached to this terminal
memtree status
memtree top [--mem|--cpu] [--count N] [--group <name>] [--include-members]
memtree find <name|pid> [--count N] [--mem|--cpu] [--since <when>]
memtree diff [--mem|--cpu] [--count N] [--since <when>]
memtree leak [--count N] [--since <when>]
memtree spike [--count N] [--since <when>]
memtree pressure [--since <when>]
memtree tree [pid|name] [--depth N] [--min-mem SIZE] [--sort mem|cpu|pid]
memtree tree --png out.png [--open] [--cpu]
memtree history --1m|--5m [--count N] [--since <when>]
memtree open treemap [mem|cpu]
memtree open tree [PID]
memtree --json status
memtree --version
memtree update-check
memtree --help
```

`--json` prints one object (`schema_version` 1). The 0.1.2 JSON shape is gone, and there is no flag that brings it back. Bytes are integers under `memoryBytes` (a group or process) or `usedBytes` (the host). `top` defaults to 20 groups plus an Other row, without process members unless you pass `--group` or `--include-members`. `history` text and JSON both default to the newest 60 samples. `--count N` is the only size flag (`0` means the whole window). `--limit` and `--all` are rejected. `update-check` still exits 1 when a newer release exists. That is not a failed command: read `data.status`. The field tables are in [docs/cli-json.md](docs/cli-json.md).

`top --group <name>` lists the processes in that app group, including arguments and elapsed time. The JSON command name for that listing is `group`.

`tree` prints the process tree under a `PID`, `SELF`, `TOTAL`, `CPU`, `NAME` header, with the columns aligned. `--json` leaves the header out. A number selects that PID. Any other word matches the display name or executable and prints each matching subtree. Siblings are ordered by the total including children. `--depth 2` shows two levels, and `--min-mem 50M` hides smaller subtrees. Values that can't be read are `-`. Color is used only when stdout is a terminal. `tree --png` still writes a treemap image.

```sh
memtree tree
memtree tree Cursor --depth 2
memtree tree node --depth 2
memtree tree --min-mem 50M --sort cpu
memtree --json tree --depth 2
```

Start at login is toggled from the menu. It is registered only when you run `Memtree.app`. You may need to approve it once in System Settings.

## Menu bar

- The default display is the memory integer only, with no percent sign. Right-click or Settings can stack CPU under it, change the refresh interval, and show or hide a menu bar icon.
- Pressure uses the default color when normal, orange for warn, and red for critical.
- Right-click (or option-click): Update Available (when there is one), Open Treemap, Refresh Now, Show Memory / Memory + CPU, refresh interval (5/8/10 seconds), Settings, Check for Updates, Start at Login, Quit.
- Left-click: treemap. If that window is already in front on this desktop, the click closes it. Otherwise it moves to this desktop and comes forward. A fullscreen treemap stays fullscreen: the click switches to its desktop, including one on another display.

## Memory %

This uses the same basis as the Memory Used figure in Activity Monitor.

- App memory = (anonymous internal − purgeable) pages
- Used = app memory + wired + compressed
- File cache is excluded
- The denominator is `hw.memsize`
- The menu bar value is an integer percent rounded up from 0.5

Process memory is `phys_footprint`, not RSS. Helpers in the same app bundle are rolled into the parent app. If there is no bundle, the executable name is used; kernel and root daemons are "System". Virtualization processes are shown as VM, and placed under their parent when the parent is known. Processes whose values cannot be read are "No permission" and are excluded from area.

## Treemap

The default layout is the top 20 plus an "Other" group. Settings can fix the tile count at 20, 40, 60, 80, or 100, or derive it from the window area (square root of the area times a factor). Double-clicking "Other" shows the next page and a new "Other"; Back and breadcrumbs go up. The largest tiles sit toward the top-left. Names that do not fit are truncated. Tiles meet the left, right, and bottom edges of the window, and the bottom corners follow the window's curve. Selection and hover follow that same curve. A mild area curve keeps large processes from crowding out the rest; shown sizes and percents stay linear.

A title-bar toggle switches between memory and CPU. The pause button, immediately left of the flame, freezes the tiles, labels, and totals and shows the clock time of that pause. Resume draws the latest sample, and closing the window clears pause. The menu bar and history keep sampling. The treemap otherwise refreshes every 4 seconds. The flame button refreshes every second while the window is on screen. An orange background shows while that burst refresh is on. It pauses on another desktop and turns off when the window closes; those samples are not stored in history. Settings can turn off the short animation for drilling, going back, and refreshing, and it stays off when Reduce Motion is on. Labels stay visible through those moves. The type size is fixed, the name is truncated once to fit the smaller rectangle, and a label fades only when its tile grows large enough to gain one or shrinks too small to keep it. The number changes to the new value when the move ends. A refresh that shifts every tile by less than a point is drawn immediately, so the one-second burst refresh does not flicker. CPU is the difference in accumulated time divided by elapsed time and the number of logical cores, so the first sample is left blank. A tile that groups more than one process shows the count beside its name when the tile is wide enough, and in the hover summary. A single click selects a tile; double-click it to open that group's processes as a tree (name, PID, user, memory, CPU, and elapsed time). The tree starts two levels open. Memory and CPU order each level by the total including children. A collapsed parent shows that total; an expanded parent shows its own value with the total in smaller gray type. There is no list view. From the tree you can Quit (SIGTERM) or Force Quit (SIGKILL) a process, after a confirmation. Double-click a process (or choose Get Info) for its info window: full path, arguments, parent process, memory, statistics, and open files and ports, with Sample and Quit. It refreshes every 2 seconds only while it is open.

Search (⌘F) in the treemap matches an app, a helper, a path, a PID, or arguments, and ranks the parent app ahead of its helpers. ⌘F in the process window filters the tree to matches and their ancestors, all expanded. Settings (⌘,) stay inside the app and are remembered after a relaunch, including area scale, page size, and the menu bar icon.
Esc closes the open search or filter first, then the process window. The mouse back button (and a trackpad swipe back) goes up a page.

Drag a column edge to resize the process list, or drag a header to reorder it. The widths and the order are restored next time. Double-click a header boundary to fit that column to its contents. The working directory is not a column. Right-click a row (or several selected rows) and choose Copy for the PID, name, path, full command line, or subtree. The subtree uses the same text as `memtree tree`.

The info window adds an Origin section: working directory, the parent chain up to launchd (click a name to open that process), the responsible app, a launchd label when the parent is launchd (or Orphan when it has no label), the TTY, and listening ports. A value that cannot be read says Unavailable. Copy buttons next to the path, the arguments, and the working directory copy the whole value. Selecting text and pressing ⌘C copies the selection, and ⌘A selects it all.

Settings has four tabs: About, Menu Bar, General, and Treemap. About has a short description, the running version, the daily update check, Notify when available, and the Buy Me a Coffee button at the bottom. Menu Bar has the icon, with 24 choices. General has Show and Refresh. Treemap keeps page size, the dynamic count, the area curve, the shortcut, and animation, and adds a palette and a color mode. Underlined labels (Area, Shortcut, Animation, Colors) explain themselves in a tooltip that shows as soon as the pointer is over them, and each palette shows what its colors are based on the same way. The Area slider grows small tiles and shrinks large ones as it moves right; its number is 1.5 minus the stored exponent, so saved settings do not change. Palettes are Current (the original category colors), Pastel, Vivid, CVD, Mono, and Dark. Category colors a tile by its kind. Distinct gives each group a stable color from that palette. The merged Other tile keeps the palette's Other color. Light and dark appearance change only the canvas. Tile text is white or dark from the tile's brightness. Right-click a group tile (not Other) to watch it, up to eight groups: a preset color and an outline of none, stroke, or thick. The Color menu and the Treemap list show a small disc in that color; None is an empty circle. The list is on the Treemap tab. A watched group that would fall past the page stays on that page instead of folding into Other.

Settings, Treemap, Shortcut records a global shortcut by pressing the keys. There is no shortcut until you set one, and Clear turns it off. It does the same thing as a left-click on the menu bar: bring the treemap to this desktop, close it when it is already in front, or switch to its desktop when it is fullscreen.

<p align="center"><img src="docs/images/settings.png" alt="memtree Settings window, with menu bar, treemap, and update options" width="400"></p>

```
memtree://treemap
memtree://treemap/mem
memtree://treemap/cpu
memtree://tree
memtree://tree/123
```

`memtree open treemap [mem|cpu]` and `memtree open tree [PID]` open those links, and start the app if it is not running. `mem` is the memory treemap. A path memtree does not understand opens the memory treemap and says nothing. `memtree://tree/PID` opens the full process list, expands that process's ancestors, and selects it. A PID that is not running still opens the full list.

## History

1,440 one-minute samples (24 hours) and 2,016 five-minute samples (7 days) are kept in memory and overwritten into a same-sized `history.bin`. The file lives in the `memtree` directory under Application Support for the current user. Gaps caused by sleep are not mixed into the 5-minute averages. When the menu bar app wakes, it rereads the numbers immediately. `memtree history` prints the newest 60 samples unless you pass `--count`.

The same directory holds `groups.bin`, a separate series of the top 20 groups. The menu bar app writes one sample about every 5 minutes (groups at or above 32 MiB, or at least 3% CPU, Kmax 25, no CPU-union fill, no 1-minute group ring, 2,016 samples / 7 days). Paths and arguments are not stored. `find`, `diff`, `leak`, and `spike` read it. A missing file does not fail those commands. See [docs/group-series.md](docs/group-series.md).

## Measurements

Early-run figures for a **v0.1.0** release binary, taken before the window was opened and before the first update check, using `footprint` phys_footprint. Measured on one machine (Apple Silicon, 64GB). They have not been re-measured on v0.1.1 yet, so treat them as a snapshot, not a promise.

| State | phys_footprint | CPU |
| --- | --- | --- |
| Idle, menu bar only | 13–14MB | 0.0%. 0.1% appeared once during measurement |
| Right after opening the treemap | 27–36MB | Rises briefly while reading the process list |
| After closing the treemap | about 30–34MB | Soon back to ~0% |
| One-shot CLI | the process is gone when it finishes | |

The idle target is under 20MB and under 0.1% CPU. After the window has been opened once, memory does not return to 13MB immediately, because list strings and graphics buffers remain.

## AI agents

Follow [skills/memtree/SKILL.md](skills/memtree/SKILL.md). Pass `--json`, then read `ok` before the numbers. Field tables are in [docs/cli-json.md](docs/cli-json.md).

`memtree mcp` speaks MCP on stdio and exits when the client closes the pipe. It does not start the menu bar app. Tool results are the same schema v1 envelope as `--json`. `start`, `stop`, and `open` are not tools.

Claude Desktop (`claude_desktop_config.json`) and Cursor (`mcp.json`):

```json
{
  "mcpServers": {
    "memtree": {
      "command": "memtree",
      "args": ["mcp"]
    }
  }
}
```

On Windows, point `command` at the installed executable, for example `"C:\\Program Files\\memtree\\memtree.exe"`. No environment variables are required. Windows does not publish `group` or `tree`.

## Releasing

Maintainers: see [docs/RELEASING.md](docs/RELEASING.md).

## Buy me a coffee

If memtree helps, you can [buy me a coffee](https://buymeacoffee.com/alexkme). The same link is the button at the bottom of Settings, About.

## License

MIT. See `LICENSE`.
