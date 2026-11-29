#pragma once

#include <windows.h>

#include <atomic>
#include <string>

namespace memtree {

// The elevated tray listens on this pipe. A medium-integrity CLI can connect
// because the server uses a NULL DACL. Window messages are not required.
inline constexpr wchar_t kIpcPipeName[] = L"\\\\.\\pipe\\memtree-ipc";

class IpcServer {
public:
    IpcServer() = default;
    ~IpcServer();

    IpcServer(const IpcServer&) = delete;
    IpcServer& operator=(const IpcServer&) = delete;

    void start(HWND hwnd, UINT open_message, UINT settings_message);
    void stop();

private:
    static DWORD WINAPI thread_main(void* param);
    void run();
    void serve(HANDLE pipe);

    HWND hwnd_ = nullptr;
    UINT open_message_ = 0;
    UINT settings_message_ = 0;
    HANDLE thread_ = nullptr;
    std::atomic<bool> stop_{false};
};

// False when nothing is listening. `response` is the server's reply.
bool ipc_request(const std::wstring& command, std::wstring& response);

}  // namespace memtree
