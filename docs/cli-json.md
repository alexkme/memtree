# memtree CLI JSON (schema v1)

Machine-readable contract for `memtree --json`. The agent guide is `skills/memtree/SKILL.md`. Group-file layout and the operating point are in `docs/group-series.md`.

The 0.1.2 JSON objects are not produced anymore. There is no flag that brings them back. `tool_version` stays `0.1.2` until the 0.2.0 release bump. `schema_version` is already `1`.

Windows shapes below match `windows/tests/fixtures/`. Those files are the encoder goldens. This Mac cannot run `memtree.exe`.

## Envelope

Success and failure both write one JSON object to stdout and a trailing newline. Object keys are sorted lexicographically on both platforms. stderr is empty when `--json` is set, including usage errors.

```json
{
  "command": "status",
  "data": {},
  "generated_at": "2026-11-30T01:44:21Z",
  "ok": true,
  "platform": "macos",
  "schema_version": 1,
  "tool_version": "0.1.2"
}
```

| Field | Rule |
| --- | --- |
| `schema_version` | Integer `1` |
| `tool_version` | App version string. Build number is only in `version` data |
| `platform` | `macos` or `windows` |
| `generated_at` | Time the object was encoded, ISO 8601 UTC, whole seconds (`…Z`) |
| `ok` | `true` on success, `false` on failure |
| `command` | Command name. `top --group` is `group` |
| `data` | Present only when `ok` is true |
| `error` | Present only when `ok` is false. `{ "code", "message" }` |

A key that the platform does not emit means "not applicable". Do not treat a missing key as zero. A few fields are present and JSON `null` on purpose (unmeasured CPU, a Windows pressure level, a missing history total). Those are listed per command.

`--json` with no command prints the help object (`command` `help`, exit 0) on macOS. On Windows it is a usage error (`command` `unknown`, exit 2). `tree --png` ignores `--json` and prints `Saved PNG:` text. It is not an envelope.

## Units

| Kind | Rule |
| --- | --- |
| Bytes | Integers. Deltas that can go down are signed. No `"7.6GB"` strings |
| Host `percent` | Integer 0–100, half-up, clamped |
| CPU, shares, CPU deltas | Number with one decimal place, or `null` if unknown |
| `monotonicShare`, `spearmanRho` | Number with two decimal places. `spearmanRho` is `null` when it cannot be computed |
| Timestamps | ISO 8601 UTC, whole seconds, suffix `Z`. Text output still uses local `MM-dd HH:mm` |
| `pid`, `ppid`, `uid` | Integers. Windows `uid` is JSON `null` |

`memoryMetric` on process and group commands:

| Platform | Value | Meaning |
| --- | --- | --- |
| macOS | `phys_footprint` | Activity Monitor-style footprint per process |
| Windows | `private_working_set` | Private working set |

`usedMetric`, and `history.data.memoryMetric`:

| Platform | Value | Meaning |
| --- | --- | --- |
| macOS | `app_wired_compressed` | App + wired + compressed. Same basis as Activity Monitor Memory Used |
| Windows | `total_minus_available` | `ullTotalPhys - ullAvailPhys` |

`diff`, `leak`, and `spike` do not repeat `memoryMetric`. Their group byte fields still use the process metric. A `spike` event with `metric` `memory` uses host `usedBytes` for `before`, `after`, and `delta`.

## Errors and exit codes

```json
{
  "command": "top",
  "error": { "code": "usage", "message": "--limit is not a memtree option. Use --count N. 0 means all." },
  "generated_at": "2025-11-30T02:44:21Z",
  "ok": false,
  "platform": "windows",
  "schema_version": 1,
  "tool_version": "0.1.2"
}
```

| `error.code` | When |
| --- | --- |
| `usage` | Bad flags, unknown command, missing bucket, `--limit` / `--all` / `--top` |
| `not_found` | No group, process, or find match |
| `ambiguous` | `top --group` matched more than one name (macOS) |
| `unavailable` | Memory could not be read, or a window could not be opened |
| `io` | A control command failed after it started (still running, autostart task, history read) |
| `network` | `update-check` could not reach GitHub or parse the response |
| `internal` | Reserved. Not used by the current commands |

