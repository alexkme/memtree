# Group series (`groups.bin`)

M3 decides the on-disk layout and the collection settings. M4 records and reads `groups.bin` at the operating point below.

The same little-endian layout is used on macOS and Windows. Members, paths, and arguments are not stored.

## Operating point

Measurement on a release build (below) kept the file small, but a process scan once a minute costs about 0.12% CPU by itself. The fallback ladder in the 0.2.0 plan is applied in order. Memory and scan latency already passed at the starting settings. The CPU gate does not, until collection moves to every five minutes. The earlier ladder steps stay in effect.

M4 collects with:

| Setting | Value |
| --- | --- |
| Interval | 5 minutes, and only then. Not on the 5/8/10 second UI tick, and not on the in-between 1-minute host-history ticks |
| K | 20 |
| Kmax | 25 |
| CPU union | off |
| Memory floor | 32 MiB (`32 << 20` bytes) |
| CPU floor | 3.0 percent, still used to admit a candidate |
| 1-minute bucket | none |
| 5-minute samples | 2,016 (7 days), each one a sample taken at that instant, not an average of 1-minute rows |
| `coverage.resolution` | `5m` |

A full file at these settings is 546,320 bytes. Holding that buffer touched 557,056 bytes of physical footprint. With a full host `history.bin` the two files are 698,396 bytes.

The codec still accepts a 1-minute bucket. The operating point simply does not write one. If a later build turns 1-minute samples back on, the five-minute row is an average, as specified below.

These named settings are `GroupSelectConfig.operating` and `GroupRetention.operating` in `macos/Sources/MemtreeCore/GroupSeries.swift`, and `kGroupSeriesOperatingK`, `kGroupSeriesOperatingKMax`, `kGroupSeriesOperatingCpuUnion`, and `kGroupSeriesOperatingMemoryFloor` in `windows/src/groups_codec.h`.

## Files

| Platform | Path |
| --- | --- |
| macOS | `~/Library/Application Support/memtree/groups.bin` |
| Windows | `%LOCALAPPDATA%\memtree\groups.bin` |

Host `history.bin` stays as it is (`MTR1` on macOS, `MTW1` / `MTW2` on Windows).

## Byte layout

Little-endian. Fields are packed. There is no alignment padding. An entry is 13 bytes: `u16` id index, `u64` memory, `u16` CPU centi-units, `u8` flags. The plan's size sketch used 12 bytes; the field list is 13, and the measurements below use 13.

### Header (16 bytes)

| Offset | Type | Meaning |
| --- | --- | --- |
| 0 | 4 bytes | Magic `MGP1` |
| 4 | `u16` | Version, must be 1 |
| 6 | `u16` | Flags. Writers store 0. Readers ignore unknown bits |
| 8 | `u16` | Number of 1-minute samples |
| 10 | `u16` | Number of 5-minute samples |
| 12 | `u32` | String-table size in bytes |

A 16-byte header with both counts and the string size set to 0 is a valid empty series.

### String table

The table is exactly `string_table_bytes` long. Each record is:

| Type | Meaning |
| --- | --- |
| `u16` | Byte length of the group id. Must be at least 1 |
| bytes | Id, UTF-8, not NUL-terminated |
| `u16` | Byte length of the display name. May be 0 |
| bytes | Display name, UTF-8 |

Ids and names must be valid UTF-8 (no overlong encodings, no surrogates). The index used by samples is the order of these records, starting at 0. At most 65,535 strings. The display name is stored once per id so a group that has exited can still be named. Samples do not repeat the name.

### Samples

1-minute samples come first, then 5-minute samples. Each sample is:

| Type | Meaning |
| --- | --- |
| `i64` | `timestamp_ms`, Unix epoch, must be greater than 0 |
| `u16` | Entry count, at most 1,024 |
| repeated | One entry per selected group |

Each entry:

| Type | Meaning |
| --- | --- |
| `u16` | Index into the string table |
| `u64` | `memoryBytes` |
| `u16` | CPU in centi-units (`percent * 100`, rounded half away from zero, clamped to 0…65535) |
| `u8` | Flags. Bit 0 (`0x01`) means the CPU value is valid. Other bits are ignored. When bit 0 is clear, the centi field is ignored and stored as 0 on write |

One id may appear only once in a sample. The file ends at the last entry. Extra bytes, a short file, a bad index, an unknown magic, or a version other than 1 is corrupt. A file larger than 16 MiB is corrupt. Callers treat corrupt and missing files as an empty series and do not fail the command.

### Golden file

`windows/tests/fixtures/groups-mgp1.hex` is 130 bytes. Two groups, one 1-minute sample, one 5-minute sample.

