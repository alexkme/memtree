#include "groups_store.h"

#include "format.h"

#include <windows.h>

namespace memtree {
namespace {

std::wstring groups_path(bool create_directory) {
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
    directory += L"\\groups.bin";
    return directory;
}

}  // namespace

GroupBuffer read_groups_file() {
    GroupBuffer loaded;
    const std::wstring path = groups_path(false);
    if (path.empty()) {
        loaded.missing = true;
        return loaded;
    }
    HANDLE file = CreateFileW(
        path.c_str(),
        GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        FILE_ATTRIBUTE_NORMAL,
        nullptr);
    if (file == INVALID_HANDLE_VALUE) {
        const DWORD code = GetLastError();
        if (code == ERROR_FILE_NOT_FOUND || code == ERROR_PATH_NOT_FOUND) {
            loaded.missing = true;
            return loaded;
        }
        loaded.missing = false;
        loaded.corrupt = true;
        return loaded;
    }
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file, &size) || size.QuadPart < 0 || static_cast<std::uint64_t>(size.QuadPart) > kGroupSeriesMaxBytes) {
        CloseHandle(file);
        loaded.missing = false;
        loaded.corrupt = true;
        return loaded;
    }
    if (size.QuadPart == 0) {
        CloseHandle(file);
        loaded.missing = false;
        loaded.corrupt = true;
        return loaded;
    }
    std::vector<unsigned char> bytes(static_cast<std::size_t>(size.QuadPart));
    DWORD read = 0;
    const BOOL ok = ReadFile(file, bytes.data(), static_cast<DWORD>(bytes.size()), &read, nullptr);
    CloseHandle(file);
    if (!ok || read != bytes.size()) {
        loaded.missing = false;
        loaded.corrupt = true;
        return loaded;
    }
    const GroupFileInfo info = inspect_groups(bytes.data(), bytes.size());
    if (!info.valid) {
        loaded.missing = false;
        loaded.corrupt = true;
        return loaded;
    }
    loaded.packed = std::move(bytes);
    loaded.missing = false;
    loaded.corrupt = false;
    loaded.last_five_ms = info.last_five_ms;
    return loaded;
}

std::vector<GroupObservation> observations_from_groups(const std::vector<ProcessGroup>& groups) {
    std::vector<GroupObservation> observations;
    observations.reserve(groups.size());
    for (const ProcessGroup& group : groups) {
        GroupObservation item;
        item.id = to_utf8(group.id);
        item.name = to_utf8(group.name);
        item.memory_bytes = group.memory;
        item.cpu_percent = group.cpu;
        item.cpu_known = group.cpu_known;
        observations.push_back(std::move(item));
    }
    return observations;
}

GroupSeriesStore::GroupSeriesStore() : path_(groups_path(true)) {
    buffer_ = read_groups_file();
}

GroupSeriesStore::~GroupSeriesStore() {
    save();
}

bool GroupSeriesStore::due(std::int64_t now_ms) const {
    std::lock_guard<std::mutex> lock(mu_);
    return group_buffer_due(buffer_, now_ms);
}

void GroupSeriesStore::record(const std::vector<GroupObservation>& groups, std::int64_t now_ms) {
    std::lock_guard<std::mutex> lock(mu_);
    group_buffer_record(buffer_, groups, now_ms);
}

void GroupSeriesStore::save() {
    std::lock_guard<std::mutex> lock(mu_);
    write_unlocked();
}

GroupBuffer GroupSeriesStore::state() const {
    std::lock_guard<std::mutex> lock(mu_);
    return buffer_;
}

void GroupSeriesStore::write_unlocked() {
    if (!buffer_.dirty || path_.empty() || buffer_.packed.empty()) {
        return;
    }
    const std::wstring temporary = path_ + L".tmp";
    HANDLE file = CreateFileW(
        temporary.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) {
        return;
    }
    DWORD written = 0;
    const BOOL ok = WriteFile(file, buffer_.packed.data(), static_cast<DWORD>(buffer_.packed.size()), &written, nullptr);
    CloseHandle(file);
    if (!ok || written != buffer_.packed.size()) {
        DeleteFileW(temporary.c_str());
        return;
    }
    if (!MoveFileExW(temporary.c_str(), path_.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        DeleteFileW(temporary.c_str());
        return;
    }
    buffer_.dirty = false;
}

}  // namespace memtree
