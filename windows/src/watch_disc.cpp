#include "watch_disc.h"

#include "treemap_style.h"

#include <cstring>

namespace memtree {

MenuBitmaps::~MenuBitmaps() {
    for (HBITMAP bitmap : bitmaps_) {
        if (bitmap != nullptr) {
            DeleteObject(bitmap);
        }
    }
}

void MenuBitmaps::add(HMENU menu, UINT item, std::string_view color_id, UINT dpi) {
    if (menu == nullptr) {
        return;
    }
    const WatchDiscImage image = render_watch_disc(color_id, watch_disc_pixels(dpi));
    const std::size_t bytes = static_cast<std::size_t>(image.size) * static_cast<std::size_t>(image.size) * 4;
    if (image.size < 1 || image.bgra.size() != bytes) {
        return;
    }
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = image.size;
    info.bmiHeader.biHeight = -image.size;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP bitmap = CreateDIBSection(nullptr, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (bitmap == nullptr || bits == nullptr) {
        if (bitmap != nullptr) {
            DeleteObject(bitmap);
        }
        return;
    }
    std::memcpy(bits, image.bgra.data(), bytes);
    MENUITEMINFOW item_info{};
    item_info.cbSize = sizeof(item_info);
    item_info.fMask = MIIM_BITMAP;
    item_info.hbmpItem = bitmap;
    if (SetMenuItemInfoW(menu, item, FALSE, &item_info) == FALSE) {
        DeleteObject(bitmap);
        return;
    }
    bitmaps_.push_back(bitmap);
}

}  // namespace memtree
