// SPDX-License-Identifier: MIT
// The check of an image that comes from outside the program (verify.cpp), where the VM is built to load
// modules (SNAKEHEAD_VM_LOADING).
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>

namespace snakehead {
struct Descriptor;
}

namespace snakehead::vm {

// The runtime's exception class of that name, and whether the VM can make one; false: there is none
using BuiltinException = bool(std::string_view name, const Descriptor** desc, bool* makes);

// Why the image may not be loaded as the module (or the package) `name`; empty: it may
std::string verify_image(const std::uint8_t* bytes, std::size_t size, const std::string& name, BuiltinException* builtin_exception);

}  // namespace snakehead::vm
