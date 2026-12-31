// SPDX-License-Identifier: MIT
// A program's image attached to shvm (docs/design/build-kinds.md, section 4): `snakehead build
// --vm --standalone` appends the image to a copy of shvm and writes where it is into a slot of shvm's
// data. compiler/ocaml/src/driver/bundle.ml is the writer.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace snakehead::vm {

// (its bytes in the file are what bundle.ml reads and writes: little-endian, 128 bytes)
struct Slot {
    char mark[16];                // found in the file by this, which is there once
    std::uint32_t layout;         // this structure's: 1
    std::uint32_t image_version;  // the images this shvm runs (vm.hpp)
    std::uint64_t offset;         // the image's first byte in the file; 0: nothing is attached
    std::uint64_t size;           // its bytes
    std::uint64_t digest;         // their FNV-1a, 64 bits
    char libraries[80];           // the C libraries this shvm is built with, by name, a space between: build.py's --native
};
static_assert(sizeof(Slot) == 128 && offsetof(Slot, offset) == 24 && offsetof(Slot, libraries) == 48);

struct Attached {
    bool any = false;                  // a program is attached
    std::string error;                 // why it does not run, else empty
    std::vector<std::uint32_t> words;  // the image, aligned as load() needs it
    std::size_t size = 0;              // its bytes
};

// The image attached to this executable, read from its file and checked.
Attached attached_image();

}  // namespace snakehead::vm
