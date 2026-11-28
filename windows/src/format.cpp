#include "format.h"

#include <windows.h>

#include <cmath>
#include <cstdio>

namespace memtree {
namespace {

std::wstring trim_number(double value, const wchar_t* unit) {
    const double rounded = std::round(value * 10.0) / 10.0;
    wchar_t buffer[64];
    if (std::abs(rounded - std::round(rounded)) < 0.001) {
        swprintf_s(buffer, L"%d%s", static_cast<int>(std::lround(rounded)), unit);
    } else {
        swprintf_s(buffer, L"%.1f%s", rounded, unit);
    }
    return buffer;
}

std::wstring cpu_label(const HostMetrics& metrics) {
    if (!metrics.cpu_known) {
        return L"--";
    }
    return format_percent_int(metrics.cpu_percent);
}

}  // namespace

std::wstring to_lower_copy(std::wstring_view text) {
    if (text.empty()) {
        return {};
    }
    const int count = static_cast<int>(text.size());
    const int needed = LCMapStringW(LOCALE_INVARIANT, LCMAP_LOWERCASE, text.data(), count, nullptr, 0);
    if (needed <= 0) {
        return std::wstring(text);
    }
    std::wstring out(static_cast<size_t>(needed), L'\0');
    LCMapStringW(LOCALE_INVARIANT, LCMAP_LOWERCASE, text.data(), count, out.data(), needed);
    return out;
}

bool iequals(std::wstring_view a, std::wstring_view b) {
    return icmp_i(a, b) == 0;
}

bool iends_with(std::wstring_view text, std::wstring_view suffix) {
    if (suffix.size() > text.size()) {
        return false;
    }
    return iequals(text.substr(text.size() - suffix.size()), suffix);
}

bool contains_i(std::wstring_view hay, std::wstring_view needle) {
    if (needle.empty()) {
        return true;
    }
    const std::wstring folded_hay = to_lower_copy(hay);
    const std::wstring folded_needle = to_lower_copy(needle);
    return folded_hay.find(folded_needle) != std::wstring::npos;
}

int icmp_i(std::wstring_view a, std::wstring_view b) {
    const int result = CompareStringW(
        LOCALE_INVARIANT,
        NORM_IGNORECASE,
        a.data(),
        static_cast<int>(a.size()),
        b.data(),
        static_cast<int>(b.size()));
    if (result == CSTR_LESS_THAN) {
        return -1;
    }
    if (result == CSTR_GREATER_THAN) {
        return 1;
    }
    return 0;
}

std::string to_utf8(std::wstring_view text) {
    if (text.empty()) {
        return {};
    }
    const int needed = WideCharToMultiByte(
        CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
    if (needed <= 0) {
        return {};
    }
    std::string out(static_cast<size_t>(needed), '\0');
    WideCharToMultiByte(
        CP_UTF8, 0, text.data(), static_cast<int>(text.size()), out.data(), needed, nullptr, nullptr);
    return out;
}

int memory_percent(std::uint64_t used, std::uint64_t total) {
    if (total == 0) {
        return 0;
    }
    const std::uint64_t rounded = (used * 100 + total / 2) / total;
    if (rounded > 100) {
        return 100;
    }
    return static_cast<int>(rounded);
}

std::wstring format_bytes(std::uint64_t bytes) {
    constexpr double kKib = 1024.0;
    constexpr double kMib = 1048576.0;
    constexpr double kGib = 1073741824.0;
    if (bytes >= 1073741824ULL) {
        return trim_number(static_cast<double>(bytes) / kGib, L"GB");
    }
    if (bytes >= 1048576ULL) {
        return trim_number(static_cast<double>(bytes) / kMib, L"MB");
    }
    if (bytes >= 1024ULL) {
        return trim_number(static_cast<double>(bytes) / kKib, L"KB");
    }
    return std::to_wstring(bytes) + L"B";
}

std::wstring format_pair(std::uint64_t used, std::uint64_t total) {
    const std::uint64_t basis = total > used ? total : used;
    double scale = 1.0;
    const wchar_t* unit = L"B";
    if (basis >= 1073741824ULL) {
        scale = 1073741824.0;
        unit = L"GB";
    } else if (basis >= 1048576ULL) {
        scale = 1048576.0;
        unit = L"MB";
    } else if (basis >= 1024ULL) {
        scale = 1024.0;
        unit = L"KB";
    }
    wchar_t buffer[80];
    if (scale == 1.0) {
        swprintf_s(
            buffer,
            L"%llu / %llu %s",
            static_cast<unsigned long long>(used),
            static_cast<unsigned long long>(total),
            unit);
    } else {
        swprintf_s(
            buffer,
            L"%.1f / %.1f %s",
            static_cast<double>(used) / scale,
            static_cast<double>(total) / scale,
            unit);
    }
    return buffer;
}

std::wstring format_percent_int(double value) {
    wchar_t buffer[32];
    swprintf_s(buffer, L"%d%%", static_cast<int>(std::lround(value)));
    return buffer;
}

std::wstring format_percent_tenths(double value) {
    wchar_t buffer[32];
    swprintf_s(buffer, L"%.1f%%", value);
    return buffer;
}

std::wstring format_elapsed(std::uint64_t start_filetime) {
    if (start_filetime == 0) {
        return L"—";
    }
    FILETIME now_file{};
    GetSystemTimeAsFileTime(&now_file);
    ULARGE_INTEGER now{};
    now.LowPart = now_file.dwLowDateTime;
    now.HighPart = now_file.dwHighDateTime;
    if (now.QuadPart <= start_filetime) {
        return L"0s";
    }
    const unsigned long long seconds = static_cast<unsigned long long>((now.QuadPart - start_filetime) / 10000000ULL);
    const unsigned long long minutes = seconds / 60ULL;
    const unsigned long long hours = minutes / 60ULL;
    const unsigned long long days = hours / 24ULL;
    wchar_t buffer[64];
    if (days > 0) {
        swprintf_s(buffer, L"%llud %lluh", days, hours % 24ULL);
    } else if (hours > 0) {
        swprintf_s(buffer, L"%lluh %llum", hours, minutes % 60ULL);
    } else if (minutes > 0) {
        swprintf_s(buffer, L"%llum", minutes);
    } else {
        swprintf_s(buffer, L"%llus", seconds);
    }
    return buffer;
}

std::wstring format_filetime(std::uint64_t filetime) {
    if (filetime == 0) {
        return L"—";
    }
    ULARGE_INTEGER value{};
    value.QuadPart = filetime;
    FILETIME utc{};
    utc.dwLowDateTime = value.LowPart;
    utc.dwHighDateTime = value.HighPart;
    FILETIME local{};
    if (!FileTimeToLocalFileTime(&utc, &local)) {
        return L"—";
    }
    SYSTEMTIME system{};
    if (!FileTimeToSystemTime(&local, &system)) {
        return L"—";
    }
    wchar_t buffer[64];
    swprintf_s(
        buffer,
        L"%04u-%02u-%02u %02u:%02u:%02u",
        system.wYear,
        system.wMonth,
        system.wDay,
        system.wHour,
        system.wMinute,
        system.wSecond);
    return buffer;
}

std::wstring tooltip_text(const HostMetrics& metrics) {
    std::wstring text = L"Memory " + format_pair(metrics.used_bytes, metrics.total_bytes);
    text += L" (";
    text += std::to_wstring(metrics.mem_percent);
    text += L"%)  CPU ";
    text += cpu_label(metrics);
    text += L"  Commit ";
    text += format_pair(metrics.commit_used, metrics.commit_total);
    if (text.size() > 127) {
        text.resize(127);
    }
    return text;
}

std::wstring status_text(const HostMetrics& metrics) {
    std::wstring text = L"Memory  " + format_pair(metrics.used_bytes, metrics.total_bytes);
    text += L" (";
    text += std::to_wstring(metrics.mem_percent);
    text += L"%)\nCPU     ";
    text += cpu_label(metrics);
    text += L"\nCommit  ";
    text += format_pair(metrics.commit_used, metrics.commit_total);
    return text;
}

std::wstring status_json(const HostMetrics& metrics) {
    wchar_t cpu[32];
    if (metrics.cpu_known) {
        swprintf_s(cpu, L"%.1f", metrics.cpu_percent);
    } else {
        wcscpy_s(cpu, L"null");
    }
    wchar_t buffer[512];
    swprintf_s(
        buffer,
        L"{\"commitTotalBytes\":%llu,\"commitUsedBytes\":%llu,\"cpuPercent\":%s,"
        L"\"percent\":%d,\"totalBytes\":%llu,\"usedBytes\":%llu}",
        static_cast<unsigned long long>(metrics.commit_total),
        static_cast<unsigned long long>(metrics.commit_used),
        cpu,
        metrics.mem_percent,
        static_cast<unsigned long long>(metrics.total_bytes),
        static_cast<unsigned long long>(metrics.used_bytes));
    return buffer;
}

}  // namespace memtree
