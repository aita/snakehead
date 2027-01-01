// SPDX-License-Identifier: MIT
// (std_so.cpp) the native `name`, "std:MODULE.NAME", of the library of standard modules, which is opened now if it is not yet; null, and why, where there is none.
#pragma once

#include "vm_host.hpp"

#include <string>

namespace snakehead::vm::host {
// The library's file, where the command line names one (shvm --std FILE); else it lies beside the executable
extern const char* std_file;
Native std_native(const std::string& name, std::string* error);
}
