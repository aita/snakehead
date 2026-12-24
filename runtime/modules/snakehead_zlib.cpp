// SPDX-License-Identifier: MIT
// zlib's binding (runtime/native/zlib.cpp) as a unit of the module `snakehead`, in a program built with
// modules that imports zlib.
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

#include <zlib.h>

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
#include "snakehead/os.hpp"

module snakehead;

#define SNAKEHEAD_IN_MODULE
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)   // (as snakehead_impl.cpp)
extern "C++" {
#endif
#include "../native/zlib.cpp"
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)
}
#endif
