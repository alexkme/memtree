#include "groups_codec.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

namespace {

int g_failed = 0;

std::string fixture_dir() {
    const std::string file = __FILE__;
    const auto slash = file.find_last_of("/\\");
    return file.substr(0, slash) + "/fixtures/";
}

void expect(bool condition, const std::string& name) {
    if (!condition) {
        std::cerr << "FAIL " << name << "\n";
        ++g_failed;
    }
}

std::vector<unsigned char> load_hex(const std::string& path) {
    std::ifstream input(path);
    std::vector<unsigned char> bytes;
    std::string token;
    char character = 0;
    while (input.get(character)) {
        if (character == ' ' || character == '\n' || character == '\r' || character == '\t') {
            continue;
        }
        const char pair[3] = {character, 0, 0};
        if (!input.get(character)) {
            return {};
        }
        const std::string hex = std::string(pair) + character;
        char* end = nullptr;
        const unsigned long value = std::strtoul(hex.c_str(), &end, 16);
        if (end == nullptr || *end != '\0') {
            return {};
        }
        bytes.push_back(static_cast<unsigned char>(value));
    }
    return bytes;
}

memtree::GroupObservation group(const char* id, std::uint64_t memory, double cpu, bool known) {
    memtree::GroupObservation item;
    item.id = id;
    item.name = id;
    item.memory_bytes = memory;
    item.cpu_percent = cpu;
    item.cpu_known = known;
    return item;
}

std::vector<std::string> ids_of(const std::vector<memtree::GroupObservation>& picked) {
    std::vector<std::string> ids;
    for (const auto& item : picked) {
        ids.push_back(item.id);
    }
    return ids;
}

void expect_ids(const std::string& name, const std::vector<std::string>& actual, const std::vector<std::string>& expected) {
    expect(actual == expected, name);
    if (actual != expected) {
        std::cerr << "  actual:";
        for (const auto& id : actual) {
            std::cerr << " " << id;
        }
        std::cerr << "\n  expected:";
        for (const auto& id : expected) {
            std::cerr << " " << id;
        }
        std::cerr << "\n";
    }
}

memtree::GroupSeries golden_series() {
    memtree::GroupSeries series;
    series.ids = {"app:Notes.app", "proc:WindowServer"};
    series.names = {"Notes", "WindowServer"};
    memtree::GroupSample one;
    one.timestamp_ms = 1700000000000LL;
    one.entries.push_back(memtree::GroupEntry{0, 33554432, 150, true});
    one.entries.push_back(memtree::GroupEntry{1, 20971520, 0, false});
    memtree::GroupSample five;
    five.timestamp_ms = 1700000300000LL;
    five.entries.push_back(memtree::GroupEntry{0, 34603008, 175, true});
    series.one.push_back(one);
    series.five.push_back(five);
    return series;
}

memtree::GroupSample minute(std::int64_t timestamp, std::vector<memtree::GroupEntry> entries) {
    memtree::GroupSample sample;
    sample.timestamp_ms = timestamp;
    sample.entries = std::move(entries);
    return sample;
}

memtree::GroupSeries sized_series(int one_count, int five_count, int entries_per_sample) {
    memtree::GroupSeries series;
    for (int index = 0; index < 64; ++index) {
        char id[32];
        char name[32];
        std::snprintf(id, sizeof id, "app:Group%04d.app", index);
        std::snprintf(name, sizeof name, "Group %04d", index);
        series.ids.emplace_back(id);
        series.names.emplace_back(name);
    }
    const std::int64_t now = 1700000000000LL;
    auto fill = [&](std::vector<memtree::GroupSample>& out, int count, std::int64_t step) {
        for (int sample_index = 0; sample_index < count; ++sample_index) {
            memtree::GroupSample sample;
            sample.timestamp_ms = now - static_cast<std::int64_t>(count - 1 - sample_index) * step;
            for (int entry_index = 0; entry_index < entries_per_sample; ++entry_index) {
                memtree::GroupEntry entry;
                entry.id_index = static_cast<std::uint16_t>((sample_index + entry_index) % 64);
                entry.memory_bytes = (32ull + static_cast<std::uint64_t>(entry_index)) << 20;
                entry.cpu_valid = entry_index % 5 != 0;
                entry.cpu_centi = entry.cpu_valid ? static_cast<std::uint16_t>(100 + entry_index * 10) : 0;
                sample.entries.push_back(entry);
            }
            out.push_back(std::move(sample));
        }
    };
    fill(series.one, one_count, memtree::kGroupSeriesMinuteMs);
    fill(series.five, five_count, memtree::kGroupSeriesFiveMs);
    return series;
}

}  // namespace

