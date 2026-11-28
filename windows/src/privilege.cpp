#include "privilege.h"

#include <windows.h>

#include <vector>

namespace memtree {
namespace {

std::wstring account_from_token(HANDLE token) {
    DWORD bytes = 0;
    GetTokenInformation(token, TokenUser, nullptr, 0, &bytes);
    if (bytes == 0) {
        return {};
    }
    std::vector<unsigned char> buffer(bytes);
    if (!GetTokenInformation(token, TokenUser, buffer.data(), bytes, &bytes)) {
        return {};
    }
    auto* user = reinterpret_cast<TOKEN_USER*>(buffer.data());
    wchar_t name[256]{};
    wchar_t domain[256]{};
    DWORD name_len = 256;
    DWORD domain_len = 256;
    SID_NAME_USE use = SidTypeUnknown;
    if (!LookupAccountSidW(nullptr, user->User.Sid, name, &name_len, domain, &domain_len, &use)) {
        return {};
    }
    if (domain[0] == L'\0') {
        return name;
    }
    std::wstring sam = domain;
    sam += L'\\';
    sam += name;
    return sam;
}

}  // namespace

bool enable_debug_privilege() {
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &token)) {
        return false;
    }
    TOKEN_PRIVILEGES privileges{};
    privileges.PrivilegeCount = 1;
    privileges.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
    const BOOL looked_up = LookupPrivilegeValueW(nullptr, SE_DEBUG_NAME, &privileges.Privileges[0].Luid);
    BOOL adjusted = FALSE;
    if (looked_up) {
        adjusted = AdjustTokenPrivileges(token, FALSE, &privileges, sizeof(privileges), nullptr, nullptr);
    }
    const DWORD error = GetLastError();
    CloseHandle(token);
    return looked_up && adjusted && error == ERROR_SUCCESS;
}

bool process_is_elevated() {
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
        return false;
    }
    TOKEN_ELEVATION elevation{};
    DWORD size = 0;
    const BOOL ok = GetTokenInformation(token, TokenElevation, &elevation, sizeof(elevation), &size);
    CloseHandle(token);
    return ok && elevation.TokenIsElevated != 0;
}

std::wstring current_user_sam() {
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
        return {};
    }
    std::wstring sam = account_from_token(token);
    CloseHandle(token);
    return sam;
}

}  // namespace memtree
