#include "cli_contract.h"
#include "groups_codec.h"
#include "series_analysis.h"
#include "version.h"

#include <cmath>
#include <fstream>
#include <iostream>
#include <optional>
#include <string>
#include <vector>

namespace {

int g_failed = 0;
constexpr std::int64_t kNow = 1764470661;
constexpr const char* kVersion = MEMTREE_VERSION_STRING;
constexpr std::uint64_t kMb = 1024ull * 1024ull;
constexpr std::uint64_t kGb = 1024ull * kMb;
constexpr std::int64_t kStart = 1700000000000LL;
constexpr std::int64_t kMinute = 60000;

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

void expect_i64(const std::string& name, std::int64_t actual, std::int64_t expected) {
    if (actual != expected) {
        std::cerr << "FAIL " << name << " actual " << actual << " expected " << expected << "\n";
        ++g_failed;
    }
}

void expect_u64(const std::string& name, std::uint64_t actual, std::uint64_t expected) {
    if (actual != expected) {
        std::cerr << "FAIL " << name << " actual " << actual << " expected " << expected << "\n";
        ++g_failed;
    }
}

void expect_near(const std::string& name, double actual, double expected) {
    if (!(std::fabs(actual - expected) < 0.001)) {
        std::cerr << "FAIL " << name << " actual " << actual << " expected " << expected << "\n";
        ++g_failed;
    }
}

memtree::GroupEntry entry(int index, std::uint64_t memory, int cpu, bool valid) {
    memtree::GroupEntry item;
    item.id_index = static_cast<std::uint16_t>(index);
    item.memory_bytes = memory;
    item.cpu_centi = static_cast<std::uint16_t>(cpu);
    item.cpu_valid = valid;
    return item;
}

memtree::GroupSample sample(std::int64_t timestamp, std::vector<memtree::GroupEntry> entries) {
    memtree::GroupSample row;
    row.timestamp_ms = timestamp;
    row.entries = std::move(entries);
    return row;
}

memtree::SeriesHostSample host(std::int64_t timestamp, std::uint64_t used, std::optional<double> cpu = 10) {
    memtree::SeriesHostSample row;
    row.timestamp_ms = timestamp;
    row.used_bytes = used;
    row.total_bytes = 8 * kGb;
    row.cpu_percent = cpu;
    return row;
}

memtree::SeriesQuery query(std::int64_t since, std::int64_t now, int count, bool cpu = false) {
    memtree::SeriesQuery out;
    out.one_minute_enabled = true;
    out.since_ms = since;
    out.now_ms = now;
    out.count = count;
    out.cpu = cpu;
    return out;
}

memtree::SeriesHostRings flat_host(int count, std::int64_t step = kMinute) {
    memtree::SeriesHostRings rings;
    for (int index = 0; index < count; ++index) {
        rings.one.push_back(host(kStart + static_cast<std::int64_t>(index) * step, 4 * kGb));
    }
    return rings;
}

memtree::GroupSeries leak_series() {
    const int oscillation[] = {100, 500, 110, 490, 120, 480, 130, 470, 140, 460, 150, 450, 164};
    memtree::GroupSeries series;
    series.ids = {"app:browser", "app:editor", "app:mail", "app:player", "app:notes"};
    series.names = {"Browser", "Editor", "Mail", "Player", "Notes"};
    for (int index = 0; index < 13; ++index) {
        const std::uint64_t browser = 100 * kMb + static_cast<std::uint64_t>(index) * 7000000ull;
        const std::uint64_t editor = 100 * kMb + static_cast<std::uint64_t>(index) * 6000000ull;
        const std::uint64_t mail = index < 12 ? 100 * kMb : 100 * kMb + 200 * kMb;
        std::vector<memtree::GroupEntry> entries = {
            entry(0, browser, 0, false),
            entry(1, editor, 0, false),
            entry(2, mail, 0, false),
            entry(3, static_cast<std::uint64_t>(oscillation[index]) * kMb, 0, false),
        };
        if (index == 0 || index == 12) {
            entries.push_back(entry(4, index == 0 ? 100 * kMb : 400 * kMb, 0, false));
        }
        series.one.push_back(sample(kStart + static_cast<std::int64_t>(index) * kMinute, std::move(entries)));
    }
    return series;
}

memtree::GroupSeries oscillation_series() {
    const int oscillation[] = {100, 500, 110, 490, 120, 480, 130, 470, 140, 460, 150, 450, 164};
    memtree::GroupSeries series;
    series.ids = {"app:player"};
    series.names = {"Player"};
    for (int index = 0; index < 13; ++index) {
        series.one.push_back(sample(
            kStart + static_cast<std::int64_t>(index) * kMinute,
            {entry(0, static_cast<std::uint64_t>(oscillation[index]) * kMb, 0, false)}));
    }
    return series;
}

memtree::GroupSeries diff_series() {
    memtree::GroupSeries series;
    series.ids = {"app:editor", "app:browser", "app:mail", "app:player"};
    series.names = {"Editor", "Browser", "Mail", "Player"};
    series.one.push_back(sample(kStart, {
        entry(0, 500 * kMb, 100, true),
        entry(1, 200 * kMb, 1000, true),
        entry(2, 40 * kMb, 0, false),
    }));
    series.one.push_back(sample(kStart + kMinute, {entry(0, 400 * kMb, 100, true)}));
    series.one.push_back(sample(kStart + 2 * kMinute, {
        entry(0, 100 * kMb, 100, true),
        entry(1, 300 * kMb, 1250, true),
        entry(3, 80 * kMb, 400, true),
    }));
    return series;
}

memtree::GroupSeries spike_series() {
    memtree::GroupSeries series;
    series.ids = {"app:browser"};
    series.names = {"Browser"};
    for (int index = 0; index < 20; ++index) {
        const std::uint64_t memory = index == 16 ? kGb + 1200 * kMb : kGb;
        const int cpu = index == 10 ? 4000 : 200;
        series.one.push_back(sample(kStart + static_cast<std::int64_t>(index) * kMinute, {entry(0, memory, cpu, true)}));
    }
    return series;
}

memtree::SeriesHostRings spike_host() {
    memtree::SeriesHostRings rings;
    for (int index = 0; index < 20; ++index) {
        const std::uint64_t used = index == 16 ? 4 * kGb + 1536 * kMb : 4 * kGb;
        std::optional<double> cpu = index == 8 ? std::nullopt : std::optional<double>(index == 10 ? 80 : 10);
        rings.one.push_back(host(kStart + static_cast<std::int64_t>(index) * kMinute, used, cpu));
    }
    return rings;
}

void test_leak_classification() {
    const memtree::GroupSeries series = leak_series();
    const memtree::LeakReport report =
        memtree::leak_report(&series, flat_host(13), query(kStart, kStart + 12 * kMinute, 10));
    expect(std::string(report.coverage.resolution) == "1m", "leak resolution");
    expect(std::string(report.coverage.status) == "full", "leak full");
    expect(!report.note, "leak has no note");
    expect(report.suspects.size() == 2, "two leak suspects");
    if (report.suspects.size() == 2) {
        expect(report.suspects[0].id == "app:browser" && report.suspects[1].id == "app:editor", "leak order");
        expect(report.suspects[0].name == "Browser", "browser name");
        expect_u64("browser start", report.suspects[0].memory_start, 100 * kMb);
        expect_u64("browser end", report.suspects[0].memory_end, 100 * kMb + 84000000ull);
        expect_i64("browser delta", report.suspects[0].memory_delta, 84000000);
        expect_i64("browser slope", report.suspects[0].slope_bytes_per_hour, 420000000);
        expect_near("browser share", report.suspects[0].monotonic_share, 1);
        expect(report.suspects[0].spearman_rho && std::fabs(*report.suspects[0].spearman_rho - 1) < 0.001, "browser rho");
        expect(report.suspects[0].confidence == "high" && report.suspects[0].sample_count == 13, "browser high");
        expect_i64("editor slope", report.suspects[1].slope_bytes_per_hour, 360000000);
        expect(report.suspects[1].confidence == "high", "editor high");
    }
}

void test_eleven_samples_are_not_a_leak() {
    memtree::GroupSeries series;
    series.ids = {"app:brief"};
    series.names = {"Brief"};
    for (int index = 0; index < 11; ++index) {
        series.one.push_back(sample(
            kStart + static_cast<std::int64_t>(index) * kMinute,
            {entry(0, 100 * kMb + static_cast<std::uint64_t>(index) * 8000000ull, 0, false)}));
    }
    const memtree::LeakReport report =
        memtree::leak_report(&series, {}, query(kStart, kStart + 10 * kMinute, 0));
    expect(report.suspects.empty(), "eleven samples are not a suspect");
    expect(std::string(report.coverage.status) == "full" && !report.note, "eleven samples stay quiet");
}

void test_five_minute_ring() {
    memtree::GroupSeries series;
    series.ids = {"app:steady", "app:brief"};
    series.names = {"Steady", "Brief"};
    for (int index = 0; index < 8; ++index) {
        std::vector<memtree::GroupEntry> entries = {
            entry(0, 100 * kMb + static_cast<std::uint64_t>(index) * 10 * kMb, 0, false)};
        if (index < 5) {
            entries.push_back(entry(1, 50 * kMb + static_cast<std::uint64_t>(index) * 40 * kMb, 0, false));
        }
        series.five.push_back(sample(kStart + static_cast<std::int64_t>(index) * 300000, std::move(entries)));
    }
    const memtree::LeakReport report = memtree::leak_report(
        &series,
        flat_host(8, 300000),
        query(kStart, kStart + 7 * 300000, 0));
    expect(std::string(report.coverage.resolution) == "5m", "five minute resolution");
    expect(report.suspects.size() == 1 && report.suspects[0].id == "app:steady", "steady only");
    if (!report.suspects.empty()) {
        expect(report.suspects[0].confidence == "high" && report.suspects[0].sample_count == 8, "steady high");
    }
}

void test_notes() {
    const std::int64_t tail = kStart + memtree::kGroupSeriesDayMs;
    memtree::GroupSeries short_series;
    short_series.ids = {"app:browser"};
    short_series.names = {"Browser"};
    short_series.one.push_back(sample(tail - kMinute, {entry(0, 100 * kMb, 0, false)}));
    short_series.one.push_back(sample(tail, {entry(0, 400 * kMb, 0, false)}));
    const memtree::LeakReport short_report =
        memtree::leak_report(&short_series, {}, query(tail - memtree::kGroupSeriesDayMs, tail, 10));
    expect(short_report.suspects.empty(), "short window has no suspect");
    expect(short_report.coverage.reason != nullptr && std::string(short_report.coverage.reason) == "short", "short reason");
    expect(short_report.note && *short_report.note == memtree::kShortHistoryNote, "short note");

    memtree::SeriesHostRings rising;
    rising.one.push_back(host(kStart, 4 * kGb));
    rising.one.push_back(host(kStart + 12 * kMinute, 4 * kGb + 200 * kMb));
    const memtree::GroupSeries oscillating = oscillation_series();
    const memtree::LeakReport report =
        memtree::leak_report(&oscillating, rising, query(kStart, kStart + 12 * kMinute, 10));
    expect(std::string(report.coverage.status) == "full" && report.suspects.empty(), "oscillation is not a leak");
    expect(report.note && *report.note == memtree::kHostRiseNote, "host rise note");
}

void test_diff() {
    const memtree::GroupSeries series = diff_series();
    const memtree::DiffReport report = memtree::diff_report(&series, query(kStart, kStart + 2 * kMinute, 20));
    expect(report.groups.size() == 4, "four diff rows");
    if (report.groups.size() == 4) {
        expect(
            report.groups[0].id == "app:editor" && report.groups[1].id == "app:browser" && report.groups[2].id == "app:mail"
                && report.groups[3].id == "app:player",
            "diff order");
        expect_i64("editor delta", report.groups[0].memory_delta.value_or(0), -static_cast<std::int64_t>(400 * kMb));
        expect(!report.groups[0].appeared && !report.groups[0].disappeared, "editor stayed");
        const memtree::DiffGroup& player = report.groups[3];
        expect(!player.memory_before && !player.memory_delta && !player.cpu_before && !player.cpu_delta, "player before is null");
        expect_u64("player after", player.memory_after.value_or(0), 80 * kMb);
        expect(player.appeared && !player.disappeared, "player appeared");
        const memtree::DiffGroup& mail = report.groups[2];
        expect(!mail.memory_after && !mail.memory_delta && mail.disappeared && !mail.appeared, "mail disappeared");
    }
    expect(report.count == 20 && std::string(report.coverage.status) == "full", "diff count and coverage");
    const memtree::DiffReport cpu = memtree::diff_report(&series, query(kStart, kStart + 2 * kMinute, 1, true));
    expect(cpu.groups.size() == 1 && cpu.groups[0].id == "app:browser", "cpu sort keeps browser");
    if (!cpu.groups.empty() && cpu.groups[0].cpu_delta) {
        expect_near("browser cpu delta", *cpu.groups[0].cpu_delta, 2.5);
    }
}

void test_empty_diff() {
    memtree::SeriesQuery missing = query(kStart, kStart + kMinute, 20);
    missing.missing = true;
    const memtree::DiffReport report = memtree::diff_report(nullptr, missing);
    expect(report.groups.empty() && !report.from_ms, "empty diff");
    expect(std::string(report.coverage.status) == "none", "missing status");
    expect(report.coverage.reason != nullptr && std::string(report.coverage.reason) == "missing", "missing reason");
    expect(report.note && *report.note == memtree::kShortHistoryNote, "empty diff note");
}

void test_spike() {
    const memtree::GroupSeries series = spike_series();
    const memtree::SpikeReport report =
        memtree::spike_report(&series, spike_host(), query(kStart, kStart + 19 * kMinute, 10));
    expect(std::string(report.coverage.resolution) == "1m", "spike resolution");
    expect(report.events.size() == 2, "two spike events");
    if (report.events.size() == 2) {
        const memtree::SpikeEvent& cpu = report.events[0];
        const memtree::SpikeEvent& memory = report.events[1];
        expect(cpu.metric == memtree::SpikeMetric::Cpu && memory.metric == memtree::SpikeMetric::Memory, "spike order");
        expect_i64("cpu time", cpu.timestamp_ms, kStart + 10 * kMinute);
        expect_near("cpu before", cpu.before_cpu.value_or(0), 10);
        expect_near("cpu after", cpu.after_cpu.value_or(0), 80);
        expect_near("cpu delta", cpu.delta_cpu.value_or(0), 70);
        expect(cpu.groups.size() == 1 && cpu.groups[0].id == "app:browser", "cpu cause");
        if (!cpu.groups.empty()) {
            expect_near("group cpu", cpu.groups[0].cpu_delta.value_or(0), 38);
        }
        expect_near("unexplained cpu", cpu.unexplained_cpu.value_or(0), 32);
        expect(!cpu.unexplained_bytes, "cpu event has no byte remainder");
        expect_i64("memory time", memory.timestamp_ms, kStart + 16 * kMinute);
        expect_u64("memory before", memory.before_bytes.value_or(0), 4 * kGb);
        expect_u64("memory after", memory.after_bytes.value_or(0), 4 * kGb + 1536 * kMb);
        expect_i64("memory delta", memory.delta_bytes.value_or(0), static_cast<std::int64_t>(1536 * kMb));
        expect(memory.groups.size() == 1 && memory.groups[0].id == "app:browser", "memory cause");
        if (!memory.groups.empty()) {
            expect_i64("group memory", memory.groups[0].memory_delta.value_or(0), static_cast<std::int64_t>(1200 * kMb));
        }
        expect_i64("unexplained bytes", memory.unexplained_bytes.value_or(0), static_cast<std::int64_t>(336 * kMb));
        expect(!memory.unexplained_cpu, "memory event has no cpu remainder");
    }
    bool saw_null = false;
    for (const memtree::SpikeEvent& event : report.events) {
        if (event.timestamp_ms == kStart + 8 * kMinute) {
            saw_null = true;
        }
    }
    expect(!saw_null, "null cpu is not an event");
}

void test_spike_merge() {
    memtree::SeriesHostRings plateau;
    for (int index = 0; index < 15; ++index) {
        plateau.one.push_back(host(kStart + static_cast<std::int64_t>(index) * kMinute, 4 * kGb));
    }
    for (int index = 15; index <= 17; ++index) {
        plateau.one.push_back(host(kStart + static_cast<std::int64_t>(index) * kMinute, 6 * kGb));
    }
    memtree::SeriesQuery missing = query(kStart, kStart + 17 * kMinute, 0);
    missing.missing = true;
    const memtree::SpikeReport flat = memtree::spike_report(nullptr, plateau, missing);
    expect(flat.events.size() == 1, "plateau is one event");
    if (!flat.events.empty()) {
        expect_i64("plateau time", flat.events[0].timestamp_ms, kStart + 15 * kMinute);
        expect_i64("plateau delta", flat.events[0].delta_bytes.value_or(0), static_cast<std::int64_t>(2 * kGb));
        expect(flat.events[0].groups.empty(), "plateau has no groups");
        expect_i64("plateau remainder", flat.events[0].unexplained_bytes.value_or(0), static_cast<std::int64_t>(2 * kGb));
    }

    memtree::SeriesHostRings rising;
    for (int index = 0; index < 15; ++index) {
        rising.one.push_back(host(kStart + static_cast<std::int64_t>(index) * kMinute, 4 * kGb));
    }
    rising.one.push_back(host(kStart + 15 * kMinute, 6 * kGb));
    rising.one.push_back(host(kStart + 17 * kMinute, 7 * kGb));
    missing.count = 10;
    const memtree::SpikeReport peak = memtree::spike_report(nullptr, rising, missing);
    expect(peak.events.size() == 1, "rising merge is one event");
    if (!peak.events.empty()) {
        expect_i64("peak time", peak.events[0].timestamp_ms, kStart + 17 * kMinute);
        expect_u64("peak before", peak.events[0].before_bytes.value_or(0), 4 * kGb);
        expect_u64("peak after", peak.events[0].after_bytes.value_or(0), 7 * kGb);
        expect_i64("peak delta", peak.events[0].delta_bytes.value_or(0), static_cast<std::int64_t>(3 * kGb));
    }
}

void test_parser() {
    const auto diff = memtree::parse_cli({"--json", "diff", "--cpu", "--count", "0", "--since", "30m"}, 10000);
    expect(
        diff.json && diff.command == memtree::CliCommand::Diff && diff.cpu && diff.count == 0
            && diff.since_unix_s == 10000 - 1800,
        "diff flags");
    const auto leak = memtree::parse_cli({"leak"}, 10000);
    expect(leak.command == memtree::CliCommand::Leak && !leak.count && !leak.since_unix_s, "leak defaults stay unset");
    const auto spike = memtree::parse_cli({"spike", "--since", "6h", "--count", "3"}, kNow);
    expect(
        spike.command == memtree::CliCommand::Spike && spike.count == 3 && spike.since_unix_s == kNow - 6 * 3600,
        "spike flags");
    const std::string help = memtree::cli_help_text();
    expect(help.find("memtree diff") != std::string::npos, "help diff");
    expect(help.find("memtree leak") != std::string::npos, "help leak");
    expect(help.find("memtree spike") != std::string::npos, "help spike");
    const auto rejected = memtree::parse_cli({"diff", "--limit", "10"}, 10000);
    expect(rejected.command == memtree::CliCommand::Error, "diff rejects --limit");
    const auto named = memtree::parse_cli({"--json", "leak", "--count"}, 10000);
    expect(named.command == memtree::CliCommand::Error && named.json_command == "leak", "leak keeps its command name");
    expect(memtree::resolved_count(leak) == 10, "leak count default");
    expect(memtree::resolved_since(memtree::CliCommand::Diff, std::nullopt, 10000) == 10000 - 3600, "diff since default");
    memtree::IpcQuery ipc;
    ipc.command = memtree::CliCommand::Diff;
    ipc.cpu = true;
    ipc.count = 0;
    ipc.since_unix_s = 8200;
    const auto round = memtree::parse_ipc_query(memtree::format_ipc_query(ipc));
    expect(round && round->command == memtree::CliCommand::Diff && round->cpu && round->count == 0 && round->since_unix_s == 8200, "ipc diff");
}

void test_groups_round_trip() {
    memtree::GroupSeries series;
    series.ids = {"app:browser"};
    series.names = {"Browser"};
    series.one.push_back(sample(kStart, {entry(0, 100 * kMb, 100, true)}));
    series.one.push_back(sample(kStart + kMinute, {entry(0, 180 * kMb, 100, true)}));
    const auto bytes = memtree::encode_groups(series);
    expect(bytes.has_value(), "groups encode");
    if (!bytes) {
        return;
    }
    const auto decoded = memtree::decode_groups(bytes->data(), bytes->size());
    expect(decoded.has_value(), "groups decode");
    if (!decoded) {
        return;
    }
    const memtree::DiffReport report =
        memtree::diff_report(&*decoded, query(kStart, kStart + kMinute, 20));
    expect(report.groups.size() == 1 && report.groups[0].name == "Browser", "decoded diff name");
    if (!report.groups.empty()) {
        expect_i64("decoded delta", report.groups[0].memory_delta.value_or(0), static_cast<std::int64_t>(80 * kMb));
        expect(!report.groups[0].appeared, "decoded group stayed");
    }
    const std::string text = memtree::diff_text(report);
    expect(text.find("Browser") != std::string::npos && text.find("+80MB") != std::string::npos, "diff text");
}

void test_goldens() {
    const memtree::GroupSeries diff = diff_series();
    const memtree::GroupSeries leak = leak_series();
    const memtree::GroupSeries spike = spike_series();
    const std::string diff_body = memtree::diff_json(
        memtree::diff_report(&diff, query(kStart, kStart + 2 * kMinute, 20)),
        kVersion,
        kNow);
    const std::string leak_body = memtree::leak_json(
        memtree::leak_report(&leak, flat_host(13), query(kStart, kStart + 12 * kMinute, 10)),
        kVersion,
        kNow);
    const std::string spike_body = memtree::spike_json(
        memtree::spike_report(&spike, spike_host(), query(kStart, kStart + 19 * kMinute, 10)),
        kVersion,
        kNow);
    auto check = [](const std::string& name, const std::string& actual) {
        const std::string expected = read_file(fixture_dir() + name);
        expect(!expected.empty(), name + " fixture loaded");
        expect_eq(name, actual, expected);
    };
    check("diff.json", diff_body);
    check("leak.json", leak_body);
    check("spike.json", spike_body);
}

}  // namespace

int main() {
    test_leak_classification();
    test_eleven_samples_are_not_a_leak();
    test_five_minute_ring();
    test_notes();
    test_diff();
    test_empty_diff();
    test_spike();
    test_spike_merge();
    test_parser();
    test_groups_round_trip();
    test_goldens();
    if (g_failed != 0) {
        std::cerr << g_failed << " failed\n";
        return 1;
    }
    std::cout << "series analysis ok\n";
    return 0;
}
