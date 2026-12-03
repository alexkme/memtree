---
name: memtree
description: >
  Use when a Mac or Windows machine is slow, memory is tight, something is
  leaking RAM, a process is using a lot of memory, CPU spiked, you need memory
  over the last hour or day, or you want a process tree. Runs the memtree CLI
  (status, top, group, find, diff, leak, spike, pressure, tree, history) and
  reads schema v1 JSON. Prefer this over guessing RSS numbers, Activity Monitor
  screenshots, or the Windows Task Manager.
---

# memtree

Read live memory and CPU from the installed `memtree` CLI. The field tables are in `docs/cli-json.md`. The on-disk group series is in `docs/group-series.md`.

## When to use

Use memtree to answer which app is using memory now, why the machine just got slow, which processes sit inside one app, how a name or PID changed, what grew over the last hour, which groups climbed steadily, when CPU or memory jumped, and how much headroom is left.

If `memtree` is not on `PATH`, say so and stop. Do not invent byte counts, percents, or process names.

## Prerequisites

- `memtree` on `PATH`. Confirm with `memtree --version`.
- Host history (`history`, and the peaks on `pressure --since`) needs the menu bar app (macOS) or tray app (Windows) to have been running. The CLI reads the file the app writes. It does not sample the past itself.
- `find` trends, `diff`, `leak`, and the group lists inside `spike` need `groups.bin`. The app in this tree records that file about every 5 minutes. A missing or short file still returns `ok: true`. Read `coverage` before concluding.
- Prefer `memtree mcp` when it is connected. It is stdio MCP in this binary (`memtree mcp` on macOS; the full path to `memtree.exe` on Windows), it does not start the menu bar or tray app, and it exits when stdin closes. Tool results are the schema v1 envelope. Read `coverage` on `find`, `diff`, `leak`, and `spike`. `leak` is a candidate list, not a diagnosis. `start`, `stop`, and `open` are not tools. Windows does not publish `group` or `tree`.

## Output contract

Always pass `--json`. The flag may sit before or after the command (`memtree --json status` or `memtree status --json`). Stdout is one JSON object. Keys are sorted.

1. Parse the object. Read `ok` before any number.
2. On failure, `ok` is false, `data` is absent, and `error.code` is one of `usage`, `not_found`, `ambiguous`, `unavailable`, `io`, `network`, `internal`. Exit 2 is a usage error. Exit 1 means the command ran and missed or failed.
3. Defaults truncate. `top` returns 20 groups plus an Other row. `history` returns the newest 60 samples. `find` and `diff` return 20. `leak` and `spike` return 10. `--count 0` is the whole window, not a request for zero rows.
4. `update-check` is special. Exit 1 with `data.status` `update_available` means a newer release exists. That is not a failed command. Exit 0 means up to date or no release yet. Exit 3 means the check failed (`ok` false, `error.code` `network`). Read `data.status`.

`schema_version` is 1. `tool_version` is the app version string. This tree still prints `0.1.2` until the 0.2.0 release bump. The shape below is already what the binary emits.

## Question to command

| Question | Command |
| --- | --- |
| How much memory and CPU are in use right now? | `memtree --json status` |
| Who is using memory, or CPU? | `memtree --json top` or `memtree --json top --cpu` |
| Why is Cursor large, and which processes are in it? | `memtree --json top --group Cursor` (macOS only; the JSON `command` is `group`). On Windows use `memtree --json find Cursor` |
| How much is this name or PID using, and what is the recent trend? | `memtree --json find Cursor` (trend window defaults to `1h`). No series row means `trendAvailable: false` |
| Who grew compared with an hour ago? | `memtree --json diff --since 1h` |
| Is anything climbing steadily, like a leak? | `memtree --json leak` (default `--since 24h`) |
| When did memory or CPU jump, and which apps moved with it? | `memtree --json spike --since 24h` |
| Is memory under pressure, and how much is free? | `memtree --json pressure` (macOS reports a pressure level; Windows reports free RAM and commit) |
| What is the process tree? | `memtree --json tree Cursor --depth 2` (macOS only) |
| What did total memory do over the last hour? | `memtree --json history --1m --since 1h` |

## Command examples

These commands are what `scripts/check-doc-examples.sh` runs on macOS. A numeric PID is the same form (`memtree --json find 12345`) and exits 1 with `not_found` when that PID is not running, so it is not in the checked list.

```sh
memtree --json status
memtree --json top
memtree --json top --cpu
memtree --json top --count 40
memtree --json top --count 0
memtree --json top --group Cursor
memtree --json find Cursor
memtree --json find node --since 6h
memtree --json diff --since 1h
memtree --json diff --since 1h --cpu
memtree --json leak
memtree --json leak --since 12h --count 5
memtree --json spike --since 24h
memtree --json history --1m --since 1h
memtree --json history --5m --since 24h
memtree --json history --1m --count 0
memtree --json tree Cursor --depth 2
memtree --json tree --min-mem 100M
memtree --json pressure
memtree --json update-check
```

