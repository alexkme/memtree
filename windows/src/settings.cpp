#include "settings.h"

#include "format.h"
#include "glyphs.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>

namespace memtree {
namespace {

HKEY open_settings_key(REGSAM access) {
    HKEY key = nullptr;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, kSettingsKey, 0, nullptr, 0, access, nullptr, &key, nullptr) != ERROR_SUCCESS) {
        return nullptr;
    }
    return key;
}

bool read_dword(HKEY key, const wchar_t* name, DWORD& value) {
    DWORD size = sizeof(value);
    DWORD type = 0;
    return RegQueryValueExW(key, name, nullptr, &type, reinterpret_cast<BYTE*>(&value), &size) == ERROR_SUCCESS && type == REG_DWORD
        && size == sizeof(value);
}

bool read_qword(HKEY key, const wchar_t* name, unsigned long long& value) {
    DWORD size = sizeof(value);
    DWORD type = 0;
    return RegQueryValueExW(key, name, nullptr, &type, reinterpret_cast<BYTE*>(&value), &size) == ERROR_SUCCESS && type == REG_QWORD;
}

bool read_string(HKEY key, const wchar_t* name, std::wstring& value) {
    DWORD size = 0;
    DWORD type = 0;
    if (RegQueryValueExW(key, name, nullptr, &type, nullptr, &size) != ERROR_SUCCESS || type != REG_SZ || size < sizeof(wchar_t)) {
        return false;
    }
    std::wstring buffer(size / sizeof(wchar_t), L'\0');
    if (RegQueryValueExW(key, name, nullptr, &type, reinterpret_cast<BYTE*>(buffer.data()), &size) != ERROR_SUCCESS) {
        return false;
    }
    if (!buffer.empty() && buffer.back() == L'\0') {
        buffer.pop_back();
    }
    value = std::move(buffer);
    return true;
}

void write_dword(HKEY key, const wchar_t* name, DWORD value) {
    RegSetValueExW(key, name, 0, REG_DWORD, reinterpret_cast<const BYTE*>(&value), sizeof(value));
}

void write_qword(HKEY key, const wchar_t* name, unsigned long long value) {
    RegSetValueExW(key, name, 0, REG_QWORD, reinterpret_cast<const BYTE*>(&value), sizeof(value));
}

void write_string(HKEY key, const wchar_t* name, const std::wstring& value) {
    const DWORD bytes = static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
    RegSetValueExW(key, name, 0, REG_SZ, reinterpret_cast<const BYTE*>(value.c_str()), bytes);
}

bool read_double(HKEY key, const wchar_t* name, double& value) {
    std::wstring text;
    if (!read_string(key, name, text)) {
        return false;
    }
    wchar_t* end = nullptr;
    const double parsed = wcstod(text.c_str(), &end);
    if (end == text.c_str()) {
        return false;
    }
    value = parsed;
    return true;
}

void write_double(HKEY key, const wchar_t* name, double value) {
    wchar_t buffer[64];
    swprintf_s(buffer, L"%.6f", value);
    write_string(key, name, buffer);
}

const wchar_t* key_name(unsigned short key) {
    switch (key) {
    case VK_SPACE:
        return L"Space";
    case VK_RETURN:
        return L"Return";
    case VK_TAB:
        return L"Tab";
    case VK_BACK:
        return L"Delete";
    case VK_F1:
        return L"F1";
    case VK_F2:
        return L"F2";
    case VK_F3:
        return L"F3";
    case VK_F4:
        return L"F4";
    case VK_F5:
        return L"F5";
    case VK_F6:
        return L"F6";
    case VK_F7:
        return L"F7";
    case VK_F8:
        return L"F8";
    case VK_F9:
        return L"F9";
    case VK_F10:
        return L"F10";
    case VK_F11:
        return L"F11";
    case VK_F12:
        return L"F12";
    default:
        return nullptr;
    }
}

}  // namespace

double clamp_exponent(double value) {
    if (!std::isfinite(value)) {
        return kAreaExponent;
    }
    return std::min(kAreaExponentMax, std::max(kAreaExponentMin, value));
}

double clamp_coefficient(double value) {
    if (!std::isfinite(value)) {
        return kPageCoefficient;
    }
    return std::min(kPageCoefficientMax, std::max(kPageCoefficientMin, value));
}

double area_weight(double value, double exponent) {
    if (!(value > 0) || !std::isfinite(value)) {
        return 0;
    }
    return std::pow(value, clamp_exponent(exponent));
}

int normalized_page_size(int value) {
    for (int choice : kPageSizeChoices) {
        if (choice == value) {
            return value;
        }
    }
    return kPageSizeChoices[0];
}

int normalized_refresh_seconds(int value) {
    for (int choice : kRefreshChoices) {
        if (choice == value) {
            return value;
        }
    }
    return 8;
}

