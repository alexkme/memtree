#pragma once

#include <string>
#include <string_view>

namespace memtree {

// Portable half of the 0.2.0 update notice. The tray balloon and the macOS
// notification center are host code; this only decides whether to ask, queue,
// or remember a version.

enum class UpdatePermission {
    Unknown,
    Allowed,
    Denied,
};

enum class UpdateNoticeOccasion {
    Launch,
    AutomaticCheck,
    ToggleEnabled,
    ManualGuideShown,
};

enum class UpdateNoticeKind {
    None,
    RequestPermission,
    Denied,
    Queue,
    RecordShown,
};

struct UpdateNoticeRequest {
    std::string installed;
    std::string latest;
    std::string last_notified;
    std::string permission_asked;
    bool checks_enabled = false;
    bool notify_enabled = false;
    UpdatePermission permission = UpdatePermission::Unknown;
    UpdateNoticeOccasion occasion = UpdateNoticeOccasion::Launch;
};

struct UpdateNoticeDecision {
    UpdateNoticeKind kind = UpdateNoticeKind::None;
    std::string version;
    bool remembers_ask = false;
};

UpdateNoticeDecision decide_update_notice(const UpdateNoticeRequest& request);
UpdateNoticeDecision follow_up_notice(UpdateNoticeRequest request, UpdatePermission permission);
std::string version_to_remember(const UpdateNoticeDecision& decision, bool queued);
std::string update_notice_hint(bool notify_enabled, UpdatePermission permission);
std::string update_notice_title(std::string_view version);
std::string update_notice_body();

}  // namespace memtree
