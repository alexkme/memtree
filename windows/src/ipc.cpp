#include "ipc.h"

#include "format.h"
#include "grouping.h"
#include "log.h"
#include "process_collector.h"
#include "sampler.h"

#include <algorithm>
#include <string>
#include <vector>

namespace memtree {
namespace {

std::wstring trim_copy(std::wstring_view text) {
    size_t begin = 0;
    while (begin < text.size() && (text[begin] == L' ' || text[begin] == L'\r' || text[begin] == L'\n' || text[begin] == L'\t')) {
        ++begin;
    }
    size_t end = text.size();
    while (end > begin && (text[end - 1] == L' ' || text[end - 1] == L'\r' || text[end - 1] == L'\n' || text[end - 1] == L'\t')) {
        --end;
    }
    return std::wstring(text.substr(begin, end - begin));
}

std::wstring from_utf8(std::string_view text) {
    if (text.empty()) {
        return {};
    }
    const int chars = MultiByteToWideChar(
        CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
    if (chars <= 0) {
        return {};
    }
    std::wstring out(static_cast<size_t>(chars), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), out.data(), chars);
    return out;
}

std::string read_bytes(HANDLE pipe) {
    std::string data;
    char buffer[1024];
    while (data.size() < 8192 && data.find('\n') == std::string::npos) {
        DWORD read = 0;
        if (!ReadFile(pipe, buffer, sizeof(buffer), &read, nullptr) || read == 0) {
            break;
        }
        data.append(buffer, read);
    }
    return data;
}

bool write_bytes(HANDLE pipe, const std::string& bytes) {
    size_t sent = 0;
    while (sent < bytes.size()) {
        DWORD written = 0;
        const DWORD chunk = static_cast<DWORD>(std::min<size_t>(bytes.size() - sent, 1 << 20));
        if (!WriteFile(pipe, bytes.data() + sent, chunk, &written, nullptr) || written == 0) {
            return false;
        }
        sent += written;
    }
    return true;
}

std::wstring snapshot_top(bool cpu) {
    ProcessCollector collector;
    collector.sample();
    Sleep(300);
    return top_text(group_processes(collector.sample()), cpu ? TreemapMode::Cpu : TreemapMode::Memory);
}

std::wstring snapshot_status(bool json) {
    HostSampler sampler;
    sampler.sample();
    Sleep(250);
    const HostMetrics metrics = sampler.sample();
    return json ? status_json(metrics) : status_text(metrics);
}

std::wstring handle_command(HWND hwnd, UINT open_message, UINT settings_message, const std::wstring& command) {
    logf(L"IPC pipe received: %s", command.c_str());
    if (command == L"ping") {
        return L"OK";
    }
    if (command == L"open" || command == L"open mem" || command == L"open memory") {
        if (hwnd != nullptr && open_message != 0) {
            PostMessageW(hwnd, open_message, 0, 0);
        }
        return L"OK";
    }
    if (command == L"open cpu") {
        if (hwnd != nullptr && open_message != 0) {
            PostMessageW(hwnd, open_message, 1, 0);
        }
        return L"OK";
    }
    if (command == L"open settings") {
        if (hwnd != nullptr && settings_message != 0) {
            PostMessageW(hwnd, settings_message, 0, 0);
        }
        return L"OK";
    }
    if (command == L"top" || command == L"top mem") {
        return snapshot_top(false);
    }
    if (command == L"top cpu") {
        return snapshot_top(true);
    }
    if (command == L"status") {
        return snapshot_status(false);
    }
    if (command == L"status json") {
        return snapshot_status(true);
    }
    return L"ERR unknown command";
}

SECURITY_ATTRIBUTES* null_dacl(SECURITY_DESCRIPTOR& descriptor, SECURITY_ATTRIBUTES& security) {
    InitializeSecurityDescriptor(&descriptor, SECURITY_DESCRIPTOR_REVISION);
    SetSecurityDescriptorDacl(&descriptor, TRUE, nullptr, FALSE);
    security = SECURITY_ATTRIBUTES{sizeof(security), &descriptor, FALSE};
    return &security;
}

}  // namespace

IpcServer::~IpcServer() {
    stop();
}

void IpcServer::start(HWND hwnd, UINT open_message, UINT settings_message) {
    if (thread_ != nullptr) {
        return;
    }
    hwnd_ = hwnd;
    open_message_ = open_message;
    settings_message_ = settings_message;
    stop_ = false;
    thread_ = CreateThread(nullptr, 0, &IpcServer::thread_main, this, 0, nullptr);
    if (thread_ == nullptr) {
        logf(L"IPC pipe thread failed error=%lu", GetLastError());
    }
}

void IpcServer::stop() {
    if (thread_ == nullptr) {
        return;
    }
    stop_ = true;
    for (int attempt = 0; attempt < 50; ++attempt) {
        HANDLE client = CreateFileW(
            kIpcPipeName, GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
        if (client != INVALID_HANDLE_VALUE) {
            CloseHandle(client);
            break;
        }
        if (WaitForSingleObject(thread_, 0) == WAIT_OBJECT_0) {
            break;
        }
        Sleep(20);
    }
    WaitForSingleObject(thread_, 5000);
    CloseHandle(thread_);
    thread_ = nullptr;
}

DWORD WINAPI IpcServer::thread_main(void* param) {
    static_cast<IpcServer*>(param)->run();
    return 0;
}

void IpcServer::run() {
    SECURITY_DESCRIPTOR descriptor{};
    SECURITY_ATTRIBUTES security{};
    while (!stop_) {
        HANDLE pipe = CreateNamedPipeW(
            kIpcPipeName,
            PIPE_ACCESS_DUPLEX,
            PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
            1,
            65536,
            4096,
            0,
            null_dacl(descriptor, security));
        if (pipe == INVALID_HANDLE_VALUE) {
            logf(L"IPC CreateNamedPipe failed error=%lu", GetLastError());
            Sleep(500);
            continue;
        }
        const BOOL connected = ConnectNamedPipe(pipe, nullptr) ? TRUE : (GetLastError() == ERROR_PIPE_CONNECTED);
        if (stop_ || !connected) {
            CloseHandle(pipe);
            break;
        }
        serve(pipe);
        DisconnectNamedPipe(pipe);
        CloseHandle(pipe);
    }
}

void IpcServer::serve(HANDLE pipe) {
    const std::wstring command = trim_copy(from_utf8(read_bytes(pipe)));
    if (command.empty() || stop_) {
        return;
    }
    std::wstring response = handle_command(hwnd_, open_message_, settings_message_, command);
    if (response.empty() || response.back() != L'\n') {
        response.push_back(L'\n');
    }
    write_bytes(pipe, to_utf8(response));
    FlushFileBuffers(pipe);
}

bool ipc_request(const std::wstring& command, std::wstring& response) {
    response.clear();
    HANDLE pipe = INVALID_HANDLE_VALUE;
    for (int attempt = 0; attempt < 2 && pipe == INVALID_HANDLE_VALUE; ++attempt) {
        pipe = CreateFileW(kIpcPipeName, GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
        if (pipe == INVALID_HANDLE_VALUE && GetLastError() == ERROR_PIPE_BUSY && attempt == 0) {
            WaitNamedPipeW(kIpcPipeName, 1000);
        }
    }
    if (pipe == INVALID_HANDLE_VALUE) {
        return false;
    }
    std::wstring line = command;
    if (line.empty() || line.back() != L'\n') {
        line.push_back(L'\n');
    }
    const std::string bytes = to_utf8(line);
    if (!write_bytes(pipe, bytes)) {
        CloseHandle(pipe);
        return false;
    }
    std::string raw;
    char buffer[4096];
    for (;;) {
        DWORD read = 0;
        if (!ReadFile(pipe, buffer, sizeof(buffer), &read, nullptr) || read == 0) {
            break;
        }
        raw.append(buffer, read);
        if (raw.size() > 1024 * 1024) {
            break;
        }
    }
    CloseHandle(pipe);
    response = from_utf8(raw);
    return !response.empty();
}

}  // namespace memtree