int dynamic_tile_count(double area, double coefficient) {
    if (!(area > 0) || !std::isfinite(area)) {
        return kPageSizeChoices[0];
    }
    const double raw = std::sqrt(area) * clamp_coefficient(coefficient);
    const int rounded = static_cast<int>(std::lround(raw));
    return std::min(kDynamicPageMax, std::max(kDynamicPageMin, rounded));
}

std::wstring resolve_menu_icon(const std::wstring& id) {
    for (const MenuIconChoice& choice : kMenuIconChoices) {
        if (id == choice.id) {
            return choice.id;
        }
    }
    return kMenuIconChoices[0].id;
}

AppSettings normalize_settings(AppSettings settings) {
    settings.refresh_seconds = normalized_refresh_seconds(settings.refresh_seconds);
    settings.area_exponent = clamp_exponent(settings.area_exponent);
    settings.menu_icon = resolve_menu_icon(settings.menu_icon);
    settings.page_size = normalized_page_size(settings.page_size);
    settings.page_coefficient = clamp_coefficient(settings.page_coefficient);
    settings.treemap_palette = from_utf8(normalize_palette_id(to_utf8(settings.treemap_palette)));
    settings.treemap_color_mode = from_utf8(normalize_color_mode(to_utf8(settings.treemap_color_mode)));
    return settings;
}

AppSettings load_settings() {
    AppSettings settings;
    HKEY key = open_settings_key(KEY_QUERY_VALUE);
    if (key == nullptr) {
        return settings;
    }
    DWORD value = 0;
    if (read_dword(key, L"showCPU", value)) {
        settings.show_cpu = value != 0;
    } else if (read_dword(key, L"DisplayMode", value)) {
        settings.show_cpu = value == 1;
    }
    if (read_dword(key, L"refreshSeconds", value)) {
        settings.refresh_seconds = static_cast<int>(value);
    }
    double number = 0;
    if (read_double(key, L"areaExponent", number)) {
        settings.area_exponent = number;
    }
    if (read_dword(key, L"showMenuIcon", value)) {
        settings.show_menu_icon = value != 0;
    }
    std::wstring text;
    if (read_string(key, L"menuIcon", text)) {
        settings.menu_icon = text;
    }
    if (read_dword(key, L"pageSize", value)) {
        settings.page_size = static_cast<int>(value);
    }
    if (read_dword(key, L"dynamicPageCount", value)) {
        settings.dynamic_page_count = value != 0;
    }
    if (read_double(key, L"pageCoefficient", number)) {
        settings.page_coefficient = number;
    }
    if (read_dword(key, L"checkForUpdates", value) || read_dword(key, L"CheckForUpdates", value)) {
        settings.check_for_updates = value != 0;
    }
    if (read_dword(key, L"notifyWhenAvailable", value)) {
        settings.notify_when_available = value != 0;
    }
    if (read_dword(key, L"animateTreemap", value)) {
        settings.animate_treemap = value != 0;
    }
    if (read_string(key, L"treemapPalette", text)) {
        settings.treemap_palette = text;
    }
    if (read_string(key, L"treemapColorMode", text)) {
        settings.treemap_color_mode = text;
    }
    RegCloseKey(key);
    return normalize_settings(settings);
}

void save_settings(const AppSettings& incoming) {
    const AppSettings settings = normalize_settings(incoming);
    HKEY key = open_settings_key(KEY_SET_VALUE);
    if (key == nullptr) {
        return;
    }
    write_dword(key, L"showCPU", settings.show_cpu ? 1u : 0u);
    write_dword(key, L"refreshSeconds", static_cast<DWORD>(settings.refresh_seconds));
    write_double(key, L"areaExponent", settings.area_exponent);
    write_dword(key, L"showMenuIcon", settings.show_menu_icon ? 1u : 0u);
    write_string(key, L"menuIcon", settings.menu_icon);
    write_dword(key, L"pageSize", static_cast<DWORD>(settings.page_size));
    write_dword(key, L"dynamicPageCount", settings.dynamic_page_count ? 1u : 0u);
    write_double(key, L"pageCoefficient", settings.page_coefficient);
    write_dword(key, L"checkForUpdates", settings.check_for_updates ? 1u : 0u);
    write_dword(key, L"notifyWhenAvailable", settings.notify_when_available ? 1u : 0u);
    write_dword(key, L"animateTreemap", settings.animate_treemap ? 1u : 0u);
    write_string(key, L"treemapPalette", settings.treemap_palette);
    write_string(key, L"treemapColorMode", settings.treemap_color_mode);
    RegCloseKey(key);
}

std::vector<GroupWatch> load_watches() {
    HKEY key = open_settings_key(KEY_QUERY_VALUE);
    if (key == nullptr) {
        return {};
    }
    std::wstring text;
    const bool ok = read_string(key, L"groupWatches", text);
    RegCloseKey(key);
    if (!ok || text.empty()) {
        return {};
    }
    return decode_watches(to_utf8(text));
}

