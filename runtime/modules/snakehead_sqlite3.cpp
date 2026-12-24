// SPDX-License-Identifier: MIT
// sqlite3's binding (runtime/native/sqlite3.cpp) as a unit of the module `snakehead`, in a program built with
// modules that imports sqlite3.
module;
#include <algorithm>
#include <climits>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <string_view>
#include <unordered_set>
#include <utility>
#include <vector>

#include <sqlite3.h>

#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
#include "snakehead/os.hpp"

module snakehead;

#define SNAKEHEAD_IN_MODULE
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)   // (as snakehead_impl.cpp)
extern "C++" {
#endif
#include "../native/sqlite3.cpp"
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)
}
#endif
