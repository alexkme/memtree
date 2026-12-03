#include "app.h"
#include "autostart.h"
#include "cli_adapt.h"
#include "cli_contract.h"
#include "format.h"
#include "mcp.h"
#include "grouping.h"
#include "ipc.h"
#include "log.h"
#include "privilege.h"
#include "process_collector.h"
#include "sampler.h"
#include "series_analysis.h"
#include "update_check.h"
#include "version.h"

#include <objbase.h>
#include <shellapi.h>
#include <windows.h>

#include <algorithm>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace {
constexpr wchar_t kOpenMessage[] = L"memtree.OpenTreemap.v1";
constexpr wchar_t kWindowClass[] = L"MemtreeTrayWindow";
constexpr wchar_t kWindowTitle[] = L"memtree";
constexpr wchar_t kMutexName[] = L"Local\\memtree-single-instance";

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

std::string* g_capture = nullptr;

int emit(bool json, int code, std::string_view body) {
    if (g_capture != nullptr) {
        g_capture->assign(body.data(), body.size());
        return code;
    }
    write_stream(memtree::from_utf8(body), !json && code != 0);
    return code;
}

std::int64_t now_seconds() {
    return memtree::current_time_ms() / 1000;
}

std::optional<memtree::IpcResult> ask_ipc(const memtree::IpcQuery& query) {
    std::wstring remote;
    if (!memtree::ipc_request(memtree::from_utf8(memtree::format_ipc_query(query)), remote)) {
        return std::nullopt;
    }
    return memtree::unpack_ipc_result(memtree::to_utf8(remote));
}

std::string control_envelope(const char* command, bool ok, const std::string& message, const char* error_code) {
    const std::int64_t now = now_seconds();
    if (!ok) {
        return memtree::failure_json(command, error_code, message, MEMTREE_VERSION_STRING, now);
    }
    return memtree::success_json(
        command,
        memtree::json::Value::object({{"message", memtree::json::Value::string(message)}}),
        MEMTREE_VERSION_STRING,
        now);
}

int say(const memtree::ParsedCli& cli, const char* command, bool ok, const std::wstring& text, int code, const char* error_code) {
    if (!cli.json) {
        write_stdout(text);
        return code;
    }
    return emit(true, code, control_envelope(command, ok, memtree::to_utf8(text), error_code));
}

memtree::HostMetrics sample_host() {
    memtree::HostSampler sampler;
    sampler.sample();
    Sleep(250);
    return sampler.sample();
}

std::vector<memtree::ProcessGroup> sample_groups() {
    memtree::ProcessCollector collector;
    collector.sample();
    Sleep(300);
    return memtree::group_processes(collector.sample());
}

int run_status(const memtree::ParsedCli& cli) {
    memtree::IpcQuery query;
    query.command = memtree::CliCommand::Status;
    query.json = cli.json;
    if (const auto remote = ask_ipc(query)) {
        return emit(cli.json, remote->code, remote->body);
    }
    const std::int64_t now = now_seconds();
    const memtree::HostMetrics metrics = sample_host();
    if (cli.json) {
        return emit(true, 0, memtree::status_json(memtree::host_view(metrics), now, MEMTREE_VERSION_STRING, now));
    }
    write_stdout(memtree::status_text(metrics));
    return 0;
}

int run_top(const memtree::ParsedCli& cli) {
    memtree::IpcQuery query;
    query.command = memtree::CliCommand::Top;
    query.json = cli.json;
    query.cpu = cli.cpu;
    query.count = memtree::resolved_count(cli);
    query.include_members = cli.include_members;
    if (const auto remote = ask_ipc(query)) {
        return emit(cli.json, remote->code, remote->body);
    }
    const auto groups = sample_groups();
    const int count = memtree::resolved_count(cli);
    const std::int64_t now = now_seconds();
    if (cli.json) {
        const std::string body = memtree::top_json(
            memtree::select_top(memtree::top_groups(groups), cli.cpu, count, cli.include_members),
            MEMTREE_VERSION_STRING,
            now);
        return emit(true, 0, body);
    }
    write_stdout(memtree::top_text(groups, cli.cpu ? memtree::TreemapMode::Cpu : memtree::TreemapMode::Memory, count));
    return 0;
}