| Exit | Meaning |
| --- | --- |
| 0 | Success. `update-check` is up to date or unpublished. `start` already running. macOS `stop` already stopped |
| 1 | Ran, but missed or failed (`not_found`, `ambiguous`, read/open failure). Also `update-check` when a newer release exists |
| 2 | Usage or parse error |
| 3 | `update-check` network or parse failure |

For every command except `update-check`, prefer `ok` and `error.code` over the exit code. For `update-check`, exit 1 with `data.status` `update_available` is the "newer release" signal, and `ok` is true.

## `--count` and `--since`

`--count` and `--since` are the only window flags. `--limit` and `--all` are rejected (exit 2, `usage`).

| Command | Default `--count` | `--count 0` | Default `--since` |
| --- | --- | --- | --- |
| `top` | 20 groups, plus an Other row when more positive groups remain | Every group, no Other row | Not accepted |
| `top --group` (macOS) | All members | All members | Not accepted |
| `history` | Newest 60 | Every sample in the filtered ring | No time filter, `--count` only |
| `find` | 20 matches | Every match | Trend window `1h` (current values are always live) |
| `diff` | 20 | Every group in the window | `1h` |
| `leak` | 10 | Every suspect that passed | `24h` |
| `spike` | 10 newest events | Every event | `24h` |
| `pressure` | Not accepted | — | Omitted means current snapshot only |

`--since` accepts ISO 8601 (`2026-11-30T00:00:00Z`, fractional seconds allowed) or a whole number plus `m`, `h`, or `d` (`30m`, `90m`, `2h`, `7d`), counted back from parse time. Anything else is `usage`.

Order of operations: filter with `--since`, then apply `--count`. A duration that starts before the ring returns the ring's start. A window with no rows is `ok: true` and an empty array. `--count` does not mean "at least N".

`top` ranking for a positive count keeps groups whose sort metric is greater than 0, then folds the rest into Other. `--count 0` lists every group, including zeros, and skips Other.

`history` walks oldest to newest and keeps the newest `--count` rows. Text output uses the same rows (60, not the old 20).

`spike` sorts events by time and keeps the newest `--count` events.

## Versioning

Inside `schema_version` 1, new fields, new commands, and platform-specific keys may be added. Renaming a field, changing a type, removing a required field, or changing the meaning of `ok` / `error` requires `schema_version` 2. Agents should ignore unknown keys.

## `status`

| Field | macOS | Windows |
| --- | --- | --- |
| `capturedAt` | yes | yes |
| `usedBytes`, `totalBytes`, `percent`, `usedMetric` | yes | yes |
| `cpuPercent` | number or `null` | number or `null` |
| `appBytes`, `wiredBytes`, `compressedBytes` | yes | omitted |
| `pressure` | `normal`, `warning`, or `urgent` | omitted |
| `swapUsedBytes`, `swapTotalBytes` | yes | omitted |
| `unusedBytes` | omitted (see `pressure`) | `totalBytes - usedBytes`, floored at 0 |
| `commitUsedBytes`, `commitTotalBytes` | omitted | yes |

## `top`

`command` is `top`. `data`: `sort` (`memory` or `cpu`), `memoryMetric`, `count`, `totalGroups`, `unreadableCount`, `groups`.

Each group:

| Field | Meaning |
| --- | --- |
| `rank` | 1-based position on this page. Other is last |
| `id` | macOS `app:<Name>.app`, `vm:<name>`, `system`, `proc:<name>`, or `other`. Windows is the lowercase executable stem, or `other` |
| `name` | Display name. Other is `Other` |
| `category` | `app`, `browser`, `developer`, `vm`, `system`, `other` |
| `memoryBytes` | Group sum. Unreadable processes contribute 0 |
| `cpuPercent` | Sum of known member CPU, or `null` if none were known |
| `childCount` | Processes in the group |
| `sharePercent` | Share of the page population, one decimal |
| `isOther` | `true` only on the remainder row |
| `members` | Present only with `--include-members`, and not on the Other row |

`unreadableCount` is the number of processes whose memory could not be read, across all groups, not just the page.

Member objects (`--include-members`, and macOS `group`):

| Field | macOS | Windows |
| --- | --- | --- |
| `pid`, `ppid`, `name`, `path` | yes | yes |
| `memoryBytes` | number or `null` | number or `null` |
| `cpuPercent` | number or `null` | number or `null` |
| `startedAt` | ISO time or `null` | ISO time or `null` |
| `uid` | integer | JSON `null` |
| `user` | account name | account name, may be empty |
| `arguments` | string array, only when the process could be read | omitted |

