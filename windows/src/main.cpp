#include "app.h"
#include "autostart.h"
#include "format.h"
#include "grouping.h"
#include "ipc.h"
#include "log.h"
#include "privilege.h"
#include "process_collector.h"
#include "sampler.h"
#include "update_check.h"
#include "version.h"

#include <objbase.h>
#include <shellapi.h>
#include <windows.h>

#include <string>
#include <vector>

namespace {
constexpr wchar_t kOpenMessage[] = L"memtree.OpenTreemap.v1";
constexpr wchar_t kWindowClass[] = L"MemtreeTrayWindow";
constexpr wchar_t kWindowTitle[] = L"memtree";
constexpr wchar_t kMutexName[] = L"Local\\memtree-single-instance";

struct Cli {
    enum class Action { Gui, Version, Help, Status, Top, Open, OpenSettings, Start, UpdateCheck, InstallAutostart, UninstallAutostart, Error };
    Action action = Action::Gui;
    bool json = false;
    bool mode_set = false;
    bool cpu = false;
    std::wstring error;
};

bool write_stream(std::wstring_view text, bool error) {
    std::wstring data(text);
    if (data.empty() || data.back() != L'\n') {
        data.push_back(L'\n');
    }
    auto write_pipe = [&](HANDLE handle) {
        const std::string bytes = memtree::to_utf8(data);
        DWORD written = 0;
        return !bytes.empty()
            && WriteFile(handle, bytes.data(), static_cast<DWORD>(bytes.size()), &written, nullptr) != FALSE;
    };

    HANDLE handle = GetStdHandle(error ? STD_ERROR_HANDLE : STD_OUTPUT_HANDLE);
    if (handle != nullptr && handle != INVALID_HANDLE_VALUE) {
        const DWORD type = GetFileType(handle);
        if (type == FILE_TYPE_PIPE || type == FILE_TYPE_DISK) {
            return write_pipe(handle);
        }
        if (type == FILE_TYPE_CHAR) {
            DWORD mode = 0;
            DWORD written = 0;
            if (GetConsoleMode(handle, &mode)
                && WriteConsoleW(handle, data.data(), static_cast<DWORD>(data.size()), &written, nullptr)) {
                return true;
            }
        }
    }

    const BOOL attached = AttachConsole(ATTACH_PARENT_PROCESS);
    if (!attached && GetLastError() != ERROR_ACCESS_DENIED) {
        return false;
    }
    HANDLE console = CreateFileW(
        L"CONOUT$",
        GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE,
        nullptr,
        OPEN_EXISTING,
        0,
        nullptr);
    if (console == INVALID_HANDLE_VALUE) {
        return false;
    }
    std::wstring console_text;
    console_text.reserve(data.size() + 8);
    for (wchar_t character : data) {
        if (character == L'\n' && (console_text.empty() || console_text.back() != L'\r')) {
            console_text.push_back(L'\r');
        }
        console_text.push_back(character);
    }
    DWORD written = 0;
    BOOL ok = WriteConsoleW(console, console_text.data(), static_cast<DWORD>(console_text.size()), &written, nullptr);
    if (!ok) {
        ok = write_pipe(console) ? TRUE : FALSE;
    }
    CloseHandle(console);
    return ok != FALSE;
}

bool write_stdout(std::wstring_view text) {
    return write_stream(text, false);
}

bool write_stderr(std::wstring_view text) {
    return write_stream(text, true);
}

const wchar_t* help_text() {
    return L"memtree " MEMTREE_VERSION_WSTRING
           L" - a small Windows memory and CPU monitor\n"
           L"\n"
           L"Usage:\n"
           L"  memtree                     Run the tray app\n"
           L"  memtree status              Memory, CPU, and commit charge\n"
           L"  memtree top [--mem|--cpu]   Top 20 process groups\n"
           L"  memtree open treemap [mem|cpu]\n"
           L"                              Open the treemap in the running instance, or start the app.\n"
           L"  memtree open settings       Open Settings in the running instance, or start the app.\n"
           L"  memtree update-check        Compare this build with the latest GitHub release.\n"
           L"  memtree start               Run the logon task when it is installed and memtree is not running.\n"
           L"  memtree install-autostart   Register an elevated logon task named memtree.\n"
           L"  memtree uninstall-autostart Remove that task.\n"
           L"  memtree --json status       Machine-readable status\n"
           L"  memtree --version           Print memtree " MEMTREE_VERSION_WSTRING
           L"\n"
           L"  memtree --help\n";
}

Cli parse(int argc, wchar_t** argv) {
    Cli cli;
    std::vector<std::wstring> words;
    for (int index = 1; index < argc; ++index) {
        const std::wstring token = argv[index];
        if (token == L"--json") {
            cli.json = true;
        } else if (token == L"--version" || token == L"-V" || token == L"version") {
            cli.action = Cli::Action::Version;
            return cli;
        } else if (token == L"--help" || token == L"-h" || token == L"help" || token == L"/?") {
            cli.action = Cli::Action::Help;
            return cli;
        } else if (token == L"--mem") {
            cli.mode_set = true;
            cli.cpu = false;
        } else if (token == L"--cpu") {
            cli.mode_set = true;
            cli.cpu = true;
        } else if (!token.empty() && token[0] == L'-') {
            cli.action = Cli::Action::Error;
            cli.error = L"Unknown argument: " + token;
            return cli;
        } else {
            words.push_back(token);
        }
    }
    if (words.empty()) {
        if (cli.json) {
            cli.action = Cli::Action::Error;
            cli.error = L"--json requires a command. Try: memtree --json status";
        }
        return cli;
    }
    if (words[0] == L"status" && words.size() == 1) {
        cli.action = Cli::Action::Status;
        return cli;
    }
    if (words[0] == L"top" && words.size() == 1) {
        cli.action = Cli::Action::Top;
        return cli;
    }
    if (words[0] == L"update-check" && words.size() == 1) {
        cli.action = Cli::Action::UpdateCheck;
        return cli;
    }
    if (words[0] == L"start" && words.size() == 1) {
        cli.action = Cli::Action::Start;
        return cli;
    }
    if ((words[0] == L"install-autostart" || words[0] == L"uninstall-autostart") && words.size() == 1) {
        cli.action = words[0] == L"install-autostart" ? Cli::Action::InstallAutostart : Cli::Action::UninstallAutostart;
        return cli;
    }
    if (words[0] == L"open" && words.size() == 2 && words[1] == L"settings") {
        cli.action = Cli::Action::OpenSettings;
        return cli;
    }
    if (words[0] == L"open" && words.size() >= 2 && words[1] == L"treemap" && words.size() <= 3) {
        if (words.size() == 3) {
            if (words[2] == L"cpu") {
                cli.mode_set = true;
                cli.cpu = true;
            } else if (words[2] == L"mem" || words[2] == L"memory") {
                cli.mode_set = true;
                cli.cpu = false;
            } else {
                cli.action = Cli::Action::Error;
                cli.error = L"open treemap doesn't understand " + words[2] + L". Use mem or cpu.";
                return cli;
            }
        }
        cli.action = Cli::Action::Open;
        return cli;
    }
    cli.action = Cli::Action::Error;
    cli.error = L"Unknown command: " + words[0];
    return cli;
}

int run_status(bool json) {
    std::wstring remote;
    if (memtree::ipc_request(json ? L"status json" : L"status", remote) && remote.rfind(L"ERR", 0) != 0) {
        write_stdout(remote);
        return 0;
    }
    memtree::HostSampler sampler;
    sampler.sample();
    Sleep(250);
    const memtree::HostMetrics metrics = sampler.sample();
    write_stdout(json ? memtree::status_json(metrics) : memtree::status_text(metrics));
    return 0;
}

int run_update_check(bool json) {
    const memtree::UpdateStatus status = memtree::check_for_update();
    const std::wstring text = json ? memtree::update_status_json(status) : memtree::update_status_text(status);
    if (status.kind == memtree::UpdateKind::Failed) {
        write_stderr(text);
    } else {
        write_stdout(text);
    }
    return memtree::update_exit_code(status);
}

int run_top(bool cpu) {
    std::wstring remote;
    if (memtree::ipc_request(cpu ? L"top cpu" : L"top mem", remote) && remote.rfind(L"ERR", 0) != 0) {
        write_stdout(remote);
        return 0;
    }
    memtree::ProcessCollector collector;
    collector.sample();
    Sleep(300);
    const std::vector<memtree::ProcessGroup> groups = memtree::group_processes(collector.sample());
    write_stdout(memtree::top_text(groups, cpu ? memtree::TreemapMode::Cpu : memtree::TreemapMode::Memory));
    return 0;
}

bool instance_running() {
    HANDLE existing = OpenMutexW(SYNCHRONIZE, FALSE, kMutexName);
    if (existing == nullptr) {
        return false;
    }
    CloseHandle(existing);
    return true;
}

bool signal_existing(WPARAM mode) {
    const UINT message = RegisterWindowMessageW(kOpenMessage);
    HWND hwnd = nullptr;
    for (int attempt = 0; attempt < 40 && hwnd == nullptr; ++attempt) {
        hwnd = FindWindowW(kWindowClass, kWindowTitle);
        if (hwnd == nullptr) {
            Sleep(50);
        }
    }
    if (hwnd == nullptr) {
        memtree::log_line(L"IPC send failed: MemtreeTrayWindow was not found");
        return false;
    }
    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid != 0) {
        AllowSetForegroundWindow(pid);
    }
    SetLastError(0);
    const BOOL posted = PostMessageW(hwnd, message, mode, 0);
    const DWORD error = GetLastError();
    memtree::logf(
        L"IPC send open hwnd=%p mode=%llu posted=%d error=%lu",
        static_cast<void*>(hwnd),
        static_cast<unsigned long long>(mode),
        posted ? 1 : 0,
        error);
    return posted != FALSE;
}

