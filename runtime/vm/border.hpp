// SPDX-License-Identifier: MIT
// The VM in a program compiled to C++ (docs/design/vm-in-programs.md, 3): a trial, for a vm.cpp compiled with
// SNAKEHEAD_VM_BORDER=1 into a program built with --gc mini.
#pragma once

#include <cstddef>
#include <cstdint>

#include "snakehead/any.hpp"

namespace snakehead::vm::border {

// Loads an image and runs its top level. The bytes stay where they are. Null, or what is wrong.
const char* load(const std::uint8_t* bytes, std::size_t size);
// A function of a loaded image ("mod.f") as a value of the program's; None where there is none.
snakehead::Any function(const char* name);

}  // namespace snakehead::vm::border
