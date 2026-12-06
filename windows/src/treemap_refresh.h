#pragma once

#include <cstdio>
#include <string>

namespace memtree {

// Treemap refresh policy shared by the window and the portable tests.
// The tray and history timer is separate and is not described here.
struct TreemapRefresh {
    static constexpr int kIdleMs = 4000;
    static constexpr int kBurstMs = 1000;

    // A burst tick updates the open treemap. It is not appended to history.
    static constexpr bool kRecordsHistory = false;

    // Zero means the treemap should not be sampled.
    // Pause stops the treemap timer. Burst samples only while the window is on screen.
    // Burst off keeps the 4 second refresh for as long as the window is open.
    static constexpr int sample_interval_ms(bool open, bool burst, bool paused, bool on_screen) {
        if (!open || paused) {
            return 0;
        }
        if (!burst) {
            return kIdleMs;
        }
        return on_screen ? kBurstMs : 0;
    }

    // A paused picture is stale, so a due history sample must read processes itself.
    static constexpr bool reuse_groups_for_history(bool paused) { return !paused; }

    static std::string format_hhmmss(int hour, int minute, int second) {
        char buffer[16];
        std::snprintf(buffer, sizeof(buffer), "%02d:%02d:%02d", hour, minute, second);
        return buffer;
    }
};

}  // namespace memtree
