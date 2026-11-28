#pragma once

#include <string>

namespace memtree {

// Enables SeDebugPrivilege when the process token has it. Medium-integrity
// tokens do not, so this succeeds for an elevated process and is a no-op otherwise.
bool enable_debug_privilege();

bool process_is_elevated();

// DOMAIN\user for the current process. Empty if the lookup fails.
std::wstring current_user_sam();

}  // namespace memtree
