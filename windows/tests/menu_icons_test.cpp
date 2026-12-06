#include <fstream>
#include <iostream>
#include <string>
#include <vector>

namespace {

int g_failed = 0;

void expect(bool condition, const std::string& name) {
    if (!condition) {
        std::cerr << "FAIL " << name << "\n";
        ++g_failed;
    }
}

struct Choice {
    const char* id;
    const char* label;
};

const Choice kExpected[] = {
    {"memorychip", "Memory"},
    {"cpu", "CPU"},
    {"speedometer", "Speedometer"},
    {"chart", "Bars"},
    {"waveform", "Waveform"},
    {"bolt", "Bolt"},
    {"leaf", "Leaf"},
    {"flame", "Flame"},
    {"drop", "Drop"},
    {"heart", "Heart"},
    {"star", "Star"},
    {"grid", "Grid"},
    {"gauge", "Gauge"},
    {"chart.pie.fill", "Pie"},
    {"chart.xyaxis.line", "Line"},
    {"square.stack.3d.up.fill", "Stack"},
    {"thermometer.medium", "Thermometer"},
    {"fan.fill", "Fan"},
    {"battery.100percent", "Battery"},
    {"hourglass", "Hourglass"},
    {"timer", "Timer"},
    {"display", "Display"},
    {"desktopcomputer", "Desktop"},
    {"internaldrive", "Disk"},
};

std::string read_file(const std::string& path) {
    std::ifstream input(path);
    return std::string(std::istreambuf_iterator<char>(input), std::istreambuf_iterator<char>());
}

std::string directory_of(const std::string& path) {
    const auto slash = path.find_last_of("/\\");
    if (slash == std::string::npos) {
        return ".";
    }
    return path.substr(0, slash);
}

std::vector<std::pair<std::string, std::string>> windows_choices(const std::string& source) {
    std::vector<std::pair<std::string, std::string>> found;
    const std::string marker = "{L\"";
    for (size_t cursor = 0; cursor < source.size();) {
        const size_t start = source.find(marker, cursor);
        if (start == std::string::npos) {
            break;
        }
        const size_t id_begin = start + marker.size();
        const size_t id_end = source.find('"', id_begin);
        const size_t label_marker = source.find("L\"", id_end == std::string::npos ? source.size() : id_end + 1);
        if (id_end == std::string::npos || label_marker == std::string::npos) {
            break;
        }
        const size_t label_begin = label_marker + 2;
        const size_t label_end = source.find('"', label_begin);
        if (label_end == std::string::npos) {
            break;
        }
        found.emplace_back(source.substr(id_begin, id_end - id_begin), source.substr(label_begin, label_end - label_begin));
        cursor = label_end + 1;
    }
    return found;
}

std::vector<std::pair<std::string, std::string>> mac_choices(const std::string& source) {
    std::vector<std::pair<std::string, std::string>> found;
    const std::string marker = "MenuIconChoice(id: \"";
    for (size_t cursor = 0; cursor < source.size();) {
        const size_t start = source.find(marker, cursor);
        if (start == std::string::npos) {
            break;
        }
        const size_t id_begin = start + marker.size();
        const size_t id_end = source.find('"', id_begin);
        const size_t label_marker = source.find("label: \"", id_end == std::string::npos ? source.size() : id_end);
        if (id_end == std::string::npos || label_marker == std::string::npos) {
            break;
        }
        const size_t label_begin = label_marker + std::string("label: \"").size();
        const size_t label_end = source.find('"', label_begin);
        if (label_end == std::string::npos) {
            break;
        }
        found.emplace_back(source.substr(id_begin, id_end - id_begin), source.substr(label_begin, label_end - label_begin));
        cursor = label_end + 1;
    }
    return found;
}

}  // namespace

int main() {
    constexpr int kCount = static_cast<int>(sizeof(kExpected) / sizeof(kExpected[0]));
    expect(kCount == 24, "catalog has 24 icons");
    const std::string here = directory_of(__FILE__);
    const std::string glyphs = read_file(here + "/../src/glyphs.h");
    const std::string swift = read_file(here + "/../../macos/Sources/MemtreeCore/MenuIcons.swift");
    const std::string drawing = read_file(here + "/../src/glyphs.cpp");
    expect(!glyphs.empty() && !swift.empty() && !drawing.empty(), "icon sources are readable");
    const auto windows = windows_choices(glyphs);
    const auto mac = mac_choices(swift);
    expect(static_cast<int>(windows.size()) == kCount, "windows lists 24 icons");
    expect(static_cast<int>(mac.size()) == kCount, "macos lists 24 icons");
    for (int index = 0; index < kCount; ++index) {
        const std::string id = kExpected[index].id;
        const std::string label = kExpected[index].label;
        if (index < static_cast<int>(windows.size())) {
            expect(windows[static_cast<size_t>(index)].first == id, "windows id " + id);
            expect(windows[static_cast<size_t>(index)].second == label, "windows label " + label);
        }
        if (index < static_cast<int>(mac.size())) {
            expect(mac[static_cast<size_t>(index)].first == id, "macos id " + id);
            expect(mac[static_cast<size_t>(index)].second == label, "macos label " + label);
        }
        expect(drawing.find("\"" + id + "\"") != std::string::npos, "glyph draws " + id);
        for (int other = index + 1; other < kCount; ++other) {
            expect(id != kExpected[other].id, "duplicate id " + id);
        }
    }

    if (g_failed != 0) {
        std::cerr << g_failed << " failed\n";
        return 1;
    }
    std::cout << "menu_icons_test ok\n";
    return 0;
}