```
4d 47 50 31 01 00 00 00 01 00 01 00 37 00 00 00
0d 00 61 70 70 3a 4e 6f 74 65 73 2e 61 70 70 05
00 4e 6f 74 65 73 11 00 70 72 6f 63 3a 57 69 6e
64 6f 77 53 65 72 76 65 72 0c 00 57 69 6e 64 6f
77 53 65 72 76 65 72 00 68 e5 cf 8b 01 00 00 02
00 00 00 00 00 00 02 00 00 00 00 96 00 01 01 00
00 00 40 01 00 00 00 00 00 00 00 e0 fb e9 cf 8b
01 00 00 01 00 00 00 00 00 10 02 00 00 00 00 af
00 01
```

| Offset | Bytes | Value |
| --- | --- | --- |
| 0 | `4d 47 50 31` | `MGP1` |
| 4 | `01 00` | version 1 |
| 6 | `00 00` | flags 0 |
| 8 | `01 00` | one 1-minute sample |
| 10 | `01 00` | one 5-minute sample |
| 12 | `37 00 00 00` | string table is 55 bytes |
| 16 | `0d 00` + `app:Notes.app` + `05 00` + `Notes` | id 0 |
| 38 | `11 00` + `proc:WindowServer` + `0c 00` + `WindowServer` | id 1 |
| 71 | `00 68 e5 cf 8b 01 00 00` | 1,700,000,000,000 ms |
| 79 | `02 00` | two entries |
| 81 | id 0, `00 00 00 02 00 00 00 00`, `96 00`, `01` | 33,554,432 bytes, CPU 1.50%, valid |
| 94 | id 1, `00 00 40 01 00 00 00 00`, `00 00`, `00` | 20,971,520 bytes, CPU absent |
| 107 | `e0 fb e9 cf 8b 01 00 00` | 1,700,000,300,000 ms |
| 115 | `01 00` | one entry |
| 117 | id 0, `00 00 10 02 00 00 00 00`, `af 00`, `01` | 34,603,008 bytes, CPU 1.75%, valid |

## Selection

A group is a candidate when `memoryBytes >= memory floor` or its CPU is known and `cpuPercent >= 3.0`. Unknown, non-finite, and negative CPU do not qualify. The 3.0 test uses the raw percent, not the stored centi-units, so 2.999 does not qualify even if it would round to 3.00.

1. Sort candidates by memory descending, then known CPU descending (unknown last), then id. Ids compare as unsigned UTF-8 bytes.
2. Take the first K.
3. If CPU union is on, take the first `cpuUnion` candidates whose CPU is at least the floor, ordered by CPU descending, then memory descending, then id. Append those that are not already selected, stopping at Kmax. Groups already inside the memory selection do not pull in the next CPU rank.

Duplicate ids in the input keep the last observation. Empty ids are dropped.

The ladder's starting rule, still implemented and tested, is K = 30, Kmax = 40, union = 10, floor = 16 MiB. The operating point above is what M4 should call.

## Retention and the five-minute average

Time windows match host history. A sample more than five minutes in the future is dropped. A 1-minute sample older than its window (24 hours, or 12 hours on that ladder step) is dropped. A 5-minute sample older than its window (7 days, or 3 days on the last ladder step) is dropped. After that, counts are capped at 1,440 / 720 for 1-minute and 2,016 / 864 for 5-minute, keeping the newest.

While 1-minute samples are being kept, a 5-minute row is the average of five accepted 1-minute samples:

- A new minute closer than 45 seconds to the previous one is ignored, matching host history.
- A gap larger than 90 seconds clears the pending window so sleep is not averaged in. A gap of exactly 90 seconds stays in the window.
- An id is included only when it appears in at least two of those minutes. One appearance is not enough. A repeated id inside a single minute counts once, and the last value in that minute wins.
- Memory is the integer mean (truncating). CPU is the mean of the valid centi values, rounded half away from zero. If none of the included samples have a valid CPU, the average CPU is absent.
- The timestamp is the last minute in the window.
- The row is still written when no id qualified, with an entry count of 0.

The operating point does not keep 1-minute samples, so it does not run this average. Each stored row is the selection at the five-minute mark.

## When to scan

Group collection runs only when a group sample is due. It never runs on the 5, 8, or 10 second menu-bar tick. With the operating point, that is once every five minutes. If the treemap already holds a process snapshot, reuse it instead of walking processes again.

M4 must not walk processes every minute and throw the result away. That walk is what failed the CPU gate.

## Writes

