#pragma once

// diff, leak, and spike over a group series plus host history.
// The ring matches coverage_for: 1-minute samples when the window is at most
// 24 hours and that ring has a sample, otherwise 5-minute. A missing endpoint
// stays null. This file does not invent a cause for a gap.
// Keep the rules in step with macos/Sources/MemtreeCore/SeriesAnalysis.swift.

#include "groups_codec.h"

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace memtree {

inline constexpr const char* kShortHistoryNote = "Not enough history in this window.";
inline constexpr const char* kHostRiseNote = "No recorded group accounts for the host rise.";
inline constexpr int kDiffCount = 20;
inline constexpr int kLeakCount = 10;
inline constexpr int kSpikeCount = 10;

struct SeriesHostSample {
    std::int64_t timestamp_ms = 0;
    std::uint64_t used_bytes = 0;
    std::optional<std::uint64_t> total_bytes;
    std::optional<double> cpu_percent;
};

struct SeriesHostRings {
    std::vector<SeriesHostSample> one;
    std::vector<SeriesHostSample> five;
};

struct SeriesQuery {
    bool missing = false;
    bool corrupt = false;
    bool one_minute_enabled = true;
    std::int64_t since_ms = 0;
    std::int64_t now_ms = 0;
    int count = 20;
    bool cpu = false;
};

struct DiffGroup {
    std::string id;
    std::string name;
    std::optional<std::uint64_t> memory_before;
    std::optional<std::uint64_t> memory_after;
    std::optional<std::int64_t> memory_delta;
    std::optional<double> cpu_before;
    std::optional<double> cpu_after;
    std::optional<double> cpu_delta;
    bool appeared = false;
    bool disappeared = false;
};

struct DiffReport {
    std::int64_t since_ms = 0;
    std::optional<std::int64_t> from_ms;
    std::optional<std::int64_t> to_ms;
    bool cpu = false;
    int count = 0;
    GroupCoverage coverage;
    std::optional<std::string> note;
    std::vector<DiffGroup> groups;
};

struct LeakSuspect {
    std::string id;
    std::string name;
    std::uint64_t memory_start = 0;
    std::uint64_t memory_end = 0;
    std::int64_t memory_delta = 0;
    std::int64_t slope_bytes_per_hour = 0;
    double monotonic_share = 0;
    std::optional<double> spearman_rho;
    std::string confidence;
    int sample_count = 0;
};

struct LeakReport {
    std::int64_t since_ms = 0;
    int count = 0;
    GroupCoverage coverage;
    std::optional<std::string> note;
    std::vector<LeakSuspect> suspects;
};

enum class SpikeMetric { Memory, Cpu };

struct SpikeCause {
    std::string id;
    std::string name;
    std::optional<std::uint64_t> memory_before;
    std::optional<std::uint64_t> memory_after;
    std::optional<std::int64_t> memory_delta;
    std::optional<double> cpu_before;
    std::optional<double> cpu_after;
    std::optional<double> cpu_delta;
};

struct SpikeEvent {
    std::int64_t timestamp_ms = 0;
    SpikeMetric metric = SpikeMetric::Memory;
    std::optional<std::uint64_t> before_bytes;
    std::optional<std::uint64_t> after_bytes;
    std::optional<std::int64_t> delta_bytes;
    std::optional<double> before_cpu;
    std::optional<double> after_cpu;
    std::optional<double> delta_cpu;
    std::vector<SpikeCause> groups;
    std::optional<std::int64_t> unexplained_bytes;
    std::optional<double> unexplained_cpu;
};

struct SpikeReport {
    std::int64_t since_ms = 0;
    int count = 0;
    GroupCoverage coverage;
    std::optional<std::string> note;
    std::vector<SpikeEvent> events;
};

enum class SeriesCommand { Diff, Leak, Spike };

DiffReport diff_report(const GroupSeries* series, const SeriesQuery& query);
LeakReport leak_report(const GroupSeries* series, const SeriesHostRings& host, const SeriesQuery& query);
SpikeReport spike_report(const GroupSeries* series, const SeriesHostRings& host, const SeriesQuery& query);

std::string diff_json(const DiffReport& report, std::string_view tool_version, std::int64_t now_unix_s);
std::string leak_json(const LeakReport& report, std::string_view tool_version, std::int64_t now_unix_s);
std::string spike_json(const SpikeReport& report, std::string_view tool_version, std::int64_t now_unix_s);
std::string diff_text(const DiffReport& report);
std::string leak_text(const LeakReport& report);
std::string spike_text(const SpikeReport& report);

// JSON or the text table. Exit is always success; an empty list is not an error.
std::string series_render(
    SeriesCommand command,
    const GroupSeries* series,
    const SeriesQuery& query,
    const SeriesHostRings& host,
    bool as_json,
    std::string_view tool_version,
    std::int64_t now_unix_s);

}  // namespace memtree
