#include "cli_contract.h"
#include "history_codec.h"
#include "json_write.h"
#include "version.h"

#include <fstream>
#include <iostream>
#include <string>

namespace {

int g_failed = 0;
constexpr std::int64_t kNow = 1764470661;
constexpr const char* kVersion = MEMTREE_VERSION_STRING;

std::string fixture_dir() {
    const std::string file = __FILE__;
    const auto slash = file.find_last_of("/\\");
    return file.substr(0, slash) + "/fixtures/";
}

std::string read_file(const std::string& path) {
    std::ifstream input(path);
    if (!input) {
        return {};
    }
    std::string text((std::istreambuf_iterator<char>(input)), std::istreambuf_iterator<char>());
    while (!text.empty() && (text.back() == '\n' || text.back() == '\r')) {
        text.pop_back();
    }
    return text;
}

void expect(bool condition, const std::string& name) {
    if (!condition) {
        std::cerr << "FAIL " << name << "\n";
        ++g_failed;
    }
}

void expect_eq(const std::string& name, const std::string& actual, const std::string& expected) {
    if (actual != expected) {
        std::cerr << "FAIL " << name << "\nactual:   " << actual << "\nexpected: " << expected << "\n";
        ++g_failed;
    }
}

void expect_fixture(const std::string& name, const std::string& actual) {
    const std::string expected = read_file(fixture_dir() + name);
    expect(!expected.empty(), name + " fixture loaded");
    expect_eq(name, actual, expected);
}

memtree::HostView host() {
    memtree::HostView view;
    view.used_bytes = 40;
    view.total_bytes = 100;
    view.commit_used_bytes = 10;
    view.commit_total_bytes = 50;
    view.percent = 40;
    return view;
}

memtree::TopGroup group(
    std::string id,
    std::string name,
    std::uint64_t memory,
    std::optional<double> cpu,
    int children) {
    memtree::TopGroup item;
    item.id = std::move(id);
    item.name = std::move(name);
    item.category = "app";
    item.memory_bytes = memory;
    item.cpu_percent = cpu;
    item.child_count = children;
    return item;
}

memtree::HistorySample sample(std::int64_t seconds, std::uint64_t used, std::uint64_t total, bool cpu) {
    memtree::HistorySample row;
    row.timestamp_ms = seconds * 1000;
    row.used_bytes = used;
    row.total_bytes = total;
    row.total_known = true;
    row.mem_percent = 40;
    row.cpu_known = cpu;
    row.cpu_percent = cpu ? 1.5 : 0;
    return row;
}

void test_golden_envelopes() {
    expect_fixture("status.json", memtree::status_json(host(), kNow, kVersion, kNow));
    memtree::HostView rated = host();
    rated.cpu_percent = 12.34;
    expect(memtree::status_json(rated, kNow, kVersion, kNow).find("\"cpuPercent\":12.3") != std::string::npos, "cpu one decimal");
    expect(memtree::status_json(host(), kNow, kVersion, kNow).find("GB") == std::string::npos, "status has no GB");
    expect_fixture("version.json", memtree::version_json(kVersion, "0", kVersion, kNow));
    expect_fixture(
        "usage.json",
        memtree::failure_json("top", memtree::kErrorUsage, "--limit is not a memtree option. Use --count N. 0 means all.", kVersion, kNow));
    expect(memtree::failure_json("top", memtree::kErrorUsage, "nope", kVersion, kNow).find("\"data\"") == std::string::npos, "failure omits data");

    memtree::HistorySample row = sample(kNow, 40, 100, false);
    row.cpu_known = false;
    expect_fixture("history.json", memtree::history_json({row}, false, std::nullopt, 60, kVersion, kNow));

    auto alpha = group("a", "Alpha", 3000, 1.5, 1);
    auto beta = group("b", "Beta", 1000, 0.4, 2);
    const auto selected = memtree::select_top({alpha, beta}, false, 1, false);
    expect_fixture("top.json", memtree::top_json(selected, kVersion, kNow));

    memtree::TopMember helper;
    helper.pid = 42;
    helper.ppid = 7;
    helper.name = "Cursor Helper";
    helper.path = "C:\\Program Files\\Cursor\\Cursor.exe";
    helper.executable = "Cursor.exe";
    helper.user = "Alex";
    helper.memory_bytes = 400;
    helper.cpu_percent = 1;
    helper.started_unix_ms = 1700000000000;
    auto cursor = group("app:cursor", "Cursor", 500, 3.2, 1);
    cursor.members.push_back(helper);
    cursor.pids.push_back(42);
    const auto found = memtree::find_matches({cursor}, "cursor", false, 20);
    expect_fixture("find.json", memtree::find_json(found, "cursor", false, 20, kVersion, kNow));
    memtree::GroupSeries trend_series;
    trend_series.ids = {"app:cursor"};
    trend_series.names = {"Cursor"};
    const std::uint16_t centi[] = {150, 160, 0, 320};
    const bool valid[] = {true, true, false, true};
    const std::int64_t trend_since = (kNow - 900) * 1000LL;
    for (int index = 0; index < 4; ++index) {
        memtree::GroupSample sample;
        sample.timestamp_ms = trend_since + static_cast<std::int64_t>(index) * 300'000;
        sample.entries.push_back(memtree::GroupEntry{
            0, 1000ull + static_cast<std::uint64_t>(index) * 100, centi[index], valid[index]});
        trend_series.five.push_back(sample);
    }
    memtree::FindSeries view;
    view.series = &trend_series;
    view.missing = false;
    view.since_unix_s = kNow - 900;
    expect_fixture("find-trend.json", memtree::find_json(found, "cursor", false, 20, kVersion, kNow, view));
    memtree::GroupSeries hour = trend_series;
    hour.five.clear();
    for (int index = 0; index < 13; ++index) {
        memtree::GroupSample sample;
        sample.timestamp_ms = (kNow - 3600) * 1000LL + static_cast<std::int64_t>(index) * 300'000;
        sample.entries.push_back(memtree::GroupEntry{0, 10, 100, true});
        hour.five.push_back(sample);
    }
    memtree::FindSeries hour_view;
    hour_view.series = &hour;
    hour_view.missing = false;
    const std::string hour_json = memtree::find_json(found, "cursor", false, 20, kVersion, kNow, hour_view);
    expect(hour_json.find("\"since\":\"2025-11-30T01:44:21Z\"") != std::string::npos, "find trend defaults to 1h");
    expect(hour_json.find("\"trendAvailable\":true") != std::string::npos, "default window trend");
    memtree::GroupSeries recent;
    recent.ids = {"app:cursor"};
    recent.names = {"Cursor"};
    recent.five.push_back(memtree::GroupSample{});
    recent.five.back().timestamp_ms = kNow * 1000LL;
    recent.five.back().entries.push_back(memtree::GroupEntry{0, 10, 100, true});
    memtree::FindSeries short_view;
    short_view.series = &recent;
    short_view.missing = false;
    const std::string short_json = memtree::find_json(found, "cursor", false, 20, kVersion, kNow, short_view);
    expect(short_json.find("\"reason\":\"short\"") != std::string::npos, "short coverage");
    expect(short_json.find("\"trend\":null") != std::string::npos && short_json.find("\"trendAvailable\":true") == std::string::npos, "short buffer has no trend");
    expect(found.text.find("pid 42") != std::string::npos, "find text has pid");
    const auto missing = memtree::find_matches({cursor}, "missing", false, 20);
    expect(missing.code == 1, "find miss exit");
    expect_fixture("find-missing.json", memtree::find_json(missing, "missing", false, 20, kVersion, kNow));
    const auto by_pid = memtree::find_matches({cursor}, "42", false, 0);
    const std::string pid_json = memtree::find_json(by_pid, "42", false, 0, kVersion, kNow);
    expect(pid_json.find("\"kind\":\"group\"") != std::string::npos, "pid match group");
    expect(pid_json.find("\"kind\":\"process\"") != std::string::npos, "pid match process");
    expect(pid_json.find("\"path\"") == std::string::npos, "find omits path");

    expect_fixture("pressure.json", memtree::pressure_json(host(), kNow, std::nullopt, {}, kVersion, kNow));
    std::vector<memtree::HistorySample> peaks = {sample(500, 10, 100, true), sample(1500, 80, 100, true), sample(2000, 70, 100, true)};
    const auto window = memtree::pressure_window(peaks, {}, 1000);
    expect(window.size() == 2, "pressure window drops the early sample");
    expect_fixture("pressure-since.json", memtree::pressure_json(host(), kNow, 1000, window, kVersion, kNow));
    const std::string empty_peak = memtree::pressure_json(host(), kNow, 1000, {}, kVersion, kNow);
    expect(empty_peak.find("\"usedPeak\":null") != std::string::npos, "empty peak is null");
    expect(empty_peak.find("pressurePeak") == std::string::npos, "windows pressure omits pressurePeak");

    const auto update = memtree::success_json(
        "update-check",
        memtree::json::Value::object({
            {"current", memtree::json::Value::string(kVersion)},
            {"install", memtree::json::Value::string("other")},
            {"latest", memtree::json::Value::string("0.9.0")},
            {"status", memtree::json::Value::string("update_available")},
            {"url", memtree::json::Value::string("https://example.test/memtree")},
        }),
        kVersion,
        kNow);
    expect_fixture("update-available.json", update);
    expect_fixture(
        "update-failed.json",
        memtree::failure_json("update-check", memtree::kErrorNetwork, "Couldn't check for updates: timed out", kVersion, kNow));
}

void test_top_count_and_size() {
    std::vector<memtree::TopGroup> groups;
    for (int index = 1; index <= 22; ++index) {
        auto item = group("app:" + std::to_string(index), "App " + std::to_string(index), static_cast<std::uint64_t>(index) * 1000, 1.0, 1);
        memtree::TopMember member;
        member.pid = static_cast<std::uint32_t>(1000 + index);
        member.name = item.name;
        member.memory_bytes = item.memory_bytes;
        member.path = std::string(180, 'x');
        item.members.push_back(member);
        groups.push_back(std::move(item));
    }
    const auto limited = memtree::select_top(groups, false, 20, false);
    expect(limited.rows.size() == 21, "20 groups plus Other");
    expect(limited.rows.front().name == "App 22", "highest memory is first");
    expect(limited.rows.back().is_other, "last row is Other");
    expect(limited.rows.back().memory_bytes == 1000 + 2000, "Other sums the remainder");
    const std::string json = memtree::top_json(limited, kVersion, kNow);
    expect(json.find("\"members\"") == std::string::npos, "default top has no members");
    expect(json.find("\"isOther\":true") != std::string::npos, "Other flag");
    const auto whole = memtree::select_top(groups, false, 0, false);
    expect(whole.rows.size() == 22, "count 0 keeps every group");
    expect(memtree::top_json(whole, kVersion, kNow).find("\"isOther\":true") == std::string::npos, "count 0 omits Other");
    const auto with_members = memtree::select_top(groups, false, 1, true);
    const std::string member_json = memtree::top_json(with_members, kVersion, kNow);
    expect(member_json.find("\"members\"") != std::string::npos, "include members");
    expect(member_json.find("\"memoryBytes\":22000") != std::string::npos, "member bytes");

    std::vector<memtree::TopGroup> many;
    for (int index = 0; index < 400; ++index) {
        auto item = group("g" + std::to_string(index), "Group " + std::to_string(index), static_cast<std::uint64_t>(index + 1) * 1000, 0.5, 3);
        for (int child = 0; child < 4; ++child) {
            memtree::TopMember member;
            member.pid = static_cast<std::uint32_t>(index * 10 + child);
            member.name = "member";
            member.path = std::string(240, 'p');
            member.memory_bytes = 1000;
            item.members.push_back(member);
        }
        many.push_back(std::move(item));
    }
    const std::string compact = memtree::top_json(memtree::select_top(many, false, 20, false), kVersion, kNow);
    const std::string dumped = memtree::top_json(memtree::select_top(many, false, 0, true), kVersion, kNow);
    expect(compact.size() < 64 * 1024, "default top json stays under 64KB");
    expect(dumped.size() > compact.size() * 10, "members enlarge the payload");
}

void test_history_window() {
    std::vector<memtree::HistorySample> samples;
    for (int index = 0; index < 100; ++index) {
        samples.push_back(sample(index * 60, static_cast<std::uint64_t>(index), 100, index != 3));
    }
    const std::string text = memtree::history_text(samples, false, std::nullopt, 60, true);
    expect(text.find("100 samples") != std::string::npos, "history text stored count");
    int lines = 1;
    for (char character : text) {
        if (character == '\n') {
            ++lines;
        }
    }
    expect(lines == 61, "history text defaults to 60 rows");
    const auto defaults = memtree::select_history(samples, std::nullopt, 60);
    expect(defaults.stored_count == 100 && defaults.rows.size() == 60, "history json window");
    expect(defaults.rows.front().used_bytes == 40 && defaults.rows.back().used_bytes == 99, "history keeps the newest");
    const auto since = memtree::select_history(samples, 90 * 60, 60);
    expect(since.rows.size() == 10 && since.rows.front().used_bytes == 90, "since then count");
    const auto capped = memtree::select_history(samples, 90 * 60, 3);
    expect(capped.rows.size() == 3 && capped.rows.front().used_bytes == 97 && capped.rows.back().used_bytes == 99, "count caps the since window");
    const auto all = memtree::select_history(samples, 90 * 60, 0);
    expect(all.requested_count == 0 && all.rows.size() == 10, "count 0 keeps the window");
    const std::string quiet = memtree::history_json({samples[3]}, false, std::nullopt, 0, kVersion, kNow);
    expect(quiet.find("\"cpuPercent\":null") != std::string::npos, "unknown cpu is null");
    const std::string empty = memtree::history_text(samples, false, 10'000'000, 60, true);
    expect(empty.find("No samples in that window.") != std::string::npos, "empty since window");
    const std::string none = memtree::history_text({}, true, std::nullopt, 60, true);
    expect(none.find("No history yet.") != std::string::npos, "empty history");
}

void test_parser() {
    const auto counted = memtree::parse_cli({"top", "--count", "0", "--include-members"}, kNow);
    expect(counted.command == memtree::CliCommand::Top && counted.count == 0 && counted.include_members, "top count 0");
    const auto history = memtree::parse_cli({"history", "--1m", "--since", "1h", "--count", "60"}, 10000);
    expect(history.command == memtree::CliCommand::History && !history.five_minute, "history bucket");
    expect(history.since_unix_s == 10000 - 3600 && history.count == 60, "since 1h");
    const auto absolute = memtree::parse_cli({"pressure", "--since", "2026-11-30T00:00:00Z"}, kNow);
    expect(absolute.since_unix_s == 1795996800, "absolute since");
    const auto offset = memtree::parse_since("2026-11-30T09:00:00+09:00", kNow);
    expect(offset == 1795996800, "since offset");
    const auto find = memtree::parse_cli({"--json", "find", "Cursor", "--count", "0"}, kNow);
    expect(find.json && find.command == memtree::CliCommand::Find && find.query == "Cursor" && find.count == 0, "json before command");
    const auto after = memtree::parse_cli({"status", "--json"}, kNow);
    expect(after.json && after.command == memtree::CliCommand::Status, "json after command");
    const auto bad_count = memtree::parse_cli({"status", "--count", "1"}, kNow);
    expect(bad_count.command == memtree::CliCommand::Error && bad_count.message.find("not valid") != std::string::npos, "count on status");
    const auto negative = memtree::parse_cli({"top", "--count", "-1"}, kNow);
    expect(negative.command == memtree::CliCommand::Error && negative.json_command == "top", "negative count");
    for (const char* flag : {"--limit", "--all", "--top", "--limit=10"}) {
        const auto rejected = memtree::parse_cli({"top", flag}, kNow);
        expect(rejected.command == memtree::CliCommand::Error && rejected.json_command == "top", std::string("reject ") + flag);
    }
    const auto missing = memtree::parse_cli({"find"}, kNow);
    expect(missing.command == memtree::CliCommand::Error && missing.message.find("name or PID") != std::string::npos, "find needs a query");
    const auto history_missing = memtree::parse_cli({"history"}, kNow);
    expect(history_missing.message.find("--1m or --5m") != std::string::npos, "history needs a bucket");
    const auto group = memtree::parse_cli({"top", "--group", "Chrome"}, kNow);
    expect(group.command == memtree::CliCommand::Error, "no top --group");
    const auto tree = memtree::parse_cli({"tree"}, kNow);
    expect(tree.command == memtree::CliCommand::Error, "no tree");
    const auto stop = memtree::parse_cli({"stop"}, kNow);
    expect(stop.command == memtree::CliCommand::Error, "no stop");
    const memtree::ParsedCli usage = memtree::parse_cli({"--json", "nope"}, kNow);
    expect(usage.json && usage.json_command == "unknown", "unknown json command");
    const std::string envelope = memtree::failure_json(usage.json_command, memtree::kErrorUsage, usage.message, kVersion, kNow);
    expect(envelope.find("\"ok\":false") != std::string::npos && envelope.find("\"code\":\"usage\"") != std::string::npos, "usage envelope");
    const std::string help = memtree::cli_help_text();
    expect(help.find("--count") != std::string::npos, "help mentions count");
    expect(help.find("data.status") != std::string::npos, "help explains update exit");
    expect(help.find("--include-members") != std::string::npos, "help mentions members");
    expect(help.find("history") != std::string::npos && help.find("pressure") != std::string::npos, "help mentions new commands");
}

void test_ipc_and_codec() {
    memtree::IpcQuery query;
    query.command = memtree::CliCommand::Find;
    query.json = true;
    query.count = 0;
    query.query = "Cursor Helper";
    const std::string line = memtree::format_ipc_query(query);
    const auto parsed = memtree::parse_ipc_query(line);
    expect(parsed && parsed->query == "Cursor Helper" && parsed->json && parsed->count == 0, "ipc find roundtrip");
    const auto legacy = memtree::parse_ipc_query("top cpu");
    expect(legacy && legacy->command == memtree::CliCommand::Top && legacy->cpu && !legacy->json, "legacy top cpu");
    expect(!memtree::parse_ipc_query("open mem"), "open is not a data query");
    const std::string packed = memtree::pack_ipc_result(1, "{\"ok\":false}\n");
    const auto unpacked = memtree::unpack_ipc_result(packed);
    expect(unpacked && unpacked->code == 1 && unpacked->body.find("ok") != std::string::npos, "ipc result code");
    expect(!memtree::unpack_ipc_result("OK\n"), "open reply is not a coded result");

    std::vector<unsigned char> mtw1 = {
        'M', 'T', 'W', '1', 1, 0, 1, 0, 0, 0, 0, 0,
        0x60, 0xea, 0, 0, 0, 0, 0, 0,
        123, 0, 0, 0, 0, 0, 0, 0,
        40, 0, 150, 0, 1, 0, 0, 0,
    };
    const auto decoded = memtree::decode_history(mtw1.data(), mtw1.size());
    expect(decoded && decoded->one.size() == 1 && !decoded->one[0].total_known, "mtw1 has no total");
    expect(decoded && decoded->one[0].used_bytes == 123 && decoded->one[0].cpu_known, "mtw1 cpu");
    expect(decoded && decoded->one[0].cpu_percent > 1.49 && decoded->one[0].cpu_percent < 1.51, "mtw1 cpu value");
    if (decoded) {
        expect_fixture("history-mtw1.json", memtree::history_json(decoded->one, true, std::nullopt, 0, kVersion, kNow));
    }

    memtree::HistoryRings rings;
    rings.one.push_back(sample(60, 50, 80, true));
    rings.five.push_back(sample(300, 40, 80, false));
    rings.five.back().cpu_known = false;
    const auto encoded = memtree::encode_mtw2(rings);
    expect(encoded.size() >= 4 && encoded[0] == 'M' && encoded[3] == '2', "mtw2 magic");
    const auto round = memtree::decode_history(encoded.data(), encoded.size());
    expect(round && round->one.size() == 1 && round->five.size() == 1, "mtw2 counts");
    expect(round && round->one[0].total_known && round->one[0].total_bytes == 80 && round->one[0].used_bytes == 50, "mtw2 total");
    expect(round && !round->five[0].cpu_known, "mtw2 unknown cpu");
    expect(!memtree::decode_history(encoded.data(), 8), "truncated history fails");

    memtree::HistoryRings stale = rings;
    stale.one.push_back(sample(10, 1, 80, true));
    const std::int64_t now_ms = 60 * 1000 + memtree::kHistoryDayMs;
    memtree::trim_history(stale, now_ms);
    expect(stale.one.size() == 1 && stale.one[0].used_bytes == 50, "trim keeps the fresh sample");
}

}  // namespace

int main() {
    test_golden_envelopes();
    test_top_count_and_size();
    test_history_window();
    test_parser();
    test_ipc_and_codec();
    if (g_failed != 0) {
        std::cerr << g_failed << " failed\n";
        return 1;
    }
    std::cout << "cli_contract_test ok\n";
    return 0;
}
