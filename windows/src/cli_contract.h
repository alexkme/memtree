#pragma once

#include "groups_codec.h"
#include "history_codec.h"
#include "json_write.h"

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace memtree {

inline constexpr int kSchemaVersion = 1;
inline constexpr const char* kJsonPlatform = "windows";
inline constexpr const char* kProcessMemoryMetric = "private_working_set";
inline constexpr const char* kHostUsedMetric = "total_minus_available";
inline constexpr int kTopCount = 20;
inline constexpr int kHistoryCount = 60;
inline constexpr int kFindCount = 20;

inline constexpr const char* kErrorUsage = "usage";
inline constexpr const char* kErrorNotFound = "not_found";
inline constexpr const char* kErrorAmbiguous = "ambiguous";
inline constexpr const char* kErrorUnavailable = "unavailable";
inline constexpr const char* kErrorIo = "io";
inline constexpr const char* kErrorNetwork = "network";
inline constexpr const char* kErrorInternal = "internal";

const char* cli_help_text();

enum class CliCommand {
    None,
    Help,
    Version,
    Status,
    Top,
    History,
    Find,
    Pressure,
    Diff,
    Leak,
    Spike,
    UpdateCheck,
    Start,
    OpenTreemap,
    OpenSettings,
    InstallAutostart,
    UninstallAutostart,
    Mcp,
    Error,
};

struct ParsedCli {
    bool json = false;
    CliCommand command = CliCommand::None;
    bool cpu = false;
    bool mode_set = false;
    std::optional<int> count;
    bool include_members = false;
    bool history_bucket_set = false;
    bool five_minute = false;
    std::optional<std::int64_t> since_unix_s;
    std::string query;
    std::string message;
    std::string json_command = "unknown";
};

ParsedCli parse_cli(const std::vector<std::string>& args, std::int64_t now_unix_s);
/// True only for argv that opens the tray. `mcp` is not one of them.
bool command_launches_app(CliCommand command);
int resolved_count(const ParsedCli& parsed);
std::int64_t resolved_since(CliCommand command, const std::optional<std::int64_t>& since, std::int64_t now_unix_s);
const char* command_name(CliCommand command);

struct IpcQuery {
    CliCommand command = CliCommand::Status;
    bool json = false;
    bool cpu = false;
    std::optional<int> count;
    bool include_members = false;
    bool five_minute = false;
    std::optional<std::int64_t> since_unix_s;
    std::string query;
};

std::string format_ipc_query(const IpcQuery& query);
std::optional<IpcQuery> parse_ipc_query(std::string_view line);

std::string pack_ipc_result(int code, std::string_view body);

struct IpcResult {
    int code = 0;
    std::string body;
};

std::optional<IpcResult> unpack_ipc_result(std::string_view raw);

std::string iso_utc(std::int64_t unix_s);
std::optional<std::int64_t> parse_since(std::string_view token, std::int64_t now_unix_s);

std::string success_json(
    std::string command,
    json::Value data,
    std::string_view tool_version,
    std::int64_t now_unix_s);
std::string failure_json(
    std::string command,
    std::string_view code,
    std::string_view message,
    std::string_view tool_version,
    std::int64_t now_unix_s);

struct HostView {
    std::uint64_t used_bytes = 0;
    std::uint64_t total_bytes = 0;
    std::uint64_t commit_used_bytes = 0;
    std::uint64_t commit_total_bytes = 0;
    int percent = 0;
    std::optional<double> cpu_percent;
};

std::string status_json(
    const HostView& host,
    std::int64_t captured_unix_s,
    std::string_view tool_version,
    std::int64_t now_unix_s);

struct TopMember {
    std::uint32_t pid = 0;
    std::uint32_t ppid = 0;
    std::string name;
    std::string path;
    std::string executable;
    std::string user;
    std::optional<std::uint64_t> memory_bytes;
    std::optional<double> cpu_percent;
    std::optional<std::int64_t> started_unix_ms;
};

struct TopGroup {
    std::string id;
    std::string name;
    std::string category;
    std::uint64_t memory_bytes = 0;
    std::optional<double> cpu_percent;
    int child_count = 0;
    int unreadable = 0;
    std::vector<std::uint32_t> pids;
    std::vector<TopMember> members;
};

struct TopRow {
    int rank = 0;
    std::string id;
    std::string name;
    std::string category;
    std::uint64_t memory_bytes = 0;
    std::optional<double> cpu_percent;
    int child_count = 0;
    double share_percent = 0;
    bool is_other = false;
    bool include_members = false;
    std::vector<TopMember> members;
};

struct TopSelection {
    int count = 0;
    std::string sort;
    int total_groups = 0;
    int unreadable_count = 0;
    std::vector<TopRow> rows;
};

TopSelection select_top(const std::vector<TopGroup>& groups, bool cpu, int count, bool include_members);
std::string top_json(const TopSelection& selection, std::string_view tool_version, std::int64_t now_unix_s);
std::string top_text(const TopSelection& selection);

struct HistoryWindow {
    int stored_count = 0;
    int requested_count = 0;
    std::optional<std::int64_t> since_unix_s;
    std::vector<HistorySample> rows;
};

HistoryWindow select_history(
    const std::vector<HistorySample>& samples,
    std::optional<std::int64_t> since_unix_s,
    int count);

std::string history_json(
    const std::vector<HistorySample>& samples,
    bool five_minute,
    std::optional<std::int64_t> since_unix_s,
    int count,
    std::string_view tool_version,
    std::int64_t now_unix_s);

std::string history_text(
    const std::vector<HistorySample>& samples,
    bool five_minute,
    std::optional<std::int64_t> since_unix_s,
    int count,
    bool utc);

std::vector<HistorySample> pressure_window(
    const std::vector<HistorySample>& one_minute,
    const std::vector<HistorySample>& five_minute,
    std::int64_t since_unix_s);

struct UsedPeak {
    std::uint64_t used_bytes = 0;
    std::int64_t timestamp_ms = 0;
};

std::optional<UsedPeak> used_peak(const std::vector<HistorySample>& samples);

std::string pressure_json(
    const HostView& host,
    std::int64_t captured_unix_s,
    std::optional<std::int64_t> since_unix_s,
    const std::vector<HistorySample>& samples,
    std::string_view tool_version,
    std::int64_t now_unix_s);

std::string pressure_text(
    const HostView& host,
    std::optional<std::int64_t> since_unix_s,
    const std::vector<HistorySample>& samples);

struct FindResult {
    std::vector<json::Value> matches;
    std::string text;
    int code = 0;
    std::string message;
};

FindResult find_matches(const std::vector<TopGroup>& groups, const std::string& query, bool cpu, int count);

// Operating point: five-minute samples. A null series with missing=true is the
// default, so a caller that has not loaded groups.bin reports coverage "missing".
struct FindSeries {
    const GroupSeries* series = nullptr;
    bool missing = true;
    bool corrupt = false;
    std::optional<std::int64_t> since_unix_s;
};

std::string find_json(
    const FindResult& found,
    const std::string& query,
    bool cpu,
    int count,
    std::string_view tool_version,
    std::int64_t now_unix_s,
    const FindSeries& series = {});

std::string version_json(
    std::string_view version,
    std::string_view build,
    std::string_view tool_version,
    std::int64_t now_unix_s);

}  // namespace memtree
