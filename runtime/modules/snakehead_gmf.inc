// SPDX-License-Identifier: MIT
// The headers snakehead.cppm includes before the runtime's own: in its global module fragment,
// or, with clang 19 and 20, in the linkage specification that attaches the runtime to the global module
// (an importer would otherwise not find the operators of their templates, measured with clang 19).
#include <algorithm>
#include <atomic>
#include <array>
#include <bit>
#include <cmath>
#include <compare>
#include <csetjmp>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <functional>
#include <initializer_list>
#include <iterator>
#include <limits>
#include <memory>
#include <new>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <tuple>
#include <type_traits>
#include <utility>
#include <variant>
#include <vector>
#if defined(_MSC_VER) && !defined(__clang__)
#include <intrin.h>
#endif
// the collector (snakehead::gc, snakehead/gc/gc.hpp): plain headers, not attached to the module; Snakehead's
// headers name it as snakehead::gc. Its debug checks are on with Snakehead's.
#if defined(SNAKEHEAD_DEBUG) && !defined(SNAKEHEAD_GC_DEBUG)
#define SNAKEHEAD_GC_DEBUG 1
#endif
#include "snakehead/gc/gc.hpp"
#ifdef SNAKEHEAD_GC_MINI
#include "snakehead/gc/mini.hpp"   // (ffi.hpp: what C has the address of stays in place)
#endif
#if defined(SNAKEHEAD_GC_STORE_ENTRY)   // (as core.hpp: a program with threads, gc.hpp)
#include "snakehead/gc/shared.hpp"
#endif
#include "snakehead/gc/ref.hpp"
#include "snakehead/core/bigint.hpp"   // the runtime's core, which int.hpp calls
#include "snakehead/core/hash.hpp"   // (and builtins.hpp)
#include "snakehead/set_order.hpp"   // (and dict.hpp)
