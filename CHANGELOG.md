# Changelog

## 0.2.0 - 2026-12-07

### Breaking

- `memtree --json` writes one schema v1 envelope (`schema_version`, `tool_version`, `platform`, `generated_at`, `ok`, `command`, and `data` or `error`). Group and process memory is `memoryBytes`. There is no flag that returns the 0.1.2 JSON.
- `top` JSON defaults to 20 groups plus an Other row, without process members. Members come from `top --group` (macOS; the JSON command is `group`) or from `--include-members`.
- `history` text and JSON both default to the newest 60 samples. `--count N` is the only size option (`0` means the whole window). `--limit` and `--all` are rejected.

### Added

- Twelve more menu bar and tray icons, 24 in all: Gauge, Pie, Line, Stack, Thermometer, Fan, Battery, Hourglass, Timer, Display, Desktop, and Disk. The original twelve stay first.
- A pause button on the treemap, on macOS and Windows. It freezes the tiles, labels, and totals and shows the clock time of the pause. The menu bar, tray, and history keep sampling. Resume shows the latest sample. Closing the window clears pause.
- Windows treemap burst, matching macOS. It starts off, so the treemap refreshes every 4 seconds. Turning it on refreshes every second only while the window is on screen. Those samples are not stored, and closing the window turns it off.
- `find`, `pressure`, `diff`, `leak`, and `spike` on macOS and Windows, and Windows `top --json` and `history`.
- A group series in `groups.bin`: one sample about every 5 minutes, the top 20 groups, 2,016 samples (7 days). See `docs/group-series.md`.
- `skills/memtree/SKILL.md` and `docs/cli-json.md` for agents.
- `memtree mcp`, a stdio MCP server on macOS and Windows. Tool text is the schema v1 envelope. Windows does not publish `group` or `tree`. `start`, `stop`, and `open` are not tools.
- Settings, About, "Notify when available" (on by default) queues one local notification the first time a newer release is found, and stays quiet when the daily check is off. Nothing is downloaded. On the ad-hoc macOS build, the system denied that permission with no dialog and no banner, so the menu and tooltip remain the notice.
- Settings tabs: About, Menu Bar (Tray on Windows), General, and Treemap. About has a short description, the running version, the update check, and the Buy Me a Coffee button at the bottom. Start at Login stays in the macOS menu; on Windows it is on General. A short tab starts at the top of the window.
- Treemap settings explain Area, Shortcut, Animation, and Colors in a tooltip on the underlined label, shown as soon as the pointer is over it. Each palette segment says what its colors are based on. The Area slider grows small tiles as it moves right. The number shown is 1.5 minus the stored exponent, so saved values are unchanged.
- Treemap palettes Current, Pastel, Vivid, CVD, Mono, and Dark, with Category or Distinct coloring. Distinct colors come from a stable hash of the group id. The merged Other tile keeps that palette's Other color. Tile text is white or dark from the tile's brightness.
- Watch up to eight groups from a tile's right-click menu, with a preset fill and an outline. The Color submenu and the Treemap settings list show a small disc in that fill. None is an empty circle. A watched group past the page cutoff stays on the page instead of folding into Other. The list is on the Treemap tab.

## 0.1.2 - 2026-11-28

### Added

- A process info window, opened by double-clicking a process: path, arguments, origin (working directory, parent chain, responsible app, launchd label, TTY, listening ports), copy buttons, Sample, and Quit. ⌘C and ⌘A work there.
- An independent process list window, shown as a tree, with search filtering, remembered column widths and order, double-clicking a header boundary to fit a column, and a Copy context menu (PID, name, path, command line, or subtree).
- An optional global shortcut that toggles the treemap. Set it in Settings; there is no default.
- URL schemes and CLI entry points: `memtree://treemap`, `memtree://treemap/mem`, `memtree://treemap/cpu`, `memtree://tree`, `memtree://tree/PID`, plus `memtree open treemap [mem|cpu]` and `memtree open tree [PID]`.
- Burst mode (the flame button) refreshes the treemap every second while the window is visible. Those samples are not stored in history. The button shows an on state.
- `memtree tree`, a CLI process tree that uses the same parent links and display names as the app.
- A short animation for treemap drill-down, back, and refresh, with a setting. It turns off when Reduce Motion is on.
- A process count on grouped treemap tiles.
- README screenshots of the treemap, the process list, and Settings.

### Changed

- Treemap tiles are painted out to the window edges, and the bottom corners follow the measured window curve. Selection and hover follow that curve.
- Labels stay visible while tiles move. The number switches to the new value when the move ends. A refresh that moves every tile by less than a point is drawn immediately, so burst mode does not flicker.
- A left-click on the menu bar item toggles the treemap and follows a fullscreen window.
- `node` and `python` processes are named from their script or title and grouped by executable.
- Path and arguments are shown in the process info window, not as list columns.
- The refresh time is no longer shown in the treemap title.
- The titlebar search and settings icons are centered, with no resting background. They highlight on hover or press.
- When a process list has no processes left, it shows "No processes left" (or "남은 프로세스 없음") and closes after three seconds. The close is cancelled if a matching process reappears. An empty search result does not close the window.

### Fixed

- Process info tabs that sat at the bottom and spilled out of the box.
- Copy and select-all shortcuts in the process info window.
- Esc closes a process context menu without closing the window, and Esc and ⌘W close the info and sample windows.
- Parent chains are read through launchd, and a dash is shown when there is no responsible app.