`--since` is applied first. `--count` then caps the result. `history --5m --since 24h` is still the newest 60 rows inside that window, not every 5-minute sample in the day. Add `--count 0` for the whole window.

## Field notes

| Field | Meaning |
| --- | --- |
| `usedBytes` | Host memory in use. Meaning is `usedMetric`, not a process sum |
| `memoryBytes` | One group or process. Meaning is `memoryMetric` |
| `usedMetric` | `app_wired_compressed` on macOS, `total_minus_available` on Windows |
| `memoryMetric` | `phys_footprint` on macOS, `private_working_set` on Windows. On `history`, this key repeats the host metric |
| `percent` | Host memory, integer 0–100 |
| `cpuPercent` | One decimal, or `null` when that sample was not measured. `null` is not 0% |
| `isOther` | True only for the rolled-up remainder row. `id` is `other` |
| `count` | Requested cap. `0` means all. It is not the number of rows returned |
| `storedCount` | Samples in the ring for that bucket |
| `returnedCount` | Samples in this response |
| `coverage` | Whether the group series covers the window. See below |
| `trendAvailable` | False when this id has no usable series in the window. `trend` is then `null` |
| `appeared` | True when the group is missing at the start of a `diff`. Before-values are `null`, not 0 |
| `disappeared` | True when the group is missing at the end. After-values are `null` |
| `unexplainedBytes` / `unexplainedCpu` | Host jump minus the listed group deltas, floored at 0. Recorded groups do not explain that remainder |

`coverage.status` is `none`, `partial`, or `full`. `reason` is `missing`, `corrupt`, `short`, `gap`, or `null`. `resolution` is `1m` or `5m`. `sampleCount` is how many samples of that resolution fall in the window. `diff`, `leak`, and `spike` also set `coverage.note` (`Not enough history in this window.`, `No recorded group accounts for the host rise.`, or `null`). `find` has no `note` key.

The collector writes group samples every 5 minutes (K = 20, no 1-minute group ring). A window longer than 24 hours, or a window that has 5-minute rows and no 1-minute rows, reports `resolution: 5m`. An empty series with a window of exactly 24 hours can still report `1m`. Trust `status` and `sampleCount`, not the label alone.

## Interpretation

- macOS `usedBytes` is Activity Monitor's Memory Used: app memory + wired + compressed. File cache is not included. `unusedBytes` (on `pressure`) is `totalBytes - usedBytes`. That is not a separate "purgeable / reclaimable" figure.
- Windows `usedBytes` is total physical minus available (`GlobalMemoryStatusEx`). Do not compare it with the macOS number.
- macOS process `memoryBytes` is `phys_footprint`. Unreadable processes count as 0 and increment `unreadableCount`. The group sum can sit below `usedBytes`.
- Windows process `memoryBytes` is the private working set. Shared and system memory are outside it, so the tiles can add up to much less than `usedBytes`. The gap is not a leak.
- **Other** is the sum of the groups that did not make the page. It is not one process. Raise `--count`, use `--count 0`, or call `--group` / `find`.
- Host history keeps 1,440 one-minute samples (24 hours) and 2,016 five-minute samples (7 days). One minute is the fine grain. Five minutes is the week view. A day of rows needs `--count 0` (and `--since` when the ring is longer than the question).
- Group series keeps the top 20 groups at each 5-minute mark, among groups at or above 32 MiB or 3% CPU. CPU-union fill is off, so a small hot group can be missing entirely. `appeared: true` or `trendAvailable: false` is not "grew from zero".
- `leak` lists groups that passed the fixed thresholds in `docs/cli-json.md`. A row is a candidate, not a diagnosis. A single step that holds most of the rise is left for `spike`.
- `spike` can list host jumps even when `groups.bin` is missing. Those events have an empty `groups` array. A cause is attached only when a group sample shares the event timestamp, so a 1-minute host jump often has no 5-minute group row beside it. `unexplainedBytes` or `unexplainedCpu` is the part the recorded groups do not cover. It means "not explained by the series", not "no cause exists".
- Arguments appear only on macOS group members (`top --group`, or `top --include-members`). They can contain secrets. The series file does not store paths, arguments, or environment variables.

## Do not

- Do not default to `--count 0 --include-members`. That is the large listing.
- Do not call `stop` in the middle of a diagnosis.
- Do not fabricate output when the CLI is missing or `ok` is false.
- Do not name a leak or a spike cause when `coverage.status` is `none` or `partial`, when `sampleCount` is small, or when `coverage.note` says the window is short.
- Do not treat `update-check` exit 1 as a crash.
- Do not pass `--limit` or `--all`. They are usage errors. Use `--count`.

## Platform gaps

Windows has no `tree` and no `top --group`. `find`, `diff`, `leak`, `spike`, `pressure`, and `history` exist on both. Windows also has no `stop`. It has `open settings`, `install-autostart`, and `uninstall-autostart`. Windows `pressure` sets `pressure` to `null` and has no `pressurePeak`.