int run_history(const memtree::ParsedCli& cli) {
    memtree::IpcQuery query;
    query.command = memtree::CliCommand::History;
    query.json = cli.json;
    query.five_minute = cli.five_minute;
    query.count = memtree::resolved_count(cli);
    query.since_unix_s = cli.since_unix_s;
    if (const auto remote = ask_ipc(query)) {
        return emit(cli.json, remote->code, remote->body);
    }
    memtree::HistoryRings rings;
    std::wstring error;
    if (!memtree::read_history_disk(rings, error)) {
        const std::string message = memtree::to_utf8(error.empty() ? L"Couldn't read history." : error);
        if (cli.json) {
            return emit(true, 1, memtree::failure_json("history", memtree::kErrorIo, message, MEMTREE_VERSION_STRING, now_seconds()));
        }
        write_stderr(memtree::from_utf8(message));
        return 1;
    }
    const std::vector<memtree::HistorySample>& rows = cli.five_minute ? rings.five : rings.one;
    const int count = memtree::resolved_count(cli);
    const std::int64_t now = now_seconds();
    if (cli.json) {
        return emit(
            true,
            0,
            memtree::history_json(rows, cli.five_minute, cli.since_unix_s, count, MEMTREE_VERSION_STRING, now));
    }
    write_stdout(memtree::from_utf8(memtree::history_text(rows, cli.five_minute, cli.since_unix_s, count, false)));
    return 0;
}

int run_find(const memtree::ParsedCli& cli) {
    memtree::IpcQuery query;
    query.command = memtree::CliCommand::Find;
    query.json = cli.json;
    query.cpu = cli.cpu;
    query.count = memtree::resolved_count(cli);
    query.query = cli.query;
    query.since_unix_s = cli.since_unix_s;
    if (const auto remote = ask_ipc(query)) {
        return emit(cli.json, remote->code, remote->body);
    }
    const int count = memtree::resolved_count(cli);
    const memtree::FindResult found = memtree::find_matches(memtree::top_groups(sample_groups()), cli.query, cli.cpu, count);
    const std::int64_t now = now_seconds();
    if (cli.json) {
        const memtree::GroupBuffer stored = memtree::read_groups_file();
        std::optional<memtree::GroupSeries> decoded;
        memtree::FindSeries view;
        view.missing = stored.missing;
        view.corrupt = stored.corrupt;
        view.since_unix_s = cli.since_unix_s;
        if (!stored.missing && !stored.corrupt) {
            decoded = memtree::decode_groups(stored.packed.data(), stored.packed.size());
            if (!decoded) {
                view.corrupt = true;
            } else {
                view.series = &*decoded;
                view.missing = false;
            }
        }
        return emit(true, found.code, memtree::find_json(found, cli.query, cli.cpu, count, MEMTREE_VERSION_STRING, now, view));
    }
    if (found.code != 0) {
        write_stderr(memtree::from_utf8(found.message));
        return found.code;
    }
    write_stdout(memtree::from_utf8(found.text));
    return 0;
}

int run_pressure(const memtree::ParsedCli& cli) {
    memtree::IpcQuery query;
    query.command = memtree::CliCommand::Pressure;
    query.json = cli.json;
    query.since_unix_s = cli.since_unix_s;
    if (const auto remote = ask_ipc(query)) {
        return emit(cli.json, remote->code, remote->body);
    }
    const memtree::HostView view = memtree::host_view(sample_host());
    std::vector<memtree::HistorySample> rows;
    if (cli.since_unix_s) {
        memtree::HistoryRings rings;
        std::wstring error;
        if (memtree::read_history_disk(rings, error)) {
            rows = memtree::pressure_window(rings.one, rings.five, *cli.since_unix_s);
        }
    }
    const std::int64_t now = now_seconds();
    if (cli.json) {
        return emit(true, 0, memtree::pressure_json(view, now, cli.since_unix_s, rows, MEMTREE_VERSION_STRING, now));
    }
    write_stdout(memtree::from_utf8(memtree::pressure_text(view, cli.since_unix_s, rows)));
    return 0;
}

memtree::SeriesHostSample series_host(const memtree::HistorySample& row) {
    memtree::SeriesHostSample sample;
    sample.timestamp_ms = row.timestamp_ms;
    sample.used_bytes = row.used_bytes;
    if (row.total_known) {
        sample.total_bytes = row.total_bytes;
    }
    if (row.cpu_known) {
        sample.cpu_percent = row.cpu_percent;
    }
    return sample;
}

