#include "cli_contract.h"
#include "version.h"

#include <algorithm>
#include <cctype>
#include <climits>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <ctime>
#include <utility>

namespace memtree {
namespace {

constexpr const char* kHelp = R"(memtree @V@ - a small Windows memory and CPU monitor

Usage:
  memtree                     Run the tray app
  memtree status              Memory, CPU, and commit charge
  memtree top [--mem|--cpu] [--count N] [--include-members]
                              Top process groups. Default --count is 20, plus an Other row.
                              --count 0 lists every group and omits Other.
                              --include-members adds processes to JSON groups.
  memtree find <name|pid> [--count N] [--mem|--cpu] [--since <when>]
                              Current matches for a name or PID. JSON adds a group trend.
                              --since defaults to 1h. Samples are kept every 5 minutes.
  memtree pressure [--since <when>]
                              Unused memory and commit headroom. Windows has no pressure level.
  memtree diff [--mem|--cpu] [--count N] [--since <when>]
                              Change from the first group sample in the window to the last.
                              Default --since is 1h and --count is 20. A missing start is
                              appeared, not a rise from zero.
  memtree leak [--count N] [--since <when>]
                              Groups whose memory rose steadily. Default --since is 24h
                              and --count is 10. A candidate is not a diagnosis.
  memtree spike [--count N] [--since <when>]
                              Host memory or CPU jumps, and the groups that rose with them.
                              Default --since is 24h and --count is 10.
  memtree history --1m|--5m [--count N] [--since <when>]
                              Ring buffer summary. Default --count is 60. --count 0 is the whole window.
                              --since is applied first. It takes an ISO 8601 time or a duration (30m, 1h, 7d).
  memtree open treemap [mem|cpu]
                              Open the treemap in the running instance, or start the app.
  memtree open settings       Open Settings in the running instance, or start the app.
  memtree update-check        Compare this build with the latest GitHub release.
  memtree mcp                 MCP stdio server. Does not open the tray app.
                              Windows tools omit group and tree.
  memtree start               Run the logon task when it is installed and memtree is not running.
  memtree install-autostart   Register an elevated logon task named memtree.
  memtree uninstall-autostart Remove that task.
  memtree --json <command>    Print one JSON object (schema_version 1). --json may follow the command.
  memtree --version           Print memtree @V@
  memtree --help

Exit codes:
  0  success. update-check is current, or no release is published yet.
     start is already running also exits 0.
  1  the command ran but missed or failed (nothing matched, could not read or open).
     update-check exits 1 when a newer release exists. That is not a failure: read data.status.
  2  usage or parse error
  3  update-check could not reach the server or parse the response

Examples:
  memtree --json status
  memtree --json top --count 20
  memtree history --1m --since 1h
  memtree --json find chrome
  memtree pressure --since 24h
)";

int cmp_ci(std::string_view left, std::string_view right) {
    const size_t count = std::min(left.size(), right.size());
    for (size_t index = 0; index < count; ++index) {
        const unsigned char a = static_cast<unsigned char>(std::tolower(static_cast<unsigned char>(left[index])));
        const unsigned char b = static_cast<unsigned char>(std::tolower(static_cast<unsigned char>(right[index])));
        if (a != b) {
            return a < b ? -1 : 1;
        }
    }
    if (left.size() == right.size()) {
        return 0;
    }
    return left.size() < right.size() ? -1 : 1;
}

bool contains_ci(std::string_view hay, std::string_view needle) {
    if (needle.empty()) {
        return true;
    }
    if (needle.size() > hay.size()) {
        return false;
    }
    for (size_t index = 0; index + needle.size() <= hay.size(); ++index) {
        if (cmp_ci(hay.substr(index, needle.size()), needle) == 0) {
            return true;
        }
    }
    return false;
}

std::string basename_of(std::string_view path) {
    const auto slash = path.find_last_of("\\/");
    if (slash == std::string_view::npos) {
        return std::string(path);
    }
    return std::string(path.substr(slash + 1));
}

bool all_digits(std::string_view text) {
    if (text.empty()) {
        return false;
    }
    for (char character : text) {
        if (character < '0' || character > '9') {
            return false;
        }
    }
    return true;
}

std::optional<unsigned long long> parse_ull(std::string_view text, unsigned long long limit) {
    if (!all_digits(text) || text.size() > 20) {
        return std::nullopt;
    }
    unsigned long long value = 0;
    for (char character : text) {
        const unsigned digit = static_cast<unsigned>(character - '0');
        if (value > (limit - digit) / 10ULL) {
            return std::nullopt;
        }
        value = value * 10ULL + digit;
    }
    return value;
}

std::string trim_copy(std::string_view text) {
    size_t begin = 0;
    while (begin < text.size() && std::isspace(static_cast<unsigned char>(text[begin]))) {
        ++begin;
    }
    size_t end = text.size();
    while (end > begin && std::isspace(static_cast<unsigned char>(text[end - 1]))) {
        --end;
    }
    return std::string(text.substr(begin, end - begin));
}

std::string percent_encode(std::string_view text) {
    static constexpr char hex[] = "0123456789ABCDEF";
    std::string out;
    for (unsigned char character : text) {
        const bool plain = (character >= 'A' && character <= 'Z') || (character >= 'a' && character <= 'z')
            || (character >= '0' && character <= '9') || character == '-' || character == '.' || character == '_'
            || character == '~';
        if (plain) {
            out.push_back(static_cast<char>(character));
        } else {
            out.push_back('%');
            out.push_back(hex[character >> 4]);
            out.push_back(hex[character & 0x0f]);
        }
    }
    return out;
}

int hex_value(char character) {
    if (character >= '0' && character <= '9') {
        return character - '0';
    }
    if (character >= 'A' && character <= 'F') {
        return character - 'A' + 10;
    }
    if (character >= 'a' && character <= 'f') {
        return character - 'a' + 10;
    }
    return -1;
}

std::optional<std::string> percent_decode(std::string_view text) {
    std::string out;
    for (size_t index = 0; index < text.size(); ++index) {
        if (text[index] != '%') {
            out.push_back(text[index]);
            continue;
        }
        if (index + 2 >= text.size()) {
            return std::nullopt;
        }
        const int high = hex_value(text[index + 1]);
        const int low = hex_value(text[index + 2]);
        if (high < 0 || low < 0) {
            return std::nullopt;
        }
        out.push_back(static_cast<char>((high << 4) | low));
        index += 2;
    }
    return out;
}

std::string json_command_from(const std::vector<std::string>& args) {
    static constexpr const char* kKnown[] = {
        "status", "top", "history", "find", "pressure", "diff", "leak", "spike", "version", "update-check",
        "start", "open", "help", "install-autostart", "uninstall-autostart", "mcp",
    };
    for (const std::string& token : args) {
        if (token == "--json" || token == "--help" || token == "-h" || token == "/?" || token == "--version"
            || token == "-V" || token == "--mem" || token == "--cpu" || token == "--count" || token == "--since"
            || token == "--include-members" || token == "--1m" || token == "--5m") {
            continue;
        }
        if (!token.empty() && (token[0] == '-' || token[0] == '/')) {
            continue;
        }
        for (const char* known : kKnown) {
            if (token == known) {
                return known;
            }
        }
        return "unknown";
    }
    return "unknown";
}

bool is_rejected(const std::string& token) {
    if (token == "--limit" || token == "--all" || token == "--top") {
        return true;
    }
    const auto eq = token.find('=');
    if (eq == std::string::npos) {
        return false;
    }
    const std::string name = token.substr(0, eq);
    return name == "--limit" || name == "--all" || name == "--top";
}

std::string rejected_message(const std::string& token) {
    const auto eq = token.find('=');
    const std::string name = eq == std::string::npos ? token : token.substr(0, eq);
    if (name == "--all") {
        return token + " is not a memtree option. Use --count 0 to show everything.";
    }
    if (name == "--limit") {
        return token + " is not a memtree option. Use --count N. 0 means all.";
    }
    return token + " is not a memtree option. Use top --count N.";
}

ParsedCli fail(std::string message, std::string json_command, bool json) {
    ParsedCli parsed;
    parsed.json = json;
    parsed.command = CliCommand::Error;
    parsed.message = std::move(message);
    parsed.json_command = std::move(json_command);
    return parsed;
}

bool allows_count(CliCommand command) {
    return command == CliCommand::Top || command == CliCommand::History || command == CliCommand::Find
        || command == CliCommand::Diff || command == CliCommand::Leak || command == CliCommand::Spike;
}

bool allows_since(CliCommand command) {
    return command == CliCommand::History || command == CliCommand::Find || command == CliCommand::Pressure
        || command == CliCommand::Diff || command == CliCommand::Leak || command == CliCommand::Spike;
}

int rounded_percent(std::uint64_t used, std::uint64_t total) {
    if (total == 0 || used >= total) {
        return total == 0 ? 0 : 100;
    }
    return static_cast<int>((used * 100ULL + total / 2ULL) / total);
}

std::uint64_t headroom(std::uint64_t total, std::uint64_t used) {
    return total >= used ? total - used : 0;
}

int host_percent(const HostView& host) {
    if (host.total_bytes > 0) {
        return rounded_percent(host.used_bytes, host.total_bytes);
    }
    return std::clamp(host.percent, 0, 100);
}

json::Value cpu_value(const std::optional<double>& cpu) {
    if (!cpu) {
        return json::Value::nul();
    }
    return json::Value::decimal(*cpu);
}

json::Value bytes_value(const std::optional<std::uint64_t>& bytes) {
    if (!bytes) {
        return json::Value::nul();
    }
    return json::Value::uinteger(*bytes);
}

json::Value time_value(const std::optional<std::int64_t>& unix_ms) {
    if (!unix_ms) {
        return json::Value::nul();
    }
    const std::int64_t seconds = *unix_ms >= 0 ? *unix_ms / 1000 : 0;
    return json::Value::string(iso_utc(seconds));
}

std::string format_bytes(std::uint64_t bytes) {
    auto trim = [](double value, const char* unit) {
        const double rounded = std::round(value * 10.0) / 10.0;
        char buffer[64];
        if (std::abs(rounded - std::round(rounded)) < 0.001) {
            std::snprintf(buffer, sizeof(buffer), "%d%s", static_cast<int>(std::lround(rounded)), unit);
        } else {
            std::snprintf(buffer, sizeof(buffer), "%.1f%s", rounded, unit);
        }
        return std::string(buffer);
    };
    if (bytes >= 1073741824ULL) {
        return trim(static_cast<double>(bytes) / 1073741824.0, "GB");
    }
    if (bytes >= 1048576ULL) {
        return trim(static_cast<double>(bytes) / 1048576.0, "MB");
    }
    if (bytes >= 1024ULL) {
        return trim(static_cast<double>(bytes) / 1024.0, "KB");
    }
    return std::to_string(bytes) + "B";
}

std::string format_tenths_percent(double value) {
    char buffer[32];
    std::snprintf(buffer, sizeof(buffer), "%.1f%%", value);
    return buffer;
}

const char* em_dash() {
    return "\xE2\x80\x94";
}

std::time_t utc_seconds(std::tm fields) {
#if defined(_WIN32)
    return _mkgmtime(&fields);
#else
    return timegm(&fields);
#endif
}

bool broken_down(std::time_t seconds, bool utc, std::tm& out) {
#if defined(_WIN32)
    return utc ? gmtime_s(&out, &seconds) == 0 : localtime_s(&out, &seconds) == 0;
#else
    return utc ? gmtime_r(&seconds, &out) != nullptr : localtime_r(&seconds, &out) != nullptr;
#endif
}

std::string clock_text(std::int64_t unix_s, bool utc) {
    if (unix_s < 0) {
        unix_s = 0;
    }
    std::tm fields{};
    if (!broken_down(static_cast<std::time_t>(unix_s), utc, fields)) {
        return em_dash();
    }
    char buffer[32];
    std::snprintf(
        buffer,
        sizeof(buffer),
        "%02d-%02d %02d:%02d",
        fields.tm_mon + 1,
        fields.tm_mday,
        fields.tm_hour,
        fields.tm_min);
    return buffer;
}

int sample_percent(const HistorySample& sample) {
    if (sample.total_known && sample.total_bytes > 0) {
        return rounded_percent(sample.used_bytes, sample.total_bytes);
    }
    return std::clamp(sample.mem_percent, 0, 100);
}

json::Value sample_object(const HistorySample& sample) {
    json::Value total = sample.total_known ? json::Value::uinteger(sample.total_bytes) : json::Value::nul();
    std::optional<double> cpu;
    if (sample.cpu_known) {
        cpu = sample.cpu_percent;
    }
    return json::Value::object({
        {"cpuPercent", cpu_value(cpu)},
        {"percent", json::Value::integer(sample_percent(sample))},
        {"timestamp", json::Value::string(iso_utc(sample.timestamp_ms >= 0 ? sample.timestamp_ms / 1000 : 0))},
        {"totalBytes", std::move(total)},
        {"usedBytes", json::Value::uinteger(sample.used_bytes)},
    });
}

double share_metric(const TopGroup& group, bool cpu) {
    if (cpu) {
        return group.cpu_percent.value_or(0);
    }
    return static_cast<double>(group.memory_bytes);
}

double sort_metric(const TopGroup& group, bool cpu) {
    if (!cpu) {
        return static_cast<double>(group.memory_bytes);
    }
    return group.cpu_percent.value_or(-1);
}

bool member_before(const TopMember& left, const TopMember& right, bool cpu) {
    if (cpu) {
        const double a = left.cpu_percent.value_or(-1);
        const double b = right.cpu_percent.value_or(-1);
        if (a != b) {
            return a > b;
        }
    } else {
        const auto a = left.memory_bytes.value_or(0);
        const auto b = right.memory_bytes.value_or(0);
        if (a != b) {
            return a > b;
        }
    }
    const int name = cmp_ci(left.name, right.name);
    if (name != 0) {
        return name < 0;
    }
    return left.pid < right.pid;
}

json::Value member_object(const TopMember& member) {
    return json::Value::object({
        {"cpuPercent", cpu_value(member.cpu_percent)},
        {"memoryBytes", bytes_value(member.memory_bytes)},
        {"name", json::Value::string(member.name)},
        {"path", json::Value::string(member.path)},
        {"pid", json::Value::uinteger(member.pid)},
        {"ppid", json::Value::uinteger(member.ppid)},
        {"startedAt", time_value(member.started_unix_ms)},
        {"uid", json::Value::nul()},
        {"user", json::Value::string(member.user)},
    });
}

json::Value row_object(const TopRow& row) {
    std::vector<std::pair<std::string, json::Value>> fields = {
        {"category", json::Value::string(row.category)},
        {"childCount", json::Value::integer(row.child_count)},
        {"cpuPercent", cpu_value(row.cpu_percent)},
        {"id", json::Value::string(row.id)},
        {"isOther", json::Value::boolean(row.is_other)},
        {"memoryBytes", json::Value::uinteger(row.memory_bytes)},
        {"name", json::Value::string(row.name)},
        {"rank", json::Value::integer(row.rank)},
        {"sharePercent", json::Value::decimal(row.share_percent)},
    };
    if (row.include_members) {
        std::vector<json::Value> members;
        members.reserve(row.members.size());
        for (const TopMember& member : row.members) {
            members.push_back(member_object(member));
        }
        fields.emplace_back("members", json::Value::array(std::move(members)));
    }
    return json::Value::object(std::move(fields));
}

std::optional<std::int64_t> earliest_start(const TopGroup& group) {
    std::optional<std::int64_t> best;
    for (const TopMember& member : group.members) {
        if (!member.started_unix_ms) {
            continue;
        }
        if (!best || *member.started_unix_ms < *best) {
            best = member.started_unix_ms;
        }
    }
    return best;
}

bool member_matches(const TopMember& member, std::string_view needle) {
    if (contains_ci(member.name, needle)) {
        return true;
    }
    if (!member.executable.empty() && contains_ci(member.executable, needle)) {
        return true;
    }
    if (!member.path.empty() && contains_ci(basename_of(member.path), needle)) {
        return true;
    }
    return false;
}

struct FindHit {
    bool group = false;
    const TopGroup* owner = nullptr;
    const TopMember* member = nullptr;
};

std::uint64_t hit_memory(const FindHit& hit) {
    if (hit.group) {
        return hit.owner->memory_bytes;
    }
    return hit.member->memory_bytes.value_or(0);
}

double hit_cpu(const FindHit& hit) {
    if (hit.group) {
        return hit.owner->cpu_percent.value_or(-1);
    }
    return hit.member->cpu_percent.value_or(-1);
}

std::string hit_name(const FindHit& hit) {
    return hit.group ? hit.owner->name : hit.member->name;
}

std::uint32_t hit_pid(const FindHit& hit) {
    return hit.group ? 0 : hit.member->pid;
}

json::Value hit_object(const FindHit& hit) {
    if (hit.group) {
        return json::Value::object({
            {"cpuPercent", cpu_value(hit.owner->cpu_percent)},
            {"groupName", json::Value::string(hit.owner->name)},
            {"id", json::Value::string(hit.owner->id)},
            {"kind", json::Value::string("group")},
            {"memoryBytes", json::Value::uinteger(hit.owner->memory_bytes)},
            {"name", json::Value::string(hit.owner->name)},
            {"startedAt", time_value(earliest_start(*hit.owner))},
            {"trend", json::Value::nul()},
            {"trendAvailable", json::Value::boolean(false)},
        });
    }
    return json::Value::object({
        {"cpuPercent", cpu_value(hit.member->cpu_percent)},
        {"groupName", json::Value::string(hit.owner->name)},
        {"id", json::Value::string("pid:" + std::to_string(hit.member->pid))},
        {"kind", json::Value::string("process")},
        {"memoryBytes", bytes_value(hit.member->memory_bytes)},
        {"name", json::Value::string(hit.member->name)},
        {"pid", json::Value::uinteger(hit.member->pid)},
        {"startedAt", time_value(hit.member->started_unix_ms)},
        {"trend", json::Value::nul()},
        {"trendAvailable", json::Value::boolean(false)},
    });
}

std::string hit_line(const FindHit& hit) {
    if (hit.group) {
        const std::string cpu = hit.owner->cpu_percent ? format_tenths_percent(*hit.owner->cpu_percent) : em_dash();
        return "group  " + hit.owner->name + "  " + format_bytes(hit.owner->memory_bytes) + "  " + cpu;
    }
    const std::string memory = hit.member->memory_bytes ? format_bytes(*hit.member->memory_bytes) : "Unreadable";
    const std::string cpu = hit.member->cpu_percent ? format_tenths_percent(*hit.member->cpu_percent) : em_dash();
    return "pid " + std::to_string(hit.member->pid) + "  " + hit.member->name + "  " + hit.owner->name + "  " + memory
        + "  " + cpu;
}

bool parse_fixed(std::string_view text, size_t& index, int width, int& value) {
    if (index + static_cast<size_t>(width) > text.size()) {
        return false;
    }
    int parsed = 0;
    for (int step = 0; step < width; ++step) {
        const char character = text[index + static_cast<size_t>(step)];
        if (character < '0' || character > '9') {
            return false;
        }
        parsed = parsed * 10 + (character - '0');
    }
    index += static_cast<size_t>(width);
    value = parsed;
    return true;
}

bool expect_char(std::string_view text, size_t& index, char character) {
    if (index >= text.size() || text[index] != character) {
        return false;
    }
    ++index;
    return true;
}

std::vector<std::string> split_ws(std::string_view text) {
    std::vector<std::string> parts;
    std::string current;
    for (char character : text) {
        if (character == ' ' || character == '\t' || character == '\r' || character == '\n') {
            if (!current.empty()) {
                parts.push_back(current);
                current.clear();
            }
            continue;
        }
        current.push_back(character);
    }
    if (!current.empty()) {
        parts.push_back(std::move(current));
    }
    return parts;
}

}  // namespace

