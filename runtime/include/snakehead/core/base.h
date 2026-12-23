// SPDX-License-Identifier: MIT
// The runtime's C core: what every header of it starts with (docs/design/c-core.md).
//
// The core is C11 behind a plain C ABI. Its headers (snakehead/core/*.h) are read by C11 and by
// C++20: the declarations between SNK_BEGIN_DECLS and SNK_END_DECLS have C linkage in both. Its
// units are runtime/src/core/*.c. Every name is snk_... (SNK_... for a macro or a constant).
#ifndef SNAKEHEAD_CORE_BASE_H
#define SNAKEHEAD_CORE_BASE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
#define SNK_BEGIN_DECLS extern "C" {
#define SNK_END_DECLS }
// (not `static` in C++: an inline function of the module `snakehead` may call these)
#define SNK_INLINE inline
#define SNK_NORETURN [[noreturn]]
#else
#define SNK_BEGIN_DECLS
#define SNK_END_DECLS
#define SNK_INLINE static inline
#define SNK_NORETURN _Noreturn
#endif

// A function of one unit that is part of a hot path of a few instructions, inlined whatever its size.
#if defined(__GNUC__) || defined(__clang__)
#define SNK_FORCE_INLINE static inline __attribute__((always_inline))
#else
#define SNK_FORCE_INLINE static __forceinline
#endif

#if defined(__GNUC__) || defined(__clang__)
#define SNK_LIKELY(x) __builtin_expect(!!(x), 1)
#define SNK_UNLIKELY(x) __builtin_expect(!!(x), 0)
#else
#define SNK_LIKELY(x) (x)
#define SNK_UNLIKELY(x) (x)
#endif

SNK_BEGIN_DECLS

// What a function that can fail returns: SNK_OK, or which error it met. The core names the error;
// the layer above it chooses the exception and writes its text. (An int, not the enumeration's
// type, whose size a compiler may choose.)
typedef int snk_status;
enum {
    SNK_OK = 0,
    SNK_ERR_ZERO_DIVISION,      // a division by zero
    SNK_ERR_NEGATIVE_SHIFT,     // a shift by a negative count
    SNK_ERR_SHIFT_TOO_LARGE,    // a left shift by a count past 64 bits
    SNK_ERR_ZERO_MODULUS,       // pow(a, n, 0)
    SNK_ERR_NOT_INVERTIBLE,     // pow(a, -n, m) of an a with no inverse modulo m
    SNK_ERR_INFINITY,           // an infinity where an integer is made
    SNK_ERR_NAN,                // a nan where an integer is made
    SNK_ERR_FLOAT_OVERFLOW,     // an integer past a float's range
    SNK_ERR_TOO_MANY_DIGITS,    // more decimal digits than SNK_INT_MAX_STR_DIGITS
    SNK_ERR_SYNTAX,             // a text that is not what is parsed
    SNK_ERR_RANGE,              // a value past the type it is parsed into
    SNK_ERR_BASE,               // a base that is not 0 or 2 to 36
    SNK_ERR_ODD_LENGTH          // hexadecimal digits that are not in pairs
};

// -- what the core asks of the runtime around it ---------------------------------------------
//
// Functions named snk_rt_... are called by the core and defined by its host: the C++ runtime
// (runtime/src/bigint.cpp), until the collector and the fatal errors are the core's own.

// Memory ran out: the fatal error (SPEC.md 4.4). An allocation of the core never returns null.
SNK_NORETURN void snk_rt_out_of_memory(void);

SNK_END_DECLS

#endif
