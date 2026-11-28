#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace memtree {

constexpr int kTreemapPageSize = 20;

struct ProcessRecord {
    std::uint32_t pid = 0;
    std::wstring exe;
    std::wstring name;
    std::wstring path;
    std::uint64_t memory = 0;
    double cpu = 0;
    bool cpu_known = false;
    bool accessible = false;
};

struct ProcessGroup {
    std::wstring id;
    std::wstring name;
    std::uint64_t memory = 0;
    double cpu = 0;
    bool cpu_known = false;
    int process_count = 0;
    int unreadable = 0;
    std::vector<std::uint32_t> pids;
    std::vector<ProcessRecord> members;
};

enum class TreemapMode {
    Memory,
    Cpu,
};

struct TreemapItem {
    std::wstring id;
    std::wstring name;
    double value = 0;
    int process_count = 0;
    bool is_other = false;
    std::uint64_t memory = 0;
    double cpu = 0;
    bool cpu_known = false;
    std::vector<std::uint32_t> pids;
};

std::vector<ProcessGroup> group_processes(std::vector<ProcessRecord> records);
std::vector<TreemapItem> items_from_groups(const std::vector<ProcessGroup>& groups, TreemapMode mode);
std::vector<TreemapItem> page_items(const std::vector<TreemapItem>& items, int offset, int page_size = kTreemapPageSize);
std::wstring top_text(const std::vector<ProcessGroup>& groups, TreemapMode mode);

}  // namespace memtree