int open_running(const Cli& cli) {
    std::wstring command = L"open";
    if (cli.mode_set) {
        command = cli.cpu ? L"open cpu" : L"open mem";
    }
    std::wstring response;
    if (memtree::ipc_request(command, response)) {
        if (response.rfind(L"OK", 0) == 0) {
            write_stdout(L"Opened the treemap.");
            return 0;
        }
        write_stdout(response.empty() ? L"The running memtree did not open the treemap." : response);
        return 1;
    }
    WPARAM mode = 2;
    if (cli.mode_set) {
        mode = cli.cpu ? 1 : 0;
    }
    if (!signal_existing(mode)) {
        write_stdout(L"memtree is running, but the treemap could not be opened.");
        return 1;
    }
    write_stdout(L"Opened the treemap.");
    return 0;
}

int open_settings() {
    std::wstring response;
    if (memtree::ipc_request(L"open settings", response)) {
        if (response.rfind(L"OK", 0) == 0) {
            write_stdout(L"Opened Settings.");
            return 0;
        }
        write_stdout(response.empty() ? L"The running memtree did not open Settings." : response);
        return 1;
    }
    const UINT message = RegisterWindowMessageW(L"memtree.OpenSettings.v1");
    HWND hwnd = FindWindowW(kWindowClass, kWindowTitle);
    if (hwnd == nullptr || message == 0 || PostMessageW(hwnd, message, 0, 0) == FALSE) {
        write_stdout(L"memtree is running, but Settings could not be opened.");
        return 1;
    }
    write_stdout(L"Opened Settings.");
    return 0;
}