memtree::SeriesHostRings series_hosts(const memtree::HistoryRings& rings) {
    memtree::SeriesHostRings host;
    host.one.reserve(rings.one.size());
    host.five.reserve(rings.five.size());
    for (const memtree::HistorySample& row : rings.one) {
        host.one.push_back(series_host(row));
    }
    for (const memtree::HistorySample& row : rings.five) {
        host.five.push_back(series_host(row));
    }
    return host;
}

int run_series(const memtree::ParsedCli& cli, memtree::SeriesCommand command) {
    const std::int64_t now = now_seconds();
    const std::int64_t since = memtree::resolved_since(cli.command, cli.since_unix_s, now);
    memtree::IpcQuery query;
    query.command = cli.command;
    query.json = cli.json;
    query.cpu = command == memtree::SeriesCommand::Diff && cli.cpu;
    query.count = memtree::resolved_count(cli);
    query.since_unix_s = since;
    if (const auto remote = ask_ipc(query)) {
        return emit(cli.json, remote->code, remote->body);
    }
    const memtree::GroupBuffer stored = memtree::read_groups_file();
    std::optional<memtree::GroupSeries> decoded;
    memtree::SeriesQuery series_query;
    series_query.missing = stored.missing;
    series_query.corrupt = stored.corrupt;
    series_query.one_minute_enabled = true;
    series_query.since_ms = since * 1000;
    series_query.now_ms = now * 1000;
    series_query.count = memtree::resolved_count(cli);
    series_query.cpu = query.cpu;
    const memtree::GroupSeries* series = nullptr;
    if (!stored.missing && !stored.corrupt) {
        decoded = memtree::decode_groups(stored.packed.data(), stored.packed.size());
        if (!decoded) {
            series_query.corrupt = true;
        } else {
            series = &*decoded;
            series_query.missing = false;
        }
    }
    memtree::SeriesHostRings host;
    if (command != memtree::SeriesCommand::Diff) {
        memtree::HistoryRings rings;
        std::wstring error;
        if (memtree::read_history_disk(rings, error)) {
            host = series_hosts(rings);
        }
    }
    const std::string body = memtree::series_render(
        command,
        series,
        series_query,
        host,
        cli.json,
        MEMTREE_VERSION_STRING,
        now);
    if (cli.json) {
        return emit(true, 0, body);
    }
    write_stdout(memtree::from_utf8(body));
    return 0;
}

