#include "update_notice.h"

#include <iostream>
#include <string>

namespace {

int g_failed = 0;

void expect(bool condition, const std::string& name) {
    if (!condition) {
        std::cerr << "FAIL " << name << "\n";
        ++g_failed;
    }
}

memtree::UpdateNoticeRequest request() {
    memtree::UpdateNoticeRequest value;
    value.installed = "0.1.2";
    value.latest = "0.2.0";
    value.checks_enabled = true;
    value.notify_enabled = true;
    value.permission = memtree::UpdatePermission::Allowed;
    value.occasion = memtree::UpdateNoticeOccasion::AutomaticCheck;
    return value;
}

void expect_kind(const std::string& name, memtree::UpdateNoticeDecision actual, memtree::UpdateNoticeKind kind, const std::string& version = "") {
    expect(actual.kind == kind && actual.version == version, name);
}

}  // namespace

int main() {
    expect_kind("automatic check queues one unseen version", memtree::decide_update_notice(request()), memtree::UpdateNoticeKind::Queue, "0.2.0");

    {
        auto seen = request();
        seen.last_notified = "0.2.0";
        expect_kind("same version is not queued again", memtree::decide_update_notice(seen), memtree::UpdateNoticeKind::None);
        auto prefixed = request();
        prefixed.latest = "v0.2.0";
        prefixed.last_notified = "0.2.0";
        expect_kind("prefixed tag matches the stored version", memtree::decide_update_notice(prefixed), memtree::UpdateNoticeKind::None);
        auto padded = request();
        padded.latest = "1.0.0";
        padded.last_notified = "1.0";
        expect_kind("1.0 matches 1.0.0", memtree::decide_update_notice(padded), memtree::UpdateNoticeKind::None);
    }

    {
        auto current = request();
        current.latest = "0.1.2";
        expect_kind("installed version is not a notice", memtree::decide_update_notice(current), memtree::UpdateNoticeKind::None);
        auto older = request();
        older.latest = "0.1.0";
        expect_kind("older release is not a notice", memtree::decide_update_notice(older), memtree::UpdateNoticeKind::None);
        auto empty = request();
        empty.latest.clear();
        expect_kind("missing latest is not a notice", memtree::decide_update_notice(empty), memtree::UpdateNoticeKind::None);
    }

    {
        auto checks_off = request();
        checks_off.checks_enabled = false;
        expect_kind("daily check off suppresses the notice", memtree::decide_update_notice(checks_off), memtree::UpdateNoticeKind::None);
        auto launch = checks_off;
        launch.permission = memtree::UpdatePermission::Unknown;
        launch.occasion = memtree::UpdateNoticeOccasion::Launch;
        expect_kind("launch with checks off does not ask", memtree::decide_update_notice(launch), memtree::UpdateNoticeKind::None);
    }

    {
        auto quiet = request();
        quiet.notify_enabled = false;
        expect_kind("notify off leaves menu and tooltip only", memtree::decide_update_notice(quiet), memtree::UpdateNoticeKind::None);
        quiet.permission = memtree::UpdatePermission::Unknown;
        expect_kind("notify off does not ask", memtree::decide_update_notice(quiet), memtree::UpdateNoticeKind::None);
    }

    {
        auto fresh = request();
        fresh.latest.clear();
        fresh.permission = memtree::UpdatePermission::Unknown;
        fresh.occasion = memtree::UpdateNoticeOccasion::Launch;
        expect_kind("launch without a pending update does not ask", memtree::decide_update_notice(fresh), memtree::UpdateNoticeKind::None);
    }

    {
        auto ask = request();
        ask.permission = memtree::UpdatePermission::Unknown;
        ask.occasion = memtree::UpdateNoticeOccasion::Launch;
        auto decision = memtree::decide_update_notice(ask);
        expect(decision.kind == memtree::UpdateNoticeKind::RequestPermission && decision.version == "0.2.0" && decision.remembers_ask,
               "finding an update asks once");
        ask.occasion = memtree::UpdateNoticeOccasion::AutomaticCheck;
        ask.permission_asked = "0.2.0";
        expect_kind("the same version is not asked again", memtree::decide_update_notice(ask), memtree::UpdateNoticeKind::None);
        ask.permission_asked = "v0.2.0";
        ask.occasion = memtree::UpdateNoticeOccasion::Launch;
        expect_kind("a prefixed asked version still suppresses the prompt", memtree::decide_update_notice(ask), memtree::UpdateNoticeKind::None);
    }

    {
        auto toggle = request();
        toggle.latest.clear();
        toggle.permission = memtree::UpdatePermission::Unknown;
        toggle.occasion = memtree::UpdateNoticeOccasion::ToggleEnabled;
        auto decision = memtree::decide_update_notice(toggle);
        expect(decision.kind == memtree::UpdateNoticeKind::RequestPermission && decision.version.empty() && !decision.remembers_ask,
               "turning the toggle on asks even without an update");
        toggle.latest = "0.2.0";
        toggle.permission_asked = "0.2.0";
        decision = memtree::decide_update_notice(toggle);
        expect(decision.kind == memtree::UpdateNoticeKind::RequestPermission && decision.version == "0.2.0" && decision.remembers_ask,
               "turning the toggle on asks again for that version");
    }

    {
        auto denied = request();
        denied.permission = memtree::UpdatePermission::Denied;
        expect_kind("denied automatic check does not queue", memtree::decide_update_notice(denied), memtree::UpdateNoticeKind::Denied);
        denied.occasion = memtree::UpdateNoticeOccasion::Launch;
        expect_kind("denied launch does not ask again", memtree::decide_update_notice(denied), memtree::UpdateNoticeKind::Denied);
        denied.occasion = memtree::UpdateNoticeOccasion::ToggleEnabled;
        expect_kind("denied toggle does not ask again", memtree::decide_update_notice(denied), memtree::UpdateNoticeKind::Denied);
        expect(memtree::version_to_remember(memtree::decide_update_notice(denied), false).empty(), "denied does not remember the version");
    }

    {
        auto toggle = request();
        toggle.occasion = memtree::UpdateNoticeOccasion::ToggleEnabled;
        expect_kind("toggle on with permission queues a waiting update", memtree::decide_update_notice(toggle), memtree::UpdateNoticeKind::Queue, "0.2.0");
        toggle.checks_enabled = false;
        expect_kind("toggle on does not notify when the daily check is off", memtree::decide_update_notice(toggle), memtree::UpdateNoticeKind::None);
    }

    {
        auto manual = request();
        manual.notify_enabled = false;
        manual.permission = memtree::UpdatePermission::Unknown;
        manual.occasion = memtree::UpdateNoticeOccasion::ManualGuideShown;
        expect_kind("manual guide records without a system notice", memtree::decide_update_notice(manual), memtree::UpdateNoticeKind::RecordShown, "0.2.0");
        manual.checks_enabled = false;
        manual.notify_enabled = true;
        expect_kind("manual guide records when the daily check is off", memtree::decide_update_notice(manual), memtree::UpdateNoticeKind::RecordShown, "0.2.0");
        manual.last_notified = "0.2.0";
        expect_kind("manual guide does not record a version twice", memtree::decide_update_notice(manual), memtree::UpdateNoticeKind::None);
        memtree::UpdateNoticeDecision shown;
        shown.kind = memtree::UpdateNoticeKind::RecordShown;
        shown.version = "0.2.0";
        expect(memtree::version_to_remember(shown, false) == "0.2.0", "a shown guide is remembered without a queue");
    }

    {
        memtree::UpdateNoticeDecision queued;
        queued.kind = memtree::UpdateNoticeKind::Queue;
        queued.version = "0.2.0";
        expect(memtree::version_to_remember(queued, true) == "0.2.0", "a queued notice is remembered");
        expect(memtree::version_to_remember(queued, false).empty(), "a failed queue is not remembered");
        memtree::UpdateNoticeDecision asked;
        asked.kind = memtree::UpdateNoticeKind::RequestPermission;
        asked.version = "0.2.0";
        expect(memtree::version_to_remember(asked, false).empty(), "asking for permission does not remember the notice");
    }

    {
        auto waiting = request();
        waiting.permission = memtree::UpdatePermission::Unknown;
        expect_kind("follow-up after allow queues", memtree::follow_up_notice(waiting, memtree::UpdatePermission::Allowed), memtree::UpdateNoticeKind::Queue, "0.2.0");
        expect_kind("follow-up after deny stays denied", memtree::follow_up_notice(waiting, memtree::UpdatePermission::Denied), memtree::UpdateNoticeKind::Denied);
        expect_kind("follow-up does not ask twice", memtree::follow_up_notice(waiting, memtree::UpdatePermission::Unknown), memtree::UpdateNoticeKind::None);
        auto toggle = request();
        toggle.latest.clear();
        toggle.permission = memtree::UpdatePermission::Unknown;
        toggle.occasion = memtree::UpdateNoticeOccasion::ToggleEnabled;
        expect_kind("toggle follow-up with no update stays quiet", memtree::follow_up_notice(toggle, memtree::UpdatePermission::Allowed), memtree::UpdateNoticeKind::None);
        expect_kind("toggle follow-up does not ask twice", memtree::follow_up_notice(toggle, memtree::UpdatePermission::Unknown), memtree::UpdateNoticeKind::None);
    }

    expect(memtree::update_notice_hint(true, memtree::UpdatePermission::Denied) == "Allow memtree in System Settings > Notifications.",
           "denied hint");
    expect(memtree::update_notice_hint(false, memtree::UpdatePermission::Denied).empty(), "hint hidden when notify is off");
    expect(memtree::update_notice_hint(true, memtree::UpdatePermission::Allowed).empty(), "hint hidden when allowed");
    expect(memtree::update_notice_hint(true, memtree::UpdatePermission::Unknown).empty(), "hint hidden before a decision");

    expect(memtree::update_notice_title("0.2.0") == "memtree 0.2.0 is available", "title");
    expect(memtree::update_notice_body() == "Download the release from the releases page. Nothing is installed automatically.", "body");

    if (g_failed != 0) {
        std::cerr << g_failed << " failed\n";
        return 1;
    }
    std::cout << "ok\n";
    return 0;
}
