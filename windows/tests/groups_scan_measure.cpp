// Windows-only scan timing for the M3 budget. Not part of the portable codec test.
// Build from windows/ in a VS x64 prompt (unverified on macOS):
//
//   cl /nologo /std:c++20 /EHsc /W4 /utf-8 /I src /Fe:build\groups_scan_measure.exe ^
//     tests\groups_scan_measure.cpp src\process_collector.cpp src\format.cpp ^
//     src\grouping.cpp src\cli_adapt.cpp src\cli_contract.cpp src\json_write.cpp ^
//     psapi.lib version.lib advapi32.lib
//
// Run with the treemap closed. This process is not the tray; it times the same
// ProcessCollector::sample and group_processes the tray would call once a minute.

#include "grouping.h"
#include "process_collector.h"

#include <windows.h>
#include <psapi.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <vector>

namespace {

double qpc_ms() {
    static const double frequency = [] {
        LARGE_INTEGER value;
        QueryPerformanceFrequency(&value);
        return static_cast<double>(value.QuadPart);
    }();
    LARGE_INTEGER now;
    QueryPerformanceCounter(&now);
    return static_cast<double>(now.QuadPart) * 1000.0 / frequency;
}

double process_cpu_ms() {
    FILETIME created, exited, kernel, user;
    if (!GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user)) {
        return 0;
    }
    ULARGE_INTEGER kernel_ticks;
    ULARGE_INTEGER user_ticks;
    kernel_ticks.LowPart = kernel.dwLowDateTime;
    kernel_ticks.HighPart = kernel.dwHighDateTime;
    user_ticks.LowPart = user.dwLowDateTime;
    user_ticks.HighPart = user.dwHighDateTime;
    return static_cast<double>(kernel_ticks.QuadPart + user_ticks.QuadPart) / 10000.0;
}

double percentile(std::vector<double> values, double p) {
    if (values.empty()) {
        return 0;
    }
    std::sort(values.begin(), values.end());
    const int index = static_cast<int>(std::ceil(p * static_cast<double>(values.size()))) - 1;
    const int clamped = std::max(0, std::min(index, static_cast<int>(values.size()) - 1));
    return values[static_cast<std::size_t>(clamped)];
}

}  // namespace

int main() {
    constexpr int kWarmup = 1;
    constexpr int kScans = 40;
    memtree::ProcessCollector collector;
    for (int index = 0; index < kWarmup; ++index) {
        auto records = collector.sample();
        (void)memtree::group_processes(std::move(records));
    }

    std::vector<double> wall;
    std::vector<double> cpu;
    wall.reserve(kScans);
    cpu.reserve(kScans);
    int processes = 0;
    int groups = 0;
    for (int index = 0; index < kScans; ++index) {
        const double cpu_before = process_cpu_ms();
        const double wall_before = qpc_ms();
        auto records = collector.sample();
        processes = static_cast<int>(records.size());
        auto grouped = memtree::group_processes(std::move(records));
        groups = static_cast<int>(grouped.size());
        const double wall_after = qpc_ms();
        const double cpu_after = process_cpu_ms();
        wall.push_back(wall_after - wall_before);
        cpu.push_back(std::max(0.0, cpu_after - cpu_before));
    }

    double cpu_sum = 0;
    for (double sample : cpu) {
        cpu_sum += sample;
    }
    const double cpu_mean = cpu.empty() ? 0 : cpu_sum / static_cast<double>(cpu.size());
    std::printf("GROUP_SCAN_MEASURE\n");
    std::printf("warmup_excluded=%d\n", kWarmup);
    std::printf("scans=%d\n", kScans);
    std::printf("processes=%d\n", processes);
    std::printf("groups=%d\n", groups);
    std::printf("wall_p50_ms=%.3f\n", percentile(wall, 0.50));
    std::printf("wall_p95_ms=%.3f\n", percentile(wall, 0.95));
    std::printf("wall_max_ms=%.3f\n", percentile(wall, 1));
    std::printf("cpu_mean_ms=%.3f\n", cpu_mean);
    std::printf("cpu_p95_ms=%.3f\n", percentile(cpu, 0.95));
    std::printf("projected_cpu_percent_1m=%.4f\n", cpu_mean / 60000.0 * 100.0);
    std::printf("projected_cpu_percent_5m=%.4f\n", cpu_mean / 300000.0 * 100.0);
    return 0;
}