const char* cli_help_text() {
    static const std::string text = [] {
        std::string help = kHelp;
        const std::string token = "@V@";
        const std::string version = MEMTREE_VERSION_STRING;
        for (std::size_t at = 0; (at = help.find(token, at)) != std::string::npos; at += version.size()) {
            help.replace(at, token.size(), version);
        }
        return help;
    }();
    return text.c_str();
}

bool command_launches_app(CliCommand command) {
    return command == CliCommand::None || command == CliCommand::OpenTreemap
        || command == CliCommand::OpenSettings || command == CliCommand::Start;
}

const char* command_name(CliCommand command) {
    switch (command) {
    case CliCommand::Help:
        return "help";
    case CliCommand::Version:
        return "version";
    case CliCommand::Status:
        return "status";
    case CliCommand::Top:
        return "top";
    case CliCommand::History:
        return "history";
    case CliCommand::Find:
        return "find";
    case CliCommand::Pressure:
        return "pressure";
    case CliCommand::Diff:
        return "diff";
    case CliCommand::Leak:
        return "leak";
    case CliCommand::Spike:
        return "spike";
    case CliCommand::UpdateCheck:
        return "update-check";
    case CliCommand::Start:
        return "start";
    case CliCommand::OpenTreemap:
    case CliCommand::OpenSettings:
        return "open";
    case CliCommand::InstallAutostart:
        return "install-autostart";
    case CliCommand::UninstallAutostart:
        return "uninstall-autostart";
    case CliCommand::Mcp:
        return "mcp";
    case CliCommand::None:
    case CliCommand::Error:
        break;
    }
    return "unknown";
}

