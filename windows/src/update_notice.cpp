#include "update_notice.h"

#include <optional>
#include <string_view>

namespace memtree {
namespace {

struct Version {
    int parts[4]{};
    int count = 0;
};

bool operator<(const Version& left, const Version& right) {
    const int count = left.count > right.count ? left.count : right.count;
    for (int index = 0; index < count; ++index) {
        const int lhs = index < left.count ? left.parts[index] : 0;
        const int rhs = index < right.count ? right.parts[index] : 0;
        if (lhs != rhs) {
            return lhs < rhs;
        }
    }
    return false;
}

bool operator==(const Version& left, const Version& right) {
    return !(left < right) && !(right < left);
}

std::optional<Version> parse_version(std::string_view text) {
    while (!text.empty() && (text.front() == ' ' || text.front() == '\t')) {
        text.remove_prefix(1);
    }
    while (!text.empty() && (text.back() == ' ' || text.back() == '\t')) {
        text.remove_suffix(1);
    }
    if (!text.empty() && (text.front() == 'v' || text.front() == 'V')) {
        text.remove_prefix(1);
    }
    const auto cut = text.find_first_of("-+");
    if (cut != std::string_view::npos) {
        text = text.substr(0, cut);
    }
    if (text.empty()) {
        return std::nullopt;
    }
    Version version;
    size_t cursor = 0;
    while (cursor <= text.size()) {
        if (version.count >= 4 || cursor == text.size()) {
            return std::nullopt;
        }
        size_t end = text.find('.', cursor);
        if (end == std::string_view::npos) {
            end = text.size();
        }
        if (end == cursor) {
            return std::nullopt;
        }
        int number = 0;
        for (size_t index = cursor; index < end; ++index) {
            const char character = text[index];
            if (character < '0' || character > '9') {
                return std::nullopt;
            }
            number = number * 10 + (character - '0');
        }
        version.parts[version.count++] = number;
        if (end == text.size()) {
            break;
        }
        cursor = end + 1;
        if (cursor == text.size()) {
            return std::nullopt;
        }
    }
    if (version.count < 1) {
        return std::nullopt;
    }
    return version;
}

std::string unseen_version(const UpdateNoticeRequest& request) {
    const auto installed = parse_version(request.installed);
    const auto latest = parse_version(request.latest);
    if (!installed || !latest || !(*installed < *latest)) {
        return {};
    }
    if (const auto told = parse_version(request.last_notified); told && *told == *latest) {
        return {};
    }
    return request.latest;
}

bool same_version(std::string_view left, std::string_view right) {
    const auto lhs = parse_version(left);
    const auto rhs = parse_version(right);
    return lhs && rhs && *lhs == *rhs;
}

UpdateNoticeDecision ask(const std::string& version) {
    UpdateNoticeDecision decision;
    decision.kind = UpdateNoticeKind::RequestPermission;
    decision.version = version;
    decision.remembers_ask = !version.empty();
    return decision;
}

UpdateNoticeDecision done(UpdateNoticeKind kind, const std::string& version = {}) {
    UpdateNoticeDecision decision;
    decision.kind = kind;
    decision.version = version;
    return decision;
}

}  // namespace

UpdateNoticeDecision decide_update_notice(const UpdateNoticeRequest& request) {
    const std::string pending = unseen_version(request);
    if (request.occasion == UpdateNoticeOccasion::ManualGuideShown) {
        if (!pending.empty()) {
            return done(UpdateNoticeKind::RecordShown, pending);
        }
        return {};
    }
    if (request.occasion == UpdateNoticeOccasion::ToggleEnabled) {
        if (request.permission == UpdatePermission::Unknown) {
            return ask(pending);
        }
        if (request.permission == UpdatePermission::Denied) {
            return done(UpdateNoticeKind::Denied);
        }
    }
    if (!request.checks_enabled || !request.notify_enabled || pending.empty()) {
        return {};
    }
    switch (request.permission) {
    case UpdatePermission::Allowed:
        return done(UpdateNoticeKind::Queue, pending);
    case UpdatePermission::Denied:
        return done(UpdateNoticeKind::Denied);
    case UpdatePermission::Unknown:
        if (!request.permission_asked.empty() && same_version(request.permission_asked, pending)) {
            return {};
        }
        return ask(pending);
    }
    return {};
}

UpdateNoticeDecision follow_up_notice(UpdateNoticeRequest request, UpdatePermission permission) {
    const UpdateNoticeDecision first = decide_update_notice(request);
    request.permission = permission;
    if (first.kind == UpdateNoticeKind::RequestPermission && first.remembers_ask) {
        request.permission_asked = first.version;
    }
    const UpdateNoticeDecision action = decide_update_notice(request);
    if (action.kind == UpdateNoticeKind::RequestPermission) {
        return {};
    }
    return action;
}

std::string version_to_remember(const UpdateNoticeDecision& decision, bool queued) {
    if (decision.kind == UpdateNoticeKind::Queue && queued) {
        return decision.version;
    }
    if (decision.kind == UpdateNoticeKind::RecordShown) {
        return decision.version;
    }
    return {};
}

std::string update_notice_hint(bool notify_enabled, UpdatePermission permission) {
    if (notify_enabled && permission == UpdatePermission::Denied) {
        return "Allow memtree in System Settings > Notifications.";
    }
    return {};
}

std::string update_notice_title(std::string_view version) {
    return "memtree " + std::string(version) + " is available";
}

std::string update_notice_body() {
    return "Download the release from the releases page. Nothing is installed automatically.";
}

}  // namespace memtree
