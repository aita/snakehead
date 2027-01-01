// SPDX-License-Identifier: MIT
// The VM in a program compiled to C++ (docs/design/vm-in-programs.md, 3): vm.cpp and the runtime compiled with
// SNAKEHEAD_VM_BORDER=1, and with SNAKEHEAD_GC_CONSERVATIVE for the incremental collector.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

#include "snakehead/any.hpp"

namespace snakehead::vm::border {

// Loads an image and runs its top level. The bytes stay where they are. Null, or what is wrong.
const char* load(const std::uint8_t* bytes, std::size_t size);
// A function of a loaded image ("mod.f") as a value of the program's; None where there is none.
snakehead::Any function(const char* name);
// What the file of a compiled module says before it is opened (native.cpp). why: it cannot be used in this program; broken: nor should another file
// be used in its place. source: the digest of its sources
struct Native {
    std::string why, source;
    bool broken = false;
};
extern Native (*look_at_native)(const std::string& file, const std::string& name);
// Opens the file of a compiled module (libNAME.so) and runs what hands its modules over (snakehead::loading::provide). "", also with an
// exception pending, or why it cannot be loaded. Null in a program that loads none (native = false in [load], or a build without them: native.cpp).
extern std::string (*open_native)(const std::string& file);
// The image of the standard modules that the program gives those that it loads (standard.cpp)
const std::uint8_t* standard_image(std::size_t* size);

}  // namespace snakehead::vm::border
