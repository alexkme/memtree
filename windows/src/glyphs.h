#pragma once

#include <d2d1.h>
#include <windows.h>

namespace memtree {

struct MenuIconChoice {
    const wchar_t* id;
    const wchar_t* label;
};

// Same ids and labels as MenuIcons.choices.
inline constexpr MenuIconChoice kMenuIconChoices[] = {
    {L"memorychip", L"Memory"},
    {L"cpu", L"CPU"},
    {L"speedometer", L"Speedometer"},
    {L"chart", L"Bars"},
    {L"waveform", L"Waveform"},
    {L"bolt", L"Bolt"},
    {L"leaf", L"Leaf"},
    {L"flame", L"Flame"},
    {L"drop", L"Drop"},
    {L"heart", L"Heart"},
    {L"star", L"Star"},
    {L"grid", L"Grid"},
};

inline constexpr int kMenuIconChoiceCount = static_cast<int>(sizeof(kMenuIconChoices) / sizeof(kMenuIconChoices[0]));

void draw_menu_glyph(ID2D1RenderTarget* target, ID2D1SolidColorBrush* brush, const D2D1_RECT_F& rect, const wchar_t* id);
void draw_menu_glyph(HDC dc, const RECT& rect, const wchar_t* id, COLORREF color);

}  // namespace memtree