int resolved_count(const ParsedCli& parsed) {
    if (parsed.count) {
        return *parsed.count;
    }
    switch (parsed.command) {
    case CliCommand::Top:
        return kTopCount;
    case CliCommand::History:
        return kHistoryCount;
    case CliCommand::Find:
        return kFindCount;
    case CliCommand::Diff:
        return 20;
    case CliCommand::Leak:
    case CliCommand::Spike:
        return 10;
    default:
        return 0;
    }
}

std::int64_t resolved_since(CliCommand command, const std::optional<std::int64_t>& since, std::int64_t now_unix_s) {
    if (since) {
        return *since;
    }
    std::int64_t window = 0;
    if (command == CliCommand::Diff) {
        window = 3600;
    } else if (command == CliCommand::Leak || command == CliCommand::Spike) {
        window = 86400;
    } else {
        return 0;
    }
    return now_unix_s > window ? now_unix_s - window : 0;
}

std::string iso_utc(std::int64_t unix_s) {
    if (unix_s < 0) {
        unix_s = 0;
    }
    std::tm fields{};
    if (!broken_down(static_cast<std::time_t>(unix_s), true, fields)) {
        return "1970-01-01T00:00:00Z";
    }
    char buffer[32];
    std::snprintf(
        buffer,
        sizeof(buffer),
        "%04d-%02d-%02dT%02d:%02d:%02dZ",
        fields.tm_year + 1900,
        fields.tm_mon + 1,
        fields.tm_mday,
        fields.tm_hour,
        fields.tm_min,
        fields.tm_sec);
    return buffer;
}

