#pragma once

#include "format.h"

namespace memtree {

class HostSampler {
public:
    HostMetrics sample();

private:
    bool have_cpu_ = false;
    unsigned long long busy_ = 0;
    unsigned long long total_ = 0;
};

}  // namespace memtree