Arguments are not in `groups.bin`. Environment variables are never included.

## `group` (macOS only)

`memtree top --group <name>` sets `command` to `group`. Lookup is case-insensitive. An exact name wins. Otherwise one partial match wins. Several partial matches is `ambiguous`. None is `not_found`.

`data`: `id`, `name`, `category`, `memoryBytes`, `memoryMetric`, `cpuPercent`, `childCount`, `unreadableCount`, `sort`, `count` (0 when the member list is not capped), `members` (always present).

Windows has no `top --group`. Use `find`.

## `tree` (macOS only)

`data`: `sort` (`mem`, `cpu`, or `pid`), `memoryMetric`, `processes`.

Node: `pid`, `ppid`, `name`, `cpuPercent`, `memoryBytes`, `totalCPU`, `totalMemoryBytes`, `children`. Unknown numbers are `null`.

A bare number is a PID. Any other word matches the display name, executable, or subtitle, case-insensitive, and prints each matching subtree. No match is `not_found`. `--depth N` keeps N levels. `--min-mem` takes a binary size (`100M`, `50MB`, `1G`, or plain bytes). Windows has no `tree`.

## `history`

Both platforms. Requires `--1m` or `--5m`.

`data`: `bucket` (`1m` or `5m`), `memoryMetric` (the host metric), `count`, `storedCount`, `returnedCount`, `samples`, and `since` only when `--since` was passed.

| Sample field | macOS | Windows |
| --- | --- | --- |
| `timestamp`, `usedBytes`, `percent`, `cpuPercent` | yes | yes |
| `totalBytes` | number | number, or `null` for an MTW1 sample that did not store a total |
| `pressure`, `swapUsedBytes`, `swapTotalBytes` | yes | omitted |

Empty rings return `ok: true`, `samples: []`, and text that says no history yet. macOS reads `~/Library/Application Support/memtree/history.bin` (`MTR1`). Windows asks the running tray, then reads `%LOCALAPPDATA%\memtree\history.bin` (`MTW2`, and `MTW1` is still accepted). The Windows file can lag the tray by about 10 minutes when the tray is down.

## `find`

Both platforms. One positional name or PID. A PID must match exactly. A name is a case-insensitive partial match against the group and its members. No match is `not_found` (exit 1).

`data`: `query`, `count`, `sort`, `memoryMetric`, `coverage`, `matches`.

Match: `kind` (`group` or `process`), `id`, `name`, `groupName`, `memoryBytes` (number or `null`), `cpuPercent`, `startedAt`, `trendAvailable`, `trend`. Process matches also have `pid`. Group ids are the ids from `top`. A process id is `pid:<pid>`, which is not a series key, so a process row's trend is usually unavailable even when the parent group has one.

`trend` is `null`, or `{ "since", "points": [ { "timestamp", "memoryBytes", "cpuPercent" } ] }`. `trendAvailable` is false when coverage is `none`, when `reason` is `short`, or when that id has no points.

## `pressure`

Both platforms. Without `--since`, the object is the current snapshot. With `--since`, host history supplies peaks. Group series is not used.

| Field | macOS | Windows |
| --- | --- | --- |
| `capturedAt`, `usedBytes`, `totalBytes`, `unusedBytes`, `percent`, `usedMetric` | yes | yes |
| `pressure` | `normal`, `warning`, `urgent` | JSON `null` |
| `appBytes`, `wiredBytes`, `compressedBytes`, `swapUsedBytes`, `swapTotalBytes` | yes | omitted |
| `commitUsedBytes`, `commitTotalBytes`, `commitHeadroomBytes` | omitted | yes |
| `since`, `usedPeak`, `usedPeakAt` | only with `--since` (`usedPeak` is bytes or `null`) | only with `--since` |
| `pressurePeak` | only with `--since` (`normal` / `warning` / `urgent` or `null`) | omitted |

`unusedBytes` and `commitHeadroomBytes` are floored at 0. They are not a file-cache reclaimable total.

## `diff`

Both platforms. First group sample in the window versus the last.

