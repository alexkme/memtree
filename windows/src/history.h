#pragma once

#include "format.h"

#include <cstdint>
#include <vector>

namespace memtree {

struct HistorySample {
    std::int64_t timestamp_ms = 0;
    std::uint64_t used_bytes = 0;
    int mem_percent = 0;
    double cpu_percent = 0;
    bool cpu_known = false;
};

std::int64_t current_time_ms();

// 1-minute samples for 24 hours (1440) and 5-minute averages for 7 days (2016).
// File: %LOCALAPPDATA%\memtree\history.bin
class HistoryStore {
public:
    static constexpr int kOneMinuteCapacity = 1440;
    static constexpr int kFiveMinuteCapacity = 2016;

    HistoryStore();
    ~HistoryStore();

    HistoryStore(const HistoryStore&) = delete;
    HistoryStore& operator=(const HistoryStore&) = delete;

    void record(const HostMetrics& metrics, std::int64_t now_ms);
    void save();

private:
    struct Ring;
    void load();
    void drop_stale(std::int64_t now_ms);

    Ring* one_ = nullptr;
    Ring* five_ = nullptr;
    std::vector<HistorySample> pending_;
    std::int64_t last_ms_ = 0;
    std::wstring path_;
    bool dirty_ = false;
};

}  // namespace memtree
