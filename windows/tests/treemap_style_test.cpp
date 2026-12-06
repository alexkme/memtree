#include "treemap_style.h"

#include <algorithm>
#include <cmath>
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

bool near(memtree::Rgb color, float r, float g, float b) {
    return std::fabs(color.r - r) < 0.001f && std::fabs(color.g - g) < 0.001f && std::fabs(color.b - b) < 0.001f;
}

bool same(memtree::Rgb left, memtree::Rgb right) {
    return std::fabs(left.r - right.r) < 0.001f && std::fabs(left.g - right.g) < 0.001f && std::fabs(left.b - right.b) < 0.001f;
}

}  // namespace

int main() {
    const memtree::Palette& current = memtree::palette_from_id("current");
    expect(near(current.browser, 0.90f, 0.45f, 0.18f), "current browser");
    expect(near(current.developer, 0.42f, 0.36f, 0.78f), "current developer");
    expect(near(current.vm, 0.12f, 0.55f, 0.58f), "current vm");
    expect(near(current.app, 0.22f, 0.45f, 0.78f), "current app");
    expect(near(current.system, 0.42f, 0.45f, 0.48f), "current system");
    expect(near(current.other, 0.55f, 0.48f, 0.40f), "current other");
    expect(memtree::normalize_palette_id("nope") == "current", "unknown palette");
    expect(memtree::normalize_palette_id("Pastel") == "current", "palette id is case sensitive");
    expect(memtree::normalize_palette_id("vivid") == "vivid", "vivid palette");
    expect(memtree::normalize_color_mode("distinct") == "distinct", "distinct mode");
    expect(memtree::normalize_color_mode("nope") == "category", "unknown mode");
    expect(!memtree::meets_contrast(memtree::dropped_gray(), memtree::kMinimumContrast), "flat gray fails 4.5");

    for (const memtree::Palette* palette : memtree::shipped_palettes()) {
        expect(palette->distinct_count >= 8 && palette->distinct_count <= 12, std::string(palette->id) + " distinct count");
        const double minimum = std::string(palette->id) == "current" ? memtree::kMinimumCurrentContrast : memtree::kMinimumContrast;
        const memtree::Rgb colors[] = {palette->browser, palette->developer, palette->vm, palette->app, palette->system, palette->other};
        for (memtree::Rgb color : colors) {
            expect(memtree::meets_contrast(color, minimum), std::string(palette->id) + " category contrast");
        }
        for (int index = 0; index < palette->distinct_count; ++index) {
            expect(memtree::meets_contrast(palette->distinct[index], minimum), std::string(palette->id) + " distinct contrast");
        }
    }
    const memtree::Rgb pastel_ink = memtree::ink_for(memtree::palette_from_id("pastel").browser);
    expect(near(pastel_ink, 0.10f, 0.10f, 0.10f), "pastel uses dark ink");

    expect(memtree::distinct_hash("a") == 0xe40c292c, "fnv-1a of a");
    expect(memtree::distinct_hash("app:Safari.app") == 181971723u, "stable hash");
    expect(memtree::distinct_index("app:Safari.app", 10) == memtree::distinct_index("app:Safari.app", 10), "index stable");
    expect(memtree::distinct_index("app:Safari.app", 10) == 3, "safari index");
    const memtree::Rgb hashed = memtree::resolve_fill(current, memtree::ColorMode::Distinct, memtree::StyleCategory::App, false, "app:Safari.app", "");
    expect(same(hashed, current.distinct[3]), "distinct swatch");
    const memtree::Rgb again = memtree::resolve_fill(current, memtree::ColorMode::Distinct, memtree::StyleCategory::System, false, "system", "");
    expect(same(again, current.distinct[memtree::distinct_index("system", current.distinct_count)]), "system uses the hash");
    expect(!same(again, current.system), "system hash is not the category color");
    const memtree::Rgb other = memtree::resolve_fill(current, memtree::ColorMode::Distinct, memtree::StyleCategory::Other, true, "other", "");
    expect(same(other, current.other), "other tile keeps other");
    const memtree::Rgb category = memtree::resolve_fill(current, memtree::ColorMode::Category, memtree::StyleCategory::Browser, false, "browser", "none");
    expect(same(category, current.browser), "category fill");
    const memtree::Rgb preset = memtree::resolve_fill(current, memtree::ColorMode::Distinct, memtree::StyleCategory::App, false, "app:Safari.app", "red");
    expect(memtree::watch_preset("red") != nullptr && same(preset, memtree::watch_preset("red")->color), "preset beats distinct");
    const memtree::Rgb unknown = memtree::resolve_fill(current, memtree::ColorMode::Category, memtree::StyleCategory::App, false, "app", "nope");
    expect(same(unknown, current.app), "unknown preset does not override");

    std::vector<memtree::GroupWatch> list;
    for (int index = 0; index < memtree::kWatchLimit; ++index) {
        memtree::GroupWatch watch;
        watch.id = "app-" + std::to_string(index);
        watch.name = watch.id;
        watch.outline = "stroke";
        expect(memtree::watch_upsert(list, watch) == memtree::WatchWrite::Added, "add watch");
    }
    memtree::GroupWatch extra;
    extra.id = "overflow";
    extra.name = "Overflow";
    expect(memtree::watch_upsert(list, extra) == memtree::WatchWrite::Full, "ninth watch is refused");
    expect(list.size() == 8 && memtree::watch_find(list, "overflow") == nullptr, "full list unchanged");
    memtree::GroupWatch update = list[3];
    update.color = "blue";
    update.outline = "thick";
    expect(memtree::watch_upsert(list, update) == memtree::WatchWrite::Updated, "update while full");
    expect(memtree::watch_find(list, update.id)->color == "blue", "updated color");
    memtree::GroupWatch rejected;
    rejected.id = "other";
    expect(memtree::watch_upsert(list, rejected) == memtree::WatchWrite::Rejected, "other id rejected");
    rejected.id.clear();
    expect(memtree::watch_upsert(list, rejected) == memtree::WatchWrite::Rejected, "empty id rejected");
    expect(memtree::watch_remove(list, update.id), "remove");
    expect(memtree::watch_upsert(list, extra) == memtree::WatchWrite::Added, "add after remove");

    memtree::GroupWatch ghost;
    ghost.id = "ghost:missing";
    ghost.color = "nope";
    ghost.outline = "bogus";
    ghost.name = "Gone \"app\"";
    list = {ghost};
    const std::string json = memtree::encode_watches(list);
    const std::vector<memtree::GroupWatch> loaded = memtree::decode_watches(json);
    expect(loaded.size() == 1 && loaded[0].id == "ghost:missing", "unknown id stays");
    expect(loaded[0].color == "nope" && loaded[0].outline == "none", "unknown outline normalizes");
    expect(loaded[0].name == "Gone \"app\"", "name round trip");
    expect(memtree::decode_watches("not-json").empty(), "bad json is empty");

    std::vector<unsigned char> watched(25, 0);
    watched[24] = 1;
    const memtree::PageSelection promoted = memtree::select_page(25, 0, 20, watched);
    expect(promoted.shown.size() == 21 && promoted.shown.back() == 24, "watched rank is promoted");
    expect(promoted.other.size() == 4 && promoted.other.front() == 20 && promoted.other.back() == 23, "other skips the watch");
    std::vector<unsigned char> early(25, 0);
    early[0] = 1;
    const memtree::PageSelection once = memtree::select_page(25, 0, 20, early);
    expect(once.shown.size() == 20 && once.shown.front() == 0, "watched tile already on the page stays once");
    std::vector<unsigned char> later(60, 0);
    later[5] = 1;
    later[50] = 1;
    const memtree::PageSelection second = memtree::select_page(60, 20, 20, later);
    expect(std::find(second.shown.begin(), second.shown.end(), 5) == second.shown.end(), "earlier page keeps its watch");
    expect(std::find(second.shown.begin(), second.shown.end(), 50) != second.shown.end(), "past the cutoff is promoted");
    std::vector<unsigned char> all_rest{0, 0, 1, 1};
    const memtree::PageSelection clear = memtree::select_page(4, 0, 2, all_rest);
    expect(clear.shown.size() == 4 && clear.other.empty(), "no other when the rest is watched");

    for (const memtree::Palette* palette : memtree::shipped_palettes()) {
        expect(std::string(memtree::palette_summary(palette->id)).size() > 0, std::string("palette summary ") + palette->id);
    }
    expect(std::string(memtree::palette_summary("cvd")) == "Color-vision friendly, based on Okabe\xE2\x80\x93" "Ito.", "cvd summary");
    expect(std::string(memtree::palette_summary("nope")).empty(), "unknown palette has no summary");

    expect(memtree::watch_disc_color("none") == nullptr, "none disc has no fill");
    expect(memtree::watch_disc_color("") == nullptr, "empty disc has no fill");
    expect(memtree::watch_disc_color("nope") == nullptr, "unknown disc has no fill");
    expect(memtree::watch_disc_pixels(0) == 16, "disc pixels at default dpi");
    expect(memtree::watch_disc_pixels(96) == 16, "disc pixels at 96 dpi");
    expect(memtree::watch_disc_pixels(192) == 32, "disc pixels at 192 dpi");
    const memtree::WatchDiscImage blank = memtree::render_watch_disc("none", 16);
    expect(!blank.filled && blank.size == 16, "none disc is an outline");
    const unsigned char* blank_center = blank.bgra.data() + (8 * 16 + 8) * 4;
    expect(blank_center[3] == 0, "none disc center is clear");
    bool blank_ring = false;
    for (std::size_t offset = 3; offset < blank.bgra.size(); offset += 4) {
        if (blank.bgra[offset] > 100) {
            blank_ring = true;
            break;
        }
    }
    expect(blank_ring, "none disc has an outline");
    int preset_count = 0;
    const memtree::WatchPreset* presets = memtree::watch_presets(preset_count);
    expect(preset_count == 8, "eight watch colors");
    for (int index = 0; index < preset_count; ++index) {
        const memtree::Rgb* disc = memtree::watch_disc_color(presets[index].id);
        const memtree::Rgb fill = memtree::resolve_fill(
            current, memtree::ColorMode::Distinct, memtree::StyleCategory::App, false, "app:watched", presets[index].id);
        expect(disc != nullptr && same(*disc, presets[index].color) && same(*disc, fill), std::string(presets[index].id) + " disc matches fill");
        const memtree::WatchDiscImage image = memtree::render_watch_disc(presets[index].id, 16);
        expect(image.filled, std::string(presets[index].id) + " disc is filled");
        const unsigned char* center = image.bgra.data() + (8 * 16 + 8) * 4;
        const int red = static_cast<int>(std::lround(presets[index].color.r * 255.f));
        const int green = static_cast<int>(std::lround(presets[index].color.g * 255.f));
        const int blue = static_cast<int>(std::lround(presets[index].color.b * 255.f));
        expect(center[3] == 255, std::string(presets[index].id) + " disc center is opaque");
        expect(std::abs(center[2] - red) <= 1 && std::abs(center[1] - green) <= 1 && std::abs(center[0] - blue) <= 1,
            std::string(presets[index].id) + " disc center color");
    }

    if (g_failed != 0) {
        std::cerr << g_failed << " failed\n";
        return 1;
    }
    std::cout << "treemap_style_test ok\n";
    return 0;
}
