#include "cli_adapt.h"

#include <optional>
#include <utility>

namespace memtree {
namespace {

const char* category_name(ProcessCategory category) {
    switch (category) {
    case ProcessCategory::Browser:
        return "browser";
    case ProcessCategory::Developer:
        return "developer";
    case ProcessCategory::Vm:
        return "vm";
    case ProcessCategory::System:
        return "system";
    case ProcessCategory::Other:
        return "other";
    case ProcessCategory::App:
        return "app";
    }
    return "app";
}

std::optional<std::int64_t> filetime_to_unix_ms(std::uint64_t filetime) {
    constexpr std::uint64_t kOffset = 116444736000000000ULL;
    if (filetime < kOffset) {
        return std::nullopt;
    }
    return static_cast<std::int64_t>((filetime - kOffset) / 10000ULL);
}

TopMember to_member(const ProcessRecord& record) {
    TopMember member;
    member.pid = record.pid;
    member.ppid = record.parent_pid;
    member.name = to_utf8(record.name.empty() ? record.exe : record.name);
    member.path = to_utf8(record.path);
    member.executable = to_utf8(record.exe);
    member.user = to_utf8(record.user);
    if (record.accessible) {
        member.memory_bytes = record.memory;
    }
    if (record.cpu_known) {
        member.cpu_percent = record.cpu;
    }
    member.started_unix_ms = filetime_to_unix_ms(record.start_time);
    return member;
}

}  // namespace

HostView host_view(const HostMetrics& metrics) {
    HostView view;
    view.used_bytes = metrics.used_bytes;
    view.total_bytes = metrics.total_bytes;
    view.commit_used_bytes = metrics.commit_used;
    view.commit_total_bytes = metrics.commit_total;
    view.percent = metrics.mem_percent;
    if (metrics.cpu_known) {
        view.cpu_percent = metrics.cpu_percent;
    }
    return view;
}

std::vector<TopGroup> top_groups(const std::vector<ProcessGroup>& groups) {
    std::vector<TopGroup> out;
    out.reserve(groups.size());
    for (const ProcessGroup& group : groups) {
        TopGroup item;
        item.id = to_utf8(group.id);
        item.name = to_utf8(group.name);
        item.category = category_name(group.category);
        item.memory_bytes = group.memory;
        if (group.cpu_known) {
            item.cpu_percent = group.cpu;
        }
        item.child_count = group.process_count;
        item.unreadable = group.unreadable;
        item.pids = group.pids;
        item.members.reserve(group.members.size());
        for (const ProcessRecord& record : group.members) {
            item.members.push_back(to_member(record));
        }
        out.push_back(std::move(item));
    }
    return out;
}

}  // namespace memtree
