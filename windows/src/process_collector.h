#pragma once

#include "grouping.h"

#include <cstdint>
#include <unordered_map>

namespace memtree {

class ProcessCollector {
public:
    std::vector<ProcessRecord> sample();

private:
    std::wstring description_for(const std::wstring& path);

    std::unordered_map<std::uint32_t, std::uint64_t> previous_;
    std::int64_t previous_qpc_ = 0;
    std::unordered_map<std::wstring, std::wstring> descriptions_;
};

}  // namespace memtree
