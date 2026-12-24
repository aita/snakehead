// SPDX-License-Identifier: MIT
// lzma's binding (runtime/native/lzma.cpp) as a unit of the module `snakehead`, in a program built with
// modules that imports lzma.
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

#if defined(SNAKEHEAD_NATIVE_INSIDE)
#define LZMA_API_STATIC   // (Windows: not from a DLL)
#endif
#include <lzma.h>

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
#include "snakehead/os.hpp"

module snakehead;

#define SNAKEHEAD_IN_MODULE
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)   // (as snakehead_impl.cpp)
extern "C++" {
#endif
#include "../native/lzma.cpp"
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)
}
#endif
