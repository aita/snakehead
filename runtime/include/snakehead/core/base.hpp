// SPDX-License-Identifier: MIT
// The runtime's core: what every header of it starts with (docs/design/c-core.md).
//
// The core is written in mini-C++'s system profile (docs/design/mini-cpp.md): plain structs and free
// functions, memory through snakehead/low.hpp, no C++ library. Its units are runtime/src/core_*.cpp.
// Its functions have C linkage and are named snk_..., so that C, and a translation of the core to C,
// can take their place; a result of more than one value is a small struct.
#pragma once

#include <stddef.h>
#include <stdint.h>

// A function that is called, never put into its caller's code, and rarely: what a hot loop leaves for a rare case.
// Link-time optimisation would otherwise bring it back into the loop, and without `cold` the loop pays for the
// call (6% more instructions in one that only draws random numbers).
#if defined(_MSC_VER) && !defined(__clang__)
#define SNK_OUT __declspec(noinline)
#define SNK_NOT_INLINE __declspec(noinline)
#else
#define SNK_OUT [[gnu::cold]] [[gnu::noinline]]
#define SNK_NOT_INLINE [[gnu::noinline]]   // (called often enough to be made for speed)
#endif

extern "C" {

// What a function that can fail returns: SNK_OK, or which error it met. The core names the error;
// the layer above it chooses the exception and writes its text.
enum snk_status : int32_t {
    SNK_OK = 0,
    SNK_ERR_ZERO_DIVISION,      // a division by zero
    SNK_ERR_NEGATIVE_SHIFT,     // a shift by a negative count
    SNK_ERR_SHIFT_TOO_LARGE,    // a left shift by a count past 64 bits
    SNK_ERR_ZERO_MODULUS,       // pow(a, n, 0)
    SNK_ERR_NOT_INVERTIBLE,     // pow(a, -n, m) of an a with no inverse modulo m
    SNK_ERR_INFINITY,           // an infinity where an integer is made
    SNK_ERR_NAN,                // a nan where an integer is made
    SNK_ERR_FLOAT_OVERFLOW,     // an integer past a float's range
    SNK_ERR_TOO_MANY_DIGITS,    // more decimal digits than snk_int_max_str_digits
    SNK_ERR_SYNTAX,             // a text that is not what is parsed
    SNK_ERR_RANGE,              // a value past the type it is parsed into
    SNK_ERR_BASE,               // a base that is not 0 or 2 to 36
    SNK_ERR_ODD_LENGTH,         // hexadecimal digits that are not in pairs
    SNK_ERR_MEMORY              // an integer larger than any machine's memory (a terabyte)
};

// -- what the core asks of the runtime around it ---------------------------------------------
//
// Functions named snk_rt_... are called by the core and defined by its host: the C++ runtime
// (runtime/src/bigint.cpp), until the collector and the fatal errors are the core's own.

// No function of the core is marked SNK_COLLECTS (docs/design/mini-cpp.md, section 4), and none has to
// keep a root: an allocation asked of the host frees nothing the core still reads. docs/design/c-core.md
// ("Collection") says why, and what changes if one ever does.

// Memory ran out: the fatal error (SPEC.md 4.4). An allocation of the core never returns null.
[[noreturn]] void snk_rt_out_of_memory();

}  // extern "C"
