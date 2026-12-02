#include "history.h"

#include <windows.h>

#include <algorithm>
#include <chrono>
#include <cstring>
#include <vector>

namespace memtree {
namespace {

constexpr std::int64_t kGapMs = 90 * 1000;

std::wstring history_path(bool create_directory) {
    wchar_t buffer[1024];
    const DWORD length = GetEnvironmentVariableW(L"LOCALAPPDATA", buffer, 1024);
    if (length == 0 || length >= 1024) {
        return {};
    }
    std::wstring directory = buffer;
    directory += L"\\memtree";
    if (create_directory) {
        CreateDirectoryW(directory.c_str(), nullptr);
    }
    directory += L"\\history.bin";
    return directory;
}

bool read_file_bytes(const std::wstring& path, std::vector<unsigned char>& bytes, std::wstring& error) {
    error.clear();
    HANDLE file = CreateFileW(
        path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) {
        const DWORD code = GetLastError();
        if (code == ERROR_FILE_NOT_FOUND || code == ERROR_PATH_NOT_FOUND) {
            return true;
        }
        error = L"Couldn't read history.";
        return false;
    }
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file, &size) || size.QuadPart < 0 || size.QuadPart > 16 * 1024 * 1024) {
        CloseHandle(file);
        error = L"Couldn't read history.";
        return false;
    }
    bytes.resize(static_cast<size_t>(size.QuadPart));
    if (bytes.empty()) {
        CloseHandle(file);
        error = L"Couldn't read history.";
        return false;
    }
    DWORD read = 0;
    const BOOL ok = ReadFile(file, bytes.data(), static_cast<DWORD>(bytes.size()), &read, nullptr);
    CloseHandle(file);
    if (!ok || read != bytes.size()) {
        error = L"Couldn't read history.";
        return false;
    }
    return true;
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
    out.total_bytes = samples.back().total_bytes;
    out.total_known = samples.back().total_known;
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

std::int64_t current_time_ms() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
}

bool read_history_disk(HistoryRings& rings, std::wstring& error) {
    rings = HistoryRings{};
    error.clear();
    const std::wstring path = history_path(false);
    if (path.empty()) {
        return true;
    }
    std::vector<unsigned char> bytes;
    if (!read_file_bytes(path, bytes, error)) {
        return false;
    }
    if (bytes.empty()) {
        return true;
    }
    const auto decoded = decode_history(bytes.data(), bytes.size());
    if (!decoded) {
        error = L"Couldn't read history.";
        return false;
    }
    rings = *decoded;
    trim_history(rings, current_time_ms());
    return true;
}

HistoryStore::HistoryStore()
    : one_(new Ring(kOneMinuteCapacity)), five_(new Ring(kFiveMinuteCapacity)), path_(history_path(true)) {
    std::lock_guard<std::mutex> lock(mu_);
    load_unlocked();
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
    std::lock_guard<std::mutex> lock(mu_);
    if (metrics.total_bytes == 0 || one_ == nullptr || five_ == nullptr) {
        return;
    }
    if (last_ms_ != 0) {
        const std::int64_t gap = now_ms - last_ms_;
        if (gap < kHistoryMinuteMs) {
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
    sample.total_bytes = metrics.total_bytes;
    sample.total_known = metrics.total_bytes > 0;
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
    std::lock_guard<std::mutex> lock(mu_);
    if (path_.empty() || one_ == nullptr || five_ == nullptr) {
        return;
    }
    drop_stale_unlocked(current_time_ms());
    HistoryRings rings;
    rings.one = one_->elements();
    rings.five = five_->elements();
    const std::vector<unsigned char> bytes = encode_mtw2(rings);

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

std::vector<HistorySample> HistoryStore::samples(HistoryBucket bucket) const {
    std::lock_guard<std::mutex> lock(mu_);
    HistoryRings rings;
    if (one_ != nullptr) {
        rings.one = one_->elements();
    }
    if (five_ != nullptr) {
        rings.five = five_->elements();
    }
    trim_history(rings, current_time_ms());
    if (bucket == HistoryBucket::FiveMinute) {
        return rings.five;
    }
    return rings.one;
}

void HistoryStore::load_unlocked() {
    if (path_.empty() || one_ == nullptr || five_ == nullptr) {
        return;
    }
    std::vector<unsigned char> bytes;
    std::wstring error;
    if (!read_file_bytes(path_, bytes, error) || bytes.empty()) {
        return;
    }
    const auto decoded = decode_history(bytes.data(), bytes.size());
    if (!decoded) {
        return;
    }
    HistoryRings rings = *decoded;
    trim_history(rings, current_time_ms());
    one_->replace(rings.one);
    five_->replace(rings.five);
    if (!rings.one.empty()) {
        last_ms_ = rings.one.back().timestamp_ms;
    }
}

void HistoryStore::drop_stale_unlocked(std::int64_t now_ms) {
    if (one_ == nullptr || five_ == nullptr) {
        return;
    }
    HistoryRings rings;
    rings.one = one_->elements();
    rings.five = five_->elements();
    trim_history(rings, now_ms);
    one_->replace(rings.one);
    five_->replace(rings.five);
}

}  // namespace memtree
