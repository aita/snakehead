// SPDX-License-Identifier: MIT
// The Snakehead runtime as the C++ module `snakehead`: generated code writes
// `import snakehead;` instead of `#include "snakehead/snakehead.hpp"`.
//
// The headers stay the one source of the runtime: this interface includes them
// with SNAKEHEAD_EXPORT set to `export`. The standard headers they use are included
// first (snakehead_gmf.inc), so that they are not attached to the module (their include
// guards keep the headers from including them again): in the global module fragment, or
// with clang 19 and 20 with the runtime in a linkage specification (below).
module;

#if !(defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20))
#include "snakehead_gmf.inc"
#endif

export module snakehead;

#define SNAKEHEAD_EXPORT export
#define SNAKEHEAD_IN_MODULE
// With clang 19 and 20 the runtime's entities are attached to the global module (a linkage
// specification in the purview, C++20 [module.unit]): a host header that includes the
// runtime's headers declares them again, and the compiler merges the two (docs/hosts.md).
// Clang 18 fails to merge a class with inline virtual members, so they stay the module's; clang 21 with
// libstdc++ 15 does not merge the standard headers' own functions (__builtin_huge_val ambiguous,
// <format>'s iterators without their operators), so there too.
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Winclude-angled-in-module-purview"
extern "C++" {
#include "snakehead_gmf.inc"
#endif
#include "snakehead/snakehead.hpp"
#if defined(__clang__) && (__clang_major__ == 19 || __clang_major__ == 20)
}
#pragma clang diagnostic pop
#endif
