#include "treemap_refresh.h"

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

}  // namespace

int main() {
    using memtree::TreemapRefresh;
    expect(TreemapRefresh::sample_interval_ms(true, false, false, true) == 4000, "off is 4 seconds");
    expect(TreemapRefresh::sample_interval_ms(true, false, false, false) == 4000, "off stays 4 seconds when covered");
    expect(TreemapRefresh::sample_interval_ms(true, true, false, true) == 1000, "on and visible is 1 second");
    expect(TreemapRefresh::sample_interval_ms(true, true, false, false) == 0, "on and hidden does not sample");
    expect(TreemapRefresh::sample_interval_ms(true, true, true, true) == 0, "pause freezes burst");
    expect(TreemapRefresh::sample_interval_ms(true, false, true, true) == 0, "pause freezes the slow refresh");
    expect(TreemapRefresh::sample_interval_ms(false, true, false, true) == 0, "a closed window does not sample");
    expect(!TreemapRefresh::kRecordsHistory, "burst samples are not history");
    expect(!TreemapRefresh::reuse_groups_for_history(true), "a paused picture is not a history sample");
    expect(TreemapRefresh::reuse_groups_for_history(false), "a live picture can feed a due history sample");
    expect(TreemapRefresh::format_hhmmss(9, 5, 7) == "09:05:07", "pause stamp pads the clock");
    expect(TreemapRefresh::format_hhmmss(23, 59, 7) == "23:59:07", "pause stamp is 24-hour");

    if (g_failed != 0) {
        std::cerr << g_failed << " failed\n";
        return 1;
    }
    std::cout << "treemap_refresh_test ok\n";
    return 0;
}