`data`: `since`, `from`, `to`, `sort` (`memory` or `cpu`), `count`, `coverage` (includes `note`), `groups`.

Group: `id`, `name`, `memoryBytesBefore`, `memoryBytesAfter`, `memoryDelta`, `cpuPercentBefore`, `cpuPercentAfter`, `cpuDelta`, `appeared`, `disappeared`.

A missing endpoint is `null`. It is never filled with 0. `appeared` and `disappeared` cannot both be true. Sort is by absolute delta of the selected metric, rows that have a number first. `from` and `to` are `null` when the series window is empty. `ok` stays true.

## `leak`

Both platforms. A suspect is a candidate that passed every rule below. Thresholds are fixed. There is no flag to change them.

`data`: `since`, `count`, `coverage` (includes `note`), `suspects`.

Suspect: `id`, `name`, `memoryBytesStart`, `memoryBytesEnd`, `memoryDelta`, `slopeBytesPerHour`, `monotonicShare`, `spearmanRho`, `confidence` (`high`, `medium`, or `low`), `sampleCount`.

The bucket is 1 minute when coverage resolution is `1m`, otherwise 5 minutes. The current collector does not write 1-minute group samples, so a populated series resolves to `5m`.

All of these must hold:

1. The id is present in at least half of the window samples, and in at least 12 samples (1 minute) or 6 samples (5 minutes). Gaps are skipped, not filled with 0.
2. `end - start >= max(64 MiB, 0.5% of totalBytes)`.
3. Least-squares slope of bytes against hours is at least 16 MiB/hour.
4. At least 75% of adjacent steps are no worse than −8 MiB, or Spearman ρ is at least 0.70.
5. The suspect is dropped when 70% or more of the net rise sits in one adjacent step. That pattern belongs to `spike`.

`confidence` is `high` when ρ is at least 0.85, `medium` when ρ is at least 0.70, and `low` when the other rules passed without that correlation. Sort is `slopeBytesPerHour` descending. An empty `suspects` array with `ok: true` is a normal result.

`coverage.note` is `Not enough history in this window.` when the series is not `full`. When coverage is `full`, the list is empty, and host `usedBytes` rose by at least the same floor, `note` is `No recorded group accounts for the host rise.`

## `spike`

Both platforms. Host memory or CPU jumps, plus groups that moved at the same time.

`data`: `since`, `count`, `coverage` (includes `note`), `events`.

Event: `timestamp`, `metric` (`memory` or `cpu`), `before`, `after`, `delta`, `groups`. Memory events also have `unexplainedBytes`. CPU events also have `unexplainedCpu`. The other unexplained key is omitted.

Cause group: `id`, `name`, `before`, `after`, `delta` (bytes for memory, percent for CPU).

Host rules, using the same bucket choice as `leak`:

- Baseline is the median of the previous 15 minutes (at most 15 one-minute samples, or 3 five-minute samples). CPU `null` samples are left out of CPU baselines and CPU events.
- Memory event: `usedBytes` is at least `max(512 MiB, 5% of totalBytes)` above the baseline, or the previous sample jumped by at least `max(1 GiB, 8% of totalBytes)`.
- CPU event: at least 30 points above the baseline and the value is at least 50, or a single step of at least 40 points.
- Events of the same metric within 5 minutes collapse. The representative time is the sample with the largest `after`.

A group is listed when its memory delta is at least 10% of the host delta or it is in the top 5 memory movers, or when its CPU delta is at least 5 points or it is in the top 5 CPU movers. The group sample has to share the event timestamp. A 1-minute host spike often has no 5-minute group sample on that second, so `groups` is empty even when `groups.bin` exists. `unexplainedBytes` and `unexplainedCpu` are `max(0, hostDelta - sum of listed deltas)`.

Host events still appear when `groups.bin` is missing. `groups` is then empty and the unexplained field holds the host delta. `coverage.note` is set only when the event list is empty and coverage is not `full`.

## `version`

`data.version` and `data.build` are strings. macOS build comes from the app plist. Windows build is the compile-time build number (`0` in the current tree).

## `update-check`

Success `data`:

| Field | When |
| --- | --- |
| `current` | Always. Installed version |
| `install` | `homebrew` or `other`. Windows is always `other` |
| `status` | `up_to_date`, `no_release`, or `update_available` |
| `latest` | `up_to_date` and `update_available`. Omitted for `no_release` |
| `url` | `update_available` only |
| `upgrade` | macOS Homebrew and `update_available` only (`brew upgrade alexkme/tap/memtree`) |

