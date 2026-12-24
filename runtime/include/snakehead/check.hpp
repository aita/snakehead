// SPDX-License-Identifier: MIT
// Snakehead runtime: the test macros of generated code (COMPILER.md "Exceptions (planned)",
// question 7, decided the return form, the prefix SNK_, a test on a line of its own).
// Macros only, so a generated module includes this header in its global module fragment (a macro
// does not cross a module boundary) and the header form includes it directly. The lowering
// writes these and nothing else for a test (C1); the runtime defines them (E1).
//
//     snakehead::Int area(const snakehead::list<snakehead::Int>& xs, snakehead::Int i, snakehead::Int d)
//     {
//         static constexpr snakehead::Function fn_{"area", "shapes.py", 11};
//         SNK_FRAME(snakehead::Int);
//         SNK_ENTER();                                        // the depth (question 4)
//         const snakehead::Int* t1 = xs.at(i);
//         SNK_REQUIRE(t1 != nullptr, 13);                     // IndexError is pending
//         snakehead::Int y = scale(*t1);
//         SNK_CHECK(14);
//         return y;
//     }
#pragma once

// The shadow stack's frame (snakehead/gc/shadow.hpp, SPEC.md 10, Snakehead 0.2), for the module
// form: the same definition as there.
#ifndef SNK_ROOTS
#define SNK_ROOTS(C, ...)                                                                          \
    snakehead::Context& snk_roots_ctx_ = (C);                                                      \
    snakehead::shadow::Roots<__VA_ARGS__> snk_roots_{snk_roots_ctx_};                              \
    snakehead::shadow::Unlink snk_unlink_{snk_roots_ctx_, snk_roots_.prev}
#endif

// On a function the inliner must take whatever its size: a generator's next without the running
// link (snk_h_next), called by a loop over the generator call and by its next(), so that the loop
// keeps its shape. Clang only: GCC warns on a function not also inline (which a generated
// function called from another module cannot be), and MSVC's __forceinline is inline. The GNU
// spelling, not [[gnu::always_inline]]: it may stand after the word inline as well.
#if defined(__clang__)
#define SNK_ALWAYS_INLINE __attribute__((always_inline))
#else
#define SNK_ALWAYS_INLINE
#endif

// On a small function (compiler/lib/lower/small.ml), which an optimised build inlines although its
// slow paths count against it. Not in a build for size (--size=small); nor in one with no
// optimisation, whose stack frames a debugger shows as written; nor on WebAssembly, where a fault's
// traceback is read from the engine's stack of functions: in a release build it lost the callers
// inlined. clang only, as SNK_ALWAYS_INLINE.
#if defined(__clang__) && defined(__OPTIMIZE__) && !defined(__OPTIMIZE_SIZE__) && !defined(__wasm__)
#define SNK_SMALL __attribute__((always_inline))
#else
#define SNK_SMALL
#endif

// The traceback entry of this frame, at a Python line: none in a library frame (snk_fn_ null),
// decided per function at compile time (snk_named_, and not snk_fn_ != nullptr: GCC finds that no
// constant with -fsanitize=undefined).
#define SNK_HERE_(line)                                                                            \
    do {                                                                                           \
        if constexpr (snk_named_)                                                                  \
            snakehead::tb_here(snk_fn_, (line));                                                   \
    } while (0)

// Once at the top of a user function's body (or of a guard's lambda in one) that has a test,
// after its fn_; the argument is what a failed test returns (void for a lambda): a type, whose
// template arguments may hold commas, hence `...`.
#define SNK_FRAME(...)                                                                             \
    using snk_ret_ = __VA_ARGS__;                                                                  \
    [[maybe_unused]] static constexpr bool snk_named_ = true;                                      \
    [[maybe_unused]] static constexpr const snakehead::Function* snk_fn_ = &fn_

// The same in a module of stdlib/ and in runtime code, which have no fn_ and add no entries.
#define SNK_LIB_FRAME(...)                                                                         \
    using snk_ret_ = __VA_ARGS__;                                                                  \
    [[maybe_unused]] static constexpr bool snk_named_ = false;                                     \
    [[maybe_unused]] static constexpr const snakehead::Function* snk_fn_ = nullptr

// Right under SNK_FRAME in a function that counts its depth.
#define SNK_ENTER()                                                                                \
    if (!snakehead::enter()) [[unlikely]]                                                          \
        return snk_ret_();                                                                         \
    snakehead::activation depth_

// The same in a method the runtime calls, under its `snakehead::runtime_called snk_onward_`.
#define SNK_ENTER_CALLED()                                                                         \
    if (!snakehead::enter()) [[unlikely]] {                                                        \
        snk_onward_.refuse();                                                                      \
        return snk_ret_();                                                                         \
    }                                                                                              \
    snakehead::activation depth_

// The safe points of 4.6 (interrupt.hpp): the entry of a function on a cycle of calls
// (SNK_ENTER_POLL instead of SNK_ENTER) and a loop's back edge (SNK_SAFEPOINT). A shipping build
// under a host (SNAKEHEAD_NO_INTERRUPT_CHECKS, which the driver defines for every unit it
// compiles for the program: its modules, the host's sources and main; the runtime is the same
// in every kind) has none: SNK_ENTER_POLL counts the depth alone and SNK_POLL() is true. The
// generated code is the same in every kind of build.
#if defined(SNAKEHEAD_NO_INTERRUPT_CHECKS)
#define SNK_ENTER_POLL() SNK_ENTER()
#define SNK_ENTER_POLL_CALLED() SNK_ENTER_CALLED()
#define SNK_POLL() true
#else
#define SNK_ENTER_POLL()                                                                           \
    if (!snakehead::enter_and_poll()) [[unlikely]]                                                 \
        return snk_ret_();                                                                         \
    snakehead::activation depth_
#define SNK_ENTER_POLL_CALLED()                                                                    \
    if (!snakehead::enter_and_poll()) [[unlikely]] {                                               \
        snk_onward_.refuse();                                                                      \
        return snk_ret_();                                                                         \
    }                                                                                              \
    snakehead::activation depth_
#define SNK_POLL() snakehead::safepoint()
#endif

// At a loop's back edge (the top of its body) in a function with a frame: KeyboardInterrupt,
// raised by the safe point, is pending.
#define SNK_SAFEPOINT(line) SNK_REQUIRE(SNK_POLL(), line)

// After a call, and after an operation whose failure only the flag shows.
#define SNK_CHECK(line)                                                                            \
    if (snakehead::raised()) [[unlikely]] {                                                        \
        SNK_HERE_(line);                                                                           \
        return snk_ret_();                                                                         \
    }

// After an operation whose own result says it failed (a null place, a false status).
#define SNK_REQUIRE(ok, line)                                                                      \
    if (!(ok)) [[unlikely]] {                                                                      \
        SNK_HERE_(line);                                                                           \
        return snk_ret_();                                                                         \
    }

// Where no entry is added: after a guard for an exception already pending inside it, after a
// bare raise.
#define SNK_PASS                                                                                   \
    if (snakehead::raised()) [[unlikely]]                                                          \
        return snk_ret_();

// raise X, raise X from Y: after the object is made. The lowering puts an object whose text has a
// comma outside brackets (a template's arguments) in parentheses.
#define SNK_RAISE(object, line)                                                                    \
    do {                                                                                           \
        snakehead::raise(object);                                                                  \
        SNK_HERE_(line);                                                                           \
        return snk_ret_();                                                                         \
    } while (0)
