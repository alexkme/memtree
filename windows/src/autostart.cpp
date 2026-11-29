#include "autostart.h"

#include "privilege.h"

#include <taskschd.h>
#include <windows.h>

namespace memtree {
namespace {

constexpr wchar_t kTaskName[] = L"memtree";
constexpr wchar_t kRunKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";

class Bstr {
public:
    explicit Bstr(const wchar_t* text) : value_(text == nullptr ? nullptr : SysAllocString(text)) {}
    ~Bstr() {
        if (value_ != nullptr) {
            SysFreeString(value_);
        }
    }
    Bstr(const Bstr&) = delete;
    Bstr& operator=(const Bstr&) = delete;
    BSTR get() const { return value_; }

private:
    BSTR value_;
};

template <typename T>
void release(T*& pointer) {
    if (pointer != nullptr) {
        pointer->Release();
        pointer = nullptr;
    }
}

class ComInit {
public:
    ComInit() {
        const HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        uninit_ = hr == S_OK || hr == S_FALSE;
    }
    ~ComInit() {
        if (uninit_) {
            CoUninitialize();
        }
    }
    ComInit(const ComInit&) = delete;
    ComInit& operator=(const ComInit&) = delete;

private:
    bool uninit_ = false;
};

std::wstring exe_path() {
    std::wstring path(32768, L'\0');
    const DWORD length = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
    if (length == 0 || length >= path.size()) {
        return {};
    }
    path.resize(length);
    return path;
}

std::wstring hresult_message(const wchar_t* action, HRESULT hr) {
    wchar_t buffer[160];
    swprintf_s(buffer, L"%s failed (%08lX).", action, static_cast<unsigned long>(hr));
    std::wstring text = buffer;
    if (hr == E_ACCESSDENIED || hr == HRESULT_FROM_WIN32(ERROR_ACCESS_DENIED)) {
        text += L" Run memtree install-autostart from an elevated terminal.";
    }
    return text;
}

bool connect(ITaskService*& service, ITaskFolder*& folder, std::wstring& error) {
    HRESULT hr = CoCreateInstance(
        CLSID_TaskScheduler,
        nullptr,
        CLSCTX_INPROC_SERVER,
        IID_ITaskService,
        reinterpret_cast<void**>(&service));
    if (FAILED(hr) || service == nullptr) {
        error = hresult_message(L"Connecting to Task Scheduler", hr);
        return false;
    }
    VARIANT empty;
    VariantInit(&empty);
    hr = service->Connect(empty, empty, empty, empty);
    if (FAILED(hr)) {
        error = hresult_message(L"Connecting to Task Scheduler", hr);
        return false;
    }
    Bstr root(L"\\");
    hr = service->GetFolder(root.get(), &folder);
    if (FAILED(hr) || folder == nullptr) {
        error = hresult_message(L"Opening the task folder", hr);
        return false;
    }
    return true;
}

}  // namespace

void clear_run_key() {
    HKEY key = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kRunKey, 0, KEY_SET_VALUE, &key) != ERROR_SUCCESS) {
        return;
    }
    RegDeleteValueW(key, L"memtree");
    RegCloseKey(key);
}

bool autostart_installed() {
    ComInit com;
    ITaskService* service = nullptr;
    ITaskFolder* folder = nullptr;
    std::wstring ignored;
    if (!connect(service, folder, ignored)) {
        release(folder);
        release(service);
        return false;
    }
    IRegisteredTask* task = nullptr;
    Bstr name(kTaskName);
    const HRESULT hr = folder->GetTask(name.get(), &task);
    const bool found = SUCCEEDED(hr) && task != nullptr;
    release(task);
    release(folder);
    release(service);
    return found;
}

