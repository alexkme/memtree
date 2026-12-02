#pragma once

#include <cstdint>
#include <optional>
#include <vector>

namespace memtree {

inline constexpr std::int64_t kHistoryMinuteMs = 60 * 1000;
inline constexpr std::int64_t kHistoryDayMs = 24 * 60 * kHistoryMinuteMs;
inline constexpr std::int64_t kHistoryWeekMs = 7 * kHistoryDayMs;
inline constexpr std::int64_t kHistoryFutureSlackMs = 5 * kHistoryMinuteMs;

// One host sample. MTW1 files leave total_known false. MTW2 stores total_bytes.
struct HistorySample {
    std::int64_t timestamp_ms = 0;
    std::uint64_t used_bytes = 0;
    std::uint64_t total_bytes = 0;
    bool total_known = false;
    int mem_percent = 0;
    double cpu_percent = 0;
    bool cpu_known = false;
};

struct HistoryRings {
    std::vector<HistorySample> one;
    std::vector<HistorySample> five;
};

std::vector<unsigned char> encode_mtw2(const HistoryRings& rings);
std::optional<HistoryRings> decode_history(const unsigned char* data, std::size_t size);

bool history_sample_fresh(std::int64_t timestamp_ms, std::int64_t now_ms, std::int64_t window_ms);
void trim_history(HistoryRings& rings, std::int64_t now_ms);

}  // namespace memtree