std::optional<std::int64_t> parse_since(std::string_view token, std::int64_t now_unix_s) {
    if (token.size() >= 2 && all_digits(token.substr(0, token.size() - 1))) {
        const char unit = token.back();
        const auto number = parse_ull(token.substr(0, token.size() - 1), 1000000ULL);
        if (!number) {
            return std::nullopt;
        }
        long long scale = 0;
        if (unit == 'm') {
            scale = 60;
        } else if (unit == 'h') {
            scale = 3600;
        } else if (unit == 'd') {
            scale = 86400;
        } else {
            return std::nullopt;
        }
        const long long seconds = static_cast<long long>(*number) * scale;
        if (now_unix_s < seconds) {
            return static_cast<std::int64_t>(0);
        }
        return now_unix_s - static_cast<std::int64_t>(seconds);
    }

    size_t index = 0;
    int year = 0;
    int month = 0;
    int day = 0;
    int hour = 0;
    int minute = 0;
    int second = 0;
    if (!parse_fixed(token, index, 4, year) || !expect_char(token, index, '-') || !parse_fixed(token, index, 2, month)
        || !expect_char(token, index, '-') || !parse_fixed(token, index, 2, day) || !expect_char(token, index, 'T')
        || !parse_fixed(token, index, 2, hour) || !expect_char(token, index, ':') || !parse_fixed(token, index, 2, minute)
        || !expect_char(token, index, ':') || !parse_fixed(token, index, 2, second)) {
        return std::nullopt;
    }
    if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59 || second > 60) {
        return std::nullopt;
    }
    if (index < token.size() && token[index] == '.') {
        ++index;
        if (index >= token.size() || token[index] < '0' || token[index] > '9') {
            return std::nullopt;
        }
        while (index < token.size() && token[index] >= '0' && token[index] <= '9') {
            ++index;
        }
    }
    int offset_minutes = 0;
    if (index < token.size() && (token[index] == 'Z' || token[index] == 'z')) {
        ++index;
    } else if (index < token.size() && (token[index] == '+' || token[index] == '-')) {
        const int sign = token[index] == '-' ? -1 : 1;
        ++index;
        int off_hour = 0;
        int off_minute = 0;
        if (!parse_fixed(token, index, 2, off_hour) || !expect_char(token, index, ':')
            || !parse_fixed(token, index, 2, off_minute) || off_hour > 23 || off_minute > 59) {
            return std::nullopt;
        }
        offset_minutes = sign * (off_hour * 60 + off_minute);
    } else {
        return std::nullopt;
    }
    if (index != token.size() || year < 1970) {
        return std::nullopt;
    }
    std::tm fields{};
    fields.tm_year = year - 1900;
    fields.tm_mon = month - 1;
    fields.tm_mday = day;
    fields.tm_hour = hour;
    fields.tm_min = minute;
    fields.tm_sec = second;
    const std::time_t stamped = utc_seconds(fields);
    if (stamped < 0) {
        return std::nullopt;
    }
    return static_cast<std::int64_t>(stamped) - static_cast<std::int64_t>(offset_minutes) * 60;
}

ParsedCli parse_cli(const std::vector<std::string>& args, std::int64_t now_unix_s) {
    bool json = false;
    bool help_flag = false;
    bool version_flag = false;
    for (const std::string& token : args) {
        if (token == "--json") {
            json = true;
        } else if (token == "--help" || token == "-h" || token == "/?") {
            help_flag = true;
        } else if (token == "--version" || token == "-V") {
            version_flag = true;
        }
    }
    if (help_flag) {
        ParsedCli parsed;
        parsed.json = json;
        parsed.command = CliCommand::Help;
        parsed.json_command = "help";
        return parsed;
    }
    if (version_flag) {
        ParsedCli parsed;
        parsed.json = json;
        parsed.command = CliCommand::Version;
        parsed.json_command = "version";
        return parsed;
    }

    const std::string json_command = json_command_from(args);
    ParsedCli parsed;
    parsed.json = json;
    parsed.json_command = json_command;
    bool expect_count = false;
    bool expect_since = false;
    std::vector<std::string> words;
    for (const std::string& token : args) {
        if (token == "--json") {
            continue;
        }
        if (is_rejected(token)) {
            return fail(rejected_message(token), json_command, json);
        }
        if (expect_count) {
            const auto count = parse_ull(token, static_cast<unsigned long long>(INT_MAX));
            if (!count || !all_digits(token)) {
                return fail("Invalid --count: " + token + ". Use a whole number of 0 or more.", json_command, json);
            }
            parsed.count = static_cast<int>(*count);
            expect_count = false;
            continue;
        }
        if (expect_since) {
            const auto since = parse_since(token, now_unix_s);
            if (!since) {
                return fail(
                    "Invalid --since: " + token + ". Use an ISO 8601 time, or a duration like 30m, 1h, or 7d.",
                    json_command,
                    json);
            }
            parsed.since_unix_s = *since;
            expect_since = false;
            continue;
        }
        if (token == "--mem") {
            parsed.mode_set = true;
            parsed.cpu = false;
            continue;
        }
        if (token == "--cpu") {
            parsed.mode_set = true;
            parsed.cpu = true;
            continue;
        }
        if (token == "--count") {
            expect_count = true;
            continue;
        }
        if (token == "--since") {
            expect_since = true;
            continue;
        }
        if (token == "--include-members") {
            parsed.include_members = true;
            continue;
        }
        if (token == "--1m" || token == "--5m") {
            parsed.history_bucket_set = true;
            parsed.five_minute = token == "--5m";
            continue;
        }
        if (!token.empty() && token[0] == '-') {
            return fail("Unknown argument: " + token, json_command, json);
        }
        words.push_back(token);
    }
    if (expect_count) {
        return fail("--count requires a value.", json_command, json);
    }
    if (expect_since) {
        return fail("--since requires a value.", json_command, json);
    }
    if (words.empty()) {
        if (json) {
            return fail("--json requires a command. Try: memtree --json status", "unknown", json);
        }
        parsed.command = CliCommand::None;
        return parsed;
    }

    const std::string& name = words[0];
    if (name == "help") {
        parsed.command = CliCommand::Help;
    } else if (name == "version") {
        parsed.command = CliCommand::Version;
    } else if (name == "status") {
        parsed.command = CliCommand::Status;
    } else if (name == "top") {
        parsed.command = CliCommand::Top;
    } else if (name == "history") {
        parsed.command = CliCommand::History;
    } else if (name == "find") {
        parsed.command = CliCommand::Find;
    } else if (name == "pressure") {
        parsed.command = CliCommand::Pressure;
    } else if (name == "diff") {
        parsed.command = CliCommand::Diff;
    } else if (name == "leak") {
        parsed.command = CliCommand::Leak;
    } else if (name == "spike") {
        parsed.command = CliCommand::Spike;
    } else if (name == "update-check") {
        parsed.command = CliCommand::UpdateCheck;
    } else if (name == "start") {
        parsed.command = CliCommand::Start;
    } else if (name == "install-autostart") {
        parsed.command = CliCommand::InstallAutostart;
    } else if (name == "uninstall-autostart") {
        parsed.command = CliCommand::UninstallAutostart;
    } else if (name == "mcp") {
        parsed.command = CliCommand::Mcp;
    } else if (name == "open") {
        if (words.size() < 2) {
            return fail("open requires treemap or settings.", "open", json);
        }
        if (words[1] == "settings") {
            if (words.size() != 2) {
                return fail("Unknown argument: " + words[2], "open", json);
            }
            parsed.command = CliCommand::OpenSettings;
        } else if (words[1] == "treemap") {
            parsed.command = CliCommand::OpenTreemap;
            if (words.size() == 3) {
                if (words[2] == "cpu") {
                    parsed.mode_set = true;
                    parsed.cpu = true;
                } else if (words[2] == "mem" || words[2] == "memory") {
                    parsed.mode_set = true;
                    parsed.cpu = false;
                } else {
                    return fail("open treemap doesn't understand " + words[2] + ". Use mem or cpu.", "open", json);
                }
            } else if (words.size() > 3) {
                return fail("Unknown argument: " + words[3], "open", json);
            }
        } else {
            return fail("open doesn't understand " + words[1] + ". Use treemap [mem|cpu] or settings.", "open", json);
        }
    } else {
        return fail("Unknown argument: " + name, "unknown", json);
    }
    parsed.json_command = command_name(parsed.command);

    if (parsed.command != CliCommand::OpenTreemap && parsed.command != CliCommand::OpenSettings && words.size() > 1) {
        if (parsed.command == CliCommand::Find && words.size() == 2) {
            parsed.query = trim_copy(words[1]);
        } else if (parsed.command == CliCommand::Find) {
            return fail("Unknown argument: " + words[2], parsed.json_command, json);
        } else {
            return fail("Unknown argument: " + words[1], parsed.json_command, json);
        }
    }
    if (parsed.command == CliCommand::Find) {
        if (parsed.query.empty()) {
            return fail("find requires a name or PID.", "find", json);
        }
        if (all_digits(parsed.query) && !parse_ull(parsed.query, 0xffffffffULL)) {
            return fail("Invalid PID: " + parsed.query + ".", "find", json);
        }
    }
    if (parsed.count && !allows_count(parsed.command)) {
        return fail("--count is not valid for this command.", parsed.json_command, json);
    }
    if (parsed.since_unix_s && !allows_since(parsed.command)) {
        return fail("--since is not valid for this command.", parsed.json_command, json);
    }
    if (parsed.include_members && parsed.command != CliCommand::Top) {
        return fail("--include-members is not valid for this command.", parsed.json_command, json);
    }
    if (parsed.history_bucket_set && parsed.command != CliCommand::History) {
        return fail(
            std::string(parsed.five_minute ? "--5m" : "--1m") + " is not valid for this command.",
            parsed.json_command,
            json);
    }
    if (parsed.command == CliCommand::History && !parsed.history_bucket_set) {
        return fail("history requires --1m or --5m.", "history", json);
    }
    return parsed;
}

