# memtree

[English](README.md) | [한국어](README.ko.md)

A lightweight macOS menu bar tool that shows memory usage. The same binary also works as a CLI.

The menu bar shows used memory as an integer, with no percent sign. Hover for pressure, swap, and CPU; click to open a per-app treemap. Closing the window releases that view.

## Requirements

- macOS 26 or later, Apple Silicon
- Building from source also needs Swift 6.2 or later (Xcode 26)

No Electron, Python, or webview. Collection uses only `host_statistics64`, `sysctl`, `libproc`, and `proc_pid_rusage`. It does not launch `ps` or `top`.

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

### Updates

memtree checks GitHub for a newer release about once a day. If there is one, the menu gets an "Update Available" item and the tooltip mentions it. Nothing is downloaded or installed for you. It sends one request to `api.github.com` with no identifying data beyond the version in the User-Agent. Turn it off in Settings, Updates. For a Homebrew install it points you to `brew upgrade alexkme/tap/memtree`; otherwise it opens the release page.

```sh
memtree --version         # memtree 0.1.0 (1)
memtree update-check      # exit 0 up to date, 1 update available, 3 check failed
```

## Build from source

```sh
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
memtree top [--mem|--cpu] [--group <name>]
memtree tree --png out.png [--open] [--cpu]
memtree history --1m|--5m
memtree --json status
memtree --version
memtree update-check
memtree --help
```

`top --group <name>` lists the processes in that app group, including arguments and elapsed time.

Start at login is toggled from the menu or Settings. It is registered only when you run `Memtree.app`. You may need to approve it once in System Settings.

## Menu bar

- The default display is the memory integer only, with no percent sign. Right-click or Settings can stack CPU under it, change the refresh interval, and show or hide a menu bar icon.
- Pressure uses the default color when normal, orange for warn, and red for critical.
- Right-click (or option-click): Update Available (when there is one), Open Treemap, Refresh Now, Show Memory / Memory + CPU, refresh interval (5/8/10 seconds), Settings, Check for Updates, Start at Login, Quit.
- Left-click: treemap. If it is already open, brings it to the front.

## Memory %

This uses the same basis as the Memory Used figure in Activity Monitor.

- App memory = (anonymous internal − purgeable) pages
- Used = app memory + wired + compressed
- File cache is excluded
- The denominator is `hw.memsize`
- The menu bar value is an integer percent rounded up from 0.5

Process memory is `phys_footprint`, not RSS. Helpers in the same app bundle are rolled into the parent app. If there is no bundle, the executable name is used; kernel and root daemons are "System". Virtualization processes are shown as VM, and placed under their parent when the parent is known. Processes whose values cannot be read are "No permission" and are excluded from area.

## Treemap

The default layout is the top 20 plus an "Other" group. Settings can fix the tile count at 20, 40, 60, 80, or 100, or derive it from the window area (square root of the area times a factor). Clicking "Other" shows the next page and a new "Other"; Back and breadcrumbs go up. The largest tiles sit toward the top-left. Names that do not fit are truncated. A mild area curve keeps large processes from crowding out the rest; shown sizes and percents stay linear.

A title-bar toggle switches between memory and CPU. CPU is the difference in accumulated time divided by elapsed time and the number of logical cores, so the first sample is left blank. Click a tile to open that group's processes (name, user, PID, memory, CPU, elapsed time, path, and arguments). From the list you can Quit (SIGTERM) or Force Quit (SIGKILL) a process, after a confirmation.

Search (⌘F) matches an app, a helper, a path, a PID, or arguments, and ranks the parent app ahead of its helpers. Settings (⌘,) stay inside the app and are remembered after a relaunch, including area scale, page size, and the menu bar icon.

## History

1,440 one-minute samples (24 hours) and 2,016 five-minute samples (7 days) are kept in memory and overwritten into a same-sized `history.bin`. The file lives in the `memtree` directory under Application Support for the current user. Gaps caused by sleep are not mixed into the 5-minute averages. When the menu bar app wakes, it rereads the numbers immediately.

## Measurements

Figures are for a release binary, before opening the window, using `footprint` phys_footprint. Confirmed on this machine (Apple Silicon, 64GB).

| State | phys_footprint | CPU |
| --- | --- | --- |
| Idle, menu bar only | 13–14MB | 0.0%. 0.1% appeared once during measurement |
| Right after opening the treemap | 27–36MB | Rises briefly while reading the process list |
| After closing the treemap | about 30–34MB | Soon back to ~0% |
| One-shot CLI | the process is gone when it finishes | |

The idle goal (under 20MB, under 0.1% CPU) is met before the treemap is opened. After the window has been opened once, memory does not return to 13MB immediately. List strings and graphics buffers remain.

## Releasing

Maintainers: see [docs/RELEASING.md](docs/RELEASING.md).

## Buy me a coffee

If memtree helps, you can [buy me a coffee](https://buymeacoffee.com/alexkme).

## License

MIT. See `LICENSE`.
