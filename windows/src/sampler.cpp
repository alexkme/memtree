#include "sampler.h"

#include <windows.h>

namespace memtree {
namespace {

unsigned long long filetime_ticks(const FILETIME& time) {
    ULARGE_INTEGER value;
    value.LowPart = time.dwLowDateTime;
    value.HighPart = time.dwHighDateTime;
    return value.QuadPart;
}

}  // namespace

HostMetrics HostSampler::sample() {
    HostMetrics metrics;
    MEMORYSTATUSEX memory{};
    memory.dwLength = sizeof(memory);
    if (!GlobalMemoryStatusEx(&memory) || memory.ullTotalPhys == 0) {
        return metrics;
    }
    metrics.total_bytes = memory.ullTotalPhys;
    metrics.used_bytes = memory.ullTotalPhys > memory.ullAvailPhys ? memory.ullTotalPhys - memory.ullAvailPhys : 0;
    metrics.mem_percent = memory_percent(metrics.used_bytes, metrics.total_bytes);
    metrics.commit_total = memory.ullTotalPageFile;
    metrics.commit_used =
        memory.ullTotalPageFile > memory.ullAvailPageFile ? memory.ullTotalPageFile - memory.ullAvailPageFile : 0;

    FILETIME idle{};
    FILETIME kernel{};
    FILETIME user{};
    if (!GetSystemTimes(&idle, &kernel, &user)) {
        return metrics;
    }
    const unsigned long long idle_ticks = filetime_ticks(idle);
    const unsigned long long kernel_ticks = filetime_ticks(kernel);
    const unsigned long long user_ticks = filetime_ticks(user);
    // Kernel time includes idle. Busy is the non-idle portion plus user time.
    const unsigned long long busy = (kernel_ticks - idle_ticks) + user_ticks;
    const unsigned long long total = kernel_ticks + user_ticks;
    if (have_cpu_ && total > this->total_ && busy >= this->busy_) {
        const double delta_total = static_cast<double>(total - this->total_);
        const double delta_busy = static_cast<double>(busy - this->busy_);
        double percent = delta_total > 0 ? delta_busy / delta_total * 100.0 : 0;
        if (percent < 0) {
            percent = 0;
        }
        if (percent > 100.0) {
            percent = 100.0;
        }
        metrics.cpu_percent = percent;
        metrics.cpu_known = true;
    }
    this->busy_ = busy;
    this->total_ = total;
    have_cpu_ = true;
    return metrics;
}

}  // namespace memtree