std::string format_ipc_query(const IpcQuery& query) {
    std::string line = "memtree-ipc/1 ";
    line += command_name(query.command);
    line += query.json ? " json=1" : " json=0";
    if (query.command == CliCommand::Top || query.command == CliCommand::Find || query.command == CliCommand::Diff) {
        line += query.cpu ? " sort=cpu" : " sort=memory";
    }
    if (query.command == CliCommand::History) {
        line += query.five_minute ? " bucket=5m" : " bucket=1m";
    }
    if (query.count && allows_count(query.command)) {
        line += " count=" + std::to_string(*query.count);
    }
    if (query.command == CliCommand::Top) {
        line += query.include_members ? " members=1" : " members=0";
    }
    if (query.since_unix_s && allows_since(query.command)) {
        line += " since=" + std::to_string(*query.since_unix_s);
    }
    if (query.command == CliCommand::Find) {
        line += " query=" + percent_encode(query.query);
    }
    return line;
}

std::optional<IpcQuery> parse_ipc_query(std::string_view line) {
    const std::string trimmed = trim_copy(line);
    IpcQuery query;
    if (trimmed == "status") {
        query.command = CliCommand::Status;
        return query;
    }
    if (trimmed == "status json") {
        query.command = CliCommand::Status;
        query.json = true;
        return query;
    }
    if (trimmed == "top" || trimmed == "top mem") {
        query.command = CliCommand::Top;
        return query;
    }
    if (trimmed == "top cpu") {
        query.command = CliCommand::Top;
        query.cpu = true;
        return query;
    }
    constexpr std::string_view kPrefix = "memtree-ipc/1 ";
    if (trimmed.rfind(kPrefix, 0) != 0) {
        return std::nullopt;
    }
    const auto parts = split_ws(trimmed);
    if (parts.size() < 2) {
        return std::nullopt;
    }
    const std::string& name = parts[1];
    if (name == "status") {
        query.command = CliCommand::Status;
    } else if (name == "top") {
        query.command = CliCommand::Top;
    } else if (name == "history") {
        query.command = CliCommand::History;
    } else if (name == "find") {
        query.command = CliCommand::Find;
    } else if (name == "pressure") {
        query.command = CliCommand::Pressure;
    } else if (name == "diff") {
        query.command = CliCommand::Diff;
    } else if (name == "leak") {
        query.command = CliCommand::Leak;
    } else if (name == "spike") {
        query.command = CliCommand::Spike;
    } else {
        return std::nullopt;
    }
    for (size_t index = 2; index < parts.size(); ++index) {
        const auto eq = parts[index].find('=');
        if (eq == std::string::npos) {
            return std::nullopt;
        }
        const std::string key = parts[index].substr(0, eq);
        const std::string value = parts[index].substr(eq + 1);
        if (key == "json") {
            if (value != "0" && value != "1") {
                return std::nullopt;
            }
            query.json = value == "1";
        } else if (key == "sort") {
            if (value == "cpu") {
                query.cpu = true;
            } else if (value == "memory") {
                query.cpu = false;
            } else {
                return std::nullopt;
            }
        } else if (key == "bucket") {
            if (value == "5m") {
                query.five_minute = true;
            } else if (value == "1m") {
                query.five_minute = false;
            } else {
                return std::nullopt;
            }
        } else if (key == "count") {
            const auto count = parse_ull(value, static_cast<unsigned long long>(INT_MAX));
            if (!count) {
                return std::nullopt;
            }
            query.count = static_cast<int>(*count);
        } else if (key == "members") {
            if (value != "0" && value != "1") {
                return std::nullopt;
            }
            query.include_members = value == "1";
        } else if (key == "since") {
            const auto since = parse_ull(value, static_cast<unsigned long long>(INT64_MAX));
            if (!since) {
                return std::nullopt;
            }
            query.since_unix_s = static_cast<std::int64_t>(*since);
        } else if (key == "query") {
            const auto decoded = percent_decode(value);
            if (!decoded) {
                return std::nullopt;
            }
            query.query = *decoded;
        } else {
            return std::nullopt;
        }
    }
    return query;
}

std::string pack_ipc_result(int code, std::string_view body) {
    return std::to_string(code) + "\n" + std::string(body);
}

