#include "treemap_style.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <utility>

namespace memtree {
namespace {

Rgb rgb(float r, float g, float b) { return {r, g, b}; }

const Palette kCurrent{
    "current",
    rgb(0.90f, 0.45f, 0.18f),
    rgb(0.42f, 0.36f, 0.78f),
    rgb(0.12f, 0.55f, 0.58f),
    rgb(0.22f, 0.45f, 0.78f),
    rgb(0.42f, 0.45f, 0.48f),
    rgb(0.55f, 0.48f, 0.40f),
    {rgb(0.86f, 0.22f, 0.24f), rgb(0.16f, 0.62f, 0.32f), rgb(0.18f, 0.40f, 0.86f), rgb(0.52f, 0.28f, 0.78f),
     rgb(0.84f, 0.32f, 0.58f), rgb(0.05f, 0.62f, 0.70f), rgb(0.55f, 0.32f, 0.12f), rgb(0.15f, 0.75f, 0.25f),
     rgb(0.00f, 0.45f, 0.55f), rgb(0.93f, 0.28f, 0.08f)},
    10};

const Palette kPastel{
    "pastel",
    rgb(0.96f, 0.78f, 0.64f),
    rgb(0.78f, 0.74f, 0.94f),
    rgb(0.68f, 0.88f, 0.86f),
    rgb(0.74f, 0.84f, 0.96f),
    rgb(0.82f, 0.84f, 0.86f),
    rgb(0.90f, 0.84f, 0.72f),
    {rgb(0.96f, 0.78f, 0.64f), rgb(0.78f, 0.74f, 0.94f), rgb(0.68f, 0.88f, 0.86f), rgb(0.74f, 0.84f, 0.96f),
     rgb(0.82f, 0.84f, 0.86f), rgb(0.90f, 0.84f, 0.72f), rgb(0.98f, 0.82f, 0.86f), rgb(0.80f, 0.92f, 0.76f),
     rgb(0.96f, 0.90f, 0.62f), rgb(0.78f, 0.86f, 0.98f)},
    10};

const Palette kVivid{
    "vivid",
    rgb(0.93f, 0.28f, 0.08f),
    rgb(0.48f, 0.18f, 0.92f),
    rgb(0.00f, 0.72f, 0.62f),
    rgb(0.10f, 0.38f, 0.95f),
    rgb(0.35f, 0.38f, 0.42f),
    rgb(0.55f, 0.32f, 0.12f),
    {rgb(0.93f, 0.28f, 0.08f), rgb(0.48f, 0.18f, 0.92f), rgb(0.00f, 0.72f, 0.62f), rgb(0.10f, 0.38f, 0.95f),
     rgb(0.35f, 0.38f, 0.42f), rgb(0.55f, 0.32f, 0.12f), rgb(1.00f, 0.18f, 0.35f), rgb(0.00f, 0.55f, 0.95f),
     rgb(0.62f, 0.00f, 0.72f), rgb(0.15f, 0.75f, 0.25f)},
    10};

const Palette kCvd{
    "cvd",
    rgb(0.835f, 0.369f, 0.000f),
    rgb(0.800f, 0.475f, 0.655f),
    rgb(0.000f, 0.620f, 0.451f),
    rgb(0.000f, 0.447f, 0.698f),
    rgb(0.337f, 0.706f, 0.914f),
    rgb(0.941f, 0.894f, 0.259f),
    {rgb(0.902f, 0.624f, 0.000f), rgb(0.337f, 0.706f, 0.914f), rgb(0.000f, 0.620f, 0.451f), rgb(0.941f, 0.894f, 0.259f),
     rgb(0.000f, 0.447f, 0.698f), rgb(0.835f, 0.369f, 0.000f), rgb(0.800f, 0.475f, 0.655f), rgb(0.000f, 0.000f, 0.000f)},
    8};

const Palette kMono{
    "mono",
    rgb(0.25f, 0.32f, 0.48f),
    rgb(0.32f, 0.40f, 0.55f),
    rgb(0.58f, 0.66f, 0.78f),
    rgb(0.22f, 0.28f, 0.42f),
    rgb(0.48f, 0.56f, 0.70f),
    rgb(0.70f, 0.76f, 0.84f),
    {rgb(0.25f, 0.32f, 0.48f), rgb(0.32f, 0.40f, 0.55f), rgb(0.22f, 0.28f, 0.42f), rgb(0.58f, 0.66f, 0.78f),
     rgb(0.36f, 0.44f, 0.58f), rgb(0.48f, 0.56f, 0.70f), rgb(0.28f, 0.36f, 0.52f), rgb(0.70f, 0.76f, 0.84f),
     rgb(0.20f, 0.27f, 0.40f), rgb(0.38f, 0.46f, 0.60f)},
    10};

const Palette kDark{
    "dark",
    rgb(0.95f, 0.62f, 0.28f),
    rgb(0.62f, 0.52f, 0.98f),
    rgb(0.28f, 0.82f, 0.74f),
    rgb(0.40f, 0.66f, 0.98f),
    rgb(0.78f, 0.80f, 0.84f),
    rgb(0.98f, 0.72f, 0.42f),
    {rgb(0.95f, 0.62f, 0.28f), rgb(0.62f, 0.52f, 0.98f), rgb(0.28f, 0.82f, 0.74f), rgb(0.40f, 0.66f, 0.98f),
     rgb(0.78f, 0.80f, 0.84f), rgb(0.98f, 0.72f, 0.42f), rgb(0.98f, 0.45f, 0.55f), rgb(0.45f, 0.88f, 0.48f),
     rgb(0.98f, 0.84f, 0.35f), rgb(0.55f, 0.78f, 0.98f)},
    10};

const WatchPreset kPresets[] = {
    {"red", "Red", rgb(0.86f, 0.22f, 0.24f)},
    {"orange", "Orange", rgb(0.92f, 0.48f, 0.12f)},
    {"amber", "Amber", rgb(0.86f, 0.62f, 0.08f)},
    {"green", "Green", rgb(0.16f, 0.62f, 0.32f)},
    {"cyan", "Cyan", rgb(0.05f, 0.62f, 0.70f)},
    {"blue", "Blue", rgb(0.18f, 0.40f, 0.86f)},
    {"violet", "Violet", rgb(0.52f, 0.28f, 0.78f)},
    {"pink", "Pink", rgb(0.84f, 0.32f, 0.58f)},
};

const Rgb kWhite{1.f, 1.f, 1.f};
const Rgb kDarkInk{0.10f, 0.10f, 0.10f};

double channel(double value) {
    return value <= 0.04045 ? value / 12.92 : std::pow((value + 0.055) / 1.055, 2.4);
}

void append_utf8(std::string& out, unsigned code) {
    if (code < 0x80) {
        out.push_back(static_cast<char>(code));
    } else if (code < 0x800) {
        out.push_back(static_cast<char>(0xC0 | (code >> 6)));
        out.push_back(static_cast<char>(0x80 | (code & 0x3F)));
    } else {
        out.push_back(static_cast<char>(0xE0 | (code >> 12)));
        out.push_back(static_cast<char>(0x80 | ((code >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (code & 0x3F)));
    }
}

std::string json_escape(std::string_view text) {
    std::string out;
    out.reserve(text.size());
    for (unsigned char byte : text) {
        switch (byte) {
        case '\\':
            out += "\\\\";
            break;
        case '"':
            out += "\\\"";
            break;
        case '\n':
            out += "\\n";
            break;
        case '\r':
            out += "\\r";
            break;
        case '\t':
            out += "\\t";
            break;
        default:
            if (byte < 0x20) {
                char buffer[8];
                std::snprintf(buffer, sizeof(buffer), "\\u%04x", byte);
                out += buffer;
            } else {
                out.push_back(static_cast<char>(byte));
            }
            break;
        }
    }
    return out;
}

void skip_space(std::string_view json, size_t& index) {
    while (index < json.size() && (json[index] == ' ' || json[index] == '\n' || json[index] == '\r' || json[index] == '\t')) {
        ++index;
    }
}

bool parse_string(std::string_view json, size_t& index, std::string& value) {
    if (index >= json.size() || json[index] != '"') {
        return false;
    }
    ++index;
    value.clear();
    while (index < json.size()) {
        const char byte = json[index++];
        if (byte == '"') {
            return true;
        }
        if (byte != '\\') {
            value.push_back(byte);
            continue;
        }
        if (index >= json.size()) {
            return false;
        }
        const char escaped = json[index++];
        switch (escaped) {
        case '"':
        case '\\':
        case '/':
            value.push_back(escaped);
            break;
        case 'n':
            value.push_back('\n');
            break;
        case 'r':
            value.push_back('\r');
            break;
        case 't':
            value.push_back('\t');
            break;
        case 'u': {
            if (index + 4 > json.size()) {
                return false;
            }
            unsigned code = 0;
            for (int nibble = 0; nibble < 4; ++nibble) {
                const char hex = json[index++];
                code <<= 4;
                if (hex >= '0' && hex <= '9') {
                    code += static_cast<unsigned>(hex - '0');
                } else if (hex >= 'a' && hex <= 'f') {
                    code += static_cast<unsigned>(hex - 'a' + 10);
                } else if (hex >= 'A' && hex <= 'F') {
                    code += static_cast<unsigned>(hex - 'A' + 10);
                } else {
                    return false;
                }
            }
            append_utf8(value, code);
            break;
        }
        default:
            return false;
        }
    }
    return false;
}

bool parse_object(std::string_view json, size_t& index, GroupWatch& watch) {
    if (index >= json.size() || json[index] != '{') {
        return false;
    }
    ++index;
    watch = {};
    bool any = false;
    skip_space(json, index);
    if (index < json.size() && json[index] == '}') {
        ++index;
        return false;
    }
    while (index < json.size()) {
        std::string key;
        std::string value;
        skip_space(json, index);
        if (!parse_string(json, index, key)) {
            return false;
        }
        skip_space(json, index);
        if (index >= json.size() || json[index] != ':') {
            return false;
        }
        ++index;
        skip_space(json, index);
        if (!parse_string(json, index, value)) {
            return false;
        }
        if (key == "id") {
            watch.id = value;
        } else if (key == "color") {
            watch.color = value;
        } else if (key == "outline") {
            watch.outline = value;
        } else if (key == "name") {
            watch.name = value;
        }
        any = true;
        skip_space(json, index);
        if (index < json.size() && json[index] == ',') {
            ++index;
            continue;
        }
        if (index < json.size() && json[index] == '}') {
            ++index;
            return any && !watch.id.empty();
        }
        return false;
    }
    return false;
}

}  // namespace

const Palette& palette_from_id(std::string_view id) {
    for (const Palette* palette : shipped_palettes()) {
        if (id == palette->id) {
            return *palette;
        }
    }
    return kCurrent;
}

std::string normalize_palette_id(std::string_view id) { return palette_from_id(id).id; }

ColorMode color_mode_from_id(std::string_view id) {
    return id == "distinct" ? ColorMode::Distinct : ColorMode::Category;
}

std::string normalize_color_mode(std::string_view id) {
    return color_mode_from_id(id) == ColorMode::Distinct ? "distinct" : "category";
}

const std::vector<const Palette*>& shipped_palettes() {
    static const std::vector<const Palette*> palettes{&kCurrent, &kPastel, &kVivid, &kCvd, &kMono, &kDark};
    return palettes;
}

const char* palette_summary(std::string_view id) {
    if (id == "current") return "The original 0.1.2 category colors.";
    if (id == "pastel") return "Low saturation.";
    if (id == "vivid") return "High saturation.";
    if (id == "cvd") return "Color-vision friendly, based on Okabe\xE2\x80\x93" "Ito.";
    if (id == "mono") return "One blue-gray family, separated by lightness.";
    if (id == "dark") return "Brighter tile colors chosen for contrast on a dark canvas.";
    return "";
}

double relative_luminance(Rgb color) {
    return 0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b);
}

double contrast_ratio(Rgb fill, Rgb ink) {
    const double left = relative_luminance(fill);
    const double right = relative_luminance(ink);
    const double lighter = std::max(left, right);
    const double darker = std::min(left, right);
    return (lighter + 0.05) / (darker + 0.05);
}

double best_contrast(Rgb fill) { return std::max(contrast_ratio(fill, kWhite), contrast_ratio(fill, kDarkInk)); }

Rgb ink_for(Rgb fill) { return contrast_ratio(fill, kDarkInk) >= contrast_ratio(fill, kWhite) ? kDarkInk : kWhite; }

bool meets_contrast(Rgb fill, double minimum) { return best_contrast(fill) + 1e-9 >= minimum; }

Rgb dropped_gray() { return rgb(0.48f, 0.48f, 0.48f); }

std::uint32_t distinct_hash(std::string_view utf8) {
    std::uint32_t hash = 2166136261u;
    for (unsigned char byte : utf8) {
        hash ^= byte;
        hash *= 16777619u;
    }
    return hash;
}

int distinct_index(std::string_view utf8, int count) {
    if (count <= 0) {
        return 0;
    }
    return static_cast<int>(distinct_hash(utf8) % static_cast<std::uint32_t>(count));
}

const WatchPreset* watch_presets(int& count) {
    count = static_cast<int>(sizeof(kPresets) / sizeof(kPresets[0]));
    return kPresets;
}

const WatchPreset* watch_preset(std::string_view id) {
    if (id.empty() || id == "none") {
        return nullptr;
    }
    for (const WatchPreset& preset : kPresets) {
        if (id == preset.id) {
            return &preset;
        }
    }
    return nullptr;
}

const Rgb* watch_disc_color(std::string_view id) {
    const WatchPreset* preset = watch_preset(id);
    return preset == nullptr ? nullptr : &preset->color;
}

int watch_disc_pixels(unsigned dpi) {
    if (dpi == 0) {
        dpi = 96;
    }
    int size = static_cast<int>(std::lround(static_cast<double>(kWatchDiscPoints) * static_cast<double>(dpi) / 72.0));
    if (size < 8) {
        size = 8;
    }
    if (size > 64) {
        size = 64;
    }
    return size;
}

float disc_coverage(float distance, float radius) {
    const float delta = radius - distance;
    if (delta >= 0.5f) {
        return 1.f;
    }
    if (delta <= -0.5f) {
        return 0.f;
    }
    return delta + 0.5f;
}

WatchDiscImage render_watch_disc(std::string_view id, int size) {
    WatchDiscImage image;
    if (size < 4) {
        size = 4;
    }
    if (size > 64) {
        size = 64;
    }
    image.size = size;
    image.bgra.assign(static_cast<std::size_t>(size) * static_cast<std::size_t>(size) * 4, 0);
    const Rgb* fill = watch_disc_color(id);
    image.filled = fill != nullptr;
    const Rgb color = fill != nullptr ? *fill : kWatchDiscOutline;
    const float cx = (static_cast<float>(size) - 1.f) / 2.f;
    const float cy = cx;
    const float outer = static_cast<float>(size) / 2.f - 0.75f;
    const float stroke = std::max(1.25f, static_cast<float>(size) / 12.f);
    const float inner = outer - stroke;
    for (int y = 0; y < size; ++y) {
        for (int x = 0; x < size; ++x) {
            const float dx = static_cast<float>(x) - cx;
            const float dy = static_cast<float>(y) - cy;
            const float distance = std::sqrt(dx * dx + dy * dy);
            float coverage = disc_coverage(distance, outer);
            if (!image.filled) {
                coverage = std::clamp(coverage - disc_coverage(distance, inner), 0.f, 1.f);
            }
            const std::size_t offset = (static_cast<std::size_t>(y) * static_cast<std::size_t>(size) + static_cast<std::size_t>(x)) * 4;
            image.bgra[offset] = static_cast<unsigned char>(std::lround(color.b * 255.f * coverage));
            image.bgra[offset + 1] = static_cast<unsigned char>(std::lround(color.g * 255.f * coverage));
            image.bgra[offset + 2] = static_cast<unsigned char>(std::lround(color.r * 255.f * coverage));
            image.bgra[offset + 3] = static_cast<unsigned char>(std::lround(255.f * coverage));
        }
    }
    return image;
}

Rgb category_color(const Palette& palette, StyleCategory category) {
    switch (category) {
    case StyleCategory::Browser:
        return palette.browser;
    case StyleCategory::Developer:
        return palette.developer;
    case StyleCategory::Vm:
        return palette.vm;
    case StyleCategory::System:
        return palette.system;
    case StyleCategory::Other:
        return palette.other;
    case StyleCategory::App:
        break;
    }
    return palette.app;
}

Rgb resolve_fill(
    const Palette& palette,
    ColorMode mode,
    StyleCategory category,
    bool is_other,
    std::string_view id,
    std::string_view watch_color) {
    if (const WatchPreset* preset = watch_preset(watch_color)) {
        return preset->color;
    }
    if (is_other || id == "other") {
        return palette.other;
    }
    if (mode == ColorMode::Distinct && palette.distinct_count > 0) {
        return palette.distinct[distinct_index(id, palette.distinct_count)];
    }
    return category_color(palette, category);
}

WatchOutline watch_outline(std::string_view id) {
    if (id == "stroke") {
        return WatchOutline::Stroke;
    }
    if (id == "thick") {
        return WatchOutline::Thick;
    }
    return WatchOutline::None;
}

float outline_width(WatchOutline outline) {
    switch (outline) {
    case WatchOutline::Stroke:
        return 2.f;
    case WatchOutline::Thick:
        return 4.f;
    case WatchOutline::None:
        break;
    }
    return 0.f;
}

GroupWatch normalized_watch(GroupWatch watch) {
    if (watch.color.empty()) {
        watch.color = "none";
    }
    switch (watch_outline(watch.outline)) {
    case WatchOutline::Stroke:
        watch.outline = "stroke";
        break;
    case WatchOutline::Thick:
        watch.outline = "thick";
        break;
    case WatchOutline::None:
        watch.outline = "none";
        break;
    }
    if (watch.name.empty()) {
        watch.name = watch.id;
    }
    return watch;
}

WatchWrite watch_upsert(std::vector<GroupWatch>& list, const GroupWatch& incoming) {
    GroupWatch next = normalized_watch(incoming);
    if (next.id.empty() || next.id == "other") {
        return WatchWrite::Rejected;
    }
    const auto found = std::find_if(list.begin(), list.end(), [&](const GroupWatch& watch) { return watch.id == next.id; });
    if (found != list.end()) {
        *found = std::move(next);
        return WatchWrite::Updated;
    }
    if (static_cast<int>(list.size()) >= kWatchLimit) {
        return WatchWrite::Full;
    }
    list.push_back(std::move(next));
    return WatchWrite::Added;
}

bool watch_remove(std::vector<GroupWatch>& list, std::string_view id) {
    const auto found = std::find_if(list.begin(), list.end(), [&](const GroupWatch& watch) { return watch.id == id; });
    if (found == list.end()) {
        return false;
    }
    list.erase(found);
    return true;
}

const GroupWatch* watch_find(const std::vector<GroupWatch>& list, std::string_view id) {
    const auto found = std::find_if(list.begin(), list.end(), [&](const GroupWatch& watch) { return watch.id == id; });
    return found == list.end() ? nullptr : &*found;
}

std::string encode_watches(const std::vector<GroupWatch>& list) {
    std::string json = "[";
    for (size_t index = 0; index < list.size(); ++index) {
        if (index > 0) {
            json += ',';
        }
        const GroupWatch& watch = list[index];
        json += "{\"id\":\"";
        json += json_escape(watch.id);
        json += "\",\"color\":\"";
        json += json_escape(watch.color);
        json += "\",\"outline\":\"";
        json += json_escape(watch.outline);
        json += "\",\"name\":\"";
        json += json_escape(watch.name);
        json += "\"}";
    }
    json += ']';
    return json;
}

std::vector<GroupWatch> decode_watches(std::string_view json) {
    std::vector<GroupWatch> list;
    size_t index = 0;
    skip_space(json, index);
    if (index >= json.size() || json[index] != '[') {
        return {};
    }
    ++index;
    skip_space(json, index);
    if (index < json.size() && json[index] == ']') {
        return {};
    }
    while (index < json.size()) {
        GroupWatch watch;
        if (!parse_object(json, index, watch)) {
            return {};
        }
        list.push_back(normalized_watch(std::move(watch)));
        skip_space(json, index);
        if (index < json.size() && json[index] == ',') {
            ++index;
            skip_space(json, index);
            continue;
        }
        if (index < json.size() && json[index] == ']') {
            return list;
        }
        return {};
    }
    return {};
}

PageSelection select_page(int count, int offset, int page_size, const std::vector<unsigned char>& watched) {
    PageSelection selection;
    if (count <= 0 || offset < 0 || offset >= count) {
        return selection;
    }
    const int size = std::max(1, page_size);
    const int end = std::min(offset + size, count);
    selection.shown.reserve(static_cast<size_t>(end - offset));
    for (int index = offset; index < end; ++index) {
        selection.shown.push_back(index);
    }
    for (int index = end; index < count; ++index) {
        const bool marked = index < static_cast<int>(watched.size()) && watched[static_cast<size_t>(index)] != 0;
        if (marked) {
            selection.shown.push_back(index);
        } else {
            selection.other.push_back(index);
        }
    }
    return selection;
}

}  // namespace memtree
