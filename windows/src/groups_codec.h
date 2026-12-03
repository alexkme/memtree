#pragma once

// Portable MGP1 group-series codec. No Win32 headers.
// The tray keeps one packed buffer and flushes it; the CLI reads that file.
//
// Little-endian, packed, no alignment padding. Layout: docs/group-series.md.
//   header 16 bytes: MGP1, u16 version=1, u16 flags, u16 one_count,
//                    u16 five_count, u32 string_table_bytes
//   string table: repeated (u16 id_len, id utf-8, u16 name_len, name utf-8)
//   samples: i64 timestamp_ms, u16 entry_count, then entries of
//            u16 id_index, u64 memory_bytes, u16 cpu_centi, u8 flags
// Entry flag bit 0 means the CPU value is valid. Other flag bits are ignored.

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace memtree {

inline constexpr int kGroupSeriesVersion = 1;
inline constexpr int kGroupSeriesHeaderBytes = 16;
inline constexpr int kGroupEntryBytes = 13;
inline constexpr int kGroupSampleHeaderBytes = 10;
inline constexpr std::uint8_t kGroupEntryCpuValid = 0x01;
inline constexpr int kGroupSeriesMaxEntries = 1024;
inline constexpr std::size_t kGroupSeriesMaxBytes = 16u * 1024u * 1024u;
inline constexpr int kGroupSeriesDefaultK = 30;
inline constexpr int kGroupSeriesDefaultKMax = 40;
inline constexpr int kGroupSeriesCpuUnion = 10;
inline constexpr std::uint64_t kGroupSeriesMemoryFloor = 16ull << 20;
inline constexpr std::uint64_t kGroupSeriesMemoryFloorFallback = 32ull << 20;
// Operating point after the M3 measurement. See docs/group-series.md.
inline constexpr int kGroupSeriesOperatingK = 20;
inline constexpr int kGroupSeriesOperatingKMax = 25;
inline constexpr int kGroupSeriesOperatingCpuUnion = 0;
inline constexpr std::uint64_t kGroupSeriesOperatingMemoryFloor = kGroupSeriesMemoryFloorFallback;
inline constexpr double kGroupSeriesCpuFloor = 3.0;
inline constexpr int kGroupSeriesOneCapacity = 1440;
inline constexpr int kGroupSeriesOneCapacityHalf = 720;
inline constexpr int kGroupSeriesFiveCapacity = 2016;
inline constexpr int kGroupSeriesFiveCapacityThreeDay = 864;
inline constexpr std::int64_t kGroupSeriesMinuteMs = 60 * 1000;
inline constexpr std::int64_t kGroupSeriesFiveMs = 5 * kGroupSeriesMinuteMs;
inline constexpr std::int64_t kGroupSeriesDayMs = 24 * 60 * kGroupSeriesMinuteMs;
inline constexpr std::int64_t kGroupSeriesWeekMs = 7 * kGroupSeriesDayMs;
inline constexpr std::int64_t kGroupSeriesHalfDayMs = 12 * 60 * kGroupSeriesMinuteMs;
inline constexpr std::int64_t kGroupSeriesThreeDayMs = 3 * kGroupSeriesDayMs;
inline constexpr std::int64_t kGroupSeriesFutureSlackMs = 5 * kGroupSeriesMinuteMs;
inline constexpr std::int64_t kGroupSeriesMinIntervalMs = 45 * 1000;
inline constexpr std::int64_t kGroupSeriesGapMs = 90 * 1000;
inline constexpr int kGroupSeriesMinAverageHits = 2;
// macOS MTR1 host history, full rings. Larger than Windows MTW2 (32-byte records).
inline constexpr std::size_t kHostHistoryFullBytes = 12u + (1440u + 2016u) * 44u;

struct GroupObservation {
    std::string id;
    std::string name;
    std::uint64_t memory_bytes = 0;
    double cpu_percent = 0;
    bool cpu_known = false;
};

struct GroupSelectConfig {
    int k = kGroupSeriesDefaultK;
    int k_max = kGroupSeriesDefaultKMax;
    int cpu_union = kGroupSeriesCpuUnion;
    std::uint64_t memory_floor = kGroupSeriesMemoryFloor;
    double cpu_floor = kGroupSeriesCpuFloor;
};

struct GroupEntry {
    std::uint16_t id_index = 0;
    std::uint64_t memory_bytes = 0;
    std::uint16_t cpu_centi = 0;
    bool cpu_valid = false;
};

struct GroupSample {
    std::int64_t timestamp_ms = 0;
    std::vector<GroupEntry> entries;
};

struct GroupSeries {
    std::vector<std::string> ids;
    std::vector<std::string> names;
    std::vector<GroupSample> one;
    std::vector<GroupSample> five;
};

struct GroupRetention {
    int one_capacity = kGroupSeriesOneCapacity;
    int five_capacity = kGroupSeriesFiveCapacity;
    std::int64_t one_window_ms = kGroupSeriesDayMs;
    std::int64_t five_window_ms = kGroupSeriesWeekMs;
};

inline GroupSelectConfig group_select_operating() {
    GroupSelectConfig config;
    config.k = kGroupSeriesOperatingK;
    config.k_max = kGroupSeriesOperatingKMax;
    config.cpu_union = kGroupSeriesOperatingCpuUnion;
    config.memory_floor = kGroupSeriesOperatingMemoryFloor;
    config.cpu_floor = kGroupSeriesCpuFloor;
    return config;
}

inline GroupRetention group_retention_operating() {
    GroupRetention retention;
    retention.one_capacity = 0;
    retention.five_capacity = kGroupSeriesFiveCapacity;
    retention.one_window_ms = 0;
    retention.five_window_ms = kGroupSeriesWeekMs;
    return retention;
}

struct GroupCoverage {
    const char* status = "none";
    const char* resolution = "1m";
    int sample_count = 0;
    std::optional<std::int64_t> from_ms;
    std::optional<std::int64_t> to_ms;
    const char* reason = "missing";
};

struct GroupCoverageQuery {
    bool missing = false;
    bool corrupt = false;
    bool one_minute_enabled = true;
    std::int64_t since_ms = 0;
    std::int64_t now_ms = 0;
};

// Top K by memory among groups at or above the memory floor or the CPU floor.
// Then union the top cpu_union groups whose CPU is at or above the floor,
// stopping at k_max. Comparison of ids is unsigned UTF-8 byte order.
std::vector<GroupObservation> select_groups(
    const std::vector<GroupObservation>& groups,
    const GroupSelectConfig& config);

// nullopt if a string is not valid UTF-8, an id is empty, an index is out of
// range, or a sample repeats an id. Unknown header flag bits are not preserved.
std::optional<std::vector<unsigned char>> encode_groups(const GroupSeries& series);
// nullopt on unknown magic, unknown version, truncation, or a corrupt table.
// A 16-byte header with zero counts is a valid empty series.
std::optional<GroupSeries> decode_groups(const unsigned char* data, std::size_t size);

// Validity and the last 5-minute timestamp. Does not build per-entry objects.
struct GroupFileInfo {
    bool valid = false;
    std::optional<std::int64_t> last_five_ms;
};

GroupFileInfo inspect_groups(const unsigned char* data, std::size_t size);

// Average ids that appear in at least two of the samples. Timestamp is the last
// sample. Memory is an integer mean. CPU is the mean of valid centi values.
GroupSample rollup_five(const std::vector<GroupSample>& minutes);

// Same gap rules as host history: ignore a sample closer than 45s, and do not
// mix samples across a gap larger than 90s. Emits when five minutes have accumulated.
struct GroupSeriesFold {
    std::vector<GroupSample> pending;
    std::optional<std::int64_t> last_ms;

    std::optional<GroupSample> push(const GroupSample& minute);
    void reset();
};

void trim_groups(GroupSeries& series, std::int64_t now_ms, const GroupRetention& retention);

GroupCoverage coverage_for(const GroupSeries* series, const GroupCoverageQuery& query);

struct GroupTrendPoint {
    std::int64_t timestamp_ms = 0;
    std::uint64_t memory_bytes = 0;
    std::uint16_t cpu_centi = 0;
    bool cpu_valid = false;
};

struct GroupTrend {
    bool available = false;
    std::vector<GroupTrendPoint> points;
};

// Resident form: the same packed bytes as groups.bin. `last_five_ms` answers
// "is a sample due?" without decoding on the UI tick.
struct GroupBuffer {
    std::vector<unsigned char> packed;
    std::optional<std::int64_t> last_five_ms;
    bool missing = true;
    bool corrupt = false;
    bool dirty = false;
};

bool group_buffer_due(const GroupBuffer& buffer, std::int64_t now_ms);

// Operating point: one 5-minute sample of the current selection, not an average.
// A call closer than 5 minutes is ignored. A missing or corrupt buffer starts empty.
bool group_buffer_record(
    GroupBuffer& buffer,
    const std::vector<GroupObservation>& groups,
    std::int64_t now_ms);

// Points for `id` on the same ring coverage_for would choose.
// `none` or reason `short` yields an unavailable trend. An unknown id does too.
GroupTrend trend_for(const GroupSeries* series, std::string_view id, const GroupCoverageQuery& query);

}  // namespace memtree
