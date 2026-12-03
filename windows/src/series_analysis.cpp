#include "series_analysis.h"

#include "cli_contract.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <limits>
#include <map>
#include <utility>

namespace memtree {
namespace {

constexpr int kLeakMinimumOne = 12;
constexpr int kLeakMinimumFive = 6;
constexpr std::int64_t kBaselineMs = 15 * 60 * 1000;
constexpr std::int64_t kMergeMs = 5 * 60 * 1000;
constexpr std::uint64_t kMib = 1024ull * 1024ull;

struct Observation {
    std::int64_t timestamp_ms = 0;
    std::uint64_t memory = 0;
    int cpu_centi = 0;
    bool cpu_valid = false;
};

struct RawEvent {
    std::int64_t timestamp_ms = 0;
    SpikeMetric metric = SpikeMetric::Memory;
    std::optional<std::uint64_t> before_bytes;
    std::optional<std::uint64_t> after_bytes;
    std::optional<std::int64_t> delta_bytes;
    std::optional<double> before_cpu;
    std::optional<double> after_cpu;
    std::optional<double> delta_cpu;
};

GroupCoverageQuery coverage_query(const SeriesQuery& query) {
    GroupCoverageQuery out;
    out.missing = query.missing;
    out.corrupt = query.corrupt;
    out.one_minute_enabled = query.one_minute_enabled;
    out.since_ms = query.since_ms;
    out.now_ms = query.now_ms;
    return out;
}

std::int64_t signed_delta(std::uint64_t after, std::uint64_t before) {
    if (after >= before) {
        const std::uint64_t delta = after - before;
        if (delta > static_cast<std::uint64_t>(std::numeric_limits<std::int64_t>::max())) {
            return std::numeric_limits<std::int64_t>::max();
        }
        return static_cast<std::int64_t>(delta);
    }
    const std::uint64_t delta = before - after;
    if (delta > static_cast<std::uint64_t>(std::numeric_limits<std::int64_t>::max())) {
        return std::numeric_limits<std::int64_t>::min();
    }
    return -static_cast<std::int64_t>(delta);
}

std::optional<double> cpu_of(const GroupEntry* entry) {
    if (entry == nullptr || !entry->cpu_valid) {
        return std::nullopt;
    }
    return static_cast<double>(entry->cpu_centi) / 100.0;
}

const GroupEntry* find_entry(const GroupSample& sample, int id_index) {
    const GroupEntry* found = nullptr;
    for (const GroupEntry& entry : sample.entries) {
        if (entry.id_index == id_index) {
            found = &entry;
        }
    }
    return found;
}

bool utf8_less(const std::string& left, const std::string& right) {
    const auto* lhs = reinterpret_cast<const unsigned char*>(left.data());
    const auto* rhs = reinterpret_cast<const unsigned char*>(right.data());
    const std::size_t count = std::min(left.size(), right.size());
    for (std::size_t index = 0; index < count; ++index) {
        if (lhs[index] != rhs[index]) {
            return lhs[index] < rhs[index];
        }
    }
    return left.size() < right.size();
}

std::string display_name(const GroupSeries& series, int index) {
    if (index >= 0 && static_cast<std::size_t>(index) < series.names.size() && !series.names[static_cast<std::size_t>(index)].empty()) {
        return series.names[static_cast<std::size_t>(index)];
    }
    if (index >= 0 && static_cast<std::size_t>(index) < series.ids.size()) {
        return series.ids[static_cast<std::size_t>(index)];
    }
    return {};
}

std::vector<GroupSample> dedupe_groups(std::vector<GroupSample> samples) {
    std::map<std::int64_t, GroupSample> last;
    for (GroupSample& sample : samples) {
        if (sample.timestamp_ms > 0) {
            last[sample.timestamp_ms] = std::move(sample);
        }
    }
    std::vector<GroupSample> out;
    out.reserve(last.size());
    for (auto& item : last) {
        out.push_back(std::move(item.second));
    }
    return out;
}

std::vector<SeriesHostSample> dedupe_host(std::vector<SeriesHostSample> samples) {
    std::map<std::int64_t, SeriesHostSample> last;
    for (SeriesHostSample& sample : samples) {
        if (sample.timestamp_ms > 0) {
            last[sample.timestamp_ms] = std::move(sample);
        }
    }
    std::vector<SeriesHostSample> out;
    out.reserve(last.size());
    for (auto& item : last) {
        out.push_back(std::move(item.second));
    }
    return out;
}

std::vector<GroupSample> ring_samples(
    const GroupSeries* series,
    const SeriesQuery& query,
    bool five,
    std::int64_t horizon) {
    if (series == nullptr || query.missing || query.corrupt) {
        return {};
    }
    const std::vector<GroupSample>& chosen = five ? series->five : series->one;
    std::vector<GroupSample> kept;
    for (const GroupSample& sample : chosen) {
        if (sample.timestamp_ms > 0 && sample.timestamp_ms <= horizon) {
            kept.push_back(sample);
        }
    }
    return dedupe_groups(std::move(kept));
}

std::vector<SeriesHostSample> host_samples(const SeriesHostRings& host, bool five, std::int64_t horizon) {
    const std::vector<SeriesHostSample>& chosen = five ? host.five : host.one;
    std::vector<SeriesHostSample> kept;
    for (const SeriesHostSample& sample : chosen) {
        if (sample.timestamp_ms > 0 && sample.timestamp_ms <= horizon) {
            kept.push_back(sample);
        }
    }
    return dedupe_host(std::move(kept));
}

std::vector<Observation> points_for(int id_index, const std::vector<GroupSample>& samples) {
    std::vector<Observation> points;
    for (const GroupSample& sample : samples) {
        const GroupEntry* entry = find_entry(sample, id_index);
        if (entry == nullptr) {
            continue;
        }
        Observation point;
        point.timestamp_ms = sample.timestamp_ms;
        point.memory = entry->memory_bytes;
        point.cpu_centi = entry->cpu_centi;
        point.cpu_valid = entry->cpu_valid;
        points.push_back(point);
    }
    return points;
}

std::optional<std::uint64_t> median_unsigned(std::vector<std::uint64_t> values) {
    if (values.empty()) {
        return std::nullopt;
    }
    std::sort(values.begin(), values.end());
    const std::size_t mid = values.size() / 2;
    if (values.size() % 2 == 1) {
        return values[mid];
    }
    const std::uint64_t low = values[mid - 1];
    const std::uint64_t high = values[mid];
    return low / 2 + high / 2 + ((low % 2) + (high % 2)) / 2;
}

std::optional<double> median_double(std::vector<double> values) {
    if (values.empty()) {
        return std::nullopt;
    }
    std::sort(values.begin(), values.end());
    const std::size_t mid = values.size() / 2;
    if (values.size() % 2 == 1) {
        return values[mid];
    }
    return (values[mid - 1] + values[mid]) / 2;
}

double round2(double value) {
    return std::round(value * 100.0) / 100.0;
}

std::vector<double> ranks(const std::vector<double>& values) {
    std::vector<std::size_t> order(values.size());
    for (std::size_t index = 0; index < order.size(); ++index) {
        order[index] = index;
    }
    std::sort(order.begin(), order.end(), [&](std::size_t left, std::size_t right) {
        if (values[left] != values[right]) {
            return values[left] < values[right];
        }
        return left < right;
    });
    std::vector<double> result(values.size(), 0);
    std::size_t index = 0;
    while (index < order.size()) {
        std::size_t end = index;
        while (end + 1 < order.size() && values[order[end + 1]] == values[order[index]]) {
            ++end;
        }
        const double average = static_cast<double>(index + 1 + end + 1) / 2;
        for (std::size_t cursor = index; cursor <= end; ++cursor) {
            result[order[cursor]] = average;
        }
        index = end + 1;
    }
    return result;
}

std::optional<double> pearson(const std::vector<double>& xs, const std::vector<double>& ys) {
    if (xs.size() != ys.size() || xs.size() < 2) {
        return std::nullopt;
    }
    const double count = static_cast<double>(xs.size());
    double mean_x = 0;
    double mean_y = 0;
    for (std::size_t index = 0; index < xs.size(); ++index) {
        mean_x += xs[index];
        mean_y += ys[index];
    }
    mean_x /= count;
    mean_y /= count;
    double numerator = 0;
    double dx = 0;
    double dy = 0;
    for (std::size_t index = 0; index < xs.size(); ++index) {
        const double x = xs[index] - mean_x;
        const double y = ys[index] - mean_y;
        numerator += x * y;
        dx += x * x;
        dy += y * y;
    }
    const double denominator = std::sqrt(dx * dy);
    if (!(denominator > 0) || !std::isfinite(denominator)) {
        return std::nullopt;
    }
    const double value = numerator / denominator;
    if (!std::isfinite(value)) {
        return std::nullopt;
    }
    return value;
}

std::optional<double> spearman(const std::vector<Observation>& points) {
    if (points.size() < 2) {
        return std::nullopt;
    }
    std::vector<double> time;
    std::vector<double> memory;
    time.reserve(points.size());
    memory.reserve(points.size());
    for (const Observation& point : points) {
        time.push_back(static_cast<double>(point.timestamp_ms));
        memory.push_back(static_cast<double>(point.memory));
    }
    return pearson(ranks(time), ranks(memory));
}

std::optional<double> least_squares(const std::vector<Observation>& points) {
    if (points.size() < 2) {
        return std::nullopt;
    }
    const std::int64_t origin = points.front().timestamp_ms;
    const double count = static_cast<double>(points.size());
    double mean_t = 0;
    double mean_m = 0;
    std::vector<double> hours(points.size());
    std::vector<double> memory(points.size());
    for (std::size_t index = 0; index < points.size(); ++index) {
        hours[index] = static_cast<double>(points[index].timestamp_ms - origin) / 3'600'000.0;
        memory[index] = static_cast<double>(points[index].memory);
        mean_t += hours[index];
        mean_m += memory[index];
    }
    mean_t /= count;
    mean_m /= count;
    double variance = 0;
    double covariance = 0;
    for (std::size_t index = 0; index < hours.size(); ++index) {
        const double delta_t = hours[index] - mean_t;
        variance += delta_t * delta_t;
        covariance += delta_t * (memory[index] - mean_m);
    }
    if (!(variance > 0)) {
        return std::nullopt;
    }
    const double slope = covariance / variance;
    return std::isfinite(slope) ? std::optional<double>(slope) : std::nullopt;
}

double monotonic_share(const std::vector<Observation>& points) {
    if (points.size() < 2) {
        return 0;
    }
    const std::int64_t floor = -static_cast<std::int64_t>(8ull * kMib);
    int ok = 0;
    for (std::size_t index = 1; index < points.size(); ++index) {
        if (signed_delta(points[index].memory, points[index - 1].memory) >= floor) {
            ++ok;
        }
    }
    return static_cast<double>(ok) / static_cast<double>(points.size() - 1);
}

bool holds_most(std::uint64_t largest, std::uint64_t net) {
    if (largest == 0 || net == 0) {
        return false;
    }
    if (largest > std::numeric_limits<std::uint64_t>::max() / 10) {
        return true;
    }
    if (net > std::numeric_limits<std::uint64_t>::max() / 7) {
        return false;
    }
    return largest * 10 >= net * 7;
}

bool single_step(const std::vector<Observation>& points, std::uint64_t net) {
    if (points.size() < 2 || net == 0) {
        return false;
    }
    std::uint64_t largest = 0;
    for (std::size_t index = 1; index < points.size(); ++index) {
        const std::int64_t delta = signed_delta(points[index].memory, points[index - 1].memory);
        if (delta > 0) {
            largest = std::max(largest, static_cast<std::uint64_t>(delta));
        }
    }
    return holds_most(largest, net);
}

bool at_least_percent(std::int64_t part, std::int64_t whole, std::int64_t percent) {
    if (part <= 0 || whole <= 0 || percent <= 0) {
        return false;
    }
    if (part > std::numeric_limits<std::int64_t>::max() / 100) {
        return true;
    }
    if (whole > std::numeric_limits<std::int64_t>::max() / percent) {
        return false;
    }
    return part * 100 >= whole * percent;
}

std::uint64_t percent_of(std::uint64_t total, std::uint64_t numerator, std::uint64_t denominator) {
    if (denominator == 0) {
        return 0;
    }
    if (total > std::numeric_limits<std::uint64_t>::max() / numerator) {
        return std::numeric_limits<std::uint64_t>::max() / denominator;
    }
    return total * numerator / denominator;
}

std::optional<std::uint64_t> last_total(const std::vector<SeriesHostSample>& hosts, std::int64_t since_ms) {
    for (auto it = hosts.rbegin(); it != hosts.rend(); ++it) {
        if (it->timestamp_ms >= since_ms && it->total_bytes) {
            return it->total_bytes;
        }
    }
    return std::nullopt;
}

std::uint64_t net_floor(const std::optional<std::uint64_t>& total) {
    return std::max(64ull * kMib, (total ? *total : 0ull) / 200);
}

std::optional<double> magnitude(const DiffGroup& group, bool cpu) {
    if (cpu) {
        if (!group.cpu_delta) {
            return std::nullopt;
        }
        return std::fabs(*group.cpu_delta);
    }
    if (!group.memory_delta) {
        return std::nullopt;
    }
    const std::int64_t delta = *group.memory_delta;
    if (delta >= 0) {
        return static_cast<double>(delta);
    }
    if (delta == std::numeric_limits<std::int64_t>::min()) {
        return static_cast<double>(std::numeric_limits<std::uint64_t>::max());
    }
    return static_cast<double>(-delta);
}

template <typename T>
std::vector<T> limit_prefix(std::vector<T> rows, int count) {
    if (count == 0) {
        return rows;
    }
    if (count < 0) {
        return {};
    }
    if (static_cast<std::size_t>(count) < rows.size()) {
        rows.resize(static_cast<std::size_t>(count));
    }
    return rows;
}

std::optional<LeakSuspect> leak_suspect(
    const std::string& id,
    const std::string& name,
    const std::vector<Observation>& points,
    int window_count,
    int minimum,
    std::uint64_t floor) {
    if (window_count <= 0 || points.size() * 2 < static_cast<std::size_t>(window_count) ||
        static_cast<int>(points.size()) < minimum) {
        return std::nullopt;
    }
    const std::uint64_t start = points.front().memory;
    const std::uint64_t end = points.back().memory;
    if (end <= start) {
        return std::nullopt;
    }
    const std::uint64_t net = end - start;
    if (net < floor) {
        return std::nullopt;
    }
    const std::optional<double> slope = least_squares(points);
    if (!slope || *slope < static_cast<double>(16ull * kMib)) {
        return std::nullopt;
    }
    const double share = monotonic_share(points);
    const std::optional<double> rho = spearman(points);
    const std::optional<double> rounded = rho ? std::optional<double>(round2(*rho)) : std::nullopt;
    const bool directional = share >= 0.75 || (rounded && *rounded >= 0.70);
    if (!directional || single_step(points, net)) {
        return std::nullopt;
    }
    LeakSuspect suspect;
    suspect.id = id;
    suspect.name = name;
    suspect.memory_start = start;
    suspect.memory_end = end;
    suspect.memory_delta = signed_delta(end, start);
    suspect.slope_bytes_per_hour = std::llround(*slope);
    suspect.monotonic_share = share;
    suspect.spearman_rho = rounded;
    suspect.sample_count = static_cast<int>(points.size());
    if (rounded && *rounded >= 0.85 && suspect.sample_count >= minimum) {
        suspect.confidence = "high";
    } else if (rounded && *rounded >= 0.70) {
        suspect.confidence = "medium";
    } else {
        suspect.confidence = "low";
    }
    return suspect;
}

double after_rank(const RawEvent& event) {
    if (event.metric == SpikeMetric::Memory) {
        return static_cast<double>(event.after_bytes.value_or(0));
    }
    return event.after_cpu.value_or(0);
}

std::vector<RawEvent> merge_events(std::vector<RawEvent> events) {
    std::sort(events.begin(), events.end(), [](const RawEvent& lhs, const RawEvent& rhs) {
        if (lhs.timestamp_ms != rhs.timestamp_ms) {
            return lhs.timestamp_ms < rhs.timestamp_ms;
        }
        return static_cast<int>(lhs.metric) < static_cast<int>(rhs.metric);
    });
    std::vector<std::vector<RawEvent>> clusters;
    for (const RawEvent& event : events) {
        std::size_t found = clusters.size();
        for (std::size_t index = 0; index < clusters.size(); ++index) {
            if (!clusters[index].empty() && clusters[index].back().metric == event.metric) {
                found = index;
            }
        }
        if (found < clusters.size() && event.timestamp_ms - clusters[found].back().timestamp_ms <= kMergeMs) {
            clusters[found].push_back(event);
            continue;
        }
        clusters.push_back({event});
    }
    std::vector<RawEvent> out;
    for (const std::vector<RawEvent>& cluster : clusters) {
        RawEvent best = cluster.front();
        for (const RawEvent& event : cluster) {
            const double left = after_rank(best);
            const double right = after_rank(event);
            if (right > left || (right == left && event.timestamp_ms < best.timestamp_ms)) {
                best = event;
            }
        }
        out.push_back(best);
    }
    return out;
}

std::vector<std::uint64_t> group_memory(
    int id_index,
    std::int64_t timestamp,
    const std::vector<GroupSample>& samples,
    int limit) {
    std::vector<std::uint64_t> values;
    for (const GroupSample& sample : samples) {
        if (!(sample.timestamp_ms < timestamp) || timestamp - sample.timestamp_ms > kBaselineMs) {
            continue;
        }
        if (const GroupEntry* entry = find_entry(sample, id_index)) {
            values.push_back(entry->memory_bytes);
        }
    }
    if (static_cast<int>(values.size()) > limit) {
        values.erase(values.begin(), values.end() - limit);
    }
    return values;
}

std::vector<double> group_cpu(
    int id_index,
    std::int64_t timestamp,
    const std::vector<GroupSample>& samples,
    int limit) {
    std::vector<double> values;
    for (const GroupSample& sample : samples) {
        if (!(sample.timestamp_ms < timestamp) || timestamp - sample.timestamp_ms > kBaselineMs) {
            continue;
        }
        if (const std::optional<double> cpu = cpu_of(find_entry(sample, id_index))) {
            values.push_back(*cpu);
        }
    }
    if (static_cast<int>(values.size()) > limit) {
        values.erase(values.begin(), values.end() - limit);
    }
    return values;
}

std::int64_t unexplained_bytes(std::int64_t host, const std::vector<SpikeCause>& causes) {
    std::int64_t sum = 0;
    for (const SpikeCause& cause : causes) {
        if (!cause.memory_delta) {
            continue;
        }
        const std::int64_t part = *cause.memory_delta;
        if (part > 0 && sum > std::numeric_limits<std::int64_t>::max() - part) {
            sum = std::numeric_limits<std::int64_t>::max();
        } else if (part < 0 && sum < std::numeric_limits<std::int64_t>::min() - part) {
            sum = std::numeric_limits<std::int64_t>::min();
        } else {
            sum += part;
        }
    }
    return host > sum ? host - sum : 0;
}

double unexplained_cpu(double host, const std::vector<SpikeCause>& causes) {
    double sum = 0;
    for (const SpikeCause& cause : causes) {
        if (cause.cpu_delta) {
            sum += *cause.cpu_delta;
        }
    }
    return host - sum > 0 ? host - sum : 0;
}

std::vector<SpikeCause> memory_causes(
    std::int64_t timestamp,
    std::int64_t host_delta,
    const GroupSeries* series,
    const SeriesQuery& query,
    const std::vector<GroupSample>& groups,
    bool five) {
    if (series == nullptr || query.missing || query.corrupt) {
        return {};
    }
    const GroupSample* sample = nullptr;
    for (const GroupSample& item : groups) {
        if (item.timestamp_ms == timestamp) {
            sample = &item;
        }
    }
    if (sample == nullptr) {
        return {};
    }
    const int limit = five ? 3 : 15;
    std::vector<SpikeCause> rows;
    for (const GroupEntry& entry : sample->entries) {
        if (entry.id_index >= series->ids.size()) {
            continue;
        }
        const std::optional<std::uint64_t> baseline =
            median_unsigned(group_memory(entry.id_index, timestamp, groups, limit));
        if (!baseline) {
            continue;
        }
        SpikeCause cause;
        cause.id = series->ids[entry.id_index];
        cause.name = display_name(*series, static_cast<int>(entry.id_index));
        cause.memory_before = *baseline;
        cause.memory_after = entry.memory_bytes;
        cause.memory_delta = signed_delta(entry.memory_bytes, *baseline);
        rows.push_back(std::move(cause));
    }
    std::sort(rows.begin(), rows.end(), [](const SpikeCause& lhs, const SpikeCause& rhs) {
        const std::int64_t left = lhs.memory_delta.value_or(std::numeric_limits<std::int64_t>::min());
        const std::int64_t right = rhs.memory_delta.value_or(std::numeric_limits<std::int64_t>::min());
        if (left != right) {
            return left > right;
        }
        return utf8_less(lhs.id, rhs.id);
    });
    std::vector<SpikeCause> chosen;
    for (std::size_t index = 0; index < rows.size(); ++index) {
        const std::int64_t delta = rows[index].memory_delta.value_or(0);
        if (at_least_percent(delta, host_delta, 10) || index < 5) {
            chosen.push_back(rows[index]);
        }
    }
    return chosen;
}

std::vector<SpikeCause> cpu_causes(
    std::int64_t timestamp,
    const GroupSeries* series,
    const SeriesQuery& query,
    const std::vector<GroupSample>& groups,
    bool five) {
    if (series == nullptr || query.missing || query.corrupt) {
        return {};
    }
    const GroupSample* sample = nullptr;
    for (const GroupSample& item : groups) {
        if (item.timestamp_ms == timestamp) {
            sample = &item;
        }
    }
    if (sample == nullptr) {
        return {};
    }
    const int limit = five ? 3 : 15;
    std::vector<SpikeCause> rows;
    for (const GroupEntry& entry : sample->entries) {
        if (entry.id_index >= series->ids.size()) {
            continue;
        }
        const std::optional<double> after = cpu_of(&entry);
        const std::optional<double> baseline =
            median_double(group_cpu(entry.id_index, timestamp, groups, limit));
        if (!after || !baseline) {
            continue;
        }
        SpikeCause cause;
        cause.id = series->ids[entry.id_index];
        cause.name = display_name(*series, static_cast<int>(entry.id_index));
        cause.cpu_before = *baseline;
        cause.cpu_after = *after;
        cause.cpu_delta = *after - *baseline;
        rows.push_back(std::move(cause));
    }
    std::sort(rows.begin(), rows.end(), [](const SpikeCause& lhs, const SpikeCause& rhs) {
        const double left = lhs.cpu_delta.value_or(-std::numeric_limits<double>::infinity());
        const double right = rhs.cpu_delta.value_or(-std::numeric_limits<double>::infinity());
        if (left != right) {
            return left > right;
        }
        return utf8_less(lhs.id, rhs.id);
    });
    std::vector<SpikeCause> chosen;
    for (std::size_t index = 0; index < rows.size(); ++index) {
        if (rows[index].cpu_delta.value_or(0) >= 5 || index < 5) {
            chosen.push_back(rows[index]);
        }
    }
    return chosen;
}

std::optional<RawEvent> memory_event(
    const SeriesHostSample& sample,
    const std::vector<SeriesHostSample>& recent,
    const SeriesHostSample* previous) {
    const std::optional<std::uint64_t> total = sample.total_bytes
        ? sample.total_bytes
        : (previous != nullptr ? previous->total_bytes : std::nullopt);
    const std::uint64_t known = total.value_or(0);
    const std::uint64_t baseline_floor = std::max(512ull * kMib, known / 20);
    const std::uint64_t step_floor = std::max(1ull << 30, percent_of(known, 8, 100));
    std::optional<std::pair<std::uint64_t, std::int64_t>> chosen;
    std::vector<std::uint64_t> values;
    values.reserve(recent.size());
    for (const SeriesHostSample& item : recent) {
        values.push_back(item.used_bytes);
    }
    if (const std::optional<std::uint64_t> baseline = median_unsigned(std::move(values))) {
        if (sample.used_bytes >= *baseline) {
            const std::int64_t delta = signed_delta(sample.used_bytes, *baseline);
            if (delta > 0 && static_cast<std::uint64_t>(delta) >= baseline_floor) {
                chosen = std::make_pair(*baseline, delta);
            }
        }
    }
    if (previous != nullptr && sample.used_bytes >= previous->used_bytes) {
        const std::int64_t delta = signed_delta(sample.used_bytes, previous->used_bytes);
        if (delta > 0 && static_cast<std::uint64_t>(delta) >= step_floor && (!chosen || delta > chosen->second)) {
            chosen = std::make_pair(previous->used_bytes, delta);
        }
    }
    if (!chosen) {
        return std::nullopt;
    }
    RawEvent event;
    event.timestamp_ms = sample.timestamp_ms;
    event.metric = SpikeMetric::Memory;
    event.before_bytes = chosen->first;
    event.after_bytes = sample.used_bytes;
    event.delta_bytes = chosen->second;
    return event;
}

std::optional<RawEvent> cpu_event(
    const SeriesHostSample& sample,
    const std::vector<SeriesHostSample>& recent,
    const SeriesHostSample* previous) {
    if (!sample.cpu_percent) {
        return std::nullopt;
    }
    const double current = *sample.cpu_percent;
    std::optional<std::pair<double, double>> chosen;
    std::vector<double> values;
    for (const SeriesHostSample& item : recent) {
        if (item.cpu_percent) {
            values.push_back(*item.cpu_percent);
        }
    }
    if (const std::optional<double> baseline = median_double(std::move(values))) {
        const double delta = current - *baseline;
        if (delta >= 30 && current >= 50) {
            chosen = std::make_pair(*baseline, delta);
        }
    }
    if (previous != nullptr && previous->cpu_percent) {
        const double delta = current - *previous->cpu_percent;
        if (delta >= 40 && (!chosen || delta > chosen->second)) {
            chosen = std::make_pair(*previous->cpu_percent, delta);
        }
    }
    if (!chosen) {
        return std::nullopt;
    }
    RawEvent event;
    event.timestamp_ms = sample.timestamp_ms;
    event.metric = SpikeMetric::Cpu;
    event.before_cpu = chosen->first;
    event.after_cpu = current;
    event.delta_cpu = chosen->second;
    return event;
}

std::vector<RawEvent> host_events(const std::vector<SeriesHostSample>& hosts, std::int64_t since_ms, bool five) {
    const int limit = five ? 3 : 15;
    std::vector<RawEvent> events;
    for (std::size_t index = 0; index < hosts.size(); ++index) {
        const SeriesHostSample& sample = hosts[index];
        if (sample.timestamp_ms < since_ms) {
            continue;
        }
        std::vector<SeriesHostSample> recent;
        for (std::size_t cursor = 0; cursor < index; ++cursor) {
            if (sample.timestamp_ms - hosts[cursor].timestamp_ms <= kBaselineMs) {
                recent.push_back(hosts[cursor]);
            }
        }
        if (static_cast<int>(recent.size()) > limit) {
            recent.erase(recent.begin(), recent.end() - limit);
        }
        const SeriesHostSample* previous = index > 0 ? &hosts[index - 1] : nullptr;
        if (const std::optional<RawEvent> memory = memory_event(sample, recent, previous)) {
            events.push_back(*memory);
        }
        if (const std::optional<RawEvent> cpu = cpu_event(sample, recent, previous)) {
            events.push_back(*cpu);
        }
    }
    return events;
}

SpikeEvent attribute(
    const RawEvent& event,
    const GroupSeries* series,
    const SeriesQuery& query,
    const std::vector<GroupSample>& groups,
    bool five) {
    SpikeEvent out;
    out.timestamp_ms = event.timestamp_ms;
    out.metric = event.metric;
    out.before_bytes = event.before_bytes;
    out.after_bytes = event.after_bytes;
    out.delta_bytes = event.delta_bytes;
    out.before_cpu = event.before_cpu;
    out.after_cpu = event.after_cpu;
    out.delta_cpu = event.delta_cpu;
    if (event.metric == SpikeMetric::Memory && event.delta_bytes) {
        out.groups = memory_causes(event.timestamp_ms, *event.delta_bytes, series, query, groups, five);
        out.unexplained_bytes = unexplained_bytes(*event.delta_bytes, out.groups);
    } else if (event.delta_cpu) {
        out.groups = cpu_causes(event.timestamp_ms, series, query, groups, five);
        out.unexplained_cpu = unexplained_cpu(*event.delta_cpu, out.groups);
    }
    return out;
}

std::optional<std::string> leak_note(
    const GroupCoverage& coverage,
    const std::vector<LeakSuspect>& suspects,
    const std::vector<SeriesHostSample>& hosts,
    std::int64_t since_ms,
    std::uint64_t floor) {
    if (!suspects.empty()) {
        return std::nullopt;
    }
    if (std::strcmp(coverage.status, "full") != 0) {
        return kShortHistoryNote;
    }
    const SeriesHostSample* first = nullptr;
    const SeriesHostSample* last = nullptr;
    int count = 0;
    for (const SeriesHostSample& sample : hosts) {
        if (sample.timestamp_ms < since_ms) {
            continue;
        }
        if (first == nullptr) {
            first = &sample;
        }
        last = &sample;
        ++count;
    }
    if (first == nullptr || last == nullptr || count < 2 || last->used_bytes <= first->used_bytes) {
        return std::nullopt;
    }
    return last->used_bytes - first->used_bytes >= floor ? std::optional<std::string>(kHostRiseNote) : std::nullopt;
}

json::Value time_json(const std::optional<std::int64_t>& milliseconds) {
    if (!milliseconds || *milliseconds < 0) {
        return json::Value::nul();
    }
    return json::Value::string(iso_utc(*milliseconds / 1000));
}

json::Value time_json(std::int64_t milliseconds) {
    return time_json(std::optional<std::int64_t>(milliseconds));
}

json::Value bytes_json(const std::optional<std::uint64_t>& value) {
    if (!value) {
        return json::Value::nul();
    }
    return json::Value::uinteger(*value);
}

json::Value signed_json(const std::optional<std::int64_t>& value) {
    if (!value) {
        return json::Value::nul();
    }
    return json::Value::integer(*value);
}

json::Value cpu_json(const std::optional<double>& value) {
    if (!value) {
        return json::Value::nul();
    }
    return json::Value::decimal(*value);
}

json::Value coverage_json(const GroupCoverage& coverage, const std::optional<std::string>& note) {
    return json::Value::object({
        {"from", time_json(coverage.from_ms)},
        {"note", note ? json::Value::string(*note) : json::Value::nul()},
        {"reason", coverage.reason == nullptr ? json::Value::nul() : json::Value::string(coverage.reason)},
        {"resolution", json::Value::string(coverage.resolution)},
        {"sampleCount", json::Value::integer(coverage.sample_count)},
        {"status", json::Value::string(coverage.status)},
        {"to", time_json(coverage.to_ms)},
    });
}

json::Value diff_group_json(const DiffGroup& group) {
    return json::Value::object({
        {"appeared", json::Value::boolean(group.appeared)},
        {"cpuDelta", cpu_json(group.cpu_delta)},
        {"cpuPercentAfter", cpu_json(group.cpu_after)},
        {"cpuPercentBefore", cpu_json(group.cpu_before)},
        {"disappeared", json::Value::boolean(group.disappeared)},
        {"id", json::Value::string(group.id)},
        {"memoryBytesAfter", bytes_json(group.memory_after)},
        {"memoryBytesBefore", bytes_json(group.memory_before)},
        {"memoryDelta", signed_json(group.memory_delta)},
        {"name", json::Value::string(group.name)},
    });
}

json::Value cause_json(const SpikeCause& cause, SpikeMetric metric) {
    if (metric == SpikeMetric::Memory) {
        return json::Value::object({
            {"after", bytes_json(cause.memory_after)},
            {"before", bytes_json(cause.memory_before)},
            {"delta", signed_json(cause.memory_delta)},
            {"id", json::Value::string(cause.id)},
            {"name", json::Value::string(cause.name)},
        });
    }
    return json::Value::object({
        {"after", cpu_json(cause.cpu_after)},
        {"before", cpu_json(cause.cpu_before)},
        {"delta", cpu_json(cause.cpu_delta)},
        {"id", json::Value::string(cause.id)},
        {"name", json::Value::string(cause.name)},
    });
}

json::Value event_json(const SpikeEvent& event) {
    std::vector<json::Value> groups;
    for (const SpikeCause& cause : event.groups) {
        groups.push_back(cause_json(cause, event.metric));
    }
    std::vector<std::pair<std::string, json::Value>> fields = {
        {"after", event.metric == SpikeMetric::Memory ? bytes_json(event.after_bytes) : cpu_json(event.after_cpu)},
        {"before", event.metric == SpikeMetric::Memory ? bytes_json(event.before_bytes) : cpu_json(event.before_cpu)},
        {"delta", event.metric == SpikeMetric::Memory ? signed_json(event.delta_bytes) : cpu_json(event.delta_cpu)},
        {"groups", json::Value::array(std::move(groups))},
        {"metric", json::Value::string(event.metric == SpikeMetric::Memory ? "memory" : "cpu")},
        {"timestamp", time_json(event.timestamp_ms)},
    };
    if (event.metric == SpikeMetric::Memory) {
        fields.emplace_back("unexplainedBytes", signed_json(event.unexplained_bytes));
    } else {
        fields.emplace_back("unexplainedCpu", cpu_json(event.unexplained_cpu));
    }
    return json::Value::object(std::move(fields));
}

std::string format_bytes(std::uint64_t bytes) {
    auto trim = [](double value, const char* unit) {
        const double rounded = std::round(value * 10.0) / 10.0;
        char buffer[64];
        if (std::fabs(rounded - std::round(rounded)) < 0.001) {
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

std::string signed_bytes(std::int64_t value) {
    if (value < 0) {
        const std::uint64_t magnitude = value == std::numeric_limits<std::int64_t>::min()
            ? static_cast<std::uint64_t>(std::numeric_limits<std::int64_t>::max()) + 1
            : static_cast<std::uint64_t>(-value);
        return "-" + format_bytes(magnitude);
    }
    return "+" + format_bytes(static_cast<std::uint64_t>(value));
}

std::string bytes_or_dash(const std::optional<std::uint64_t>& value) {
    return value ? format_bytes(*value) : "—";
}

std::string points_or_dash(const std::optional<double>& value) {
    if (!value) {
        return "—";
    }
    char buffer[32];
    std::snprintf(buffer, sizeof(buffer), "%.1f%%", *value);
    return buffer;
}

std::string signed_points(double value) {
    char buffer[32];
    std::snprintf(buffer, sizeof(buffer), "%+.1f", value);
    return buffer;
}

std::string iso_ms(const std::optional<std::int64_t>& milliseconds) {
    if (!milliseconds || *milliseconds < 0) {
        return {};
    }
    return iso_utc(*milliseconds / 1000);
}

std::string iso_ms(std::int64_t milliseconds) {
    return iso_ms(std::optional<std::int64_t>(milliseconds));
}

}  // namespace

DiffReport diff_report(const GroupSeries* series, const SeriesQuery& query) {
    const GroupCoverage coverage = coverage_for(series, coverage_query(query));
    const bool five = std::strcmp(coverage.resolution, "5m") == 0;
    const std::int64_t horizon = query.now_ms + kGroupSeriesFutureSlackMs;
    std::vector<GroupSample> window = ring_samples(series, query, five, horizon);
    window.erase(
        std::remove_if(window.begin(), window.end(), [&](const GroupSample& sample) {
            return sample.timestamp_ms < query.since_ms;
        }),
        window.end());
    DiffReport report;
    report.since_ms = query.since_ms;
    report.cpu = query.cpu;
    report.count = query.count;
    report.coverage = coverage;
    if (!window.empty()) {
        report.from_ms = window.front().timestamp_ms;
        report.to_ms = window.back().timestamp_ms;
    }
    if (series != nullptr && !query.missing && !query.corrupt && !window.empty()) {
        const GroupSample& first = window.front();
        const GroupSample& last = window.back();
        std::vector<int> indexes;
        auto add = [&](const GroupSample& sample) {
            for (const GroupEntry& entry : sample.entries) {
                if (entry.id_index < series->ids.size() &&
                    std::find(indexes.begin(), indexes.end(), static_cast<int>(entry.id_index)) == indexes.end()) {
                    indexes.push_back(static_cast<int>(entry.id_index));
                }
            }
        };
        add(first);
        add(last);
        for (int index : indexes) {
            const GroupEntry* before = find_entry(first, index);
            const GroupEntry* after = find_entry(last, index);
            DiffGroup group;
            group.id = series->ids[static_cast<std::size_t>(index)];
            group.name = display_name(*series, index);
            if (before != nullptr) {
                group.memory_before = before->memory_bytes;
            }
            if (after != nullptr) {
                group.memory_after = after->memory_bytes;
            }
            group.cpu_before = cpu_of(before);
            group.cpu_after = cpu_of(after);
            if (group.memory_before && group.memory_after) {
                group.memory_delta = signed_delta(*group.memory_after, *group.memory_before);
            }
            if (group.cpu_before && group.cpu_after) {
                group.cpu_delta = *group.cpu_after - *group.cpu_before;
            }
            group.appeared = before == nullptr;
            group.disappeared = after == nullptr;
            report.groups.push_back(std::move(group));
        }
        std::sort(report.groups.begin(), report.groups.end(), [&](const DiffGroup& lhs, const DiffGroup& rhs) {
            const std::optional<double> left = magnitude(lhs, query.cpu);
            const std::optional<double> right = magnitude(rhs, query.cpu);
            if (left && right && *left != *right) {
                return *left > *right;
            }
            if (left && !right) {
                return true;
            }
            if (!left && right) {
                return false;
            }
            return utf8_less(lhs.id, rhs.id);
        });
    }
    report.groups = limit_prefix(std::move(report.groups), query.count);
    if (report.groups.empty() && std::strcmp(coverage.status, "full") != 0) {
        report.note = kShortHistoryNote;
    }
    return report;
}

LeakReport leak_report(const GroupSeries* series, const SeriesHostRings& host, const SeriesQuery& query) {
    const GroupCoverage coverage = coverage_for(series, coverage_query(query));
    const bool five = std::strcmp(coverage.resolution, "5m") == 0;
    const std::int64_t horizon = query.now_ms + kGroupSeriesFutureSlackMs;
    std::vector<GroupSample> window = ring_samples(series, query, five, horizon);
    window.erase(
        std::remove_if(window.begin(), window.end(), [&](const GroupSample& sample) {
            return sample.timestamp_ms < query.since_ms;
        }),
        window.end());
    const std::vector<SeriesHostSample> hosts = host_samples(host, five, horizon);
    const std::uint64_t floor = net_floor(last_total(hosts, query.since_ms));
    LeakReport report;
    report.since_ms = query.since_ms;
    report.count = query.count;
    report.coverage = coverage;
    if (series != nullptr && !query.missing && !query.corrupt) {
        const int minimum = five ? kLeakMinimumFive : kLeakMinimumOne;
        for (std::size_t index = 0; index < series->ids.size(); ++index) {
            if (const std::optional<LeakSuspect> suspect = leak_suspect(
                    series->ids[index],
                    display_name(*series, static_cast<int>(index)),
                    points_for(static_cast<int>(index), window),
                    static_cast<int>(window.size()),
                    minimum,
                    floor)) {
                report.suspects.push_back(*suspect);
            }
        }
    }
    std::sort(report.suspects.begin(), report.suspects.end(), [](const LeakSuspect& lhs, const LeakSuspect& rhs) {
        if (lhs.slope_bytes_per_hour != rhs.slope_bytes_per_hour) {
            return lhs.slope_bytes_per_hour > rhs.slope_bytes_per_hour;
        }
        return utf8_less(lhs.id, rhs.id);
    });
    report.suspects = limit_prefix(std::move(report.suspects), query.count);
    report.note = leak_note(coverage, report.suspects, hosts, query.since_ms, floor);
    return report;
}

SpikeReport spike_report(const GroupSeries* series, const SeriesHostRings& host, const SeriesQuery& query) {
    const GroupCoverage coverage = coverage_for(series, coverage_query(query));
    const bool five = std::strcmp(coverage.resolution, "5m") == 0;
    const std::int64_t horizon = query.now_ms + kGroupSeriesFutureSlackMs;
    const std::vector<SeriesHostSample> hosts = host_samples(host, five, horizon);
    const std::vector<GroupSample> groups = ring_samples(series, query, five, horizon);
    SpikeReport report;
    report.since_ms = query.since_ms;
    report.count = query.count;
    report.coverage = coverage;
    for (const RawEvent& event : merge_events(host_events(hosts, query.since_ms, five))) {
        report.events.push_back(attribute(event, series, query, groups, five));
    }
    std::sort(report.events.begin(), report.events.end(), [](const SpikeEvent& lhs, const SpikeEvent& rhs) {
        if (lhs.timestamp_ms != rhs.timestamp_ms) {
            return lhs.timestamp_ms < rhs.timestamp_ms;
        }
        return lhs.metric == SpikeMetric::Memory && rhs.metric == SpikeMetric::Cpu;
    });
    if (query.count > 0 && static_cast<std::size_t>(query.count) < report.events.size()) {
        report.events.erase(report.events.begin(), report.events.end() - query.count);
    } else if (query.count < 0) {
        report.events.clear();
    }
    if (report.events.empty() && std::strcmp(coverage.status, "full") != 0) {
        report.note = kShortHistoryNote;
    }
    return report;
}

std::string diff_json(const DiffReport& report, std::string_view tool_version, std::int64_t now_unix_s) {
    std::vector<json::Value> groups;
    for (const DiffGroup& group : report.groups) {
        groups.push_back(diff_group_json(group));
    }
    json::Value data = json::Value::object({
        {"count", json::Value::integer(report.count)},
        {"coverage", coverage_json(report.coverage, report.note)},
        {"from", time_json(report.from_ms)},
        {"groups", json::Value::array(std::move(groups))},
        {"since", time_json(report.since_ms)},
        {"sort", json::Value::string(report.cpu ? "cpu" : "memory")},
        {"to", time_json(report.to_ms)},
    });
    return success_json("diff", std::move(data), tool_version, now_unix_s);
}

std::string leak_json(const LeakReport& report, std::string_view tool_version, std::int64_t now_unix_s) {
    std::vector<json::Value> suspects;
    for (const LeakSuspect& suspect : report.suspects) {
        suspects.push_back(json::Value::object({
            {"confidence", json::Value::string(suspect.confidence)},
            {"id", json::Value::string(suspect.id)},
            {"memoryBytesEnd", json::Value::uinteger(suspect.memory_end)},
            {"memoryBytesStart", json::Value::uinteger(suspect.memory_start)},
            {"memoryDelta", json::Value::integer(suspect.memory_delta)},
            {"monotonicShare", json::Value::fixed(suspect.monotonic_share, 2)},
            {"name", json::Value::string(suspect.name)},
            {"sampleCount", json::Value::integer(suspect.sample_count)},
            {"slopeBytesPerHour", json::Value::integer(suspect.slope_bytes_per_hour)},
            {"spearmanRho", suspect.spearman_rho ? json::Value::fixed(*suspect.spearman_rho, 2) : json::Value::nul()},
        }));
    }
    json::Value data = json::Value::object({
        {"count", json::Value::integer(report.count)},
        {"coverage", coverage_json(report.coverage, report.note)},
        {"since", time_json(report.since_ms)},
        {"suspects", json::Value::array(std::move(suspects))},
    });
    return success_json("leak", std::move(data), tool_version, now_unix_s);
}

std::string spike_json(const SpikeReport& report, std::string_view tool_version, std::int64_t now_unix_s) {
    std::vector<json::Value> events;
    for (const SpikeEvent& event : report.events) {
        events.push_back(event_json(event));
    }
    json::Value data = json::Value::object({
        {"count", json::Value::integer(report.count)},
        {"coverage", coverage_json(report.coverage, report.note)},
        {"events", json::Value::array(std::move(events))},
        {"since", time_json(report.since_ms)},
    });
    return success_json("spike", std::move(data), tool_version, now_unix_s);
}

std::string diff_text(const DiffReport& report) {
    const std::string from = iso_ms(report.from_ms);
    const std::string to = iso_ms(report.to_ms);
    const std::string span = from.empty() || to.empty() ? "no samples" : from + " -> " + to;
    std::string text = (report.cpu ? "cpu  " : "memory  ") + span + "  " + std::to_string(report.groups.size()) + " groups";
    for (const DiffGroup& group : report.groups) {
        text.push_back('\n');
        text += group.name;
        text += "  ";
        if (!report.cpu && group.appeared) {
            text += "appeared  — -> " + bytes_or_dash(group.memory_after);
        } else if (!report.cpu && group.disappeared) {
            text += "disappeared  " + bytes_or_dash(group.memory_before) + " -> —";
        } else if (report.cpu && group.appeared) {
            text += "appeared  — -> " + points_or_dash(group.cpu_after);
        } else if (report.cpu && group.disappeared) {
            text += "disappeared  " + points_or_dash(group.cpu_before) + " -> —";
        } else if (report.cpu) {
            text += signed_points(group.cpu_delta.value_or(0)) + "  " + points_or_dash(group.cpu_before) + " -> " +
                points_or_dash(group.cpu_after);
        } else {
            text += signed_bytes(group.memory_delta.value_or(0)) + "  " + bytes_or_dash(group.memory_before) + " -> " +
                bytes_or_dash(group.memory_after);
        }
    }
    if (report.note) {
        text.push_back('\n');
        text += *report.note;
    }
    return text;
}

std::string leak_text(const LeakReport& report) {
    std::string text = std::to_string(report.suspects.size()) + " suspects  " + report.coverage.resolution;
    for (const LeakSuspect& suspect : report.suspects) {
        text.push_back('\n');
        text += suspect.name + "  " + signed_bytes(suspect.memory_delta) + "  " +
            signed_bytes(suspect.slope_bytes_per_hour) + "/h  " + suspect.confidence;
    }
    if (report.note) {
        text.push_back('\n');
        text += *report.note;
    }
    return text;
}

std::string spike_text(const SpikeReport& report) {
    std::string text = std::to_string(report.events.size()) + " events";
    for (const SpikeEvent& event : report.events) {
        text.push_back('\n');
        const std::string when = iso_ms(event.timestamp_ms);
        text += when.empty() ? "—" : when;
        if (event.metric == SpikeMetric::Memory) {
            text += "  memory  " + signed_bytes(event.delta_bytes.value_or(0)) + "  " + bytes_or_dash(event.before_bytes) +
                " -> " + bytes_or_dash(event.after_bytes);
            for (const SpikeCause& cause : event.groups) {
                text += "\n  " + cause.name + "  " + signed_bytes(cause.memory_delta.value_or(0));
            }
            if (event.unexplained_bytes) {
                text += "\n  unexplained  " + format_bytes(static_cast<std::uint64_t>(*event.unexplained_bytes));
            }
        } else {
            text += "  cpu  " + signed_points(event.delta_cpu.value_or(0)) + "  " + points_or_dash(event.before_cpu) +
                " -> " + points_or_dash(event.after_cpu);
            for (const SpikeCause& cause : event.groups) {
                text += "\n  " + cause.name + "  " + signed_points(cause.cpu_delta.value_or(0));
            }
            if (event.unexplained_cpu) {
                char buffer[32];
                std::snprintf(buffer, sizeof(buffer), "%.1f", *event.unexplained_cpu);
                text += "\n  unexplained  ";
                text += buffer;
            }
        }
    }
    if (report.note) {
        text.push_back('\n');
        text += *report.note;
    }
    return text;
}

std::string series_render(
    SeriesCommand command,
    const GroupSeries* series,
    const SeriesQuery& query,
    const SeriesHostRings& host,
    bool as_json,
    std::string_view tool_version,
    std::int64_t now_unix_s) {
    switch (command) {
    case SeriesCommand::Diff: {
        const DiffReport report = diff_report(series, query);
        return as_json ? diff_json(report, tool_version, now_unix_s) : diff_text(report);
    }
    case SeriesCommand::Leak: {
        const LeakReport report = leak_report(series, host, query);
        return as_json ? leak_json(report, tool_version, now_unix_s) : leak_text(report);
    }
    case SeriesCommand::Spike: {
        const SpikeReport report = spike_report(series, host, query);
        return as_json ? spike_json(report, tool_version, now_unix_s) : spike_text(report);
    }
    }
    return {};
}

}  // namespace memtree
