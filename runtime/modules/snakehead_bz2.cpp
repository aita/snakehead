// SPDX-License-Identifier: MIT
// bz2's binding (runtime/native/bz2.cpp) as a unit of the module `snakehead`, in a program built with
// modules that imports bz2.
module;
#include <algorithm>
#include <climits>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <utility>

#if defined(_WIN32)   // (bzlib.h includes windows.h: as in ../native/bz2.cpp, which includes nothing here)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#endif
#include <bzlib.h>
#undef small

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
#include "snakehead/os.hpp"

module snakehead;

#define SNAKEHEAD_IN_MODULE
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)   // (as snakehead_impl.cpp)
extern "C++" {
#endif
#include "../native/bz2.cpp"
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)
}
#endif
