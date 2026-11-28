#include "history.h"

#include <windows.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <vector>

namespace memtree {

struct HistoryStore::Ring {
    explicit Ring(int capacity) : capacity_(std::max(capacity, 1)) {}

    void append(const HistorySample& sample) {
        if (static_cast<int>(storage_.size()) < capacity_) {
            storage_.push_back(sample);
            count_ = static_cast<int>(storage_.size());
            return;
        }
        storage_[static_cast<size_t>(start_)] = sample;
        start_ = (start_ + 1) % capacity_;
        count_ = capacity_;
    }

    std::vector<HistorySample> elements() const {
        std::vector<HistorySample> out;
        out.reserve(static_cast<size_t>(count_));
        if (count_ == 0) {
            return out;
        }
        if (static_cast<int>(storage_.size()) < capacity_) {
            return storage_;
        }
        for (int index = 0; index < count_; ++index) {
            out.push_back(storage_[static_cast<size_t>((start_ + index) % capacity_)]);
        }
        return out;
    }

    void replace(const std::vector<HistorySample>& samples) {
        storage_.clear();
        start_ = 0;
        count_ = 0;
        for (const HistorySample& sample : samples) {
            append(sample);
        }
    }

    int capacity_ = 1;
    int start_ = 0;
    int count_ = 0;
    std::vector<HistorySample> storage_;
};

namespace {

constexpr int kRecordBytes = 24;
constexpr std::int64_t kMinuteMs = 60 * 1000;
constexpr std::int64_t kGapMs = 90 * 1000;
constexpr std::int64_t kDayMs = 24 * 60 * kMinuteMs;
constexpr std::int64_t kWeekMs = 7 * kDayMs;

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

void append_record(std::vector<unsigned char>& out, const HistorySample& sample) {
    append_u64(out, static_cast<std::uint64_t>(sample.timestamp_ms));
    append_u64(out, sample.used_bytes);
    const int percent = std::clamp(sample.mem_percent, 0, 100);
    append_u16(out, static_cast<unsigned>(percent));
    int centi = 0;
    if (sample.cpu_known) {
        centi = static_cast<int>(std::lround(sample.cpu_percent * 100.0));
        centi = std::clamp(centi, 0, 65535);
    }
    append_u16(out, static_cast<unsigned>(centi));
    out.push_back(sample.cpu_known ? 1 : 0);
    out.push_back(0);
    out.push_back(0);
    out.push_back(0);
}

bool read_record(const unsigned char* data, HistorySample& sample) {
    const std::uint64_t stamp = read_u64(data);
    if (stamp > static_cast<std::uint64_t>(INT64_MAX)) {
        return false;
    }
    sample.timestamp_ms = static_cast<std::int64_t>(stamp);
    sample.used_bytes = read_u64(data + 8);
    sample.mem_percent = std::clamp(static_cast<int>(read_u16(data + 16)), 0, 100);
    const unsigned centi = read_u16(data + 18);
    sample.cpu_known = (data[20] & 1u) != 0;
    sample.cpu_percent = sample.cpu_known ? static_cast<double>(centi) / 100.0 : 0;
    return sample.timestamp_ms > 0;
}

std::wstring history_file() {
    wchar_t buffer[1024];
    const DWORD length = GetEnvironmentVariableW(L"LOCALAPPDATA", buffer, 1024);
    if (length == 0 || length >= 1024) {
        return {};
    }
    std::wstring directory = buffer;
    directory += L"\\memtree";
    CreateDirectoryW(directory.c_str(), nullptr);
    directory += L"\\history.bin";
    return directory;
}

bool fresh(const HistorySample& sample, std::int64_t now, std::int64_t window) {
    if (sample.timestamp_ms > now + 5 * kMinuteMs) {
        return false;
    }
    return sample.timestamp_ms + window >= now;
}

std::vector<HistorySample> keep_fresh(const std::vector<HistorySample>& samples, std::int64_t now, std::int64_t window) {
    std::vector<HistorySample> kept;
    kept.reserve(samples.size());
    for (const HistorySample& sample : samples) {
        if (fresh(sample, now, window)) {
            kept.push_back(sample);
        }
    }
    return kept;
}

HistorySample average_of(const std::vector<HistorySample>& samples) {
    HistorySample out = samples.back();
    std::uint64_t used = 0;
    int percent = 0;
    double cpu = 0;
    int cpu_count = 0;
    for (const HistorySample& sample : samples) {
        used += sample.used_bytes;
        percent += sample.mem_percent;
        if (sample.cpu_known) {
            cpu += sample.cpu_percent;
            ++cpu_count;
        }
    }
    const auto count = static_cast<std::uint64_t>(samples.size());
    out.used_bytes = used / count;
    out.mem_percent = percent / static_cast<int>(samples.size());
    if (cpu_count > 0) {
        out.cpu_percent = cpu / static_cast<double>(cpu_count);
        out.cpu_known = true;
    } else {
        out.cpu_percent = 0;
        out.cpu_known = false;
    }
    return out;
}

}  // namespace

std::int64_t current_time_ms() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
}