Failure: `ok` false, `error.code` `network`, exit 3, no `data`. Nothing is downloaded.

## `start`, `stop`, `open`

macOS `start` data is `{ "status": "already_running" \| "started", "pid"? }`. Exit 0 if it is already running. macOS `stop` data is `{ "status": "not_running" \| "stopped" }`, exit 0, or `ok` false with `io` if it is still running after 5 seconds.

macOS `open` data is `{ "url" }` for `memtree://treemap`, `memtree://treemap/mem`, `memtree://treemap/cpu`, `memtree://tree`, and `memtree://tree/<pid>`. Failure is `unavailable`.

Windows `start`, `open`, `install-autostart`, and `uninstall-autostart` use `{ "message" }` on success. Failure is `ok` false, usually `io` or `unavailable`, exit 1. There is no `stop`. `open treemap [mem|cpu]` and `open settings` are the open targets.

`help` with `--json` is `{ "text" }` and exit 0 on both platforms.

## `coverage`

Shared by `find`, `diff`, `leak`, and `spike`. Details of the file and the status rules are in `docs/group-series.md`.

| Field | Meaning |
| --- | --- |
| `status` | `none`, `partial`, or `full` |
| `resolution` | `1m` or `5m` |
| `sampleCount` | Samples of that resolution inside the window |
| `from`, `to` | Oldest and newest stored sample of that resolution, or `null` |
| `reason` | `missing`, `corrupt`, `short`, `gap`, or `null` when `full` |
| `note` | `diff`, `leak`, and `spike` only. String or `null`. Absent on `find` |

Resolution is `5m` when the caller disables the 1-minute ring (`find` does, because the collector only writes 5-minute group samples), when the window is longer than 24 hours, or when the window has 5-minute samples and no 1-minute samples. Otherwise it is `1m`. A missing file with a window of exactly 24 hours therefore reports `1m` from `diff` / `leak` / `spike`. `--since 24h` is parsed a moment before the command clock, so that window can be a few milliseconds over 24 hours and report `5m`. Use `status` and `sampleCount`.

Operating point, both platforms: one sample every 5 minutes, K = 20, Kmax = 25, CPU-union fill off, memory floor 32 MiB, CPU floor 3%, no 1-minute group bucket, 2,016 five-minute samples (7 days). A missing or corrupt file does not fail the command.

| Platform | Path |
| --- | --- |
| macOS | `~/Library/Application Support/memtree/groups.bin` |
| Windows | `%LOCALAPPDATA%\memtree\groups.bin` (tray memory, file flushed about every 10 minutes and on exit) |

## MCP

`memtree mcp` returns this same envelope as the text content of `tools/call`. `isError` is true when `ok` is false. Arguments use the same defaults as the CLI: omitted `count` is the command default, and `0` is the whole window. The macOS tool list is `status`, `top`, `group`, `tree`, `history`, `find`, `pressure`, `diff`, `leak`, `spike`. Windows omits `group` and `tree`. Calling a tool the platform does not publish returns `ok` false and `error.code` `unavailable`. `start`, `stop`, and `open` are not tools. Read `coverage` on `find`, `diff`, `leak`, and `spike`. `leak` is a candidate list, not a diagnosis.

## Checked commands

`scripts/check-doc-examples.sh` runs the `sh` fences in this file and in `skills/memtree/SKILL.md` against `macos/.build/debug/memtree`.

```sh
memtree --json version
memtree --json pressure --since 1h
```

Windows command lines, not run here. The JSON they must match is under `windows/tests/fixtures/` (`status.json`, `top.json`, `history.json`, `history-mtw1.json`, `find.json`, `find-trend.json`, `find-missing.json`, `pressure.json`, `pressure-since.json`, `diff.json`, `leak.json`, `spike.json`, `version.json`, `update-available.json`, `update-failed.json`, `usage.json`).

```bat
memtree --json status
memtree --json top --count 20
memtree --json history --1m --since 1h
memtree --json find chrome
memtree --json pressure --since 24h
memtree --json diff --since 1h
memtree --json leak
memtree --json spike --since 24h
```
