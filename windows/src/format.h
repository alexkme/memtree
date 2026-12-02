#pragma once

#include <cstdint>
#include <string>
#include <string_view>

namespace memtree {

struct HostMetrics {
    std::uint64_t used_bytes = 0;
    std::uint64_t total_bytes = 0;
    std::uint64_t commit_used = 0;
    std::uint64_t commit_total = 0;
    int mem_percent = 0;
    double cpu_percent = 0;
    bool cpu_known = false;
};

std::wstring to_lower_copy(std::wstring_view text);
bool iequals(std::wstring_view a, std::wstring_view b);
bool iends_with(std::wstring_view text, std::wstring_view suffix);
bool contains_i(std::wstring_view hay, std::wstring_view needle);
int icmp_i(std::wstring_view a, std::wstring_view b);
std::string to_utf8(std::wstring_view text);
std::wstring from_utf8(std::string_view text);

int memory_percent(std::uint64_t used, std::uint64_t total);
std::wstring format_bytes(std::uint64_t bytes);
std::wstring format_pair(std::uint64_t used, std::uint64_t total);
std::wstring format_percent_int(double value);
std::wstring format_percent_tenths(double value);
std::wstring format_elapsed(std::uint64_t start_filetime);
std::wstring format_filetime(std::uint64_t filetime);

std::wstring tooltip_text(const HostMetrics& metrics);
std::wstring status_text(const HostMetrics& metrics);
std::wstring status_json(const HostMetrics& metrics, std::int64_t now_unix_s);

}  // namespace memtree
