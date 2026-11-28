#pragma once

#include <string>

namespace memtree {

// Logon task "memtree" at RunLevel Highest for the current user.
// Creating it requires an elevated token. Running it does not prompt for UAC.
bool autostart_installed();
bool autostart_install(std::wstring& error);
bool autostart_uninstall(std::wstring& error);
bool autostart_run(std::wstring& error);

// Drops the legacy HKCU Run value so login uses the task only.
void clear_run_key();

}  // namespace memtree
