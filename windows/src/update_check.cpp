#include "update_check.h"

#include "settings.h"
#include "version.h"

#include <winhttp.h>

#include <algorithm>
#include <cctype>
#include <string>
#include <vector>

namespace memtree {
namespace {

constexpr int kTimeoutMs = 15000;

struct SemanticVersion {
    int parts[4]{};
    int count = 0;

    static bool parse(const std::wstring& text, SemanticVersion& out) {
        std::wstring value = text;
        while (!value.empty() && (value.front() == L' ' || value.front() == L'\t')) {
            value.erase(value.begin());
        }
        while (!value.empty() && (value.back() == L' ' || value.back() == L'\t')) {
            value.pop_back();
        }
        if (!value.empty() && (value.front() == L'v' || value.front() == L'V')) {
            value.erase(value.begin());
        }
        const size_t cut = value.find_first_of(L"-+");
        if (cut != std::wstring::npos) {
            value.resize(cut);
        }
        SemanticVersion version;
        size_t cursor = 0;
        while (cursor <= value.size()) {
            if (version.count >= 4) {
                return false;
            }
            if (cursor == value.size()) {
                return false;
            }
            size_t end = value.find(L'.', cursor);
            if (end == std::wstring::npos) {
                end = value.size();
            }
            if (end == cursor) {
                return false;
            }
            int number = 0;
            for (size_t index = cursor; index < end; ++index) {
                const wchar_t character = value[index];
                if (character < L'0' || character > L'9') {
                    return false;
                }
                number = number * 10 + (character - L'0');
            }
            version.parts[version.count++] = number;
            if (end == value.size()) {
                break;
            }
            cursor = end + 1;
            if (cursor == value.size()) {
                return false;
            }
        }
        if (version.count < 1) {
            return false;
        }
        out = version;
        return true;
    }

    std::wstring text() const {
        std::wstring value;
        for (int index = 0; index < count; ++index) {
            if (index > 0) {
                value.push_back(L'.');
            }
            value += std::to_wstring(parts[index]);
        }
        return value;
    }
};

bool operator<(const SemanticVersion& left, const SemanticVersion& right) {
    const int count = std::max(left.count, right.count);
    for (int index = 0; index < count; ++index) {
        const int lhs = index < left.count ? left.parts[index] : 0;
        const int rhs = index < right.count ? right.parts[index] : 0;
        if (lhs != rhs) {
            return lhs < rhs;
        }
    }
    return false;
}

bool operator>(const SemanticVersion& left, const SemanticVersion& right) {
    return right < left;
}

std::wstring widen(std::string_view text) {
    if (text.empty()) {
        return {};
    }
    const int chars = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
    if (chars <= 0) {
        return {};
    }
    std::wstring out(static_cast<size_t>(chars), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), out.data(), chars);
    return out;
}

std::string narrow(const std::wstring& text) {
    if (text.empty()) {
        return {};
    }
    const int bytes = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
    if (bytes <= 0) {
        return {};
    }
    std::string out(static_cast<size_t>(bytes), '\0');
    WideCharToMultiByte(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()), out.data(), bytes, nullptr, nullptr);
    return out;
}

std::wstring json_escape(const std::wstring& text) {
    std::wstring out;
    out.reserve(text.size());
    for (wchar_t character : text) {
        switch (character) {
        case L'\\':
            out += L"\\\\";
            break;
        case L'"':
            out += L"\\\"";
            break;
        case L'\n':
            out += L"\\n";
            break;
        case L'\r':
            out += L"\\r";
            break;
        default:
            out.push_back(character);
            break;
        }
    }
    return out;
}

std::wstring winhttp_error() {
    const DWORD error = GetLastError();
    wchar_t* message = nullptr;
    const DWORD flags = FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS;
    const DWORD length = FormatMessageW(flags, nullptr, error, 0, reinterpret_cast<wchar_t*>(&message), 0, nullptr);
    std::wstring text = length > 0 && message != nullptr ? message : L"The network request failed.";
    if (message != nullptr) {
        LocalFree(message);
    }
    while (!text.empty() && (text.back() == L'\r' || text.back() == L'\n' || text.back() == L' ')) {
        text.pop_back();
    }
    if (text.empty()) {
        text = L"The network request failed.";
    }
    return text;
}

