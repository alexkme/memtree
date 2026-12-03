#pragma once

#include "treemap_style.h"

#include <windows.h>

#include <optional>
#include <string>
#include <vector>

namespace memtree {

// Mirrors AppSettings in macos/Sources/MemtreeCore/SettingsStore.swift.
struct AppSettings {
    bool show_cpu = false;
    int refresh_seconds = 8;
    double area_exponent = 0.85;
    bool show_menu_icon = true;
    std::wstring menu_icon = L"memorychip";
    int page_size = 20;
    bool dynamic_page_count = false;
    double page_coefficient = 0.04;
    bool check_for_updates = true;
    bool notify_when_available = true;
    bool animate_treemap = true;
    std::wstring treemap_palette = L"current";
    std::wstring treemap_color_mode = L"category";
};

// Same bit layout as HotKeyModifiers: command, option, control, shift.
// On Windows, command is the Windows key and option is Alt.
constexpr unsigned kHotKeyCommand = 1u << 0;
constexpr unsigned kHotKeyOption = 1u << 1;
constexpr unsigned kHotKeyControl = 1u << 2;
constexpr unsigned kHotKeyShift = 1u << 3;

struct HotKeyCombo {
    unsigned short key = 0;
    unsigned modifiers = 0;

    bool active() const { return key != 0 && modifiers != 0; }
};

constexpr double kAreaExponent = 0.85;
constexpr double kAreaExponentMin = 0.50;
constexpr double kAreaExponentMax = 1.0;
constexpr double kPageCoefficient = 0.04;
constexpr double kPageCoefficientMin = 0.02;
constexpr double kPageCoefficientMax = 0.12;
constexpr int kDynamicPageMin = 8;
constexpr int kDynamicPageMax = 200;
constexpr int kPageSizeChoices[] = {20, 40, 60, 80, 100};
constexpr int kRefreshChoices[] = {5, 8, 10};

constexpr wchar_t kSettingsKey[] = L"Software\\memtree";
constexpr wchar_t kCoffeeUrl[] = L"https://buymeacoffee.com/alexkme";
constexpr wchar_t kReleasesPage[] = L"https://github.com/alexkme/memtree/releases";
constexpr wchar_t kTrustedReleasePrefix[] = L"https://github.com/alexkme/memtree/";

double clamp_exponent(double value);
double clamp_coefficient(double value);
double area_weight(double value, double exponent);
int normalized_page_size(int value);
int normalized_refresh_seconds(int value);
int dynamic_tile_count(double area, double coefficient);
std::wstring resolve_menu_icon(const std::wstring& id);

AppSettings normalize_settings(AppSettings settings);
AppSettings load_settings();
void save_settings(const AppSettings& settings);
std::vector<GroupWatch> load_watches();
void save_watches(const std::vector<GroupWatch>& watches);

std::optional<HotKeyCombo> load_hotkey();
void save_hotkey(const std::optional<HotKeyCombo>& combo);
std::wstring hotkey_display(const HotKeyCombo& combo);
unsigned hotkey_register_modifiers(const HotKeyCombo& combo);

struct UpdateRecord {
    unsigned long long last_check = 0;
    unsigned long long last_attempt = 0;
    std::wstring latest;
    std::wstring url;
    std::wstring last_notified;
};

UpdateRecord load_update_record();
void save_update_record(const UpdateRecord& record);
unsigned long long unix_now();

}  // namespace memtree
