// SPDX-License-Identifier: MIT
// The host API `psx`: the PlayStation's display and flat or shaded shapes for a program of typed
// Python (docs/design/consoles.md). psx.py is its CPython twin, which draws nothing.
//
// Two pages of 320 by 240 in the video memory, one shown while the other is drawn: a frame is
// begin(), shapes, then flip() after console.wait_frame(). Commands go to the graphics processor
// a word at a time as it has room for them, with no list in RAM. A colour is 24 bits, red + (green
// << 8) + (blue << 16). The pads' buttons are console.buttons().
#pragma once

#include <cstdint>

#include "ps1.h"

namespace psx {

inline std::uint32_t page = 0;   // the page drawn: at line 0 or 256 of the video memory

// The first word of a command: the graphics processor says when it takes one.
inline void command(std::uint32_t word) noexcept
{
    while ((PS1_GPU_CONTROL & PS1_GPU_READY_COMMAND) == 0) {
    }
    PS1_GPU_DRAW = word;
}

// The command's other words, which its queue of 16 has room for once it took the first.
inline void operand(std::uint32_t word) noexcept { PS1_GPU_DRAW = word; }

inline std::uint32_t corner(std::int64_t x, std::int64_t y) noexcept
{
    return (static_cast<std::uint32_t>(y) & 0x7ffu) << 16 | (static_cast<std::uint32_t>(x) & 0x7ffu);
}

inline std::uint32_t rgb(std::int64_t color) noexcept { return static_cast<std::uint32_t>(color) & 0xffffffu; }

// The display on: 320 by 240 at 60 frames a second, both pages black.
inline void start() noexcept
{
    PS1_GPU_CONTROL = 0x00000000u;                      // reset
    PS1_GPU_CONTROL = 0x08000001u;                      // 320 wide, 240 lines, 60 Hz, 15 bits
    PS1_GPU_CONTROL = 0x06000000u | 0x260u | 0xC60u << 12;   // the picture's left and right on the screen
    PS1_GPU_CONTROL = 0x07000000u | 0x10u | 0x100u << 10;    // its first and last line
    PS1_GPU_CONTROL = 0x05000000u;                      // page 0 shown
    command(0x02000000u);                               // both pages filled with black
    operand(0);
    operand(512u << 16 | 320u);
    PS1_GPU_CONTROL = 0x03000000u;                      // the picture on
    page = 1;
}

// The page not shown becomes the one drawn, filled with one colour.
inline void begin(std::int64_t color) noexcept
{
    const std::uint32_t top = page * 256u;
    command(0xE1000400u);                               // drawing to the page not shown allowed
    command(0xE3000000u | top << 10);                   // the drawing area
    command(0xE4000000u | (top + 239u) << 10 | 319u);
    command(0xE5000000u | top << 11);                   // and where its corner is
    command(0x02000000u | rgb(color));
    operand(top << 16);
    operand(240u << 16 | 320u);
}

// Shows the page that was drawn, once the graphics processor is done with it.
inline void flip() noexcept
{
    while ((PS1_GPU_CONTROL & 0x14000000u) != 0x14000000u) {
    }
    PS1_GPU_CONTROL = 0x05000000u | (page * 256u) << 10;
    page ^= 1u;
}

inline void triangle(std::int64_t x0, std::int64_t y0, std::int64_t x1, std::int64_t y1, std::int64_t x2, std::int64_t y2,
                     std::int64_t color) noexcept
{
    command(0x20000000u | rgb(color));
    operand(corner(x0, y0));
    operand(corner(x1, y1));
    operand(corner(x2, y2));
}

// A triangle whose colour goes from corner to corner.
inline void shaded(std::int64_t x0, std::int64_t y0, std::int64_t c0, std::int64_t x1, std::int64_t y1, std::int64_t c1,
                   std::int64_t x2, std::int64_t y2, std::int64_t c2) noexcept
{
    command(0x30000000u | rgb(c0));
    operand(corner(x0, y0));
    operand(rgb(c1));
    operand(corner(x1, y1));
    operand(rgb(c2));
    operand(corner(x2, y2));
}

inline void rect(std::int64_t x, std::int64_t y, std::int64_t w, std::int64_t h, std::int64_t color) noexcept
{
    command(0x60000000u | rgb(color));
    operand(corner(x, y));
    operand(corner(w, h));
}

}  // namespace psx
