// SPDX-License-Identifier: MIT
// The Snakehead runtime as the C++ module `snakehead`: generated code writes
// `import snakehead;` instead of `#include "snakehead/snakehead.hpp"`.
//
// The headers stay the one source of the runtime: this interface includes them
// with SNAKEHEAD_EXPORT set to `export`. The standard headers they use are included
// first, in the global module fragment, so that they are not attached to the
// module (their include guards keep the headers from including them again).
module;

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
#include <new>
#include <optional>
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
#include "snakehead/gc/ref.hpp"

export module snakehead;

#define SNAKEHEAD_EXPORT export
#define SNAKEHEAD_IN_MODULE
#include "snakehead/snakehead.hpp"
