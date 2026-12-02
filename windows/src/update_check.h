#pragma once

#include <string>

namespace memtree {

enum class UpdateKind {
    UpToDate,
    Available,
    NoRelease,
    Failed,
};

struct UpdateStatus {
    UpdateKind kind = UpdateKind::Failed;
    std::wstring latest;
    std::wstring url;
    std::wstring error;
};

// 0 up to date or nothing published, 1 update available, 3 the check failed.
int update_exit_code(const UpdateStatus& status);

UpdateStatus check_for_update();
std::wstring update_status_text(const UpdateStatus& status);
std::wstring update_status_json(const UpdateStatus& status, std::int64_t now_unix_s);
bool newer_than_installed(const std::wstring& latest);

}  // namespace memtree