int run_command(const Cli& cli) {
    switch (cli.action) {
    case Cli::Action::Version:
        write_stdout(L"memtree " MEMTREE_VERSION_WSTRING);
        return 0;
    case Cli::Action::Help:
        write_stdout(help_text());
        return 0;
    case Cli::Action::Error:
        write_stdout(cli.error + L"\n\n" + help_text());
        return 1;
    case Cli::Action::Status:
        return run_status(cli.json);
    case Cli::Action::Top:
        return run_top(cli.cpu);
    case Cli::Action::UpdateCheck:
        return run_update_check(cli.json);
    case Cli::Action::InstallAutostart:
    case Cli::Action::UninstallAutostart: {
        std::wstring error;
        const bool ok = cli.action == Cli::Action::InstallAutostart ? memtree::autostart_install(error)
                                                                     : memtree::autostart_uninstall(error);
        if (!ok) {
            write_stdout(error);
            return 1;
        }
        write_stdout(cli.action == Cli::Action::InstallAutostart
                         ? L"Installed the memtree logon task."
                         : L"Removed the memtree logon task.");
        return 0;
    }
    case Cli::Action::Gui:
    case Cli::Action::Open:
    case Cli::Action::OpenSettings:
    case Cli::Action::Start:
        break;
    }
    return 0;
}

