#include "process_collector.h"

#include "format.h"

#include <windows.h>
#include <psapi.h>
#include <tlhelp32.h>
#include <winver.h>

#include <string>

namespace memtree {
namespace {

unsigned long long filetime_ticks(const FILETIME& time) {
    ULARGE_INTEGER value;
    value.LowPart = time.dwLowDateTime;
    value.HighPart = time.dwHighDateTime;
    return value.QuadPart;
}

std::wstring file_name(const std::wstring& path) {
    const size_t slash = path.find_last_of(L"\\/");
    if (slash == std::wstring::npos) {
        return path;
    }
    return path.substr(slash + 1);
}

std::wstring stem_of(const std::wstring& exe) {
    std::wstring stem = exe;
    if (iends_with(stem, L".exe")) {
        stem.resize(stem.size() - 4);
    }
    if (stem.empty()) {
        stem = L"Unknown";
    }
    return stem;
}

std::wstring query_path(HANDLE process) {
    DWORD length = 32768;
    std::wstring path(length, L'\0');
    if (!QueryFullProcessImageNameW(process, 0, path.data(), &length)) {
        return {};
    }
    path.resize(length);
    return path;
}

std::uint64_t query_memory(HANDLE process) {
    PROCESS_MEMORY_COUNTERS_EX2 extended{};
    extended.cb = sizeof(extended);
    if (GetProcessMemoryInfo(process, reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&extended), sizeof(extended))) {
        if (extended.PrivateWorkingSetSize != 0) {
            return extended.PrivateWorkingSetSize;
        }
        if (extended.PrivateUsage != 0) {
            return extended.PrivateUsage;
        }
        return extended.WorkingSetSize;
    }
    PROCESS_MEMORY_COUNTERS_EX counters{};
    counters.cb = sizeof(counters);
    if (GetProcessMemoryInfo(process, reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&counters), sizeof(counters))) {
        if (counters.PrivateUsage != 0) {
            return counters.PrivateUsage;
        }
        return counters.WorkingSetSize;
    }
    return 0;
}

std::wstring read_file_description(const std::wstring& path) {
    DWORD handle = 0;
    const DWORD bytes = GetFileVersionInfoSizeW(path.c_str(), &handle);
    if (bytes == 0) {
        return {};
    }
    std::vector<unsigned char> data(bytes);
    if (!GetFileVersionInfoW(path.c_str(), 0, bytes, data.data())) {
        return {};
    }
    struct Translation {
        WORD language;
        WORD code_page;
    };
    Translation* translations = nullptr;
    UINT translation_bytes = 0;
    if (!VerQueryValueW(data.data(), L"\\VarFileInfo\\Translation", reinterpret_cast<void**>(&translations), &translation_bytes)
        || translations == nullptr || translation_bytes < sizeof(Translation)) {
        return {};
    }
    const size_t count = translation_bytes / sizeof(Translation);
    const LANGID preferred = GetUserDefaultUILanguage();
    size_t chosen = 0;
    for (size_t index = 0; index < count; ++index) {
        if (translations[index].language == preferred) {
            chosen = index;
            break;
        }
        if (translations[index].language == MAKELANGID(LANG_ENGLISH, SUBLANG_ENGLISH_US)) {
            chosen = index;
        }
    }
    wchar_t query[80];
    swprintf_s(
        query,
        L"\\StringFileInfo\\%04x%04x\\FileDescription",
        translations[chosen].language,
        translations[chosen].code_page);
    wchar_t* value = nullptr;
    UINT value_chars = 0;
    if (!VerQueryValueW(data.data(), query, reinterpret_cast<void**>(&value), &value_chars) || value == nullptr || value[0] == L'\0') {
        return {};
    }
    std::wstring description(value);
    std::wstring cleaned;
    cleaned.reserve(description.size());
    for (wchar_t character : description) {
        if (character == L'\r' || character == L'\n' || character == L'\t') {
            if (!cleaned.empty() && cleaned.back() != L' ') {
                cleaned.push_back(L' ');
            }
            continue;
        }
        cleaned.push_back(character);
    }
    while (!cleaned.empty() && cleaned.back() == L' ') {
        cleaned.pop_back();
    }
    while (!cleaned.empty() && cleaned.front() == L' ') {
        cleaned.erase(cleaned.begin());
    }
    if (cleaned.size() > 80) {
        cleaned.resize(80);
    }
    return cleaned;
}

