#pragma once

#include "format.h"
#include "history_codec.h"

#include <cstdint>
#include <mutex>
#include <string>
#include <vector>

namespace memtree {

std::int64_t current_time_ms();

enum class HistoryBucket {
    OneMinute,
    FiveMinute,
};

// Missing file yields empty rings. A corrupt file sets error and returns false.
bool read_history_disk(HistoryRings& rings, std::wstring& error);

// 1-minute samples for 24 hours (1440) and 5-minute averages for 7 days (2016).
// File: %LOCALAPPDATA%\memtree\history.bin. New saves are MTW2; MTW1 still loads.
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
    std::vector<HistorySample> samples(HistoryBucket bucket) const;

private:
    struct Ring;
    void load_unlocked();
    void drop_stale_unlocked(std::int64_t now_ms);

    mutable std::mutex mu_;
    Ring* one_ = nullptr;
    Ring* five_ = nullptr;
    std::vector<HistorySample> pending_;
    std::int64_t last_ms_ = 0;
    std::wstring path_;
    bool dirty_ = false;
};

}  // namespace memtree