std::optional<IpcResult> unpack_ipc_result(std::string_view raw) {
    const auto split = raw.find('\n');
    if (split == std::string_view::npos || split == 0) {
        return std::nullopt;
    }
    std::string_view code_text = raw.substr(0, split);
    if (!code_text.empty() && code_text.back() == '\r') {
        code_text.remove_suffix(1);
    }
    if (!all_digits(code_text)) {
        return std::nullopt;
    }
    const auto code = parse_ull(code_text, 255ULL);
    if (!code) {
        return std::nullopt;
    }
    IpcResult result;
    result.code = static_cast<int>(*code);
    result.body = std::string(raw.substr(split + 1));
    return result;
}

std::string success_json(
    std::string command,
    json::Value data,
    std::string_view tool_version,
    std::int64_t now_unix_s) {
    return json::Value::object({
        {"command", json::Value::string(std::move(command))},
        {"data", std::move(data)},
        {"generated_at", json::Value::string(iso_utc(now_unix_s))},
        {"ok", json::Value::boolean(true)},
        {"platform", json::Value::string(kJsonPlatform)},
        {"schema_version", json::Value::integer(kSchemaVersion)},
        {"tool_version", json::Value::string(std::string(tool_version))},
    }).dump();
}

std::string failure_json(
    std::string command,
    std::string_view code,
    std::string_view message,
    std::string_view tool_version,
    std::int64_t now_unix_s) {
    return json::Value::object({
        {"command", json::Value::string(std::move(command))},
        {"error", json::Value::object({
            {"code", json::Value::string(std::string(code))},
            {"message", json::Value::string(std::string(message))},
        })},
        {"generated_at", json::Value::string(iso_utc(now_unix_s))},
        {"ok", json::Value::boolean(false)},
        {"platform", json::Value::string(kJsonPlatform)},
        {"schema_version", json::Value::integer(kSchemaVersion)},
        {"tool_version", json::Value::string(std::string(tool_version))},
    }).dump();
}

std::string status_json(
    const HostView& host,
    std::int64_t captured_unix_s,
    std::string_view tool_version,
    std::int64_t now_unix_s) {
    const json::Value data = json::Value::object({
        {"capturedAt", json::Value::string(iso_utc(captured_unix_s))},
        {"commitTotalBytes", json::Value::uinteger(host.commit_total_bytes)},
        {"commitUsedBytes", json::Value::uinteger(host.commit_used_bytes)},
        {"cpuPercent", cpu_value(host.cpu_percent)},
        {"percent", json::Value::integer(host_percent(host))},
        {"totalBytes", json::Value::uinteger(host.total_bytes)},
        {"unusedBytes", json::Value::uinteger(headroom(host.total_bytes, host.used_bytes))},
        {"usedBytes", json::Value::uinteger(host.used_bytes)},
        {"usedMetric", json::Value::string(kHostUsedMetric)},
    });
    return success_json("status", data, tool_version, now_unix_s);
}

TopSelection select_top(const std::vector<TopGroup>& groups, bool cpu, int count, bool include_members) {
    std::vector<size_t> order(groups.size());
    for (size_t index = 0; index < groups.size(); ++index) {
        order[index] = index;
    }
    std::sort(order.begin(), order.end(), [&](size_t left, size_t right) {
        const double a = sort_metric(groups[left], cpu);
        const double b = sort_metric(groups[right], cpu);
        if (a != b) {
            return a > b;
        }
        const int name = cmp_ci(groups[left].name, groups[right].name);
        if (name != 0) {
            return name < 0;
        }
        return groups[left].id < groups[right].id;
    });

    std::vector<size_t> positive;
    double total = 0;
    for (size_t index : order) {
        const double metric = share_metric(groups[index], cpu);
        if (count == 0 || metric > 0) {
            if (count == 0) {
                total += metric;
            }
        }
        if (metric > 0) {
            positive.push_back(index);
            if (count != 0) {
                total += metric;
            }
        }
    }

    TopSelection selection;
    selection.count = count;
    selection.sort = cpu ? "cpu" : "memory";
    selection.total_groups = static_cast<int>(groups.size());
    for (const TopGroup& group : groups) {
        selection.unreadable_count += group.unreadable;
    }

    const std::vector<size_t>& shown_source = count == 0 ? order : positive;
    const size_t shown_count = count == 0 ? shown_source.size() : std::min(shown_source.size(), static_cast<size_t>(std::max(count, 0)));
    auto add_row = [&](size_t index, int rank, bool other) {
        TopRow row;
        row.rank = rank;
        row.is_other = other;
        if (!other) {
            const TopGroup& group = groups[index];
            row.id = group.id;
            row.name = group.name;
            row.category = group.category;
            row.memory_bytes = group.memory_bytes;
            row.cpu_percent = group.cpu_percent;
            row.child_count = group.child_count;
            const double metric = share_metric(group, cpu);
            row.share_percent = total > 0 ? metric / total * 100.0 : 0;
            if (include_members) {
                row.include_members = true;
                row.members = group.members;
                std::sort(row.members.begin(), row.members.end(), [&](const TopMember& left, const TopMember& right) {
                    return member_before(left, right, cpu);
                });
            }
        }
        selection.rows.push_back(std::move(row));
    };
    for (size_t index = 0; index < shown_count; ++index) {
        add_row(shown_source[index], static_cast<int>(index) + 1, false);
    }
    if (count > 0 && shown_count < positive.size()) {
        TopRow other;
        other.rank = static_cast<int>(shown_count) + 1;
        other.is_other = true;
        other.id = "other";
        other.name = "Other";
        other.category = "other";
        bool cpu_known = false;
        double cpu_sum = 0;
        for (size_t index = shown_count; index < positive.size(); ++index) {
            const TopGroup& group = groups[positive[index]];
            other.memory_bytes += group.memory_bytes;
            other.child_count += group.child_count;
            if (group.cpu_percent) {
                cpu_sum += *group.cpu_percent;
                cpu_known = true;
            }
        }
        if (cpu_known) {
            other.cpu_percent = cpu_sum;
        }
        const double metric = cpu ? cpu_sum : static_cast<double>(other.memory_bytes);
        other.share_percent = total > 0 ? metric / total * 100.0 : 0;
        selection.rows.push_back(std::move(other));
    }
    return selection;
}

std::string top_json(const TopSelection& selection, std::string_view tool_version, std::int64_t now_unix_s) {
    std::vector<json::Value> rows;
    rows.reserve(selection.rows.size());
    for (const TopRow& row : selection.rows) {
        rows.push_back(row_object(row));
    }
    const json::Value data = json::Value::object({
        {"count", json::Value::integer(selection.count)},
        {"groups", json::Value::array(std::move(rows))},
        {"memoryMetric", json::Value::string(kProcessMemoryMetric)},
        {"sort", json::Value::string(selection.sort)},
        {"totalGroups", json::Value::integer(selection.total_groups)},
        {"unreadableCount", json::Value::integer(selection.unreadable_count)},
    });
    return success_json("top", data, tool_version, now_unix_s);
}