HistoryStore::HistoryStore()
    : one_(new Ring(kOneMinuteCapacity)), five_(new Ring(kFiveMinuteCapacity)), path_(history_file()) {
    load();
}

HistoryStore::~HistoryStore() {
    if (dirty_) {
        save();
    }
    delete one_;
    delete five_;
    one_ = nullptr;
    five_ = nullptr;
}

void HistoryStore::record(const HostMetrics& metrics, std::int64_t now_ms) {
    if (metrics.total_bytes == 0 || one_ == nullptr || five_ == nullptr) {
        return;
    }
    if (last_ms_ != 0) {
        const std::int64_t gap = now_ms - last_ms_;
        if (gap < kMinuteMs) {
            return;
        }
        if (gap > kGapMs) {
            pending_.clear();
        }
    }
    last_ms_ = now_ms;
    HistorySample sample;
    sample.timestamp_ms = now_ms;
    sample.used_bytes = metrics.used_bytes;
    sample.mem_percent = std::clamp(metrics.mem_percent, 0, 100);
    sample.cpu_percent = metrics.cpu_known ? metrics.cpu_percent : 0;
    sample.cpu_known = metrics.cpu_known;
    one_->append(sample);
    pending_.push_back(sample);
    if (pending_.size() >= 5) {
        five_->append(average_of(pending_));
        pending_.clear();
    }
    dirty_ = true;
}

void HistoryStore::save() {
    if (path_.empty() || one_ == nullptr || five_ == nullptr) {
        return;
    }
    drop_stale(current_time_ms());
    const std::vector<HistorySample> one = one_->elements();
    const std::vector<HistorySample> five = five_->elements();
    std::vector<unsigned char> bytes;
    bytes.reserve(12 + (one.size() + five.size()) * kRecordBytes);
    bytes.push_back('M');
    bytes.push_back('T');
    bytes.push_back('W');
    bytes.push_back('1');
    append_u16(bytes, 1);
    append_u16(bytes, static_cast<unsigned>(std::min(one.size(), static_cast<size_t>(65535))));
    append_u16(bytes, static_cast<unsigned>(std::min(five.size(), static_cast<size_t>(65535))));
    append_u16(bytes, 0);
    for (const HistorySample& sample : one) {
        append_record(bytes, sample);
    }
    for (const HistorySample& sample : five) {
        append_record(bytes, sample);
    }

    const std::wstring temporary = path_ + L".tmp";
    HANDLE file = CreateFileW(
        temporary.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) {
        return;
    }
    DWORD written = 0;
    const BOOL ok = WriteFile(file, bytes.data(), static_cast<DWORD>(bytes.size()), &written, nullptr);
    CloseHandle(file);
    if (!ok || written != bytes.size()) {
        DeleteFileW(temporary.c_str());
        return;
    }
    if (!MoveFileExW(temporary.c_str(), path_.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        DeleteFileW(temporary.c_str());
        return;
    }
    dirty_ = false;
}

void HistoryStore::load() {
    if (path_.empty() || one_ == nullptr || five_ == nullptr) {
        return;
    }
    HANDLE file = CreateFileW(
        path_.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) {
        return;
    }
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file, &size) || size.QuadPart < 12 || size.QuadPart > 16 * 1024 * 1024) {
        CloseHandle(file);
        return;
    }
    std::vector<unsigned char> data(static_cast<size_t>(size.QuadPart));
    DWORD read = 0;
    const BOOL ok = ReadFile(file, data.data(), static_cast<DWORD>(data.size()), &read, nullptr);
    CloseHandle(file);
    if (!ok || read != data.size()) {
        return;
    }
    if (std::memcmp(data.data(), "MTW1", 4) != 0 || read_u16(data.data() + 4) != 1) {
        return;
    }
    const int one_count = static_cast<int>(read_u16(data.data() + 6));
    const int five_count = static_cast<int>(read_u16(data.data() + 8));
    const size_t needed = 12 + static_cast<size_t>(one_count + five_count) * kRecordBytes;
    if (data.size() < needed) {
        return;
    }
    std::vector<HistorySample> one;
    std::vector<HistorySample> five;
    size_t offset = 12;
    for (int index = 0; index < one_count; ++index) {
        HistorySample sample;
        if (!read_record(data.data() + offset, sample)) {
            return;
        }
        one.push_back(sample);
        offset += kRecordBytes;
    }
    for (int index = 0; index < five_count; ++index) {
        HistorySample sample;
        if (!read_record(data.data() + offset, sample)) {
            return;
        }
        five.push_back(sample);
        offset += kRecordBytes;
    }
    const std::int64_t now = current_time_ms();
    one_->replace(keep_fresh(one, now, kDayMs));
    five_->replace(keep_fresh(five, now, kWeekMs));
    const std::vector<HistorySample> kept = one_->elements();
    if (!kept.empty()) {
        last_ms_ = kept.back().timestamp_ms;
    }
}

void HistoryStore::drop_stale(std::int64_t now_ms) {
    if (one_ == nullptr || five_ == nullptr) {
        return;
    }
    one_->replace(keep_fresh(one_->elements(), now_ms, kDayMs));
    five_->replace(keep_fresh(five_->elements(), now_ms, kWeekMs));
}

}  // namespace memtree
