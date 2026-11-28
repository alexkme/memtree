#pragma once

#include <windows.h>

#include <cstdint>

namespace memtree {

void apply_popup_chrome(HWND hwnd);
void apply_dark_frame(HWND hwnd);
void trim_working_set();
std::uint64_t current_working_set();

}  // namespace memtree