void save_watches(const std::vector<GroupWatch>& watches) {
    HKEY key = open_settings_key(KEY_SET_VALUE);
    if (key == nullptr) {
        return;
    }
    write_string(key, L"groupWatches", from_utf8(encode_watches(watches)));
    RegCloseKey(key);
}

std::optional<HotKeyCombo> load_hotkey() {
    HKEY key = open_settings_key(KEY_QUERY_VALUE);
    if (key == nullptr) {
        return std::nullopt;
    }
    DWORD code = 0;
    DWORD modifiers = 0;
    const bool ok = read_dword(key, L"treemapHotKeyCode", code) && read_dword(key, L"treemapHotKeyModifiers", modifiers);
    RegCloseKey(key);
    if (!ok || modifiers == 0 || code > 0xffffu) {
        return std::nullopt;
    }
    HotKeyCombo combo;
    combo.key = static_cast<unsigned short>(code);
    combo.modifiers = modifiers;
    if (!combo.active()) {
        return std::nullopt;
    }
    return combo;
}

void save_hotkey(const std::optional<HotKeyCombo>& combo) {
    HKEY key = open_settings_key(KEY_SET_VALUE);
    if (key == nullptr) {
        return;
    }
    if (!combo || !combo->active()) {
        RegDeleteValueW(key, L"treemapHotKeyCode");
        RegDeleteValueW(key, L"treemapHotKeyModifiers");
        RegCloseKey(key);
        return;
    }
    write_dword(key, L"treemapHotKeyCode", combo->key);
    write_dword(key, L"treemapHotKeyModifiers", combo->modifiers);
    RegCloseKey(key);
}

std::wstring hotkey_display(const HotKeyCombo& combo) {
    std::wstring text;
    if ((combo.modifiers & kHotKeyControl) != 0) {
        text += L"\u2303";
    }
    if ((combo.modifiers & kHotKeyOption) != 0) {
        text += L"\u2325";
    }
    if ((combo.modifiers & kHotKeyShift) != 0) {
        text += L"\u21E7";
    }
    if ((combo.modifiers & kHotKeyCommand) != 0) {
        text += L"\u2318";
    }
    if (const wchar_t* name = key_name(combo.key)) {
        text += name;
        return text;
    }
    if ((combo.key >= 'A' && combo.key <= 'Z') || (combo.key >= '0' && combo.key <= '9')) {
        text.push_back(static_cast<wchar_t>(combo.key));
        return text;
    }
    text += L"Key ";
    text += std::to_wstring(combo.key);
    return text;
}

unsigned hotkey_register_modifiers(const HotKeyCombo& combo) {
    unsigned flags = MOD_NOREPEAT;
    if ((combo.modifiers & kHotKeyCommand) != 0) {
        flags |= MOD_WIN;
    }
    if ((combo.modifiers & kHotKeyOption) != 0) {
        flags |= MOD_ALT;
    }
    if ((combo.modifiers & kHotKeyControl) != 0) {
        flags |= MOD_CONTROL;
    }
    if ((combo.modifiers & kHotKeyShift) != 0) {
        flags |= MOD_SHIFT;
    }
    return flags;
}

UpdateRecord load_update_record() {
    UpdateRecord record;
    HKEY key = open_settings_key(KEY_QUERY_VALUE);
    if (key == nullptr) {
        return record;
    }
    read_qword(key, L"updateLastCheck", record.last_check);
    read_qword(key, L"updateLastAttempt", record.last_attempt);
    read_string(key, L"updateLatestVersion", record.latest);
    read_string(key, L"updateLatestURL", record.url);
    read_string(key, L"updateLastNotifiedVersion", record.last_notified);
    RegCloseKey(key);
    return record;
}

void save_update_record(const UpdateRecord& record) {
    HKEY key = open_settings_key(KEY_SET_VALUE);
    if (key == nullptr) {
        return;
    }
    write_qword(key, L"updateLastAttempt", record.last_attempt);
    if (record.latest.empty()) {
        RegDeleteValueW(key, L"updateLatestVersion");
        RegDeleteValueW(key, L"updateLatestURL");
    } else {
        write_string(key, L"updateLatestVersion", record.latest);
        write_string(key, L"updateLatestURL", record.url);
    }
    if (record.last_check != 0) {
        write_qword(key, L"updateLastCheck", record.last_check);
    }
    if (record.last_notified.empty()) {
        RegDeleteValueW(key, L"updateLastNotifiedVersion");
    } else {
        write_string(key, L"updateLastNotifiedVersion", record.last_notified);
    }
    RegCloseKey(key);
}

unsigned long long unix_now() {
    FILETIME file_time{};
    GetSystemTimeAsFileTime(&file_time);
    ULARGE_INTEGER ticks{};
    ticks.LowPart = file_time.dwLowDateTime;
    ticks.HighPart = file_time.dwHighDateTime;
    return ticks.QuadPart / 10000000ULL - 11644473600ULL;
}

}  // namespace memtree