bool json_string_field(std::string_view json, std::string_view key, std::string& out) {
    const std::string pattern = std::string("\"") + std::string(key) + "\"";
    size_t pos = 0;
    while ((pos = json.find(pattern, pos)) != std::string_view::npos) {
        size_t index = pos + pattern.size();
        while (index < json.size() && std::isspace(static_cast<unsigned char>(json[index]))) {
            ++index;
        }
        if (index >= json.size() || json[index] != ':') {
            pos += pattern.size();
            continue;
        }
        ++index;
        while (index < json.size() && std::isspace(static_cast<unsigned char>(json[index]))) {
            ++index;
        }
        if (index >= json.size() || json[index] != '"') {
            return false;
        }
        ++index;
        std::string value;
        while (index < json.size()) {
            const char character = json[index++];
            if (character == '\\') {
                if (index >= json.size()) {
                    return false;
                }
                const char escaped = json[index++];
                if (escaped == 'u') {
                    if (index + 4 > json.size()) {
                        return false;
                    }
                    index += 4;
                    value.push_back('?');
                } else if (escaped == 'n') {
                    value.push_back('\n');
                } else if (escaped == 'r') {
                    value.push_back('\r');
                } else if (escaped == 't') {
                    value.push_back('\t');
                } else {
                    value.push_back(escaped);
                }
            } else if (character == '"') {
                out = std::move(value);
                return true;
            } else {
                value.push_back(character);
            }
        }
        return false;
    }
    return false;
}

std::wstring safe_release_url(const std::wstring& text) {
    if (text.rfind(kTrustedReleasePrefix, 0) == 0) {
        return text;
    }
    return kReleasesPage;
}

struct HttpReply {
    int status = 0;
    std::string body;
    std::wstring error;
};

