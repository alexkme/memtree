#include "process_collector.h"

#include "format.h"

#include <windows.h>
#include <psapi.h>
#include <tlhelp32.h>
#include <winver.h>

#include <string>
#include <vector>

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

struct MemoryReading {
    std::uint64_t private_working_set = 0;
    std::uint64_t working_set = 0;
    std::uint64_t private_bytes = 0;
    bool ok = false;
};

MemoryReading query_memory(HANDLE process) {
    MemoryReading reading;
    PROCESS_MEMORY_COUNTERS_EX2 extended{};
    extended.cb = sizeof(extended);
    if (GetProcessMemoryInfo(process, reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&extended), sizeof(extended))) {
        reading.ok = true;
        reading.working_set = extended.WorkingSetSize;
        reading.private_bytes = extended.PrivateUsage;
        reading.private_working_set = extended.PrivateWorkingSetSize;
        if (reading.private_working_set == 0) {
            reading.private_working_set = extended.PrivateUsage != 0 ? extended.PrivateUsage : extended.WorkingSetSize;
        }
        return reading;
    }
    PROCESS_MEMORY_COUNTERS_EX counters{};
    counters.cb = sizeof(counters);
    if (GetProcessMemoryInfo(process, reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&counters), sizeof(counters))) {
        reading.ok = true;
        reading.working_set = counters.WorkingSetSize;
        reading.private_bytes = counters.PrivateUsage;
        reading.private_working_set = counters.PrivateUsage != 0 ? counters.PrivateUsage : counters.WorkingSetSize;
    }
    return reading;
}

HANDLE open_process(std::uint32_t pid) {
    const DWORD full = PROCESS_QUERY_INFORMATION | PROCESS_VM_READ;
    HANDLE process = OpenProcess(full, FALSE, pid);
    if (process != nullptr) {
        return process;
    }
    process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ, FALSE, pid);
    if (process != nullptr) {
        return process;
    }
    return OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
}

std::wstring user_from_process(HANDLE process) {
    HANDLE token = nullptr;
    if (!OpenProcessToken(process, TOKEN_QUERY, &token)) {
        return {};
    }
    DWORD bytes = 0;
    GetTokenInformation(token, TokenUser, nullptr, 0, &bytes);
    if (bytes == 0) {
        CloseHandle(token);
        return {};
    }
    std::vector<unsigned char> buffer(bytes);
    if (!GetTokenInformation(token, TokenUser, buffer.data(), bytes, &bytes)) {
        CloseHandle(token);
        return {};
    }
    CloseHandle(token);
    auto* user = reinterpret_cast<TOKEN_USER*>(buffer.data());
    wchar_t name[256]{};
    wchar_t domain[256]{};
    DWORD name_len = 256;
    DWORD domain_len = 256;
    SID_NAME_USE use = SidTypeUnknown;
    if (!LookupAccountSidW(nullptr, user->User.Sid, name, &name_len, domain, &domain_len, &use)) {
        return {};
    }
    return name;
}

std::wstring command_line_from_process(HANDLE process) {
    using NtQueryInformationProcessFn = long(NTAPI*)(HANDLE, unsigned long, void*, unsigned long, unsigned long*);
    const auto query = reinterpret_cast<NtQueryInformationProcessFn>(
        GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtQueryInformationProcess"));
    if (query == nullptr) {
        return {};
    }
    struct Basic {
        long exit_status;
        void* peb;
        std::uintptr_t affinity;
        long priority;
        std::uintptr_t pid;
        std::uintptr_t parent;
    } basic{};
    unsigned long returned = 0;
    if (query(process, 0, &basic, sizeof(basic), &returned) < 0 || basic.peb == nullptr) {
        return {};
    }
    BOOL wow64 = FALSE;
    if (IsWow64Process(process, &wow64) && wow64) {
        return {};
    }
    void* parameters = nullptr;
    SIZE_T got = 0;
    auto* peb_bytes = static_cast<unsigned char*>(basic.peb);
    if (!ReadProcessMemory(process, peb_bytes + 0x20, &parameters, sizeof(parameters), &got) || parameters == nullptr) {
        return {};
    }
    struct UnicodeString {
        unsigned short length;
        unsigned short max_length;
        unsigned int pad;
        wchar_t* buffer;
    } command{};
    auto* parameter_bytes = static_cast<unsigned char*>(parameters);
    if (!ReadProcessMemory(process, parameter_bytes + 0x70, &command, sizeof(command), &got)) {
        return {};
    }
    if (command.buffer == nullptr || command.length < sizeof(wchar_t) || command.length > 8192) {
        return {};
    }
    std::wstring text(command.length / sizeof(wchar_t), L'\0');
    if (!ReadProcessMemory(process, command.buffer, text.data(), command.length, &got)) {
        return {};
    }
    while (!text.empty() && text.back() == L'\0') {
        text.pop_back();
    }
    if (text.size() > 2048) {
        text.resize(2048);
    }
    return text;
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

std::wstring query_command_line(std::uint32_t pid) {
    if (pid == 0) {
        return {};
    }
    HANDLE process = open_process(pid);
    if (process == nullptr) {
        return {};
    }
    std::wstring command = command_line_from_process(process);
    CloseHandle(process);
    return command;
}

void ProcessCollector::release_caches() {
    descriptions_.clear();
    identities_.clear();
}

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
            record.parent_pid = entry.th32ParentProcessID;
            record.exe = entry.szExeFile;
            record.threads = static_cast<int>(entry.cntThreads);
            HANDLE process = open_process(entry.th32ProcessID);
            if (process != nullptr) {
                const MemoryReading memory = query_memory(process);
                record.accessible = memory.ok;
                record.memory = memory.private_working_set;
                record.working_set = memory.working_set;
                record.private_bytes = memory.private_bytes;
                DWORD handles = 0;
                if (GetProcessHandleCount(process, &handles)) {
                    record.handles = static_cast<int>(handles);
                }
                FILETIME created{};
                FILETIME exited{};
                FILETIME kernel{};
                FILETIME user{};
                std::uint64_t started = 0;
                if (GetProcessTimes(process, &created, &exited, &kernel, &user)) {
                    started = filetime_ticks(created);
                    record.start_time = started;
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
                const auto cached = identities_.find(record.pid);
                if (cached != identities_.end() && cached->second.start_time == started && !cached->second.path.empty()) {
                    record.path = cached->second.path;
                    record.user = cached->second.user;
                } else {
                    Identity identity;
                    identity.path = query_path(process);
                    identity.user = user_from_process(process);
                    identity.start_time = started;
                    record.path = identity.path;
                    record.user = identity.user;
                    identities_[record.pid] = std::move(identity);
                }
                if (!record.path.empty()) {
                    const std::wstring base = file_name(record.path);
                    if (!base.empty()) {
                        record.exe = base;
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
    for (auto it = identities_.begin(); it != identities_.end();) {
        if (next.find(it->first) == next.end()) {
            it = identities_.erase(it);
        } else {
            ++it;
        }
    }
    previous_ = std::move(next);
    previous_qpc_ = counter.QuadPart;
    return records;
}

}  // namespace memtree