int run_update_check(const memtree::ParsedCli& cli) {
    const memtree::UpdateStatus status = memtree::check_for_update();
    const int code = memtree::update_exit_code(status);
    if (cli.json) {
        return emit(true, code, memtree::to_utf8(memtree::update_status_json(status, now_seconds())));
    }
    const std::wstring text = memtree::update_status_text(status);
    if (status.kind == memtree::UpdateKind::Failed) {
        write_stderr(text);
    } else {
        write_stdout(text);
    }
    return code;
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

int open_running(const memtree::ParsedCli& cli) {
    std::wstring command = L"open";
    if (cli.mode_set) {
        command = cli.cpu ? L"open cpu" : L"open mem";
    }
    std::wstring response;
    if (memtree::ipc_request(command, response)) {
        if (response.rfind(L"OK", 0) == 0) {
            return say(cli, "open", true, L"Opened the treemap.", 0, memtree::kErrorIo);
        }
        const std::wstring text = response.empty() ? L"The running memtree did not open the treemap." : response;
        return say(cli, "open", false, text, 1, memtree::kErrorIo);
    }
    WPARAM mode = 2;
    if (cli.mode_set) {
        mode = cli.cpu ? 1 : 0;
    }
    if (!signal_existing(mode)) {
        return say(cli, "open", false, L"memtree is running, but the treemap could not be opened.", 1, memtree::kErrorUnavailable);
    }
    return say(cli, "open", true, L"Opened the treemap.", 0, memtree::kErrorIo);
}

int open_settings(const memtree::ParsedCli& cli) {
    std::wstring response;
    if (memtree::ipc_request(L"open settings", response)) {
        if (response.rfind(L"OK", 0) == 0) {
            return say(cli, "open", true, L"Opened Settings.", 0, memtree::kErrorIo);
        }
        const std::wstring text = response.empty() ? L"The running memtree did not open Settings." : response;
        return say(cli, "open", false, text, 1, memtree::kErrorIo);
    }
    const UINT message = RegisterWindowMessageW(L"memtree.OpenSettings.v1");
    HWND hwnd = FindWindowW(kWindowClass, kWindowTitle);
    if (hwnd == nullptr || message == 0 || PostMessageW(hwnd, message, 0, 0) == FALSE) {
        return say(cli, "open", false, L"memtree is running, but Settings could not be opened.", 1, memtree::kErrorUnavailable);
    }
    return say(cli, "open", true, L"Opened Settings.", 0, memtree::kErrorIo);
}

int run_command(const memtree::ParsedCli& cli);
int run_mcp();

int run_command(const memtree::ParsedCli& cli) {
    switch (cli.command) {
    case memtree::CliCommand::Version:
        if (cli.json) {
            return emit(
                true,
                0,
                memtree::version_json(
                    MEMTREE_VERSION_STRING,
                    std::to_string(MEMTREE_VERSION_BUILD),
                    MEMTREE_VERSION_STRING,
                    now_seconds()));
        }
        write_stdout(L"memtree " MEMTREE_VERSION_WSTRING);
        return 0;
    case memtree::CliCommand::Help:
        if (cli.json) {
            return emit(
                true,
                0,
                memtree::success_json(
                    "help",
                    memtree::json::Value::object({{"text", memtree::json::Value::string(memtree::cli_help_text())}}),
                    MEMTREE_VERSION_STRING,
                    now_seconds()));
        }
        write_stdout(memtree::from_utf8(memtree::cli_help_text()));
        return 0;
    case memtree::CliCommand::Error:
        if (cli.json) {
            return emit(
                true,
                2,
                memtree::failure_json(cli.json_command, memtree::kErrorUsage, cli.message, MEMTREE_VERSION_STRING, now_seconds()));
        }
        write_stderr(memtree::from_utf8(cli.message + "\n\n" + memtree::cli_help_text()));
        return 2;
    case memtree::CliCommand::Status:
        return run_status(cli);
    case memtree::CliCommand::Top:
        return run_top(cli);
    case memtree::CliCommand::History:
        return run_history(cli);
    case memtree::CliCommand::Find:
        return run_find(cli);
    case memtree::CliCommand::Pressure:
        return run_pressure(cli);
    case memtree::CliCommand::Diff:
        return run_series(cli, memtree::SeriesCommand::Diff);
    case memtree::CliCommand::Leak:
        return run_series(cli, memtree::SeriesCommand::Leak);
    case memtree::CliCommand::Spike:
        return run_series(cli, memtree::SeriesCommand::Spike);
    case memtree::CliCommand::UpdateCheck:
        return run_update_check(cli);
    case memtree::CliCommand::Mcp:
        return run_mcp();
    case memtree::CliCommand::InstallAutostart:
    case memtree::CliCommand::UninstallAutostart: {
        std::wstring error;
        const bool install = cli.command == memtree::CliCommand::InstallAutostart;
        const bool ok = install ? memtree::autostart_install(error) : memtree::autostart_uninstall(error);
        const char* command = install ? "install-autostart" : "uninstall-autostart";
        if (!ok) {
            return say(cli, command, false, error, 1, memtree::kErrorIo);
        }
        return say(
            cli,
            command,
            true,
            install ? L"Installed the memtree logon task." : L"Removed the memtree logon task.",
            0,
            memtree::kErrorIo);
    }
    case memtree::CliCommand::None:
    case memtree::CliCommand::OpenTreemap:
    case memtree::CliCommand::OpenSettings:
    case memtree::CliCommand::Start:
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

bool launches_app(memtree::CliCommand command) {
    return memtree::command_launches_app(command);
}

std::string trim_envelope(std::string text) {
    while (!text.empty() && (text.back() == '\n' || text.back() == '\r' || text.back() == ' ' || text.back() == '\t')) {
        text.pop_back();
    }
    return text;
}

bool write_binary(HANDLE handle, std::string_view bytes) {
    size_t offset = 0;
    while (offset < bytes.size()) {
        const size_t chunk = std::min(bytes.size() - offset, static_cast<size_t>(1u << 20));
        DWORD wrote = 0;
        if (handle == nullptr || handle == INVALID_HANDLE_VALUE
            || WriteFile(handle, bytes.data() + offset, static_cast<DWORD>(chunk), &wrote, nullptr) == FALSE
            || wrote == 0) {
            return false;
        }
        offset += wrote;
    }
    return true;
}

int run_mcp() {
    memtree::McpServer server;
    server.version = MEMTREE_VERSION_STRING;
    server.tools = memtree::mcp_windows_tools();
    server.now_unix_s = [] { return now_seconds(); };
    server.call = [](const memtree::ParsedCli& cli) {
        std::string body;
        struct Guard {
            ~Guard() { g_capture = nullptr; }
        } guard;
        g_capture = &body;
        run_command(cli);
        body = trim_envelope(std::move(body));
        if (body.empty()) {
            return memtree::failure_json(
                memtree::command_name(cli.command),
                memtree::kErrorInternal,
                "The command returned no JSON.",
                MEMTREE_VERSION_STRING,
                now_seconds());
        }
        return body;
    };
    memtree::McpSession session(std::move(server));
    const HANDLE input = GetStdHandle(STD_INPUT_HANDLE);
    const HANDLE output = GetStdHandle(STD_OUTPUT_HANDLE);
    char buffer[4096];
    while (true) {
        DWORD read = 0;
        if (input == nullptr || input == INVALID_HANDLE_VALUE
            || ReadFile(input, buffer, sizeof(buffer), &read, nullptr) == FALSE || read == 0) {
            write_binary(output, session.finish());
            return 0;
        }
        const std::string response = session.consume(std::string_view(buffer, read));
        if (!response.empty() && !write_binary(output, response)) {
            return 1;
        }
    }
}

}  // namespace

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int) {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    const bool debug_privilege = memtree::enable_debug_privilege();
    memtree::log_startup(debug_privilege);

    int argc = 0;
    wchar_t** argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    std::vector<std::string> args;
    if (argv != nullptr) {
        for (int index = 1; index < argc; ++index) {
            args.push_back(memtree::to_utf8(argv[index] == nullptr ? L"" : argv[index]));
        }
    }
    const memtree::ParsedCli cli = memtree::parse_cli(args, memtree::current_time_ms() / 1000);
    if (argv != nullptr) {
        LocalFree(argv);
    }
    if (!launches_app(cli.command)) {
        return run_command(cli);
    }
    if (cli.command == memtree::CliCommand::Start) {
        if (instance_running()) {
            return say(cli, "start", true, L"memtree is already running.", 0, memtree::kErrorIo);
        }
        if (memtree::autostart_installed()) {
            std::wstring error;
            if (!memtree::autostart_run(error)) {
                const std::wstring text = error.empty() ? L"Couldn't start the memtree logon task." : error;
                return say(cli, "start", false, text, 1, memtree::kErrorIo);
            }
            return say(cli, "start", true, L"Started memtree.", 0, memtree::kErrorIo);
        }
        say(cli, "start", true, L"Started memtree.", 0, memtree::kErrorIo);
    }
    if (cli.command == memtree::CliCommand::OpenTreemap && instance_running()) {
        return open_running(cli);
    }
    if (cli.command == memtree::CliCommand::OpenSettings && instance_running()) {
        return open_settings(cli);
    }

    HANDLE mutex = create_instance_mutex();
    if (mutex == nullptr) {
        return 1;
    }
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        CloseHandle(mutex);
        if (cli.command == memtree::CliCommand::Start) {
            return say(cli, "start", true, L"memtree is already running.", 0, memtree::kErrorIo);
        }
        if (cli.command == memtree::CliCommand::OpenSettings) {
            return open_settings(cli);
        }
        return open_running(cli);
    }
    if (cli.command == memtree::CliCommand::OpenTreemap) {
        say(cli, "open", true, L"Opened the treemap.", 0, memtree::kErrorIo);
    }
    if (cli.command == memtree::CliCommand::OpenSettings) {
        say(cli, "open", true, L"Opened Settings.", 0, memtree::kErrorIo);
    }

    const HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    memtree::LaunchOptions options;
    options.open_treemap = cli.command == memtree::CliCommand::OpenTreemap;
    options.open_settings = cli.command == memtree::CliCommand::OpenSettings;
    options.set_mode = cli.command == memtree::CliCommand::OpenTreemap && cli.mode_set;
    options.cpu = cli.cpu;
    memtree::App app;
    const int code = app.run(instance, options);
    CloseHandle(mutex);
    if (SUCCEEDED(com)) {
        CoUninitialize();
    }
    return code;
}
