#include "history_codec.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace memtree {
namespace {

constexpr std::size_t kHeaderBytes = 12;
constexpr std::size_t kMtw1RecordBytes = 24;
constexpr std::size_t kMtw2RecordBytes = 32;

void append_u16(std::vector<unsigned char>& out, unsigned value) {
    out.push_back(static_cast<unsigned char>(value & 0xffu));
    out.push_back(static_cast<unsigned char>((value >> 8) & 0xffu));
}

void append_u64(std::vector<unsigned char>& out, std::uint64_t value) {
    for (int shift = 0; shift < 64; shift += 8) {
        out.push_back(static_cast<unsigned char>((value >> shift) & 0xffu));
    }
}

unsigned read_u16(const unsigned char* data) {
    return static_cast<unsigned>(data[0]) | (static_cast<unsigned>(data[1]) << 8);
}

std::uint64_t read_u64(const unsigned char* data) {
    std::uint64_t value = 0;
    for (int index = 0; index < 8; ++index) {
        value |= static_cast<std::uint64_t>(data[index]) << (index * 8);
    }
    return value;
}

int cpu_centi(const HistorySample& sample) {
    if (!sample.cpu_known) {
        return 0;
    }
    const int centi = static_cast<int>(std::lround(sample.cpu_percent * 100.0));
    return std::clamp(centi, 0, 65535);
}

void append_mtw2(std::vector<unsigned char>& out, const HistorySample& sample) {
    append_u64(out, static_cast<std::uint64_t>(sample.timestamp_ms));
    append_u64(out, sample.used_bytes);
    append_u64(out, sample.total_known ? sample.total_bytes : 0);
    append_u16(out, static_cast<unsigned>(std::clamp(sample.mem_percent, 0, 100)));
    append_u16(out, static_cast<unsigned>(cpu_centi(sample)));
    out.push_back(sample.cpu_known ? 1 : 0);
    out.push_back(sample.total_known ? 1 : 0);
    out.push_back(0);
    out.push_back(0);
}

bool read_mtw1(const unsigned char* data, HistorySample& sample) {
    const std::uint64_t stamp = read_u64(data);
    if (stamp == 0 || stamp > static_cast<std::uint64_t>(INT64_MAX)) {
        return false;
    }
    sample = HistorySample{};
    sample.timestamp_ms = static_cast<std::int64_t>(stamp);
    sample.used_bytes = read_u64(data + 8);
    sample.mem_percent = std::clamp(static_cast<int>(read_u16(data + 16)), 0, 100);
    const unsigned centi = read_u16(data + 18);
    sample.cpu_known = (data[20] & 1u) != 0;
    sample.cpu_percent = sample.cpu_known ? static_cast<double>(centi) / 100.0 : 0;
    sample.total_known = false;
    sample.total_bytes = 0;
    return true;
}

bool read_mtw2(const unsigned char* data, HistorySample& sample) {
    if (!read_mtw1(data, sample)) {
        return false;
    }
    sample.total_bytes = read_u64(data + 16);
    sample.mem_percent = std::clamp(static_cast<int>(read_u16(data + 24)), 0, 100);
    const unsigned centi = read_u16(data + 26);
    sample.cpu_known = (data[28] & 1u) != 0;
    sample.cpu_percent = sample.cpu_known ? static_cast<double>(centi) / 100.0 : 0;
    sample.total_known = data[29] != 0;
    if (!sample.total_known) {
        sample.total_bytes = 0;
    }
    return true;
}

bool read_records(
    const unsigned char* data,
    std::size_t size,
    std::size_t offset,
    int count,
    std::size_t record_bytes,
    bool mtw2,
    std::vector<HistorySample>& out) {
    out.clear();
    out.reserve(static_cast<std::size_t>(count));
    for (int index = 0; index < count; ++index) {
        if (offset + record_bytes > size) {
            return false;
        }
        HistorySample sample;
        const bool ok = mtw2 ? read_mtw2(data + offset, sample) : read_mtw1(data + offset, sample);
        if (!ok) {
            return false;
        }
        out.push_back(sample);
        offset += record_bytes;
    }
    return true;
}

}  // namespace

std::vector<unsigned char> encode_mtw2(const HistoryRings& rings) {
    const auto one_count = static_cast<unsigned>(std::min(rings.one.size(), static_cast<std::size_t>(65535)));
    const auto five_count = static_cast<unsigned>(std::min(rings.five.size(), static_cast<std::size_t>(65535)));
    std::vector<unsigned char> bytes;
    bytes.reserve(kHeaderBytes + (one_count + five_count) * kMtw2RecordBytes);
    bytes.push_back('M');
    bytes.push_back('T');
    bytes.push_back('W');
    bytes.push_back('2');
    append_u16(bytes, 2);
    append_u16(bytes, one_count);
    append_u16(bytes, five_count);
    append_u16(bytes, 0);
    for (unsigned index = 0; index < one_count; ++index) {
        append_mtw2(bytes, rings.one[index]);
    }
    for (unsigned index = 0; index < five_count; ++index) {
        append_mtw2(bytes, rings.five[index]);
    }
    return bytes;
}

std::optional<HistoryRings> decode_history(const unsigned char* data, std::size_t size) {
    if (data == nullptr || size < kHeaderBytes) {
        return std::nullopt;
    }
    const bool mtw2 = std::memcmp(data, "MTW2", 4) == 0;
    const bool mtw1 = std::memcmp(data, "MTW1", 4) == 0;
    if (!mtw1 && !mtw2) {
        return std::nullopt;
    }
    const unsigned version = read_u16(data + 4);
    if ((mtw1 && version != 1) || (mtw2 && version != 2)) {
        return std::nullopt;
    }
    const int one_count = static_cast<int>(read_u16(data + 6));
    const int five_count = static_cast<int>(read_u16(data + 8));
    const std::size_t record_bytes = mtw2 ? kMtw2RecordBytes : kMtw1RecordBytes;
    const std::size_t needed = kHeaderBytes + static_cast<std::size_t>(one_count + five_count) * record_bytes;
    if (size < needed) {
        return std::nullopt;
    }
    HistoryRings rings;
    if (!read_records(data, size, kHeaderBytes, one_count, record_bytes, mtw2, rings.one)) {
        return std::nullopt;
    }
    const std::size_t five_offset = kHeaderBytes + static_cast<std::size_t>(one_count) * record_bytes;
    if (!read_records(data, size, five_offset, five_count, record_bytes, mtw2, rings.five)) {
        return std::nullopt;
    }
    return rings;
}

bool history_sample_fresh(std::int64_t timestamp_ms, std::int64_t now_ms, std::int64_t window_ms) {
    if (timestamp_ms > now_ms + kHistoryFutureSlackMs) {
        return false;
    }
    return timestamp_ms + window_ms >= now_ms;
}

void trim_history(HistoryRings& rings, std::int64_t now_ms) {
    auto keep = [&](std::vector<HistorySample>& samples, std::int64_t window) {
        std::vector<HistorySample> fresh;
        fresh.reserve(samples.size());
        for (const HistorySample& sample : samples) {
            if (history_sample_fresh(sample.timestamp_ms, now_ms, window)) {
                fresh.push_back(sample);
            }
        }
        samples.swap(fresh);
    };
    keep(rings.one, kHistoryDayMs);
    keep(rings.five, kHistoryWeekMs);
}

}  // namespace memtree