int logical_processors() {
    const DWORD count = GetActiveProcessorCount(ALL_PROCESSOR_GROUPS);
    return count == 0 ? 1 : static_cast<int>(count);
}

}  // namespace

std::wstring ProcessCollector::description_for(const std::wstring& path) {
    const auto found = descriptions_.find(path);
    if (found != descriptions_.end()) {
        return found->second;
    }
    std::wstring description = read_file_description(path);
    descriptions_.emplace(path, description);
    return description;
}

std::vector<ProcessRecord> ProcessCollector::sample() {
    std::vector<ProcessRecord> records;
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snapshot == INVALID_HANDLE_VALUE) {
        return records;
    }

    LARGE_INTEGER frequency{};
    LARGE_INTEGER counter{};
    QueryPerformanceFrequency(&frequency);
    QueryPerformanceCounter(&counter);
    const int processors = logical_processors();
    const bool have_wall = previous_qpc_ != 0 && counter.QuadPart > previous_qpc_ && frequency.QuadPart > 0;
    const long double wall_100ns = have_wall
        ? static_cast<long double>(counter.QuadPart - previous_qpc_) * 10000000.0L / static_cast<long double>(frequency.QuadPart)
        : 0;

    std::unordered_map<std::uint32_t, std::uint64_t> next;
    PROCESSENTRY32W entry{};
    entry.dwSize = sizeof(entry);
    if (Process32FirstW(snapshot, &entry)) {
        do {
            if (entry.th32ProcessID == 0) {
                continue;
            }
            ProcessRecord record;
            record.pid = entry.th32ProcessID;
            record.exe = entry.szExeFile;
            HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, entry.th32ProcessID);
            if (process != nullptr) {
                record.accessible = true;
                record.path = query_path(process);
                if (!record.path.empty()) {
                    const std::wstring base = file_name(record.path);
                    if (!base.empty()) {
                        record.exe = base;
                    }
                }
                record.memory = query_memory(process);
                FILETIME created{};
                FILETIME exited{};
                FILETIME kernel{};
                FILETIME user{};
                if (GetProcessTimes(process, &created, &exited, &kernel, &user)) {
                    const std::uint64_t ticks = filetime_ticks(kernel) + filetime_ticks(user);
                    next[record.pid] = ticks;
                    const auto previous = previous_.find(record.pid);
                    if (have_wall && wall_100ns > 0 && previous != previous_.end() && ticks >= previous->second) {
                        long double percent = static_cast<long double>(ticks - previous->second) / wall_100ns
                            / static_cast<long double>(processors) * 100.0L;
                        if (percent < 0) {
                            percent = 0;
                        }
                        if (percent > 100.0L) {
                            percent = 100.0L;
                        }
                        record.cpu = static_cast<double>(percent);
                        record.cpu_known = true;
                    }
                }
                CloseHandle(process);
            }
            if (record.exe.empty()) {
                record.exe = L"Unknown";
            }
            const std::wstring stem = stem_of(record.exe);
            if (record.accessible && !record.path.empty()) {
                const std::wstring description = description_for(record.path);
                record.name = description.empty() ? stem : description;
            } else {
                record.name = stem;
            }
            records.push_back(std::move(record));
        } while (Process32NextW(snapshot, &entry));
    }
    CloseHandle(snapshot);
    previous_ = std::move(next);
    previous_qpc_ = counter.QuadPart;
    return records;
}

}  // namespace memtree