HttpReply fetch_latest() {
    HttpReply reply;
    const wchar_t* agent = L"memtree/" MEMTREE_VERSION_WSTRING;
    HINTERNET session = WinHttpOpen(agent, WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (session == nullptr) {
        session = WinHttpOpen(agent, WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    }
    if (session == nullptr) {
        reply.error = winhttp_error();
        return reply;
    }
    WinHttpSetTimeouts(session, kTimeoutMs, kTimeoutMs, kTimeoutMs, kTimeoutMs);
    HINTERNET connect = WinHttpConnect(session, L"api.github.com", INTERNET_DEFAULT_HTTPS_PORT, 0);
    if (connect == nullptr) {
        reply.error = winhttp_error();
        WinHttpCloseHandle(session);
        return reply;
    }
    HINTERNET request = WinHttpOpenRequest(
        connect,
        L"GET",
        L"/repos/alexkme/memtree/releases/latest",
        nullptr,
        WINHTTP_NO_REFERER,
        WINHTTP_DEFAULT_ACCEPT_TYPES,
        WINHTTP_FLAG_SECURE);
    if (request == nullptr) {
        reply.error = winhttp_error();
        WinHttpCloseHandle(connect);
        WinHttpCloseHandle(session);
        return reply;
    }
    const wchar_t* headers = L"Accept: application/vnd.github+json\r\n"
                             L"X-GitHub-Api-Version: 2022-11-28\r\n"
                             L"User-Agent: memtree/" MEMTREE_VERSION_WSTRING L"\r\n";
    if (!WinHttpSendRequest(request, headers, static_cast<DWORD>(-1), WINHTTP_NO_REQUEST_DATA, 0, 0, 0)
        || !WinHttpReceiveResponse(request, nullptr)) {
        reply.error = winhttp_error();
        WinHttpCloseHandle(request);
        WinHttpCloseHandle(connect);
        WinHttpCloseHandle(session);
        return reply;
    }
    DWORD status = 0;
    DWORD status_size = sizeof(status);
    if (WinHttpQueryHeaders(
            request,
            WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
            WINHTTP_HEADER_NAME_BY_INDEX,
            &status,
            &status_size,
            WINHTTP_NO_HEADER_INDEX)) {
        reply.status = static_cast<int>(status);
    }
    for (;;) {
        DWORD available = 0;
        if (!WinHttpQueryDataAvailable(request, &available)) {
            reply.error = winhttp_error();
            break;
        }
        if (available == 0) {
            break;
        }
        const size_t offset = reply.body.size();
        if (offset + available > (1u << 20)) {
            reply.error = L"The release reply was too large.";
            break;
        }
        reply.body.resize(offset + available);
        DWORD read = 0;
        if (!WinHttpReadData(request, reply.body.data() + offset, available, &read)) {
            reply.error = winhttp_error();
            break;
        }
        reply.body.resize(offset + read);
    }
    WinHttpCloseHandle(request);
    WinHttpCloseHandle(connect);
    WinHttpCloseHandle(session);
    return reply;
}

}  // namespace

int update_exit_code(const UpdateStatus& status) {
    switch (status.kind) {
    case UpdateKind::UpToDate:
    case UpdateKind::NoRelease:
        return 0;
    case UpdateKind::Available:
        return 1;
    case UpdateKind::Failed:
        return 3;
    }
    return 3;
}

bool newer_than_installed(const std::wstring& latest) {
    SemanticVersion installed;
    SemanticVersion remote;
    if (!SemanticVersion::parse(MEMTREE_VERSION_WSTRING, installed) || !SemanticVersion::parse(latest, remote)) {
        return false;
    }
    return remote > installed;
}

UpdateStatus check_for_update() {
    UpdateStatus status;
    SemanticVersion installed;
    if (!SemanticVersion::parse(MEMTREE_VERSION_WSTRING, installed)) {
        status.kind = UpdateKind::Failed;
        status.error = L"The installed version (" MEMTREE_VERSION_WSTRING L") is not a release version.";
        return status;
    }
    const HttpReply reply = fetch_latest();
    if (!reply.error.empty() && reply.status == 0) {
        status.kind = UpdateKind::Failed;
        status.error = reply.error;
        return status;
    }
    if (reply.status == 404) {
        status.kind = UpdateKind::NoRelease;
        return status;
    }
    if (reply.status == 403 || reply.status == 429) {
        status.kind = UpdateKind::Failed;
        status.error = L"GitHub is rate limiting requests. Try again later.";
        return status;
    }
    if (reply.status != 200) {
        status.kind = UpdateKind::Failed;
        status.error = L"GitHub returned HTTP " + std::to_wstring(reply.status) + L".";
        return status;
    }
    std::string tag;
    if (!json_string_field(reply.body, "tag_name", tag)) {
        status.kind = UpdateKind::Failed;
        status.error = L"The release reply was not understood.";
        return status;
    }
    SemanticVersion latest;
    if (!SemanticVersion::parse(widen(tag), latest)) {
        status.kind = UpdateKind::Failed;
        status.error = L"The release reply was not understood.";
        return status;
    }
    status.latest = latest.text();
    if (latest > installed) {
        status.kind = UpdateKind::Available;
        std::string url;
        if (json_string_field(reply.body, "html_url", url)) {
            status.url = safe_release_url(widen(url));
        } else {
            status.url = kReleasesPage;
        }
        return status;
    }
    status.kind = UpdateKind::UpToDate;
    return status;
}

std::wstring update_status_text(const UpdateStatus& status) {
    switch (status.kind) {
    case UpdateKind::UpToDate:
        return L"memtree " MEMTREE_VERSION_WSTRING L" is up to date.";
    case UpdateKind::NoRelease:
        return L"No release has been published yet. memtree " MEMTREE_VERSION_WSTRING L" is the version you have.";
    case UpdateKind::Available: {
        std::wstring text = L"Update available: " + status.latest + L" (installed " MEMTREE_VERSION_WSTRING L")\n";
        text += status.url.empty() ? kReleasesPage : status.url;
        text += L"\nDownload the release from that page, or pull and rebuild from source.";
        return text;
    }
    case UpdateKind::Failed:
        return L"Couldn't check for updates: " + (status.error.empty() ? L"The network request failed." : status.error);
    }
    return L"Couldn't check for updates: The network request failed.";
}

std::wstring update_status_json(const UpdateStatus& status) {
    std::wstring json = L"{\"current\":\"" MEMTREE_VERSION_WSTRING L"\",\"install\":\"other\"";
    switch (status.kind) {
    case UpdateKind::UpToDate:
        json += L",\"latest\":\"";
        json += json_escape(status.latest);
        json += L"\",\"status\":\"up_to_date\"";
        break;
    case UpdateKind::NoRelease:
        json += L",\"status\":\"no_release\"";
        break;
    case UpdateKind::Available:
        json += L",\"latest\":\"";
        json += json_escape(status.latest);
        json += L"\",\"status\":\"update_available\",\"url\":\"";
        json += json_escape(status.url.empty() ? kReleasesPage : status.url);
        json += L"\"";
        break;
    case UpdateKind::Failed:
        json += L",\"error\":\"";
        json += json_escape(status.error);
        json += L"\",\"status\":\"error\"";
        break;
    }
    json += L"}";
    return json;
}

}  // namespace memtree
