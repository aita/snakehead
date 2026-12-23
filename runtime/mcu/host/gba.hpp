// SPDX-License-Identifier: MIT
// The host API `gba`: the Game Boy Advance's bitmap modes and sprites for a program of typed
// Python (docs/design/consoles.md). gba.py is its CPython twin, which draws nothing.
//
// A colour is 15 bits: red + (green << 5) + (blue << 10), each 0 to 31. Everything here writes the
// video memory at once: a program draws after console.wait_frame().
#pragma once

#include <cstdint>

#include "gba.h"
#include "snakehead/snakehead.hpp"

namespace gba {

inline constexpr std::int32_t width = 240, height = 160;

// Fills `n` halfwords with DMA channel 3 (the CPU waits).
inline void fill_halfwords(volatile std::uint16_t* to, std::uint16_t value, std::uint32_t n) noexcept
{
    volatile std::uint16_t source = value;
    GBA_DMA3_FROM = static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(&source));
    GBA_DMA3_TO = static_cast<std::uint32_t>(reinterpret_cast<std::uintptr_t>(to));
    GBA_DMA3_CONTROL = 0x81000000u | n;   // on, now, 16 bits, the source fixed
}

// The display: mode 3 (one page of 15-bit pixels), or mode 4 (two pages of palette bytes); with
// sprites on when `sprites`. All 128 sprites are put away.
inline void start(std::int64_t mode, bool sprites) noexcept
{
    for (int i = 0; i < 128; i++)
        GBA_OBJECTS[4 * i] = 0x0200u;
    GBA_DISPLAY_CONTROL = static_cast<std::uint16_t>((mode & 7) | 0x0400u | (sprites ? 0x1040u : 0u));
}

// -- mode 3 ----------------------------------------------------------------------
inline void pixel(std::int64_t x, std::int64_t y, std::int64_t color) noexcept
{
    if (x >= 0 && x < width && y >= 0 && y < height)
        GBA_VRAM[static_cast<std::uint32_t>(y) * 240u + static_cast<std::uint32_t>(x)] = static_cast<std::uint16_t>(color);
}

// A rectangle of one colour, clipped to the screen.
inline void rect(std::int64_t x, std::int64_t y, std::int64_t w, std::int64_t h, std::int64_t color) noexcept
{
    std::int64_t x1 = x + w, y1 = y + h;
    if (x < 0)
        x = 0;
    if (y < 0)
        y = 0;
    if (x1 > width)
        x1 = width;
    if (y1 > height)
        y1 = height;
    if (x >= x1)
        return;
    for (; y < y1; y++)
        fill_halfwords(GBA_VRAM + static_cast<std::uint32_t>(y) * 240u + static_cast<std::uint32_t>(x),
                       static_cast<std::uint16_t>(color), static_cast<std::uint32_t>(x1 - x));
}

// -- mode 4 ----------------------------------------------------------------------
// The page being drawn: the one not shown.
inline volatile std::uint16_t* back_page() noexcept { return GBA_VRAM + ((GBA_DISPLAY_CONTROL & 0x10u) != 0 ? 0 : 0x5000); }

inline void flip() noexcept { GBA_DISPLAY_CONTROL = GBA_DISPLAY_CONTROL ^ 0x10u; }

inline void palette(std::int64_t index, std::int64_t color) noexcept
{
    GBA_PALETTE[index & 0xff] = static_cast<std::uint16_t>(color);
}

// The whole back page of one palette entry.
inline void clear(std::int64_t index) noexcept
{
    fill_halfwords(back_page(), static_cast<std::uint16_t>((index & 0xff) * 0x101), 240u * 160u / 2u);
}

// A pixel of the back page (the video memory takes halfwords, not bytes).
inline void dot(std::int64_t x, std::int64_t y, std::int64_t index) noexcept
{
    if (x < 0 || x >= width || y < 0 || y >= height)
        return;
    volatile std::uint16_t* p = back_page() + (static_cast<std::uint32_t>(y) * 240u + static_cast<std::uint32_t>(x)) / 2u;
    *p = static_cast<std::uint16_t>((x & 1) != 0 ? ((*p & 0x00ffu) | (index & 0xff) << 8) : ((*p & 0xff00u) | (index & 0xff)));
}

// -- sprites ---------------------------------------------------------------------
inline void sprite_color(std::int64_t index, std::int64_t color) noexcept
{
    GBA_PALETTE[256 + (index & 0xff)] = static_cast<std::uint16_t>(color);
}

// A tile of 8 by 8 pixels from its text: 64 characters, '.' see-through and '1' to '9' the
// sprite colours 1 to 9. In a bitmap mode the tiles from 512 are the sprites'.
inline void tile(std::int64_t number, std::string_view text) noexcept
{
    volatile std::uint16_t* to = GBA_VRAM + 0x8000u + static_cast<std::uint32_t>(number & 0x3ff) * 16u;
    for (std::uint32_t i = 0; i < 64 && i + 3 < text.size(); i += 4) {
        std::uint32_t four = 0;
        for (std::uint32_t j = 0; j < 4; j++) {
            const char c = text[i + j];
            four |= (c >= '1' && c <= '9' ? static_cast<std::uint32_t>(c - '0') : 0u) << (4u * j);
        }
        *to++ = static_cast<std::uint16_t>(four);
    }
}

// Sprite `number` (0 to 127), 8 by 8, at x, y showing a tile; put away when it is off the screen.
inline void sprite(std::int64_t number, std::int64_t x, std::int64_t y, std::int64_t tile_number) noexcept
{
    volatile std::uint16_t* o = GBA_OBJECTS + 4u * static_cast<std::uint32_t>(number & 0x7f);
    if (x <= -8 || x >= width || y <= -8 || y >= height) {
        o[0] = 0x0200u;
        return;
    }
    o[0] = static_cast<std::uint16_t>(y & 0xff);
    o[1] = static_cast<std::uint16_t>(x & 0x1ff);
    o[2] = static_cast<std::uint16_t>(tile_number & 0x3ff);
}

inline void hide(std::int64_t number) noexcept { GBA_OBJECTS[4u * static_cast<std::uint32_t>(number & 0x7f)] = 0x0200u; }

}  // namespace gba
