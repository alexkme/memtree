#include "grouping.h"

#include "format.h"

#include <algorithm>
#include <cmath>
#include <unordered_map>

namespace memtree {
namespace {

std::wstring exe_stem(const std::wstring& exe) {
    std::wstring stem = exe;
    if (iends_with(stem, L".exe")) {
        stem.resize(stem.size() - 4);
    }
    if (stem.empty()) {
        stem = L"Unknown";
    }
    return stem;
}

bool by_memory_desc(const ProcessGroup& left, const ProcessGroup& right) {
    if (left.memory != right.memory) {
        return left.memory > right.memory;
    }
    return icmp_i(left.name, right.name) < 0;
}

bool by_cpu_desc(const ProcessGroup& left, const ProcessGroup& right) {
    const double left_cpu = left.cpu_known ? left.cpu : -1.0;
    const double right_cpu = right.cpu_known ? right.cpu : -1.0;
    if (left_cpu != right_cpu) {
        return left_cpu > right_cpu;
    }
    return icmp_i(left.name, right.name) < 0;
}

bool by_value_desc(const TreemapItem& left, const TreemapItem& right) {
    if (left.value != right.value) {
        return left.value > right.value;
    }
    return icmp_i(left.name, right.name) < 0;
}

bool exe_is(const std::wstring& exe, const wchar_t* stem) {
    return iequals(exe, stem) || iequals(exe, std::wstring(stem) + L".exe");
}

bool contains_token(const std::wstring& hay, const wchar_t* token) {
    return hay.find(token) != std::wstring::npos;
}

ProcessCategory categorize(const ProcessRecord& record) {
    const std::wstring exe = record.exe;
    const std::wstring hay = to_lower_copy(record.name + L" " + record.path);
    if (exe_is(exe, L"vmware") || exe_is(exe, L"vmware-vmx") || exe_is(exe, L"virtualbox") || exe_is(exe, L"vboxsvc")
        || exe_is(exe, L"vmwp") || exe_is(exe, L"wsl") || exe_is(exe, L"wslservice") || exe_is(exe, L"vmmem")
        || exe_is(exe, L"vmmemwsl") || exe_is(exe, L"docker") || exe_is(exe, L"com.docker.backend")
        || contains_token(hay, L"qemu") || contains_token(hay, L"docker")) {
        return ProcessCategory::Vm;
    }
    if (exe_is(exe, L"chrome") || exe_is(exe, L"msedge") || exe_is(exe, L"firefox") || exe_is(exe, L"brave")
        || exe_is(exe, L"opera") || exe_is(exe, L"vivaldi")) {
        return ProcessCategory::Browser;
    }
    if (exe_is(exe, L"cursor") || exe_is(exe, L"code") || exe_is(exe, L"devenv") || exe_is(exe, L"windowsterminal")
        || exe_is(exe, L"idea64") || exe_is(exe, L"rider64") || exe_is(exe, L"pycharm64") || exe_is(exe, L"clion64")
        || exe_is(exe, L"webstorm64") || exe_is(exe, L"goland64") || exe_is(exe, L"rustrover64")) {
        return ProcessCategory::Developer;
    }
    const std::wstring path = to_lower_copy(record.path);
    if (path.find(L"\\windows\\system32\\") != std::wstring::npos || path.find(L"\\windows\\syswow64\\") != std::wstring::npos
        || exe_is(exe, L"system") || exe_is(exe, L"registry") || exe_is(exe, L"smss") || exe_is(exe, L"csrss")
        || exe_is(exe, L"wininit") || exe_is(exe, L"services") || exe_is(exe, L"lsass") || exe_is(exe, L"svchost")
        || exe_is(exe, L"dwm") || exe_is(exe, L"fontdrvhost") || exe_is(exe, L"sihost") || exe_is(exe, L"ctfmon")
        || exe_is(exe, L"runtimebroker") || exe_is(exe, L"dllhost") || exe_is(exe, L"conhost") || exe_is(exe, L"taskhostw")
        || exe_is(exe, L"searchindexer") || exe_is(exe, L"securityhealthservice") || exe_is(exe, L"msmpeng")
        || iequals(record.name, L"memory compression") || iequals(record.name, L"secure system")) {
        return ProcessCategory::System;
    }
    return ProcessCategory::App;
}

std::wstring choose_name(ProcessGroup& group) {
    std::wstring description;
    std::uint64_t description_memory = 0;
    bool have_description = false;
    for (const ProcessRecord& member : group.members) {
        if (member.name.empty()) {
            continue;
        }
        if (iequals(member.name, group.name)) {
            continue;
        }
        if (!have_description || member.memory > description_memory) {
            description = member.name;
            description_memory = member.memory;
            have_description = true;
        }
    }
    if (have_description) {
        return description;
    }
    return group.name;
}

}  // namespace

std::vector<ProcessGroup> group_processes(std::vector<ProcessRecord> records) {
    std::unordered_map<std::wstring, size_t> index;
    std::vector<ProcessGroup> groups;
    for (ProcessRecord& record : records) {
        const std::wstring stem = exe_stem(record.exe.empty() ? record.name : record.exe);
        const std::wstring id = to_lower_copy(stem);
        auto found = index.find(id);
        if (found == index.end()) {
            ProcessGroup group;
            group.id = id;
            group.name = stem;
            index.emplace(id, groups.size());
            groups.push_back(std::move(group));
            found = index.find(id);
        }
        ProcessGroup& group = groups[found->second];
        group.memory += record.memory;
        if (record.cpu_known) {
            group.cpu += record.cpu;
            group.cpu_known = true;
        }
        if (!record.accessible) {
            group.unreadable += 1;
        }
        record.category = categorize(record);
        group.process_count += 1;
        group.pids.push_back(record.pid);
        group.members.push_back(std::move(record));
    }
    for (ProcessGroup& group : groups) {
        group.name = choose_name(group);
        group.category = ProcessCategory::App;
        std::uint64_t best_memory = 0;
        bool have_category = false;
        for (const ProcessRecord& member : group.members) {
            if (!have_category || member.memory >= best_memory) {
                group.category = member.category;
                best_memory = member.memory;
                have_category = true;
            }
        }
        std::sort(group.members.begin(), group.members.end(), [](const ProcessRecord& left, const ProcessRecord& right) {
            if (left.memory != right.memory) {
                return left.memory > right.memory;
            }
            return left.pid < right.pid;
        });
    }
    std::sort(groups.begin(), groups.end(), by_memory_desc);
    return groups;
}

std::vector<TreemapItem> items_from_groups(const std::vector<ProcessGroup>& groups, TreemapMode mode) {
    std::vector<ProcessGroup> ranked = groups;
    if (mode == TreemapMode::Cpu) {
        std::sort(ranked.begin(), ranked.end(), by_cpu_desc);
    } else {
        std::sort(ranked.begin(), ranked.end(), by_memory_desc);
    }
    std::vector<TreemapItem> items;
    items.reserve(ranked.size());
    for (const ProcessGroup& group : ranked) {
        const double value = mode == TreemapMode::Memory ? static_cast<double>(group.memory)
                                                         : (group.cpu_known ? group.cpu : 0.0);
        if (value <= 0) {
            continue;
        }
        TreemapItem item;
        item.id = group.id;
        item.name = group.name;
        item.value = value;
        item.process_count = group.process_count;
        item.memory = group.memory;
        item.cpu = group.cpu;
        item.cpu_known = group.cpu_known;
        item.category = group.category;
        item.pids = group.pids;
        items.push_back(std::move(item));
    }
    return items;
}

std::vector<TreemapItem> page_items(const std::vector<TreemapItem>& items, int offset, int page_size) {
    const int size = std::max(1, page_size);
    std::vector<TreemapItem> ranked;
    ranked.reserve(items.size());
    for (const TreemapItem& item : items) {
        if (!item.is_other && item.value > 0) {
            ranked.push_back(item);
        }
    }
    std::sort(ranked.begin(), ranked.end(), by_value_desc);
    if (offset < 0 || static_cast<size_t>(offset) >= ranked.size()) {
        return {};
    }
    const int end = std::min(offset + size, static_cast<int>(ranked.size()));
    std::vector<TreemapItem> visible(ranked.begin() + offset, ranked.begin() + end);
    if (end < static_cast<int>(ranked.size())) {
        TreemapItem other;
        other.id = L"other";
        other.name = L"Other";
        other.is_other = true;
        other.category = ProcessCategory::Other;
        for (int index = end; index < static_cast<int>(ranked.size()); ++index) {
            other.value += ranked[static_cast<size_t>(index)].value;
            other.process_count += ranked[static_cast<size_t>(index)].process_count;
            other.memory += ranked[static_cast<size_t>(index)].memory;
            if (ranked[static_cast<size_t>(index)].cpu_known) {
                other.cpu += ranked[static_cast<size_t>(index)].cpu;
                other.cpu_known = true;
            }
        }
        visible.push_back(std::move(other));
    }
    return visible;
}

int unreadable_count(const std::vector<ProcessGroup>& groups) {
    int unreadable = 0;
    for (const ProcessGroup& group : groups) {
        unreadable += group.unreadable;
    }
    return unreadable;
}

std::wstring top_text(const std::vector<ProcessGroup>& groups, TreemapMode mode) {
    const std::vector<TreemapItem> items = items_from_groups(groups, mode);
    const std::vector<TreemapItem> page = page_items(items, 0, kTreemapPageSize);
    if (page.empty()) {
        return L"No processes to show.";
    }
    double total = 0;
    for (const TreemapItem& item : items) {
        total += item.value;
    }
    std::wstring text = L"Rank  Name  Value  Share  Processes";
    int index = 0;
    for (const TreemapItem& item : page) {
        const double share = total > 0 ? item.value / total * 100.0 : 0;
        const std::wstring value = mode == TreemapMode::Cpu ? format_percent_tenths(item.value)
                                                            : format_bytes(static_cast<std::uint64_t>(item.value));
        const std::wstring rank = item.is_other ? L"Other" : std::to_wstring(index + 1);
        text += L"\n";
        text += rank;
        text += L"  ";
        text += item.name;
        text += L"  ";
        text += value;
        text += L"  ";
        text += std::to_wstring(static_cast<int>(std::lround(share)));
        text += L"%  ";
        text += std::to_wstring(item.process_count);
        if (!item.is_other) {
            ++index;
        }
    }
    const int unreadable = unreadable_count(groups);
    if (unreadable > 0) {
        text += L"\n";
        text += std::to_wstring(unreadable);
        text += L" unreadable processes were counted as 0.";
    }
    return text;
}

}  // namespace memtree