Same shape as host history. Write a temporary file, then replace `groups.bin`. On macOS, take `groups.lock` with `flock` around that replace. On Windows the running instance keeps the ring in memory and flushes the file about every 10 minutes and on exit, by writing a temporary file and replacing the destination. A failure to write does not stop the UI. A reader that finds a missing, locked-unreadable, or corrupt file uses an empty series.

## Coverage

Commands that need the series still return success when the series is empty. `coverage` is an object:

| Field | Meaning |
| --- | --- |
| `status` | `none`, `partial`, or `full` |
| `resolution` | `1m` or `5m` |
| `sampleCount` | Samples of that resolution in the requested window |
| `from`, `to` | Oldest and newest stored sample of that resolution, ISO-8601 UTC, or null |
| `reason` | `missing`, `corrupt`, `short`, `gap`, or null when `full` |

Resolution:

- Five-minute mode (the operating point), or a requested window longer than 24 hours, uses `5m`.
- Otherwise, if the 1-minute ring has a sample in the window, use `1m`.
- Otherwise, if the 5-minute ring has a sample in the window, use `5m`.
- Otherwise use `1m`.

The window includes samples from `since` through `now + 5 minutes`. Samples further in the future are ignored. Status, for the chosen ring:

- Corrupt file: `none` / `corrupt`.
- Missing file, or a ring with no samples and no samples in the other ring: `none` / `missing`.
- Chosen ring empty while the other ring has samples: `partial` / `short`.
- No sample covers the start (the first in-window sample is later than `since` plus one bucket), or the newest in-window sample is older than `now` minus two buckets: `partial` / `short`.
- A gap inside the window is larger than two buckets: `partial` / `gap`. A bucket is 60 seconds or 300 seconds.
- Otherwise `full`.

A bucket of 60 seconds treats a hole of more than 120 seconds as a gap. Five-minute data uses 600 seconds. `from` and `to` describe the stored ring, not only the requested window, so a short buffer is visible. Absent values are null, not zero. `diff` must not turn a missing start into 0.

## Resident bytes

M4 should keep one packed `MGP1` buffer, the same bytes as the file, and decode the samples a command asks for. An array of per-entry Swift objects for every stored row is not the resident form. The packed buffer is what was measured.

## Measurements

Taken 2026-12-03 on the Mac used for this milestone, from `swift test -c release` with `MEMTREE_MEASURE=1`. The collector is the release build of `ProcessSnapshotter`, the same code the menu bar app ships. `swift test` without `-c release` is a debug build and is not the figure used here (debug wall p95 was about 113 ms).

The run saw 969 processes and 390 groups, on 10 logical CPUs. One warmup scan was discarded, then 40 scans were timed. Wall time uses the nearest-rank percentile: sort ascending, index `ceil(p * n) - 1`.

| | Result | Gate |
| --- | --- | --- |
| Scan wall p50 | 65.105 ms | |
| Scan wall p95 | 73.525 ms | pass, limit 200 ms |
| Scan wall max | 76.163 ms | |
| Scan thread CPU, mean | 63.744 ms | |
| Scan thread CPU, p95 | 68.520 ms | |
| Host snapshot, mean | 0.0059 ms | 0.0001% at the 8 second tick |
| Full `history.bin` (MTR1, 44 bytes × 3,456 samples + 12) | 152,076 bytes | |

CPU percent is thread CPU time divided by the collection interval, as a fraction of one core, which is how a menu-bar CPU reading is usually shown. The 8-second host snapshot is included.

A separate 600.005 second duty cycle in that same release process called the host snapshot every 8 seconds and a full group scan every 60 seconds. It spent 3.093 ms of CPU in host snapshots and 696.295 ms in scans. That is **0.1166%** for a 1-minute cadence. The menu bar app had an on-screen window during the run, so this scan shares the machine with that app's own process walk. Treat 0.1166% as an upper bound for an idle machine, not a lower bound. It is already over 0.1%, so a 1-minute scan does not pass.

The menu bar app's own footprint at the end of the run was 127,255,584 bytes. That is the window-open process. The harness did not close the window, signal the app, or write `groups.bin`. The idle "app under 20 MB" total is therefore **unverified** on this run. The series itself is not the 127 MB.

### Ladder

Each row re-measures the file. Scan latency does not change with K, because the process walk dominates. CPU changes only when the interval changes. "App" is unverified on every row.

