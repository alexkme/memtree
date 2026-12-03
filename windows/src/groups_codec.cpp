#include "groups_codec.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <map>

namespace memtree {
namespace {

void append_u16(std::vector<unsigned char>& out, unsigned value) {
    out.push_back(static_cast<unsigned char>(value & 0xffu));
    out.push_back(static_cast<unsigned char>((value >> 8) & 0xffu));
}

void append_u32(std::vector<unsigned char>& out, std::uint32_t value) {
    for (int shift = 0; shift < 32; shift += 8) {
        out.push_back(static_cast<unsigned char>((value >> shift) & 0xffu));
    }
}

void append_u64(std::vector<unsigned char>& out, std::uint64_t value) {
    for (int shift = 0; shift < 64; shift += 8) {
        out.push_back(static_cast<unsigned char>((value >> shift) & 0xffu));
    }
}

unsigned read_u16(const unsigned char* data) {
    return static_cast<unsigned>(data[0]) | (static_cast<unsigned>(data[1]) << 8);
}

std::uint32_t read_u32(const unsigned char* data) {
    std::uint32_t value = 0;
    for (int index = 0; index < 4; ++index) {
        value |= static_cast<std::uint32_t>(data[index]) << (index * 8);
    }
    return value;
}

std::uint64_t read_u64(const unsigned char* data) {
    std::uint64_t value = 0;
    for (int index = 0; index < 8; ++index) {
        value |= static_cast<std::uint64_t>(data[index]) << (index * 8);
    }
    return value;
}

bool id_less(const std::string& left, const std::string& right) {
    const std::size_t count = std::min(left.size(), right.size());
    for (std::size_t index = 0; index < count; ++index) {
        const unsigned char a = static_cast<unsigned char>(left[index]);
        const unsigned char b = static_cast<unsigned char>(right[index]);
        if (a != b) {
            return a < b;
        }
    }
    return left.size() < right.size();
}

bool utf8_ok(const unsigned char* data, std::size_t size) {
    std::size_t index = 0;
    while (index < size) {
        const unsigned char lead = data[index];
        std::size_t need = 1;
        if (lead <= 0x7f) {
            need = 1;
        } else if ((lead & 0xe0) == 0xc0 && lead >= 0xc2) {
            need = 2;
        } else if ((lead & 0xf0) == 0xe0) {
            need = 3;
        } else if ((lead & 0xf8) == 0xf0 && lead <= 0xf4) {
            need = 4;
        } else {
            return false;
        }
        if (index + need > size) {
            return false;
        }
        for (std::size_t extra = 1; extra < need; ++extra) {
            if ((data[index + extra] & 0xc0) != 0x80) {
                return false;
            }
        }
        if (need == 3 && lead == 0xe0 && data[index + 1] < 0xa0) {
            return false;
        }
        if (need == 3) {
            const unsigned code = (static_cast<unsigned>(lead & 0x0f) << 12) |
                                  (static_cast<unsigned>(data[index + 1] & 0x3f) << 6) |
                                  static_cast<unsigned>(data[index + 2] & 0x3f);
            if (code >= 0xd800 && code <= 0xdfff) {
                return false;
            }
        }
        if (need == 4 && lead == 0xf0 && data[index + 1] < 0x90) {
            return false;
        }
        if (need == 4 && lead == 0xf4 && data[index + 1] > 0x8f) {
            return false;
        }
        index += need;
    }
    return true;
}

bool text_ok(const std::string& text) {
    return utf8_ok(reinterpret_cast<const unsigned char*>(text.data()), text.size());
}

bool cpu_usable(const GroupObservation& group, double* percent) {
    if (!group.cpu_known || !std::isfinite(group.cpu_percent) || group.cpu_percent < 0) {
        return false;
    }
    *percent = group.cpu_percent;
    return true;
}

GroupSelectConfig normalized(GroupSelectConfig config) {
    if (config.k < 0) {
        config.k = 0;
    }
    if (config.k_max < config.k) {
        config.k_max = config.k;
    }
    if (config.cpu_union < 0) {
        config.cpu_union = 0;
    }
    if (!std::isfinite(config.cpu_floor) || config.cpu_floor < 0) {
        config.cpu_floor = 0;
    }
    return config;
}

bool memory_before(const GroupObservation& left, const GroupObservation& right) {
    if (left.memory_bytes != right.memory_bytes) {
        return left.memory_bytes > right.memory_bytes;
    }
    double left_cpu = 0;
    double right_cpu = 0;
    const bool left_known = cpu_usable(left, &left_cpu);
    const bool right_known = cpu_usable(right, &right_cpu);
    if (left_known != right_known) {
        return left_known;
    }
    if (left_known && left_cpu != right_cpu) {
        return left_cpu > right_cpu;
    }
    return id_less(left.id, right.id);
}

bool cpu_before(const GroupObservation& left, const GroupObservation& right) {
    if (left.cpu_percent != right.cpu_percent) {
        return left.cpu_percent > right.cpu_percent;
    }
    if (left.memory_bytes != right.memory_bytes) {
        return left.memory_bytes > right.memory_bytes;
    }
    return id_less(left.id, right.id);
}

bool append_sample(std::vector<unsigned char>& out, const GroupSample& sample, std::size_t id_count) {
    if (sample.timestamp_ms <= 0 || sample.entries.size() > static_cast<std::size_t>(kGroupSeriesMaxEntries)) {
        return false;
    }
    std::vector<char> seen(id_count, 0);
    append_u64(out, static_cast<std::uint64_t>(sample.timestamp_ms));
    append_u16(out, static_cast<unsigned>(sample.entries.size()));
    for (const GroupEntry& entry : sample.entries) {
        if (entry.id_index >= id_count || seen[entry.id_index]) {
            return false;
        }
        seen[entry.id_index] = 1;
        append_u16(out, entry.id_index);
        append_u64(out, entry.memory_bytes);
        const unsigned centi = entry.cpu_valid ? std::min<unsigned>(entry.cpu_centi, 65535u) : 0u;
        append_u16(out, centi);
        out.push_back(entry.cpu_valid ? kGroupEntryCpuValid : 0);
    }
    return true;
}

bool read_sample(const unsigned char* data, std::size_t size, std::size_t& offset, std::size_t id_count, GroupSample& sample) {
    if (offset + static_cast<std::size_t>(kGroupSampleHeaderBytes) > size) {
        return false;
    }
    const std::uint64_t stamp = read_u64(data + offset);
    if (stamp == 0 || stamp > static_cast<std::uint64_t>(std::numeric_limits<std::int64_t>::max())) {
        return false;
    }
    const unsigned count = read_u16(data + offset + 8);
    offset += static_cast<std::size_t>(kGroupSampleHeaderBytes);
    if (count > static_cast<unsigned>(kGroupSeriesMaxEntries)) {
        return false;
    }
    const std::size_t bytes = static_cast<std::size_t>(count) * static_cast<std::size_t>(kGroupEntryBytes);
    if (offset + bytes > size) {
        return false;
    }
    sample.timestamp_ms = static_cast<std::int64_t>(stamp);
    sample.entries.clear();
    sample.entries.reserve(count);
    std::vector<char> seen(id_count, 0);
    for (unsigned index = 0; index < count; ++index) {
        const unsigned char* entry = data + offset;
        GroupEntry decoded;
        decoded.id_index = static_cast<std::uint16_t>(read_u16(entry));
        decoded.memory_bytes = read_u64(entry + 2);
        const unsigned centi = read_u16(entry + 10);
        const bool valid = (entry[12] & kGroupEntryCpuValid) != 0;
        if (decoded.id_index >= id_count || seen[decoded.id_index]) {
            return false;
        }
        seen[decoded.id_index] = 1;
        decoded.cpu_valid = valid;
        decoded.cpu_centi = valid ? static_cast<std::uint16_t>(centi) : 0;
        sample.entries.push_back(decoded);
        offset += static_cast<std::size_t>(kGroupEntryBytes);
    }
    return true;
}

struct Average {
    int hits = 0;
    std::uint64_t memory_sum = 0;
    double cpu_sum = 0;
    int cpu_hits = 0;
};

void keep_window(
    std::vector<GroupSample>& samples,
    std::int64_t now_ms,
    std::int64_t window_ms,
    int capacity) {
    std::vector<GroupSample> kept;
    kept.reserve(samples.size());
    if (window_ms > 0 && capacity > 0) {
        for (GroupSample& sample : samples) {
            if (sample.timestamp_ms <= 0 || sample.timestamp_ms > now_ms + kGroupSeriesFutureSlackMs) {
                continue;
            }
            if (sample.timestamp_ms + window_ms < now_ms) {
                continue;
            }
            kept.push_back(std::move(sample));
        }
    }
    if (static_cast<int>(kept.size()) > capacity && capacity > 0) {
        kept.erase(kept.begin(), kept.end() - capacity);
    }
    samples.swap(kept);
}

int count_in_window(const std::vector<GroupSample>& samples, std::int64_t since_ms, std::int64_t horizon_ms) {
    int count = 0;
    for (const GroupSample& sample : samples) {
        if (sample.timestamp_ms > 0 && sample.timestamp_ms >= since_ms && sample.timestamp_ms <= horizon_ms) {
            ++count;
        }
    }
    return count;
}

struct RingPick {
    bool use_five = false;
    const char* resolution = "1m";
    std::int64_t bucket = kGroupSeriesMinuteMs;
    std::int64_t horizon = 0;
};

RingPick pick_ring(const GroupSeries* series, const GroupCoverageQuery& query) {
    RingPick pick;
    pick.horizon = query.now_ms + kGroupSeriesFutureSlackMs;
    const bool long_window = query.now_ms > query.since_ms && (query.now_ms - query.since_ms) > kGroupSeriesDayMs;
    const GroupSeries* usable = query.corrupt || query.missing ? nullptr : series;
    const int one_in_window = usable == nullptr ? 0 : count_in_window(usable->one, query.since_ms, pick.horizon);
    const int five_in_window = usable == nullptr ? 0 : count_in_window(usable->five, query.since_ms, pick.horizon);
    pick.use_five = !query.one_minute_enabled || long_window || (one_in_window == 0 && five_in_window > 0);
    pick.resolution = pick.use_five ? "5m" : "1m";
    pick.bucket = pick.use_five ? kGroupSeriesFiveMs : kGroupSeriesMinuteMs;
    return pick;
}

void write_cpu(const GroupObservation& group, GroupEntry& entry) {
    entry.cpu_centi = 0;
    entry.cpu_valid = false;
    if (!group.cpu_known || !std::isfinite(group.cpu_percent) || group.cpu_percent < 0.0) {
        return;
    }
    const long long rounded = std::lround(group.cpu_percent * 100.0);
    if (rounded < 0) {
        return;
    }
    entry.cpu_centi = static_cast<std::uint16_t>(std::min<long long>(rounded, 65535));
    entry.cpu_valid = true;
}

struct SampleSpan {
    std::size_t begin = 0;
    std::size_t end = 0;
    std::int64_t stamp = 0;
};

struct ParsedPack {
    std::vector<std::string> ids;
    std::vector<std::string> names;
    std::vector<SampleSpan> five;
};

bool skip_sample(const unsigned char* data, std::size_t size, std::size_t& offset, std::size_t id_count, SampleSpan* span) {
    if (offset + static_cast<std::size_t>(kGroupSampleHeaderBytes) > size) {
        return false;
    }
    const std::size_t begin = offset;
    const std::uint64_t stamp = read_u64(data + offset);
    if (stamp == 0 || stamp > static_cast<std::uint64_t>(std::numeric_limits<std::int64_t>::max())) {
        return false;
    }
    const unsigned count = read_u16(data + offset + 8);
    offset += static_cast<std::size_t>(kGroupSampleHeaderBytes);
    if (count > static_cast<unsigned>(kGroupSeriesMaxEntries)) {
        return false;
    }
    const std::size_t bytes = static_cast<std::size_t>(count) * static_cast<std::size_t>(kGroupEntryBytes);
    if (offset + bytes > size) {
        return false;
    }
    std::vector<char> seen(id_count, 0);
    for (unsigned index = 0; index < count; ++index) {
        const unsigned id_index = read_u16(data + offset);
        if (id_index >= id_count || seen[id_index]) {
            return false;
        }
        seen[id_index] = 1;
        offset += static_cast<std::size_t>(kGroupEntryBytes);
    }
    if (span != nullptr) {
        span->begin = begin;
        span->end = offset;
        span->stamp = static_cast<std::int64_t>(stamp);
    }
    return true;
}

std::optional<ParsedPack> parse_pack(const unsigned char* data, std::size_t size) {
    if (data == nullptr || size < static_cast<std::size_t>(kGroupSeriesHeaderBytes) || size > kGroupSeriesMaxBytes) {
        return std::nullopt;
    }
    if (std::memcmp(data, "MGP1", 4) != 0 || read_u16(data + 4) != static_cast<unsigned>(kGroupSeriesVersion)) {
        return std::nullopt;
    }
    const int one_count = static_cast<int>(read_u16(data + 8));
    const int five_count = static_cast<int>(read_u16(data + 10));
    const std::uint32_t table_bytes = read_u32(data + 12);
    std::size_t offset = static_cast<std::size_t>(kGroupSeriesHeaderBytes);
    if (static_cast<std::size_t>(table_bytes) > size - offset) {
        return std::nullopt;
    }
    const std::size_t table_end = offset + table_bytes;
    ParsedPack parsed;
    while (offset < table_end) {
        if (offset + 2 > table_end) {
            return std::nullopt;
        }
        const unsigned id_len = read_u16(data + offset);
        offset += 2;
        if (id_len == 0 || offset + id_len + 2 > table_end || !utf8_ok(data + offset, id_len)) {
            return std::nullopt;
        }
        parsed.ids.emplace_back(reinterpret_cast<const char*>(data + offset), id_len);
        offset += id_len;
        const unsigned name_len = read_u16(data + offset);
        offset += 2;
        if (offset + name_len > table_end || !utf8_ok(data + offset, name_len)) {
            return std::nullopt;
        }
        parsed.names.emplace_back(reinterpret_cast<const char*>(data + offset), name_len);
        offset += name_len;
    }
    if (offset != table_end || parsed.ids.size() > 65535) {
        return std::nullopt;
    }
    for (int index = 0; index < one_count; ++index) {
        if (!skip_sample(data, size, offset, parsed.ids.size(), nullptr)) {
            return std::nullopt;
        }
    }
    parsed.five.reserve(static_cast<std::size_t>(five_count));
    for (int index = 0; index < five_count; ++index) {
        SampleSpan span;
        if (!skip_sample(data, size, offset, parsed.ids.size(), &span)) {
            return std::nullopt;
        }
        parsed.five.push_back(span);
    }
    if (offset != size) {
        return std::nullopt;
    }
    return parsed;
}

int intern_strings(std::vector<std::string>& ids, std::vector<std::string>& names, const GroupObservation& group) {
    for (std::size_t index = 0; index < ids.size(); ++index) {
        if (ids[index] == group.id) {
            if (!group.name.empty()) {
                names[index] = group.name;
            }
            return static_cast<int>(index);
        }
    }
    if (ids.size() >= 65535) {
        return -1;
    }
    ids.push_back(group.id);
    names.push_back(group.name);
    return static_cast<int>(ids.size() - 1);
}

}  // namespace

std::vector<GroupObservation> select_groups(
    const std::vector<GroupObservation>& groups,
    const GroupSelectConfig& raw_config) {
    const GroupSelectConfig config = normalized(raw_config);
    std::map<std::string, GroupObservation> by_id;
    for (const GroupObservation& group : groups) {
        if (!group.id.empty() && text_ok(group.id) && text_ok(group.name)) {
            by_id[group.id] = group;
        }
    }
    std::vector<GroupObservation> candidates;
    std::vector<GroupObservation> cpu_pool;
    candidates.reserve(by_id.size());
    for (const auto& item : by_id) {
        const GroupObservation& group = item.second;
        double percent = 0;
        const bool known = cpu_usable(group, &percent);
        const bool memory_hit = group.memory_bytes >= config.memory_floor;
        const bool cpu_hit = known && percent >= config.cpu_floor;
        if (!memory_hit && !cpu_hit) {
            continue;
        }
        GroupObservation copy = group;
        copy.cpu_known = known;
        copy.cpu_percent = known ? percent : 0;
        candidates.push_back(copy);
        if (cpu_hit) {
            cpu_pool.push_back(copy);
        }
    }
    std::sort(candidates.begin(), candidates.end(), memory_before);
    std::sort(cpu_pool.begin(), cpu_pool.end(), cpu_before);
    std::vector<GroupObservation> picked;
    const int memory_count = std::min(config.k, static_cast<int>(candidates.size()));
    picked.insert(picked.end(), candidates.begin(), candidates.begin() + memory_count);
    const int cpu_count = std::min(config.cpu_union, static_cast<int>(cpu_pool.size()));
    for (int index = 0; index < cpu_count; ++index) {
        if (static_cast<int>(picked.size()) >= config.k_max) {
            break;
        }
        const GroupObservation& extra = cpu_pool[static_cast<std::size_t>(index)];
        const bool present = std::any_of(picked.begin(), picked.end(), [&](const GroupObservation& item) {
            return item.id == extra.id;
        });
        if (!present) {
            picked.push_back(extra);
        }
    }
    return picked;
}

std::optional<std::vector<unsigned char>> encode_groups(const GroupSeries& series) {
    if (series.ids.size() != series.names.size() || series.ids.size() > 65535) {
        return std::nullopt;
    }
    if (series.one.size() > 65535 || series.five.size() > 65535) {
        return std::nullopt;
    }
    std::vector<unsigned char> table;
    for (std::size_t index = 0; index < series.ids.size(); ++index) {
        const std::string& id = series.ids[index];
        const std::string& name = series.names[index];
        if (id.empty() || id.size() > 65535 || name.size() > 65535 || !text_ok(id) || !text_ok(name)) {
            return std::nullopt;
        }
        append_u16(table, static_cast<unsigned>(id.size()));
        table.insert(table.end(), id.begin(), id.end());
        append_u16(table, static_cast<unsigned>(name.size()));
        table.insert(table.end(), name.begin(), name.end());
    }
    std::vector<unsigned char> bytes;
    bytes.reserve(static_cast<std::size_t>(kGroupSeriesHeaderBytes) + table.size() + 64);
    bytes.push_back('M');
    bytes.push_back('G');
    bytes.push_back('P');
    bytes.push_back('1');
    append_u16(bytes, static_cast<unsigned>(kGroupSeriesVersion));
    append_u16(bytes, 0);
    append_u16(bytes, static_cast<unsigned>(series.one.size()));
    append_u16(bytes, static_cast<unsigned>(series.five.size()));
    append_u32(bytes, static_cast<std::uint32_t>(table.size()));
    bytes.insert(bytes.end(), table.begin(), table.end());
    for (const GroupSample& sample : series.one) {
        if (!append_sample(bytes, sample, series.ids.size())) {
            return std::nullopt;
        }
    }
    for (const GroupSample& sample : series.five) {
        if (!append_sample(bytes, sample, series.ids.size())) {
            return std::nullopt;
        }
    }
    if (bytes.size() > kGroupSeriesMaxBytes) {
        return std::nullopt;
    }
    return bytes;
}

std::optional<GroupSeries> decode_groups(const unsigned char* data, std::size_t size) {
    if (data == nullptr || size < static_cast<std::size_t>(kGroupSeriesHeaderBytes) || size > kGroupSeriesMaxBytes) {
        return std::nullopt;
    }
    if (std::memcmp(data, "MGP1", 4) != 0 || read_u16(data + 4) != static_cast<unsigned>(kGroupSeriesVersion)) {
        return std::nullopt;
    }
    const int one_count = static_cast<int>(read_u16(data + 8));
    const int five_count = static_cast<int>(read_u16(data + 10));
    const std::uint32_t table_bytes = read_u32(data + 12);
    std::size_t offset = static_cast<std::size_t>(kGroupSeriesHeaderBytes);
    if (static_cast<std::size_t>(table_bytes) > size - offset) {
        return std::nullopt;
    }
    const std::size_t table_end = offset + table_bytes;
    GroupSeries series;
    while (offset < table_end) {
        if (offset + 2 > table_end) {
            return std::nullopt;
        }
        const unsigned id_len = read_u16(data + offset);
        offset += 2;
        if (id_len == 0 || offset + id_len + 2 > table_end) {
            return std::nullopt;
        }
        if (!utf8_ok(data + offset, id_len)) {
            return std::nullopt;
        }
        series.ids.emplace_back(reinterpret_cast<const char*>(data + offset), id_len);
        offset += id_len;
        const unsigned name_len = read_u16(data + offset);
        offset += 2;
        if (offset + name_len > table_end || !utf8_ok(data + offset, name_len)) {
            return std::nullopt;
        }
        series.names.emplace_back(reinterpret_cast<const char*>(data + offset), name_len);
        offset += name_len;
    }
    if (offset != table_end || series.ids.size() > 65535) {
        return std::nullopt;
    }
    series.one.reserve(static_cast<std::size_t>(one_count));
    series.five.reserve(static_cast<std::size_t>(five_count));
    for (int index = 0; index < one_count; ++index) {
        GroupSample sample;
        if (!read_sample(data, size, offset, series.ids.size(), sample)) {
            return std::nullopt;
        }
        series.one.push_back(std::move(sample));
    }
    for (int index = 0; index < five_count; ++index) {
        GroupSample sample;
        if (!read_sample(data, size, offset, series.ids.size(), sample)) {
            return std::nullopt;
        }
        series.five.push_back(std::move(sample));
    }
    if (offset != size) {
        return std::nullopt;
    }
    return series;
}

GroupFileInfo inspect_groups(const unsigned char* data, std::size_t size) {
    GroupFileInfo info;
    const auto parsed = parse_pack(data, size);
    if (!parsed) {
        return info;
    }
    info.valid = true;
    if (!parsed->five.empty()) {
        info.last_five_ms = parsed->five.back().stamp;
    }
    return info;
}

GroupSample rollup_five(const std::vector<GroupSample>& minutes) {
    GroupSample out;
    if (minutes.empty()) {
        return out;
    }
    out.timestamp_ms = minutes.back().timestamp_ms;
    std::map<std::uint16_t, Average> totals;
    for (const GroupSample& sample : minutes) {
        std::map<std::uint16_t, GroupEntry> last;
        for (const GroupEntry& entry : sample.entries) {
            last[entry.id_index] = entry;
        }
        for (const auto& item : last) {
            Average& total = totals[item.first];
            total.hits += 1;
            if (total.memory_sum > std::numeric_limits<std::uint64_t>::max() - item.second.memory_bytes) {
                total.memory_sum = std::numeric_limits<std::uint64_t>::max();
            } else {
                total.memory_sum += item.second.memory_bytes;
            }
            if (item.second.cpu_valid) {
                total.cpu_sum += static_cast<double>(item.second.cpu_centi);
                total.cpu_hits += 1;
            }
        }
    }
    for (const auto& item : totals) {
        if (item.second.hits < kGroupSeriesMinAverageHits) {
            continue;
        }
        GroupEntry entry;
        entry.id_index = item.first;
        entry.memory_bytes = item.second.memory_sum / static_cast<std::uint64_t>(item.second.hits);
        if (item.second.cpu_hits > 0) {
            const double mean = item.second.cpu_sum / static_cast<double>(item.second.cpu_hits);
            long rounded = std::lround(mean);
            if (rounded < 0) {
                rounded = 0;
            }
            if (rounded > 65535) {
                rounded = 65535;
            }
            entry.cpu_centi = static_cast<std::uint16_t>(rounded);
            entry.cpu_valid = true;
        }
        out.entries.push_back(entry);
    }
    return out;
}

std::optional<GroupSample> GroupSeriesFold::push(const GroupSample& minute) {
    if (minute.timestamp_ms <= 0) {
        return std::nullopt;
    }
    if (last_ms) {
        const std::int64_t gap = minute.timestamp_ms - *last_ms;
        if (gap < kGroupSeriesMinIntervalMs) {
            return std::nullopt;
        }
        if (gap > kGroupSeriesGapMs) {
            pending.clear();
        }
    }
    last_ms = minute.timestamp_ms;
    pending.push_back(minute);
    if (pending.size() >= 5) {
        GroupSample rolled = rollup_five(pending);
        pending.clear();
        return rolled;
    }
    return std::nullopt;
}

void GroupSeriesFold::reset() {
    pending.clear();
    last_ms.reset();
}

void trim_groups(GroupSeries& series, std::int64_t now_ms, const GroupRetention& retention) {
    keep_window(series.one, now_ms, retention.one_window_ms, retention.one_capacity);
    keep_window(series.five, now_ms, retention.five_window_ms, retention.five_capacity);
}

GroupCoverage coverage_for(const GroupSeries* series, const GroupCoverageQuery& query) {
    const RingPick pick = pick_ring(series, query);
    const std::int64_t horizon = pick.horizon;
    const GroupSeries* usable = query.corrupt || query.missing ? nullptr : series;
    GroupCoverage coverage;
    coverage.resolution = pick.resolution;
    const std::int64_t bucket = pick.bucket;
    if (query.corrupt) {
        coverage.status = "none";
        coverage.reason = "corrupt";
        return coverage;
    }
    if (query.missing || usable == nullptr) {
        coverage.status = "none";
        coverage.reason = "missing";
        return coverage;
    }
    const std::vector<GroupSample>& chosen = pick.use_five ? usable->five : usable->one;
    std::vector<GroupSample> stored;
    for (const GroupSample& sample : chosen) {
        if (sample.timestamp_ms > 0 && sample.timestamp_ms <= horizon) {
            stored.push_back(sample);
        }
    }
    std::sort(stored.begin(), stored.end(), [](const GroupSample& left, const GroupSample& right) {
        return left.timestamp_ms < right.timestamp_ms;
    });
    const bool other = !usable->one.empty() || !usable->five.empty();
    if (stored.empty()) {
        coverage.status = other ? "partial" : "none";
        coverage.reason = other ? "short" : "missing";
        return coverage;
    }
    coverage.from_ms = stored.front().timestamp_ms;
    coverage.to_ms = stored.back().timestamp_ms;
    std::vector<GroupSample> windowed;
    for (const GroupSample& sample : stored) {
        if (sample.timestamp_ms >= query.since_ms) {
            windowed.push_back(sample);
        }
    }
    coverage.sample_count = static_cast<int>(windowed.size());
    if (windowed.empty() || windowed.front().timestamp_ms > query.since_ms + bucket ||
        windowed.back().timestamp_ms + 2 * bucket < query.now_ms) {
        coverage.status = "partial";
        coverage.reason = "short";
        return coverage;
    }
    for (std::size_t index = 1; index < windowed.size(); ++index) {
        if (windowed[index].timestamp_ms - windowed[index - 1].timestamp_ms > 2 * bucket) {
            coverage.status = "partial";
            coverage.reason = "gap";
            return coverage;
        }
    }
    coverage.status = "full";
    coverage.reason = nullptr;
    return coverage;
}

bool group_buffer_due(const GroupBuffer& buffer, std::int64_t now_ms) {
    if (!buffer.last_five_ms) {
        return true;
    }
    if (*buffer.last_five_ms > now_ms + kGroupSeriesFutureSlackMs) {
        return true;
    }
    return now_ms - *buffer.last_five_ms >= kGroupSeriesFiveMs;
}

bool group_buffer_record(GroupBuffer& buffer, const std::vector<GroupObservation>& groups, std::int64_t now_ms) {
    if (now_ms <= 0 || !group_buffer_due(buffer, now_ms)) {
        return false;
    }
    std::vector<std::string> ids;
    std::vector<std::string> names;
    std::vector<SampleSpan> kept;
    if (!buffer.missing && !buffer.corrupt && !buffer.packed.empty()) {
        if (auto parsed = parse_pack(buffer.packed.data(), buffer.packed.size())) {
            ids = std::move(parsed->ids);
            names = std::move(parsed->names);
            const GroupRetention retention = group_retention_operating();
            for (const SampleSpan& span : parsed->five) {
                if (span.stamp <= 0 || span.stamp > now_ms + kGroupSeriesFutureSlackMs) {
                    continue;
                }
                if (span.stamp + retention.five_window_ms < now_ms) {
                    continue;
                }
                kept.push_back(span);
            }
            if (static_cast<int>(kept.size()) + 1 > retention.five_capacity) {
                kept.erase(kept.begin(), kept.end() - (retention.five_capacity - 1));
            }
        }
    }
    GroupSample sample;
    sample.timestamp_ms = now_ms;
    for (const GroupObservation& group : select_groups(groups, group_select_operating())) {
        const int index = intern_strings(ids, names, group);
        if (index < 0) {
            continue;
        }
        GroupEntry entry;
        entry.id_index = static_cast<std::uint16_t>(index);
        entry.memory_bytes = group.memory_bytes;
        write_cpu(group, entry);
        sample.entries.push_back(entry);
    }
    std::vector<unsigned char> table;
    for (std::size_t index = 0; index < ids.size(); ++index) {
        if (ids[index].empty() || ids[index].size() > 65535 || names[index].size() > 65535) {
            return false;
        }
        append_u16(table, static_cast<unsigned>(ids[index].size()));
        table.insert(table.end(), ids[index].begin(), ids[index].end());
        append_u16(table, static_cast<unsigned>(names[index].size()));
        table.insert(table.end(), names[index].begin(), names[index].end());
    }
    std::vector<unsigned char> samples;
    for (const SampleSpan& span : kept) {
        samples.insert(
            samples.end(),
            buffer.packed.begin() + static_cast<std::ptrdiff_t>(span.begin),
            buffer.packed.begin() + static_cast<std::ptrdiff_t>(span.end));
    }
    if (!append_sample(samples, sample, ids.size())) {
        return false;
    }
    if (table.size() > static_cast<std::size_t>(std::numeric_limits<std::uint32_t>::max()) ||
        static_cast<std::size_t>(kGroupSeriesHeaderBytes) + table.size() + samples.size() > kGroupSeriesMaxBytes) {
        return false;
    }
    std::vector<unsigned char> bytes;
    bytes.reserve(static_cast<std::size_t>(kGroupSeriesHeaderBytes) + table.size() + samples.size());
    bytes.insert(bytes.end(), {'M', 'G', 'P', '1'});
    append_u16(bytes, static_cast<unsigned>(kGroupSeriesVersion));
    append_u16(bytes, 0);
    append_u16(bytes, 0);
    append_u16(bytes, static_cast<unsigned>(kept.size() + 1));
    append_u32(bytes, static_cast<std::uint32_t>(table.size()));
    bytes.insert(bytes.end(), table.begin(), table.end());
    bytes.insert(bytes.end(), samples.begin(), samples.end());
    buffer.packed = std::move(bytes);
    buffer.missing = false;
    buffer.corrupt = false;
    buffer.dirty = true;
    buffer.last_five_ms = now_ms;
    return true;
}

GroupTrend trend_for(const GroupSeries* series, std::string_view id, const GroupCoverageQuery& query) {
    GroupTrend trend;
    const GroupCoverage coverage = coverage_for(series, query);
    if (std::strcmp(coverage.status, "none") == 0) {
        return trend;
    }
    if (coverage.reason != nullptr && std::strcmp(coverage.reason, "short") == 0) {
        return trend;
    }
    if (series == nullptr || query.missing || query.corrupt || id.empty()) {
        return trend;
    }
    int id_index = -1;
    for (std::size_t index = 0; index < series->ids.size(); ++index) {
        if (series->ids[index] == id) {
            id_index = static_cast<int>(index);
            break;
        }
    }
    if (id_index < 0) {
        return trend;
    }
    const RingPick pick = pick_ring(series, query);
    const std::vector<GroupSample>& chosen = pick.use_five ? series->five : series->one;
    for (const GroupSample& sample : chosen) {
        if (sample.timestamp_ms <= 0 || sample.timestamp_ms < query.since_ms || sample.timestamp_ms > pick.horizon) {
            continue;
        }
        const GroupEntry* found = nullptr;
        for (const GroupEntry& entry : sample.entries) {
            if (entry.id_index == id_index) {
                found = &entry;
            }
        }
        if (found == nullptr) {
            continue;
        }
        GroupTrendPoint point;
        point.timestamp_ms = sample.timestamp_ms;
        point.memory_bytes = found->memory_bytes;
        point.cpu_centi = found->cpu_valid ? found->cpu_centi : 0;
        point.cpu_valid = found->cpu_valid;
        trend.points.push_back(point);
    }
    std::sort(trend.points.begin(), trend.points.end(), [](const GroupTrendPoint& left, const GroupTrendPoint& right) {
        return left.timestamp_ms < right.timestamp_ms;
    });
    trend.available = !trend.points.empty();
    return trend;
}

}  // namespace memtree
