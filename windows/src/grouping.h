#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace memtree {

constexpr int kTreemapPageSize = 20;

enum class ProcessCategory {
    App,
    Browser,
    Developer,
    Vm,
    System,
    Other,
};

struct ProcessRecord {
    std::uint32_t pid = 0;
    std::uint32_t parent_pid = 0;
    std::wstring exe;
    std::wstring name;
    std::wstring path;
    std::wstring user;
    std::uint64_t memory = 0;
    std::uint64_t working_set = 0;
    std::uint64_t private_bytes = 0;
    double cpu = 0;
    bool cpu_known = false;
    bool accessible = false;
    std::uint64_t start_time = 0;
    int threads = 0;
    int handles = 0;
    ProcessCategory category = ProcessCategory::App;
};

struct ProcessGroup {
    std::wstring id;
    std::wstring name;
    std::uint64_t memory = 0;
    double cpu = 0;
    bool cpu_known = false;
    int process_count = 0;
    int unreadable = 0;
    ProcessCategory category = ProcessCategory::App;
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
    ProcessCategory category = ProcessCategory::App;
    std::uint64_t memory = 0;
    double cpu = 0;
    bool cpu_known = false;
    std::vector<std::uint32_t> pids;
};

int unreadable_count(const std::vector<ProcessGroup>& groups);

std::vector<ProcessGroup> group_processes(std::vector<ProcessRecord> records);
std::vector<TreemapItem> items_from_groups(const std::vector<ProcessGroup>& groups, TreemapMode mode);
std::vector<TreemapItem> page_items(
    const std::vector<TreemapItem>& items,
    int offset,
    int page_size = kTreemapPageSize,
    const std::vector<std::wstring>& watched = {});
std::wstring top_text(const std::vector<ProcessGroup>& groups, TreemapMode mode, int count = kTreemapPageSize);

}  // namespace memtree
