#pragma once

#include <windows.h>

#include <string_view>
#include <vector>

namespace memtree {

// 32-bit premultiplied discs for MIIM_BITMAP. The menu does not own them.
class MenuBitmaps {
public:
    MenuBitmaps() = default;
    MenuBitmaps(const MenuBitmaps&) = delete;
    MenuBitmaps& operator=(const MenuBitmaps&) = delete;
    ~MenuBitmaps();

    void add(HMENU menu, UINT item, std::string_view color_id, UINT dpi);

private:
    std::vector<HBITMAP> bitmaps_;
};

}  // namespace memtree
