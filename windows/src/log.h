#pragma once

#include <string_view>

namespace memtree {

// Appends one timestamped line to %LOCALAPPDATA%\memtree\memtree.log.
// The file is capped; older lines are dropped once it grows past the cap.
// Logging never throws and never fails the caller.
void log_line(std::wstring_view text);

void logf(const wchar_t* format, ...);

// pid, session, integrity, elevation, and the SeDebugPrivilege result.
void log_startup(bool debug_privilege);

}  // namespace memtree