| Rung | Interval | Entries | 1-min | 5-min | `groups.bin` | Packed resident | Plus `history.bin` | CPU | Resident / disk / p95 / CPU |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| K=30, Kmax=40, 16 MiB, CPU union 10 | 60 s | 40 | 1,440 | 2,016 | 1,833,680 | 1,835,008 | 1,985,756 | 0.1166% | pass / pass / pass / fail |
| K=20, Kmax=25, 32 MiB, CPU union 10 | 60 s | 25 | 1,440 | 2,016 | 1,159,760 | 1,163,264 | 1,311,836 | 0.1166% | pass / pass / pass / fail |
| CPU union off | 60 s | 20 | 1,440 | 2,016 | 935,120 | 950,272 | 1,087,196 | 0.1166% | pass / pass / pass / fail |
| 1-minute retention 12 h | 60 s | 20 | 720 | 2,016 | 740,720 | 753,664 | 892,796 | 0.1166% | pass / pass / pass / fail |
| **5-minute only (chosen)** | 300 s | 20 | 0 | 2,016 | 546,320 | 557,056 | 698,396 | 0.0213% | pass / pass / pass / pass |

The 0.0213% figure is the 40-scan mean (63.744 ms) once every 300 seconds, plus the host tick. Scaling the duty cycle's scan CPU from ten scans down to two, and keeping its host CPU, gives about 0.024%, still under 0.1%. K=15 and the 3-day retention step were not required. Nothing was dropped quietly: the 1-minute bucket is off because the measured scan missed 0.1%, and the doc says so.

Packed resident is the physical-footprint change after `vm_allocate` of the encoded bytes and writing every byte. It matches the file size rounded to pages.

## Windows, not run here

The portable codec test was compiled and run with clang on this Mac. The Windows app, `groups_scan_measure.exe`, and the idle script were **not** built or run. Do that on the Zenbook with the treemap, process list, inspector, and settings closed.

From `windows/`, portable codec (no Win32 headers):

```bat
clang++ -std=c++20 -Wall -Wextra -Werror -I src tests\groups_codec_test.cpp src\groups_codec.cpp -o build\groups_codec_test.exe
build\groups_codec_test.exe
```

`cl` is fine in place of `clang++` if that is what the prompt has. The test prints `groups_codec_test ok` and the full-file size.

Scan p95 and scan CPU, using the same collector the tray uses. This binary is not the tray:

```bat
cl /nologo /std=c++20 /EHsc /W4 /utf-8 /I src /Fe:build\groups_scan_measure.exe ^
  tests\groups_scan_measure.cpp src\process_collector.cpp src\format.cpp ^
  src\grouping.cpp src\cli_adapt.cpp src\cli_contract.cpp src\json_write.cpp ^
  psapi.lib version.lib advapi32.lib
build\groups_scan_measure.exe
```

It prints `wall_p95_ms`, `cpu_mean_ms`, and the projected CPU percent at a 1-minute and a 5-minute cadence. The gate is p95 ≤ 200 ms and, at the operating point, projected 5-minute CPU under 0.1% including the tray's idle.

Idle footprint and CPU of the running tray, read-only, over 10 minutes:

```bat
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\measure-idle.ps1 -Seconds 600
```

That prints private working set and CPU percent of one core. It does not write `groups.bin`. Add the scan CPU from `groups_scan_measure.exe` (the 5-minute projection) to that idle CPU. The sum should stay under 0.1%. Private working set plus about 557,056 bytes for the packed series should stay under 20 MB. If either fails, continue the ladder from K=15 at 5 minutes, then 3-day retention (864 five-minute samples) if memory is still over, and stop rather than dropping the series.

`groups_codec.cpp` and `groups_store.cpp` are in the `memtree` CMake target, so a tray build writes `groups.bin`. That build was not run on the Mac.

## Code

| Piece | Role |
| --- | --- |
| `windows/src/groups_codec.h`, `groups_codec.cpp` | Portable encode, decode, select, rollup, trim, coverage, trend. No Win32 headers |
| `windows/src/groups_store.h`, `groups_store.cpp` | Tray ring, 10-minute flush, file read |
| `windows/tests/groups_codec_test.cpp` | Host test, including the golden file |
| `windows/tests/fixtures/groups-mgp1.hex` | Golden bytes |
| `macos/Sources/MemtreeCore/GroupSeries.swift` | Same codec. The menu bar app and the CLI call it |
| `macos/Sources/MemtreeCore/GroupSeriesStore.swift` | Menu bar packed ring and file |
| `macos/Tests/MemtreeTests/GroupSeriesTests.swift` | Same cases, plus the full-file size |
| `macos/Tests/MemtreeTests/GroupSeriesMeasureTests.swift` | Skipped unless `MEMTREE_MEASURE=1` |

`make test` does not set `MEMTREE_MEASURE`, so the 10-minute run stays out of the default suite.