std::string top_text(const TopSelection& selection) {
    if (selection.rows.empty()) {
        return "No processes to show.";
    }
    const bool cpu = selection.sort == "cpu";
    std::string text = "Rank  Name  Value  Share  Processes";
    for (const TopRow& row : selection.rows) {
        const std::string value = cpu
            ? format_tenths_percent(row.cpu_percent.value_or(0))
            : format_bytes(row.memory_bytes);
        const std::string rank = row.is_other ? "Other" : std::to_string(row.rank);
        text += "\n";
        text += rank;
        text += "  ";
        text += row.name;
        text += "  ";
        text += value;
        text += "  ";
        text += std::to_string(static_cast<int>(std::lround(row.share_percent)));
        text += "%  ";
        text += std::to_string(row.child_count);
    }
    if (selection.unreadable_count > 0) {
        text += "\n";
        text += std::to_string(selection.unreadable_count);
        text += " unreadable processes were counted as 0.";
    }
    return text;
}

HistoryWindow select_history(
    const std::vector<HistorySample>& samples,
    std::optional<std::int64_t> since_unix_s,
    int count) {
    std::vector<HistorySample> ordered = samples;
    std::sort(ordered.begin(), ordered.end(), [](const HistorySample& left, const HistorySample& right) {
        return left.timestamp_ms < right.timestamp_ms;
    });
    std::vector<HistorySample> filtered;
    if (since_unix_s) {
        const std::int64_t cutoff = *since_unix_s * 1000;
        for (const HistorySample& sample : ordered) {
            if (sample.timestamp_ms >= cutoff) {
                filtered.push_back(sample);
            }
        }
    } else {
        filtered = std::move(ordered);
    }
    HistoryWindow window;
    window.stored_count = static_cast<int>(samples.size());
    window.requested_count = count;
    window.since_unix_s = since_unix_s;
    if (count == 0 || filtered.size() <= static_cast<size_t>(std::max(count, 0))) {
        window.rows = std::move(filtered);
    } else {
        window.rows.assign(filtered.end() - count, filtered.end());
    }
    return window;
}

std::string history_json(
    const std::vector<HistorySample>& samples,
    bool five_minute,
    std::optional<std::int64_t> since_unix_s,
    int count,
    std::string_view tool_version,
    std::int64_t now_unix_s) {
    const HistoryWindow window = select_history(samples, since_unix_s, count);
    std::vector<json::Value> rows;
    rows.reserve(window.rows.size());
    for (const HistorySample& sample : window.rows) {
        rows.push_back(sample_object(sample));
    }
    std::vector<std::pair<std::string, json::Value>> fields = {
        {"bucket", json::Value::string(five_minute ? "5m" : "1m")},
        {"count", json::Value::integer(window.requested_count)},
        {"memoryMetric", json::Value::string(kHostUsedMetric)},
        {"returnedCount", json::Value::integer(static_cast<int>(window.rows.size()))},
        {"samples", json::Value::array(std::move(rows))},
        {"storedCount", json::Value::integer(window.stored_count)},
    };
    if (since_unix_s) {
        fields.emplace_back("since", json::Value::string(iso_utc(*since_unix_s)));
    }
    return success_json("history", json::Value::object(std::move(fields)), tool_version, now_unix_s);
}

std::string history_text(
    const std::vector<HistorySample>& samples,
    bool five_minute,
    std::optional<std::int64_t> since_unix_s,
    int count,
    bool utc) {
    const char* title = five_minute ? "5-minute history" : "1-minute history";
    const HistoryWindow window = select_history(samples, since_unix_s, count);
    std::string text = std::string(title) + " " + std::to_string(window.stored_count) + " samples";
    if (window.stored_count == 0) {
        text += "\nNo history yet. Samples appear here after the tray app records them.";
        return text;
    }
    if (window.rows.empty()) {
        text += "\nNo samples in that window.";
        return text;
    }
    for (const HistorySample& sample : window.rows) {
        const std::int64_t seconds = sample.timestamp_ms >= 0 ? sample.timestamp_ms / 1000 : 0;
        std::string cpu = em_dash();
        if (sample.cpu_known) {
            cpu = std::to_string(static_cast<int>(std::lround(sample.cpu_percent))) + "%";
        }
        text += "\n";
        text += clock_text(seconds, utc);
        text += "  ";
        text += std::to_string(sample_percent(sample));
        text += "%  ";
        text += format_bytes(sample.used_bytes);
        if (sample.total_known) {
            text += "/";
            text += format_bytes(sample.total_bytes);
        }
        text += "  CPU ";
        text += cpu;
    }
    return text;
}

std::vector<HistorySample> pressure_window(
    const std::vector<HistorySample>& one_minute,
    const std::vector<HistorySample>& five_minute,
    std::int64_t since_unix_s) {
    const std::int64_t cutoff = since_unix_s * 1000;
    std::vector<HistorySample> one;
    for (const HistorySample& sample : one_minute) {
        if (sample.timestamp_ms >= cutoff) {
            one.push_back(sample);
        }
    }
    std::sort(one.begin(), one.end(), [](const HistorySample& left, const HistorySample& right) {
        return left.timestamp_ms < right.timestamp_ms;
    });
    const std::optional<std::int64_t> oldest = one.empty() ? std::nullopt : std::optional<std::int64_t>(one.front().timestamp_ms);
    std::vector<HistorySample> five;
    for (const HistorySample& sample : five_minute) {
        if (sample.timestamp_ms < cutoff) {
            continue;
        }
        if (oldest && sample.timestamp_ms >= *oldest) {
            continue;
        }
        five.push_back(sample);
    }
    std::vector<HistorySample> combined = std::move(five);
    combined.insert(combined.end(), one.begin(), one.end());
    std::sort(combined.begin(), combined.end(), [](const HistorySample& left, const HistorySample& right) {
        return left.timestamp_ms < right.timestamp_ms;
    });
    return combined;
}

std::optional<UsedPeak> used_peak(const std::vector<HistorySample>& samples) {
    std::optional<UsedPeak> best;
    for (const HistorySample& sample : samples) {
        if (!best || sample.used_bytes > best->used_bytes
            || (sample.used_bytes == best->used_bytes && sample.timestamp_ms >= best->timestamp_ms)) {
            best = UsedPeak{sample.used_bytes, sample.timestamp_ms};
        }
    }
    return best;
}

std::string pressure_json(
    const HostView& host,
    std::int64_t captured_unix_s,
    std::optional<std::int64_t> since_unix_s,
    const std::vector<HistorySample>& samples,
    std::string_view tool_version,
    std::int64_t now_unix_s) {
    std::vector<std::pair<std::string, json::Value>> fields = {
        {"capturedAt", json::Value::string(iso_utc(captured_unix_s))},
        {"commitHeadroomBytes", json::Value::uinteger(headroom(host.commit_total_bytes, host.commit_used_bytes))},
        {"commitTotalBytes", json::Value::uinteger(host.commit_total_bytes)},
        {"commitUsedBytes", json::Value::uinteger(host.commit_used_bytes)},
        {"percent", json::Value::integer(host_percent(host))},
        {"pressure", json::Value::nul()},
        {"totalBytes", json::Value::uinteger(host.total_bytes)},
        {"unusedBytes", json::Value::uinteger(headroom(host.total_bytes, host.used_bytes))},
        {"usedBytes", json::Value::uinteger(host.used_bytes)},
        {"usedMetric", json::Value::string(kHostUsedMetric)},
    };
    if (since_unix_s) {
        fields.emplace_back("since", json::Value::string(iso_utc(*since_unix_s)));
        const auto peak = used_peak(samples);
        if (peak) {
            fields.emplace_back("usedPeak", json::Value::uinteger(peak->used_bytes));
            fields.emplace_back(
                "usedPeakAt",
                json::Value::string(iso_utc(peak->timestamp_ms >= 0 ? peak->timestamp_ms / 1000 : 0)));
        } else {
            fields.emplace_back("usedPeak", json::Value::nul());
            fields.emplace_back("usedPeakAt", json::Value::nul());
        }
    }
    return success_json("pressure", json::Value::object(std::move(fields)), tool_version, now_unix_s);
}

