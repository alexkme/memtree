#pragma once

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace memtree {

struct Rgb {
    float r = 0;
    float g = 0;
    float b = 0;
};

enum class StyleCategory { App, Browser, Developer, Vm, System, Other };

enum class ColorMode { Category, Distinct };

struct Palette {
    const char* id = "";
    Rgb browser{};
    Rgb developer{};
    Rgb vm{};
    Rgb app{};
    Rgb system{};
    Rgb other{};
    Rgb distinct[12]{};
    int distinct_count = 0;
};

struct WatchPreset {
    const char* id = "";
    const char* label = "";
    Rgb color{};
};

enum class WatchOutline { None, Stroke, Thick };

struct GroupWatch {
    std::string id;
    std::string color;
    std::string outline;
    std::string name;
};

enum class WatchWrite { Added, Updated, Full, Rejected };

struct PageSelection {
    std::vector<int> shown;
    std::vector<int> other;
};

inline constexpr int kWatchLimit = 8;
inline constexpr char kWatchFullMessage[] = "Watch list is full. Remove one in Settings, Treemap.";
inline constexpr double kMinimumContrast = 4.5;
inline constexpr double kMinimumCurrentContrast = 4.2;

const Palette& palette_from_id(std::string_view id);
std::string normalize_palette_id(std::string_view id);
ColorMode color_mode_from_id(std::string_view id);
std::string normalize_color_mode(std::string_view id);
const std::vector<const Palette*>& shipped_palettes();
// One line on what each palette's colors are based on, for the Settings tooltip.
const char* palette_summary(std::string_view id);

double relative_luminance(Rgb color);
double contrast_ratio(Rgb fill, Rgb ink);
double best_contrast(Rgb fill);
Rgb ink_for(Rgb fill);
bool meets_contrast(Rgb fill, double minimum);
Rgb dropped_gray();

std::uint32_t distinct_hash(std::string_view utf8);
int distinct_index(std::string_view utf8, int count);

const WatchPreset* watch_presets(int& count);
const WatchPreset* watch_preset(std::string_view id);

// Menu discs use the watch fill. None and unknown ids have no fill.
inline constexpr float kWatchDiscPoints = 12.f;
inline constexpr Rgb kWatchDiscOutline{168.f / 255.f, 168.f / 255.f, 168.f / 255.f};

struct WatchDiscImage {
    int size = 0;
    bool filled = false;
    // Premultiplied BGRA, top-down, size * size * 4 bytes.
    std::vector<unsigned char> bgra;
};

const Rgb* watch_disc_color(std::string_view id);
int watch_disc_pixels(unsigned dpi);
WatchDiscImage render_watch_disc(std::string_view id, int size);
Rgb category_color(const Palette& palette, StyleCategory category);
Rgb resolve_fill(
    const Palette& palette,
    ColorMode mode,
    StyleCategory category,
    bool is_other,
    std::string_view id,
    std::string_view watch_color);
WatchOutline watch_outline(std::string_view id);
float outline_width(WatchOutline outline);

GroupWatch normalized_watch(GroupWatch watch);
WatchWrite watch_upsert(std::vector<GroupWatch>& list, const GroupWatch& incoming);
bool watch_remove(std::vector<GroupWatch>& list, std::string_view id);
const GroupWatch* watch_find(const std::vector<GroupWatch>& list, std::string_view id);

std::string encode_watches(const std::vector<GroupWatch>& list);
std::vector<GroupWatch> decode_watches(std::string_view json);

// watched[i] is nonzero when ranked index i should be promoted out of Other.
PageSelection select_page(int count, int offset, int page_size, const std::vector<unsigned char>& watched);

}  // namespace memtree