bool autostart_install(std::wstring& error) {
    const std::wstring path = exe_path();
    if (path.empty()) {
        error = L"Couldn't read the path to memtree.exe.";
        return false;
    }
    const std::wstring user = current_user_sam();
    ComInit com;
    ITaskService* service = nullptr;
    ITaskFolder* folder = nullptr;
    if (!connect(service, folder, error)) {
        release(folder);
        release(service);
        return false;
    }

    ITaskDefinition* definition = nullptr;
    HRESULT hr = service->NewTask(0, &definition);
    if (FAILED(hr) || definition == nullptr) {
        error = hresult_message(L"Creating the task", hr);
        release(folder);
        release(service);
        return false;
    }

    IRegistrationInfo* registration = nullptr;
    if (SUCCEEDED(definition->get_RegistrationInfo(&registration)) && registration != nullptr) {
        Bstr author(L"memtree");
        registration->put_Author(author.get());
        Bstr description(L"Start memtree at logon, elevated, without a UAC prompt.");
        registration->put_Description(description.get());
    }
    release(registration);

    IPrincipal* principal = nullptr;
    if (SUCCEEDED(definition->get_Principal(&principal)) && principal != nullptr) {
        principal->put_RunLevel(TASK_RUNLEVEL_HIGHEST);
        principal->put_LogonType(TASK_LOGON_INTERACTIVE_TOKEN);
        if (!user.empty()) {
            Bstr user_id(user.c_str());
            principal->put_UserId(user_id.get());
        }
    }
    release(principal);

    ITriggerCollection* triggers = nullptr;
    ITrigger* trigger = nullptr;
    ILogonTrigger* logon = nullptr;
    hr = definition->get_Triggers(&triggers);
    if (SUCCEEDED(hr) && triggers != nullptr) {
        hr = triggers->Create(TASK_TRIGGER_LOGON, &trigger);
    }
    if (SUCCEEDED(hr) && trigger != nullptr) {
        hr = trigger->QueryInterface(IID_ILogonTrigger, reinterpret_cast<void**>(&logon));
    }
    if (FAILED(hr) || logon == nullptr) {
        error = hresult_message(L"Adding the logon trigger", hr);
        release(logon);
        release(trigger);
        release(triggers);
        release(definition);
        release(folder);
        release(service);
        return false;
    }
    if (!user.empty()) {
        Bstr user_id(user.c_str());
        logon->put_UserId(user_id.get());
    }
    release(logon);
    release(trigger);
    release(triggers);

    IActionCollection* actions = nullptr;
    IAction* action = nullptr;
    IExecAction* exec = nullptr;
    hr = definition->get_Actions(&actions);
    if (SUCCEEDED(hr) && actions != nullptr) {
        hr = actions->Create(TASK_ACTION_EXEC, &action);
    }
    if (SUCCEEDED(hr) && action != nullptr) {
        hr = action->QueryInterface(IID_IExecAction, reinterpret_cast<void**>(&exec));
    }
    if (FAILED(hr) || exec == nullptr) {
        error = hresult_message(L"Setting the task action", hr);
        release(exec);
        release(action);
        release(actions);
        release(definition);
        release(folder);
        release(service);
        return false;
    }
    Bstr path_bstr(path.c_str());
    exec->put_Path(path_bstr.get());
    release(exec);
    release(action);
    release(actions);

    ITaskSettings* settings = nullptr;
    if (SUCCEEDED(definition->get_Settings(&settings)) && settings != nullptr) {
        settings->put_AllowDemandStart(VARIANT_TRUE);
        settings->put_DisallowStartIfOnBatteries(VARIANT_FALSE);
        settings->put_StopIfGoingOnBatteries(VARIANT_FALSE);
        settings->put_StartWhenAvailable(VARIANT_FALSE);
        settings->put_MultipleInstances(TASK_INSTANCES_IGNORE_NEW);
        Bstr unlimited(L"PT0S");
        settings->put_ExecutionTimeLimit(unlimited.get());
    }
    release(settings);

    IRegisteredTask* registered = nullptr;
    VARIANT empty;
    VariantInit(&empty);
    Bstr name(kTaskName);
    hr = folder->RegisterTaskDefinition(
        name.get(),
        definition,
        TASK_CREATE_OR_UPDATE,
        empty,
        empty,
        TASK_LOGON_INTERACTIVE_TOKEN,
        empty,
        &registered);
    release(registered);
    release(definition);
    release(folder);
    release(service);
    if (FAILED(hr)) {
        error = hresult_message(L"Registering the logon task", hr);
        return false;
    }
    clear_run_key();
    return true;
}

bool autostart_uninstall(std::wstring& error) {
    ComInit com;
    ITaskService* service = nullptr;
    ITaskFolder* folder = nullptr;
    if (!connect(service, folder, error)) {
        release(folder);
        release(service);
        return false;
    }
    Bstr name(kTaskName);
    const HRESULT hr = folder->DeleteTask(name.get(), 0);
    release(folder);
    release(service);
    clear_run_key();
    if (FAILED(hr) && hr != HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND)) {
        error = hresult_message(L"Removing the logon task", hr);
        return false;
    }
    return true;
}

bool autostart_run(std::wstring& error) {
    ComInit com;
    ITaskService* service = nullptr;
    ITaskFolder* folder = nullptr;
    if (!connect(service, folder, error)) {
        release(folder);
        release(service);
        return false;
    }
    IRegisteredTask* task = nullptr;
    Bstr name(kTaskName);
    HRESULT hr = folder->GetTask(name.get(), &task);
    if (FAILED(hr) || task == nullptr) {
        error = L"The memtree logon task is not installed.";
        release(task);
        release(folder);
        release(service);
        return false;
    }
    VARIANT empty;
    VariantInit(&empty);
    IRunningTask* running = nullptr;
    hr = task->Run(empty, &running);
    release(running);
    release(task);
    release(folder);
    release(service);
    if (SUCCEEDED(hr)) {
        return true;
    }
    error = hresult_message(L"Starting the logon task", hr);

    wchar_t system_dir[MAX_PATH]{};
    const UINT system_len = GetSystemDirectoryW(system_dir, MAX_PATH);
    if (system_len == 0 || system_len >= MAX_PATH) {
        return false;
    }
    const std::wstring exe = std::wstring(system_dir) + L"\\schtasks.exe";
    std::wstring command = L"\"" + exe + L"\" /Run /TN memtree";
    STARTUPINFOW startup{};
    startup.cb = sizeof(startup);
    startup.dwFlags = STARTF_USESHOWWINDOW;
    startup.wShowWindow = SW_HIDE;
    PROCESS_INFORMATION process{};
    if (!CreateProcessW(exe.c_str(), command.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &startup, &process)) {
        return false;
    }
    WaitForSingleObject(process.hProcess, 15000);
    DWORD code = 1;
    GetExitCodeProcess(process.hProcess, &code);
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    if (code != 0) {
        return false;
    }
    error.clear();
    return true;
}

}  // namespace memtree
