#include "log.h"

#include "privilege.h"

#include <windows.h>

#include <cstdarg>
#include <cstdio>
#include <string>
#include <vector>

namespace memtree {
namespace {

constexpr ULONGLONG kLogCapBytes = 512ull * 1024ull;
constexpr ULONGLONG kLogKeepBytes = 256ull * 1024ull;

HANDLE log_mutex() {
    static HANDLE mutex = [] {
        SECURITY_DESCRIPTOR descriptor{};
        InitializeSecurityDescriptor(&descriptor, SECURITY_DESCRIPTOR_REVISION);
        SetSecurityDescriptorDacl(&descriptor, TRUE, nullptr, FALSE);
        SECURITY_ATTRIBUTES security{sizeof(security), &descriptor, FALSE};
        return CreateMutexW(&security, FALSE, L"Local\\memtree-log");
    }();
    return mutex;
}

std::wstring log_path() {
    wchar_t local[MAX_PATH]{};
    const DWORD length = GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) {
        return {};
    }
    std::wstring dir = local;
    dir += L"\\memtree";
    CreateDirectoryW(dir.c_str(), nullptr);
    dir += L"\\memtree.log";
    return dir;
}

std::string to_utf8_lossy(std::wstring_view text) {
    if (text.empty()) {
        return {};
    }
    const int bytes = WideCharToMultiByte(
        CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
    if (bytes <= 0) {
        return {};
    }
    std::string out(static_cast<size_t>(bytes), '\0');
    WideCharToMultiByte(
        CP_UTF8, 0, text.data(), static_cast<int>(text.size()), out.data(), bytes, nullptr, nullptr);
    return out;
}

std::wstring integrity_text() {
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
        return L"unknown";
    }
    DWORD size = 0;
    GetTokenInformation(token, TokenIntegrityLevel, nullptr, 0, &size);
    std::vector<unsigned char> buffer(size == 0 ? 1 : size);
    if (size == 0 || !GetTokenInformation(token, TokenIntegrityLevel, buffer.data(), size, &size)) {
        CloseHandle(token);
        return L"unknown";
    }
    CloseHandle(token);
    auto* label = reinterpret_cast<TOKEN_MANDATORY_LABEL*>(buffer.data());
    if (label->Label.Sid == nullptr || !IsValidSid(label->Label.Sid)) {
        return L"unknown";
    }
    PUCHAR count = GetSidSubAuthorityCount(label->Label.Sid);
    if (count == nullptr || *count == 0) {
        return L"unknown";
    }
    DWORD* rid_ptr = GetSidSubAuthority(label->Label.Sid, static_cast<DWORD>(*count - 1));
    if (rid_ptr == nullptr) {
        return L"unknown";
    }
    const DWORD rid = *rid_ptr;
    const wchar_t* name = L"other";
    if (rid < SECURITY_MANDATORY_LOW_RID) {
        name = L"untrusted";
    } else if (rid < SECURITY_MANDATORY_MEDIUM_RID) {
        name = L"low";
    } else if (rid < SECURITY_MANDATORY_HIGH_RID) {
        name = L"medium";
    } else if (rid < SECURITY_MANDATORY_SYSTEM_RID) {
        name = L"high";
    } else {
        name = L"system";
    }
    wchar_t text[64]{};
    swprintf_s(text, L"%s (0x%lX)", name, rid);
    return text;
}

std::wstring timestamp() {
    SYSTEMTIME local{};
    GetLocalTime(&local);
    wchar_t text[40]{};
    swprintf_s(
        text,
        L"%04u-%02u-%02u %02u:%02u:%02u.%03u",
        local.wYear,
        local.wMonth,
        local.wDay,
        local.wHour,
        local.wMinute,
        local.wSecond,
        local.wMilliseconds);
    return text;
}

void rotate_if_needed(HANDLE file) {
    LARGE_INTEGER size{};
    if (!GetFileSizeEx(file, &size) || static_cast<ULONGLONG>(size.QuadPart) <= kLogCapBytes) {
        return;
    }
    const ULONGLONG keep = kLogKeepBytes < static_cast<ULONGLONG>(size.QuadPart)
        ? kLogKeepBytes
        : static_cast<ULONGLONG>(size.QuadPart);
    LARGE_INTEGER start{};
    start.QuadPart = size.QuadPart - static_cast<LONGLONG>(keep);
    if (!SetFilePointerEx(file, start, nullptr, FILE_BEGIN)) {
        return;
    }
    std::string tail(static_cast<size_t>(keep), '\0');
    DWORD read = 0;
    if (!ReadFile(file, tail.data(), static_cast<DWORD>(keep), &read, nullptr) || read == 0) {
        return;
    }
    tail.resize(read);
    const size_t newline = tail.find('\n');
    if (newline != std::string::npos && newline + 1 < tail.size()) {
        tail.erase(0, newline + 1);
    }
    LARGE_INTEGER zero{};
    if (!SetFilePointerEx(file, zero, nullptr, FILE_BEGIN)) {
        return;
    }
    SetEndOfFile(file);
    DWORD written = 0;
    WriteFile(file, tail.data(), static_cast<DWORD>(tail.size()), &written, nullptr);
}

}  // namespace

void log_line(std::wstring_view text) {
    const std::wstring path = log_path();
    if (path.empty()) {
        return;
    }
    std::wstring line = timestamp();
    line += L" ";
    line += text;
    line += L"\r\n";
    const std::string bytes = to_utf8_lossy(line);
    if (bytes.empty()) {
        return;
    }

    HANDLE mutex = log_mutex();
    const bool locked = mutex != nullptr && WaitForSingleObject(mutex, 2000) == WAIT_OBJECT_0;
    HANDLE file = CreateFileW(
        path.c_str(),
        GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE,
        nullptr,
        OPEN_ALWAYS,
        FILE_ATTRIBUTE_NORMAL,
        nullptr);
    if (file == INVALID_HANDLE_VALUE) {
        if (locked) {
            ReleaseMutex(mutex);
        }
        return;
    }
    rotate_if_needed(file);
    LARGE_INTEGER end{};
    end.QuadPart = 0;
    SetFilePointerEx(file, end, nullptr, FILE_END);
    DWORD written = 0;
    WriteFile(file, bytes.data(), static_cast<DWORD>(bytes.size()), &written, nullptr);
    CloseHandle(file);
    if (locked) {
        ReleaseMutex(mutex);
    }
}

void logf(const wchar_t* format, ...) {
    if (format == nullptr) {
        return;
    }
    wchar_t buffer[1024]{};
    va_list args;
    va_start(args, format);
    vswprintf_s(buffer, format, args);
    va_end(args);
    log_line(buffer);
}

void log_startup(bool debug_privilege) {
    DWORD session = 0;
    ProcessIdToSessionId(GetCurrentProcessId(), &session);
    const wchar_t* command = GetCommandLineW();
    if (command == nullptr) {
        command = L"";
    }
    logf(
        L"startup pid=%lu session=%lu integrity=%s elevated=%s SeDebugPrivilege=%s cmd=%s",
        GetCurrentProcessId(),
        session,
        integrity_text().c_str(),
        process_is_elevated() ? L"yes" : L"no",
        debug_privilege ? L"enabled" : L"unavailable",
        command);
}

}  // namespace memtree