HANDLE create_instance_mutex() {
    SECURITY_DESCRIPTOR descriptor{};
    InitializeSecurityDescriptor(&descriptor, SECURITY_DESCRIPTOR_REVISION);
    SetSecurityDescriptorDacl(&descriptor, TRUE, nullptr, FALSE);
    SECURITY_ATTRIBUTES security{sizeof(security), &descriptor, FALSE};
    return CreateMutexW(&security, FALSE, kMutexName);
}

}  // namespace

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    const bool debug_privilege = memtree::enable_debug_privilege();
    memtree::log_startup(debug_privilege);

    int argc = 0;
    wchar_t** argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    const Cli cli = parse(argc == 0 ? 0 : argc, argv);
    if (argv != nullptr) {
        LocalFree(argv);
    }
    if (cli.action != Cli::Action::Gui && cli.action != Cli::Action::Open && cli.action != Cli::Action::OpenSettings
        && cli.action != Cli::Action::Start) {
        return run_command(cli);
    }
    if (cli.action == Cli::Action::Start) {
        if (instance_running()) {
            write_stdout(L"memtree is already running.");
            return 0;
        }
        if (memtree::autostart_installed()) {
            std::wstring error;
            if (!memtree::autostart_run(error)) {
                write_stdout(error.empty() ? L"Couldn't start the memtree logon task." : error);
                return 1;
            }
            write_stdout(L"Started memtree.");
            return 0;
        }
        write_stdout(L"Started memtree.");
    }
    if (cli.action == Cli::Action::Open && instance_running()) {
        return open_running(cli);
    }
    if (cli.action == Cli::Action::OpenSettings && instance_running()) {
        return open_settings();
    }

    HANDLE mutex = create_instance_mutex();
    if (mutex == nullptr) {
        return 1;
    }
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        CloseHandle(mutex);
        if (cli.action == Cli::Action::Start) {
            write_stdout(L"memtree is already running.");
            return 0;
        }
        if (cli.action == Cli::Action::OpenSettings) {
            return open_settings();
        }
        return open_running(cli);
    }
    if (cli.action == Cli::Action::Open) {
        write_stdout(L"Opened the treemap.");
    }
    if (cli.action == Cli::Action::OpenSettings) {
        write_stdout(L"Opened Settings.");
    }

    const HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    memtree::LaunchOptions options;
    options.open_treemap = cli.action == Cli::Action::Open;
    options.open_settings = cli.action == Cli::Action::OpenSettings;
    options.set_mode = cli.action == Cli::Action::Open && cli.mode_set;
    options.cpu = cli.cpu;
    memtree::App app;
    const int code = app.run(instance, options);
    CloseHandle(mutex);
    if (SUCCEEDED(com)) {
        CoUninitialize();
    }
    return code;
}
