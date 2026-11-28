#include "squarify.h"

#include <algorithm>
#include <limits>

namespace memtree {
namespace {

struct Item {
    std::wstring id;
    double value = 0;
};

double worst(const std::vector<Item>& row, double side) {
    if (row.empty() || side <= 0) {
        return std::numeric_limits<double>::max();
    }
    double sum = 0;
    double max_value = 0;
    double min_value = std::numeric_limits<double>::max();
    for (const Item& item : row) {
        sum += item.value;
        max_value = std::max(max_value, item.value);
        min_value = std::min(min_value, item.value);
    }
    if (sum <= 0 || min_value <= 0) {
        return std::numeric_limits<double>::max();
    }
    const double side_squared = side * side;
    const double long_side = (side_squared * max_value) / (sum * sum);
    const double short_side = (sum * sum) / (side_squared * min_value);
    return std::max(long_side, short_side);
}

std::vector<LaidOutTile> place(const std::vector<Item>& row, TreemapRect& rect) {
    double sum = 0;
    for (const Item& item : row) {
        sum += item.value;
    }
    std::vector<LaidOutTile> tiles;
    if (sum <= 0) {
        return tiles;
    }
    if (rect.width >= rect.height) {
        const double width = sum / std::max(rect.height, 0.0001);
        double y = rect.y;
        for (const Item& item : row) {
            const double height = item.value / std::max(width, 0.0001);
            tiles.push_back(LaidOutTile{item.id, TreemapRect{rect.x, y, width, height}});
            y += height;
        }
        rect.x += width;
        rect.width = std::max(0.0, rect.width - width);
    } else {
        const double height = sum / std::max(rect.width, 0.0001);
        double x = rect.x;
        for (const Item& item : row) {
            const double width = item.value / std::max(height, 0.0001);
            tiles.push_back(LaidOutTile{item.id, TreemapRect{x, rect.y, width, height}});
            x += width;
        }
        rect.y += height;
        rect.height = std::max(0.0, rect.height - height);
    }
    return tiles;
}

}  // namespace

std::vector<LaidOutTile> squarify(
    const std::vector<std::pair<std::wstring, double>>& values,
    TreemapRect bounds) {
    std::vector<Item> remaining;
    remaining.reserve(values.size());
    double total = 0;
    for (const auto& value : values) {
        if (value.second > 0) {
            remaining.push_back(Item{value.first, value.second});
            total += value.second;
        }
    }
    if (total <= 0 || bounds.width <= 0 || bounds.height <= 0) {
        return {};
    }
    const double scale = bounds.area() / total;
    for (Item& item : remaining) {
        item.value *= scale;
    }

    TreemapRect rect = bounds;
    std::vector<LaidOutTile> output;
    while (!remaining.empty()) {
        const double side = std::min(rect.width, rect.height);
        std::vector<Item> row;
        double best = std::numeric_limits<double>::max();
        for (const Item& item : remaining) {
            std::vector<Item> trial = row;
            trial.push_back(item);
            const double score = worst(trial, side);
            if (row.empty() || score <= best) {
                row = std::move(trial);
                best = score;
            } else {
                break;
            }
        }
        if (row.empty()) {
            break;
        }
        std::vector<LaidOutTile> placed = place(row, rect);
        output.insert(output.end(), placed.begin(), placed.end());
        remaining.erase(remaining.begin(), remaining.begin() + static_cast<std::ptrdiff_t>(row.size()));
    }
    return output;
}

}  // namespace memtree