int main() {
    const auto golden_bytes = load_hex(fixture_dir() + "groups-mgp1.hex");
    expect(golden_bytes.size() == 130, "golden fixture is 130 bytes");
    const auto encoded = memtree::encode_groups(golden_series());
    expect(encoded.has_value() && *encoded == golden_bytes, "encode matches golden hex");
    const auto decoded = memtree::decode_groups(golden_bytes.data(), golden_bytes.size());
    expect(decoded.has_value(), "golden decodes");
    if (decoded) {
        expect(decoded->ids.size() == 2 && decoded->ids[0] == "app:Notes.app", "golden id 0");
        expect(decoded->names[1] == "WindowServer", "golden name 1");
        expect(decoded->one.size() == 1 && decoded->one[0].entries.size() == 2, "golden one-minute entries");
        expect(decoded->one[0].entries[0].cpu_valid && decoded->one[0].entries[0].cpu_centi == 150, "golden cpu");
        expect(!decoded->one[0].entries[1].cpu_valid && decoded->one[0].entries[1].cpu_centi == 0, "golden missing cpu");
        expect(decoded->one[0].entries[1].memory_bytes == 20971520, "golden memory");
        expect(decoded->five[0].timestamp_ms == 1700000300000LL, "golden five timestamp");
        expect(decoded->five[0].entries[0].memory_bytes == 34603008, "golden five memory");
        const auto again = memtree::encode_groups(*decoded);
        expect(again.has_value() && *again == golden_bytes, "golden round trip");
    }

    std::vector<unsigned char> flags = golden_bytes;
    flags[6] = 0xff;
    flags[7] = 0xff;
    const auto flagged = memtree::decode_groups(flags.data(), flags.size());
    expect(flagged.has_value() && flagged->one.size() == 1, "unknown header flags are ignored");

    expect(!memtree::decode_groups(nullptr, 0).has_value(), "empty input");
    std::vector<unsigned char> bad_magic = golden_bytes;
    bad_magic[0] = 'X';
    expect(!memtree::decode_groups(bad_magic.data(), bad_magic.size()).has_value(), "bad magic");
    std::vector<unsigned char> bad_version = golden_bytes;
    bad_version[4] = 2;
    expect(!memtree::decode_groups(bad_version.data(), bad_version.size()).has_value(), "bad version");
    auto truncated = golden_bytes;
    truncated.pop_back();
    expect(!memtree::decode_groups(truncated.data(), truncated.size()).has_value(), "truncated");
    auto extra = golden_bytes;
    extra.push_back(0);
    expect(!memtree::decode_groups(extra.data(), extra.size()).has_value(), "trailing byte");

    std::vector<unsigned char> empty_file(16, 0);
    empty_file[0] = 'M';
    empty_file[1] = 'G';
    empty_file[2] = 'P';
    empty_file[3] = '1';
    empty_file[4] = 1;
    const auto empty_series = memtree::decode_groups(empty_file.data(), empty_file.size());
    expect(empty_series.has_value() && empty_series->one.empty() && empty_series->ids.empty(), "empty file");

    auto zero_stamp = golden_bytes;
    // one-minute timestamp begins at offset 16 + 55 = 71.
    for (int index = 71; index < 79; ++index) {
        zero_stamp[static_cast<std::size_t>(index)] = 0;
    }
    expect(!memtree::decode_groups(zero_stamp.data(), zero_stamp.size()).has_value(), "timestamp 0");

    const std::uint64_t mb = 1ull << 20;
    memtree::GroupSelectConfig config;
    config.k = 1;
    config.k_max = 2;
    config.cpu_union = 1;
    const auto union_one = memtree::select_groups(
        {
            group("A", 100 * mb, 1, true),
            group("B", 80 * mb, 50, true),
            group("C", 10 * mb, 40, true),
            group("D", 1 * mb, 1, true),
        },
        config);
    expect_ids("cpu union keeps the top cpu group", ids_of(union_one), {"A", "B"});

    config.k_max = 3;
    config.cpu_union = 2;
    const auto union_two = memtree::select_groups(
        {
            group("A", 100 * mb, 1, true),
            group("B", 80 * mb, 50, true),
            group("C", 10 * mb, 40, true),
        },
        config);
    expect_ids("cpu union adds both cpu leaders", ids_of(union_two), {"A", "B", "C"});

    config.k = 2;
    config.k_max = 2;
    config.cpu_union = 2;
    const auto capped = memtree::select_groups(
        {
            group("A", 100 * mb, 1, true),
            group("B", 80 * mb, 50, true),
            group("C", 10 * mb, 40, true),
        },
        config);
    expect_ids("kmax drops the extra cpu group", ids_of(capped), {"A", "B"});

    memtree::GroupSelectConfig wide;
    const auto bounds = memtree::select_groups(
        {
            group("floor", 16 * mb, 0, true),
            group("under", 16 * mb - 1, 2.9, true),
            group("cpu", 100, 3.0, true),
            group("unknown", 100 * mb, 99, false),
            group("low", 1 * mb, 2.999, true),
        },
        wide);
    expect_ids("floors are inclusive", ids_of(bounds), {"unknown", "floor", "cpu"});

    config.k = 2;
    config.k_max = 2;
    config.cpu_union = 0;
    const auto ties = memtree::select_groups(
        {
            group("m", 50 * mb, 1, true),
            group("a", 50 * mb, 9, true),
            group("z", 10 * mb, 1, false),
        },
        config);
    expect_ids("memory ties prefer higher cpu then id", ids_of(ties), {"a", "m"});

    std::vector<memtree::GroupObservation> many;
    for (int index = 0; index < 25; ++index) {
        char name[8];
        std::snprintf(name, sizeof name, "m%02d", index);
        many.push_back(group(name, static_cast<std::uint64_t>(40 + index) * mb, 1, true));
    }
    many.push_back(group("hot", mb, 80, true));
    many.push_back(group("floor16", 16 * mb, 0, true));
    memtree::GroupSelectConfig operating;
    operating.k = memtree::kGroupSeriesOperatingK;
    operating.k_max = memtree::kGroupSeriesOperatingKMax;
    operating.cpu_union = memtree::kGroupSeriesOperatingCpuUnion;
    operating.memory_floor = memtree::kGroupSeriesOperatingMemoryFloor;
    const auto operated = ids_of(memtree::select_groups(many, operating));
    expect(operated.size() == 20, "operating point keeps 20");
    expect(std::find(operated.begin(), operated.end(), "hot") == operated.end(), "operating point drops a small hot group");
    expect(std::find(operated.begin(), operated.end(), "floor16") == operated.end(), "operating point uses the 32MiB floor");

    const auto rolled = memtree::rollup_five({
        minute(1'000, {{0, 10, 100, true}, {1, 7, 0, false}}),
        minute(2'000, {{0, 20, 0, false}, {1, 8, 0, false}}),
        minute(3'000, {{0, 30, 300, true}}),
        minute(4'000, {{0, 40, 200, true}, {2, 9, 50, true}}),
        minute(5'000, {{0, 50, 0, false}}),
    });
    expect(rolled.timestamp_ms == 5'000, "rollup timestamp");
    expect(rolled.entries.size() == 2, "rollup keeps ids seen twice");
    expect(rolled.entries[0].id_index == 0 && rolled.entries[0].memory_bytes == 30, "rollup memory mean");
    expect(rolled.entries[0].cpu_valid && rolled.entries[0].cpu_centi == 200, "rollup cpu mean");
    expect(rolled.entries[1].id_index == 1 && rolled.entries[1].memory_bytes == 7 && !rolled.entries[1].cpu_valid, "rollup partial cpu");

    const auto half = memtree::rollup_five({
        minute(1'000, {{0, 100, 100, true}}),
        minute(2'000, {{0, 101, 101, true}}),
    });
    expect(half.entries.size() == 1 && half.entries[0].memory_bytes == 100 && half.entries[0].cpu_centi == 101, "integer memory and rounded cpu");

    memtree::GroupSeriesFold fold;
    expect(!fold.push(minute(10'000, {{0, 1, 0, false}})).has_value(), "fold waits for five");
    expect(!fold.push(minute(40'000, {{0, 1, 0, false}})).has_value(), "fold ignores a 30s gap");
    expect(fold.pending.size() == 1, "ignored sample is not stored");
    expect(!fold.push(minute(100'000, {})).has_value(), "fold keeps a 90s gap");
    expect(fold.pending.size() == 2, "90s gap stays in the window");
    fold.reset();
    expect(!fold.push(minute(1'000, {})).has_value(), "fold restart");
    expect(fold.pending.size() == 1 && fold.push(minute(92'000, {})).has_value() == false, "91s gap clears");
    expect(fold.pending.size() == 1, "gap keeps only the new minute");
    fold.reset();
    std::optional<memtree::GroupSample> emitted;
    for (int index = 0; index < 5; ++index) {
        emitted = fold.push(minute(1'000'000 + static_cast<std::int64_t>(index) * 60'000, {{0, 5, 10, true}}));
    }
    expect(emitted.has_value() && emitted->entries.size() == 1 && fold.pending.empty(), "fold emits on the fifth minute");

    memtree::GroupSeries rings;
    rings.ids = {"a"};
    rings.names = {"A"};
    const std::int64_t now = 1'000'000'000'000LL;
    rings.one.push_back(minute(now - memtree::kGroupSeriesDayMs - memtree::kGroupSeriesMinuteMs, {{0, 1, 0, false}}));
    rings.one.push_back(minute(now - 23 * 60 * memtree::kGroupSeriesMinuteMs, {{0, 2, 0, false}}));
    rings.one.push_back(minute(now + 6 * memtree::kGroupSeriesMinuteMs, {{0, 3, 0, false}}));
    rings.five.push_back(minute(now - 8 * memtree::kGroupSeriesDayMs, {{0, 4, 0, false}}));
    rings.five.push_back(minute(now - 6 * memtree::kGroupSeriesDayMs, {{0, 5, 0, false}}));
    memtree::trim_groups(rings, now, memtree::GroupRetention{});
    expect(rings.one.size() == 1 && rings.one[0].entries[0].memory_bytes == 2, "trim keeps a fresh minute");
    expect(rings.five.size() == 1 && rings.five[0].entries[0].memory_bytes == 5, "trim keeps a fresh five-minute sample");

    memtree::GroupRetention tight;
    tight.one_capacity = 2;
    tight.one_window_ms = memtree::kGroupSeriesDayMs;
    memtree::GroupSeries capped_rings;
    capped_rings.one = {
        minute(now - 3 * memtree::kGroupSeriesMinuteMs, {}),
        minute(now - 2 * memtree::kGroupSeriesMinuteMs, {}),
        minute(now - memtree::kGroupSeriesMinuteMs, {}),
    };
    memtree::trim_groups(capped_rings, now, tight);
    expect(capped_rings.one.size() == 2 && capped_rings.one[0].timestamp_ms == now - 2 * memtree::kGroupSeriesMinuteMs, "trim keeps the newest capacity");

    memtree::GroupCoverageQuery missing_query;
    missing_query.missing = true;
    missing_query.since_ms = now - memtree::kGroupSeriesMinuteMs;
    missing_query.now_ms = now;
    const auto missing = memtree::coverage_for(nullptr, missing_query);
    expect(std::string(missing.status) == "none" && std::string(missing.reason) == "missing", "missing coverage");

    memtree::GroupCoverageQuery corrupt_query = missing_query;
    corrupt_query.missing = false;
    corrupt_query.corrupt = true;
    const auto corrupt = memtree::coverage_for(nullptr, corrupt_query);
    expect(std::string(corrupt.status) == "none" && std::string(corrupt.reason) == "corrupt", "corrupt coverage");

    memtree::GroupSeries covered;
    covered.ids = {"a"};
    covered.names = {"A"};
    for (int index = 0; index < 5; ++index) {
        covered.one.push_back(minute(now - static_cast<std::int64_t>(4 - index) * memtree::kGroupSeriesMinuteMs, {}));
    }
    memtree::GroupCoverageQuery full_query;
    full_query.since_ms = covered.one.front().timestamp_ms;
    full_query.now_ms = covered.one.back().timestamp_ms;
    const auto full = memtree::coverage_for(&covered, full_query);
    expect(std::string(full.status) == "full" && full.reason == nullptr && full.sample_count == 5, "full coverage");
    expect(std::string(full.resolution) == "1m", "full resolution");

    memtree::GroupCoverageQuery short_query = full_query;
    short_query.since_ms = full_query.since_ms - 60 * memtree::kGroupSeriesMinuteMs;
    const auto shortened = memtree::coverage_for(&covered, short_query);
    expect(std::string(shortened.status) == "partial" && std::string(shortened.reason) == "short", "short coverage");

    memtree::GroupSeries gapped = covered;
    gapped.one.push_back(minute(covered.one.back().timestamp_ms + 3 * memtree::kGroupSeriesMinuteMs, {}));
    memtree::GroupCoverageQuery gap_query;
    gap_query.since_ms = gapped.one.front().timestamp_ms;
    gap_query.now_ms = gapped.one.back().timestamp_ms;
    const auto gap = memtree::coverage_for(&gapped, gap_query);
    expect(std::string(gap.status) == "partial" && std::string(gap.reason) == "gap", "gap coverage");

    memtree::GroupCoverageQuery week = full_query;
    week.since_ms = full_query.now_ms - 6 * memtree::kGroupSeriesDayMs;
    const auto week_cov = memtree::coverage_for(&covered, week);
    expect(std::string(week_cov.resolution) == "5m" && std::string(week_cov.status) == "partial", "long window uses five minutes");

    memtree::GroupCoverageQuery five_only = full_query;
    five_only.one_minute_enabled = false;
    const auto five_mode = memtree::coverage_for(&covered, five_only);
    expect(std::string(five_mode.resolution) == "5m", "five-minute mode");

    const std::int64_t recorded = 1'700'000'000'000LL;
    memtree::GroupBuffer buffer;
    expect(memtree::group_buffer_due(buffer, recorded), "empty buffer is due");
    memtree::GroupObservation small{"app:tiny", "Tiny", 16ull << 20, 0, false};
    memtree::GroupObservation kept{"app:big", "Big", 40ull << 20, 1.5, true};
    memtree::GroupObservation cpu_only{"app:hot", "Hot", 1ull << 20, 9.0, true};
    expect(memtree::group_buffer_record(buffer, {small, kept, cpu_only}, recorded), "first sample records");
    expect(!memtree::group_buffer_record(buffer, {kept}, recorded + 60'000), "a minute later is not due");
    auto stored = memtree::decode_groups(buffer.packed.data(), buffer.packed.size());
    expect(stored && stored->one.empty() && stored->five.size() == 1, "operating point keeps one five-minute sample");
    expect(stored && stored->five[0].entries.size() == 2, "32MiB floor drops 16MiB and keeps a hot group");
    expect(stored && stored->ids[0] == "app:big" && stored->five[0].entries[0].memory_bytes == (40ull << 20), "memory order");
    expect(stored && stored->five[0].entries[0].cpu_valid && stored->five[0].entries[0].cpu_centi == 150, "cpu centi");
    expect(memtree::group_buffer_record(buffer, {kept}, recorded + memtree::kGroupSeriesFiveMs), "five minutes records again");
    stored = memtree::decode_groups(buffer.packed.data(), buffer.packed.size());
    expect(stored && stored->five.size() == 2, "second five-minute sample");

    memtree::GroupBuffer broken;
    broken.missing = false;
    broken.corrupt = true;
    broken.packed = {1, 2, 3, 4};
    expect(memtree::group_buffer_record(broken, {kept}, recorded), "corrupt buffer is replaced");
    expect(!broken.corrupt && !broken.missing, "replaced buffer is a real series");
    auto healed = memtree::decode_groups(broken.packed.data(), broken.packed.size());
    expect(healed && healed->five.size() == 1 && healed->ids.size() == 1, "healed series decodes");

    memtree::GroupSeries aged;
    aged.ids = {"app:big"};
    aged.names = {"Big"};
    const std::int64_t trim_now = recorded;
    aged.one.push_back(minute(trim_now, {{0, 1, 0, false}}));
    for (int index = 0; index < 2017; ++index) {
        aged.five.push_back(minute(trim_now - static_cast<std::int64_t>(2016 - index) * memtree::kGroupSeriesFiveMs, {{0, static_cast<std::uint64_t>(index + 1), 0, false}}));
    }
    aged.five.push_back(minute(trim_now - 8 * memtree::kGroupSeriesDayMs, {{0, 9, 0, false}}));
    memtree::trim_groups(aged, trim_now, memtree::group_retention_operating());
    expect(aged.five.size() == 2016, "operating retention caps five-minute samples");
    expect(aged.five.front().entries[0].memory_bytes == 2, "cap keeps the newest samples");
    expect(aged.one.empty(), "operating retention drops the one-minute ring");

    memtree::GroupSeries trend_series;
    trend_series.ids = {"app:cursor", "app:other"};
    trend_series.names = {"Cursor", "Other"};
    const std::int64_t trend_now = 1'700'000'300'000LL;
    for (int index = 0; index < 4; ++index) {
        memtree::GroupSample sample;
        sample.timestamp_ms = trend_now - static_cast<std::int64_t>(3 - index) * memtree::kGroupSeriesFiveMs;
        sample.entries.push_back(memtree::GroupEntry{0, 1000ull + static_cast<std::uint64_t>(index) * 100, 150, true});
        trend_series.five.push_back(sample);
    }
    memtree::GroupCoverageQuery trend_query;
    trend_query.one_minute_enabled = false;
    trend_query.since_ms = trend_series.five.front().timestamp_ms;
    trend_query.now_ms = trend_series.five.back().timestamp_ms;
    const auto points = memtree::trend_for(&trend_series, "app:cursor", trend_query);
    expect(points.available && points.points.size() == 4 && points.points[0].memory_bytes == 1000, "trend points");
    const auto unknown = memtree::trend_for(&trend_series, "app:missing", trend_query);
    expect(!unknown.available && unknown.points.empty(), "unknown id has no trend");
    memtree::GroupCoverageQuery early_query = trend_query;
    early_query.since_ms = trend_query.since_ms - 60 * memtree::kGroupSeriesMinuteMs;
    const auto too_short = memtree::trend_for(&trend_series, "app:cursor", early_query);
    expect(!too_short.available && too_short.points.empty(), "short buffer hides the trend");
    memtree::GroupSeries one_minute = trend_series;
    one_minute.five.clear();
    one_minute.one.push_back(minute(trend_now, {{0, 50, 100, true}}));
    memtree::GroupCoverageQuery minute_query;
    minute_query.since_ms = trend_now;
    minute_query.now_ms = trend_now;
    const auto minute_trend = memtree::trend_for(&one_minute, "app:cursor", minute_query);
    expect(minute_trend.available && minute_trend.points.size() == 1 && minute_trend.points[0].cpu_centi == 100, "one-minute trend when that ring is enabled");

    memtree::GroupBuffer ring;
    const std::int64_t ring_now = 1'700'000'000'000LL;
    for (int index = 0; index < 2017; ++index) {
        memtree::GroupObservation group;
        group.id = "app:a";
        group.name = "A";
        group.memory_bytes = static_cast<std::uint64_t>(40 + index) << 20;
        const std::int64_t stamp = ring_now - static_cast<std::int64_t>(2016 - index) * memtree::kGroupSeriesFiveMs;
        expect(memtree::group_buffer_record(ring, {group}, stamp), "packed ring accepts each sample");
    }
    const auto ring_series = memtree::decode_groups(ring.packed.data(), ring.packed.size());
    expect(ring_series && ring_series->one.empty() && ring_series->five.size() == 2016, "packed record caps at 2016");
    expect(ring_series && ring_series->five.front().entries[0].memory_bytes == (41ull << 20), "packed record drops the oldest");
    expect(ring_series && ring_series->five.back().entries[0].memory_bytes == (static_cast<std::uint64_t>(40 + 2016) << 20), "packed record keeps the newest");

    const auto full_bytes = memtree::encode_groups(sized_series(1440, 2016, 40));
    expect(full_bytes.has_value(), "full series encodes");
    if (full_bytes) {
        expect(full_bytes->size() <= 3u * 1024u * 1024u, "full groups.bin stays under 3MB");
        expect(full_bytes->size() + memtree::kHostHistoryFullBytes < 8u * 1024u * 1024u, "groups.bin plus history.bin stays under 8MB");
        const auto round = memtree::decode_groups(full_bytes->data(), full_bytes->size());
        expect(round.has_value() && round->one.size() == 1440 && round->five.size() == 2016, "full series round trip");
        expect(round && round->one.back().entries.size() == 40, "full series keeps 40 entries");
        std::cout << "full_groups_bin_bytes=" << full_bytes->size() << "\n";
        std::cout << "full_disk_bytes=" << (full_bytes->size() + memtree::kHostHistoryFullBytes) << "\n";
    }

    if (g_failed != 0) {
        std::cerr << g_failed << " failed\n";
        return 1;
    }
    std::cout << "groups_codec_test ok\n";
    return 0;
}
