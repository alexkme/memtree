#pragma once

#include "cli_contract.h"
#include "format.h"
#include "grouping.h"

#include <cstdint>
#include <string>
#include <vector>

namespace memtree {

HostView host_view(const HostMetrics& metrics);
std::vector<TopGroup> top_groups(const std::vector<ProcessGroup>& groups);

}  // namespace memtree
