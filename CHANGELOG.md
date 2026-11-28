# Changelog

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
