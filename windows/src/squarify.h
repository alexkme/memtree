#pragma once

#include <string>
#include <utility>
#include <vector>

namespace memtree {

struct TreemapRect {
    double x = 0;
    double y = 0;
    double width = 0;
    double height = 0;

    double area() const { return width * height; }
};

struct LaidOutTile {
    std::wstring id;
    TreemapRect rect;
};

// Squarified layout. y grows downward, so the first input row sits at the top.
// Values must already be in the order they should be consumed (largest first).
std::vector<LaidOutTile> squarify(
    const std::vector<std::pair<std::wstring, double>>& values,
    TreemapRect bounds);

}  // namespace memtree
