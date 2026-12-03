#pragma once

// Win32 groups.bin. The portable codec lives in groups_codec.h.
// The running tray keeps the packed ring and flushes about every 10 minutes
// and on exit. A missing, unreadable, or corrupt file is an empty series.

#include "groups_codec.h"
#include "grouping.h"

#include <mutex>
#include <string>
#include <vector>

namespace memtree {

class GroupSeriesStore {
public:
    GroupSeriesStore();
    ~GroupSeriesStore();

    GroupSeriesStore(const GroupSeriesStore&) = delete;
    GroupSeriesStore& operator=(const GroupSeriesStore&) = delete;

    bool due(std::int64_t now_ms) const;
    void record(const std::vector<GroupObservation>& groups, std::int64_t now_ms);
    void save();
    GroupBuffer state() const;

private:
    void write_unlocked();

    mutable std::mutex mu_;
    GroupBuffer buffer_;
    std::wstring path_;
};

// Does not fail the caller. Not found is missing; anything unreadable or
// undecodable is corrupt. Both leave an empty series.
GroupBuffer read_groups_file();

std::vector<GroupObservation> observations_from_groups(const std::vector<ProcessGroup>& groups);

}  // namespace memtree