std::string pressure_text(
    const HostView& host,
    std::optional<std::int64_t> since_unix_s,
    const std::vector<HistorySample>& samples) {
    std::string text = "Memory  " + format_bytes(host.used_bytes) + " / " + format_bytes(host.total_bytes) + " ("
        + std::to_string(host_percent(host)) + "%)\nUnused  " + format_bytes(headroom(host.total_bytes, host.used_bytes))
        + "\nCommit  " + format_bytes(host.commit_used_bytes) + " / " + format_bytes(host.commit_total_bytes)
        + " (headroom " + format_bytes(headroom(host.commit_total_bytes, host.commit_used_bytes)) + ")";
    if (!since_unix_s) {
        return text;
    }
    text += "\nSince   ";
    text += iso_utc(*since_unix_s);
    const auto peak = used_peak(samples);
    if (!peak) {
        text += "\nNo history samples in that window.";
        return text;
    }
    text += "\nPeak used ";
    text += format_bytes(peak->used_bytes);
    text += " at ";
    text += iso_utc(peak->timestamp_ms >= 0 ? peak->timestamp_ms / 1000 : 0);
    return text;
}

FindResult find_matches(const std::vector<TopGroup>& groups, const std::string& query, bool cpu, int count) {
    FindResult result;
    const std::string needle = trim_copy(query);
    std::vector<FindHit> hits;
    const auto pid = all_digits(needle) ? parse_ull(needle, 0xffffffffULL) : std::nullopt;
    if (pid) {
        for (const TopGroup& group : groups) {
            const TopMember* member = nullptr;
            bool in_group = false;
            for (std::uint32_t id : group.pids) {
                if (id == static_cast<std::uint32_t>(*pid)) {
                    in_group = true;
                    break;
                }
            }
            for (const TopMember& item : group.members) {
                if (item.pid == static_cast<std::uint32_t>(*pid)) {
                    member = &item;
                    in_group = true;
                    break;
                }
            }
            if (!in_group) {
                continue;
            }
            hits.push_back(FindHit{true, &group, nullptr});
            if (member != nullptr) {
                hits.push_back(FindHit{false, &group, member});
            }
        }
    } else if (!needle.empty()) {
        for (const TopGroup& group : groups) {
            if (contains_ci(group.name, needle)) {
                hits.push_back(FindHit{true, &group, nullptr});
            }
            for (const TopMember& member : group.members) {
                if (member_matches(member, needle)) {
                    hits.push_back(FindHit{false, &group, &member});
                }
            }
        }
    }
    std::sort(hits.begin(), hits.end(), [&](const FindHit& left, const FindHit& right) {
        if (cpu) {
            const double a = hit_cpu(left);
            const double b = hit_cpu(right);
            if (a != b) {
                return a > b;
            }
        } else if (hit_memory(left) != hit_memory(right)) {
            return hit_memory(left) > hit_memory(right);
        }
        const int name = cmp_ci(hit_name(left), hit_name(right));
        if (name != 0) {
            return name < 0;
        }
        return hit_pid(left) < hit_pid(right);
    });
    if (count > 0 && hits.size() > static_cast<size_t>(count)) {
        hits.resize(static_cast<size_t>(count));
    }
    if (hits.empty()) {
        result.code = 1;
        result.message = "No match for " + needle + ".";
        return result;
    }
    result.text = needle + "  " + std::to_string(hits.size()) + " matches";
    for (const FindHit& hit : hits) {
        result.matches.push_back(hit_object(hit));
        result.text += "\n";
        result.text += hit_line(hit);
    }
    return result;
}

json::Value coverage_json(const GroupCoverage& coverage) {
    json::Value from = json::Value::nul();
    json::Value to = json::Value::nul();
    if (coverage.from_ms) {
        const std::int64_t seconds = *coverage.from_ms >= 0 ? *coverage.from_ms / 1000 : 0;
        from = json::Value::string(iso_utc(seconds));
    }
    if (coverage.to_ms) {
        const std::int64_t seconds = *coverage.to_ms >= 0 ? *coverage.to_ms / 1000 : 0;
        to = json::Value::string(iso_utc(seconds));
    }
    return json::Value::object({
        {"from", std::move(from)},
        {"reason", coverage.reason == nullptr ? json::Value::nul() : json::Value::string(coverage.reason)},
        {"resolution", json::Value::string(coverage.resolution)},
        {"sampleCount", json::Value::integer(coverage.sample_count)},
        {"status", json::Value::string(coverage.status)},
        {"to", std::move(to)},
    });
}

json::Value trend_json(const GroupTrend& trend, std::int64_t since_unix_s) {
    if (!trend.available) {
        return json::Value::nul();
    }
    std::vector<json::Value> points;
    points.reserve(trend.points.size());
    for (const GroupTrendPoint& point : trend.points) {
        std::optional<double> cpu;
        if (point.cpu_valid) {
            cpu = static_cast<double>(point.cpu_centi) / 100.0;
        }
        const std::int64_t seconds = point.timestamp_ms >= 0 ? point.timestamp_ms / 1000 : 0;
        points.push_back(json::Value::object({
            {"cpuPercent", cpu_value(cpu)},
            {"memoryBytes", json::Value::uinteger(point.memory_bytes)},
            {"timestamp", json::Value::string(iso_utc(seconds))},
        }));
    }
    return json::Value::object({
        {"points", json::Value::array(std::move(points))},
        {"since", json::Value::string(iso_utc(since_unix_s))},
    });
}

std::string find_json(
    const FindResult& found,
    const std::string& query,
    bool cpu,
    int count,
    std::string_view tool_version,
    std::int64_t now_unix_s,
    const FindSeries& series) {
    if (found.code != 0) {
        return failure_json("find", kErrorNotFound, found.message, tool_version, now_unix_s);
    }
    const std::int64_t since_s = series.since_unix_s.value_or(now_unix_s >= 3600 ? now_unix_s - 3600 : 0);
    GroupCoverageQuery window;
    window.missing = series.missing;
    window.corrupt = series.corrupt;
    window.one_minute_enabled = false;
    window.since_ms = since_s * 1000;
    window.now_ms = now_unix_s * 1000;
    const GroupCoverage coverage = coverage_for(series.series, window);
    auto matches = found.matches;
    for (json::Value& match : matches) {
        const std::string id = match.object_string("id").value_or("");
        const GroupTrend trend = trend_for(series.series, id, window);
        match.set_object_field("trendAvailable", json::Value::boolean(trend.available));
        match.set_object_field("trend", trend_json(trend, since_s));
    }
    const json::Value data = json::Value::object({
        {"count", json::Value::integer(count)},
        {"coverage", coverage_json(coverage)},
        {"matches", json::Value::array(std::move(matches))},
        {"memoryMetric", json::Value::string(kProcessMemoryMetric)},
        {"query", json::Value::string(trim_copy(query))},
        {"sort", json::Value::string(cpu ? "cpu" : "memory")},
    });
    return success_json("find", data, tool_version, now_unix_s);
}

std::string version_json(
    std::string_view version,
    std::string_view build,
    std::string_view tool_version,
    std::int64_t now_unix_s) {
    const json::Value data = json::Value::object({
        {"build", json::Value::string(std::string(build))},
        {"version", json::Value::string(std::string(version))},
    });
    return success_json("version", data, tool_version, now_unix_s);
}

}  // namespace memtree
