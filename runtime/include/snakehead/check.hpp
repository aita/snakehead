// SPDX-License-Identifier: MIT
// Snakehead runtime: the test macros of generated code (COMPILER.md "Exceptions",
// question 7, decided the return form, the prefix SNK_, a test on a line of its own).
// Macros only, so a generated module includes this header in its global module fragment (a macro
// does not cross a module boundary) and the header form includes it directly. The lowering
// writes these and nothing else for a test (C1); the runtime defines them (E1).
//
//     snakehead::Int area(const snakehead::list<snakehead::Int>& xs, snakehead::Int i, snakehead::Int d)
//     {
//         SNK_DEF("area", 11, snakehead::Int);                // the frame and the depth (question 4)
//
//         const snakehead::Int* t1 = xs.at(i);
//         SNK_REQUIRE(t1 != nullptr, 13);                     // IndexError is pending
//         snakehead::Int y = scale(*t1);  SNK_CHECK(14);
//         return y;
//     }
//
// What a function does for the runtime stands in few words, behind the statement it belongs to (docs/design/
// readable-cpp.md): SNK_KEEP and SNK_DROP (a root is written, is emptied), SNK_CHECK (an exception is pending:
// return), SNK_GC (the collector may run here), SNK_POLL (a loop asks for a pending interrupt), and SNK_CHECK_GC and
// SNK_GC_POLL, two of them in one. Each is one statement.
#pragma once

#include "snakehead/roots.hpp"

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

// On a small function (compiler/ocaml/src/semantic/small.ml), which an optimised build inlines although its
// slow paths count against it. Not in a build for size (opt-level = "s"); nor in one with no
// optimisation, whose stack frames a debugger shows as written; nor on WebAssembly, where a fatal
// error's traceback is read from the engine's stack of functions: in a release build it lost the callers
// inlined. clang only, as SNK_ALWAYS_INLINE.
#if defined(__clang__) && defined(__OPTIMIZE__) && !defined(__OPTIMIZE_SIZE__) && !defined(__wasm__)
#define SNK_SMALL __attribute__((always_inline))
#else
#define SNK_SMALL
#endif
// fma = true in [build]: from the one to the other x * y + z may be computed with one rounding (docs/options.md). GCC has no pragma for it,
// and the driver refuses it there
#if defined(__clang__)
#define SNK_FMA_ON _Pragma("STDC FP_CONTRACT ON")
#define SNK_FMA_OFF _Pragma("STDC FP_CONTRACT OFF")
#elif defined(_MSC_VER)
#define SNK_FMA_ON __pragma(fp_contract(on))
#define SNK_FMA_OFF __pragma(fp_contract(off))
#endif
// A field of several words in a class whose objects threads may share (snakehead::field_align): its type
#define SNK_FIELD(...) alignas(snakehead::field_align<__VA_ARGS__>) __VA_ARGS__

// The traceback entry of this frame, at a Python line: none in a library frame (snk_fn_ null),
// decided per function at compile time (snk_named_, and not snk_fn_ != nullptr: GCC finds that no
// constant with -fsanitize=undefined).
#define SNK_HERE_(line)                                                                            \
    do {                                                                                           \
        if constexpr (snk_named_)                                                                  \
            snakehead::tb_here(snk_fn_, (line));                                                   \
    } while (0)

// In the place of a line, in code that the compiler put in the place of its call: the call's line, then the functions the
// code is of, the innermost first, each with the line in it.
#define SNK_IN(line, ...)                                                                          \
    ([]() -> const snakehead::TakenIn* {                                                           \
        static constexpr snakehead::TakenIn at_[] = {__VA_ARGS__, {{}, (line)}};                   \
        return at_;                                                                                \
    }())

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

// Around the whole body of a function whose own frame may be larger than what a counted entry keeps
// free of the stack (compiler/ocaml/src/semantic/effects.ml, frame_bytes): the function tests for the
// room, and the body, whose first instructions take it, is a lambda that is not inlined.
#if defined(__clang__) || defined(__GNUC__)
#define SNK_APART_ __attribute__((noinline))
#else
#define SNK_APART_
#endif
#define SNK_LARGE_FRAME(bytes, ...)                                                                \
    if (!snakehead::enter_room(snakehead::frame_room(bytes))) [[unlikely]]                         \
        return snakehead::ResultOf<__VA_ARGS__>();                                                 \
    return [&]() SNK_APART_ -> __VA_ARGS__ {
// The same where the frame is large only in a build without optimisation: an optimised one's is well inside what
// every counted entry keeps free (Semantic.Effects.large_frame_dev), so the body is the function's own.
#if defined(__clang__) && defined(__OPTIMIZE__)
#if !__has_feature(address_sanitizer)
#define SNK_LARGE_FRAME_DEV(bytes, ...) return [&]() __attribute__((always_inline)) -> __VA_ARGS__ {
#endif
#endif
#if !defined(SNK_LARGE_FRAME_DEV)
#define SNK_LARGE_FRAME_DEV(bytes, ...) SNK_LARGE_FRAME(bytes, __VA_ARGS__)
#endif
#define SNK_LARGE_FRAME_END()                                                                      \
    }                                                                                              \
    ()

// A function's head: its entry in a traceback (its Python name and def line; snk_file_ is the module's file), what a
// failed test returns, and the depth.
#define SNK_DEF(name, line, ...)                                                                   \
    SNK_DEF_LEAF(name, line, __VA_ARGS__);                                                         \
    SNK_ENTER()
// The same in a function on a cycle of calls, whose entry is a safe point of 4.6.
#define SNK_DEF_RECURSIVE(name, line, ...)                                                         \
    SNK_DEF_LEAF(name, line, __VA_ARGS__);                                                         \
    SNK_ENTER_POLL()
// The same in a function that calls nothing of the program's, and counts no depth.
#define SNK_DEF_LEAF(name, line, ...)                                                              \
    static constexpr snakehead::Function fn_{name, snk_file_, line};                               \
    SNK_FRAME(__VA_ARGS__)
// The first two in a module of stdlib/.
#define SNK_LIB_DEF(...)                                                                           \
    SNK_LIB_FRAME(__VA_ARGS__);                                                                    \
    SNK_ENTER()
#define SNK_LIB_DEF_RECURSIVE(...)                                                                 \
    SNK_LIB_FRAME(__VA_ARGS__);                                                                    \
    SNK_ENTER_POLL()
// In a machine function of a generator: a part of the generator's frame.
#define SNK_PART_OF(name, line)                                                                    \
    [[maybe_unused]] static constexpr snakehead::Function fn_{name, snk_file_, line}

// The safe points of 4.6 (interrupt.hpp): the entry of a function on a cycle of calls
// (SNK_ENTER_POLL instead of SNK_ENTER) and a loop's back edge (SNK_POLL). A shipping build
// under a host (SNAKEHEAD_NO_INTERRUPT_CHECKS, which the driver defines for every unit it
// compiles for the program: its modules, the host's sources and main; the runtime is the same
// in every kind) has none: SNK_ENTER_POLL counts the depth alone and SNK_POLLED() is true. The
// generated code is the same in every kind of build.
#if defined(SNAKEHEAD_NO_INTERRUPT_CHECKS)
#define SNK_ENTER_POLL() SNK_ENTER()
#define SNK_POLLED() true
#define SNK_POLLED_WITH(...) true
#else
#define SNK_ENTER_POLL()                                                                           \
    if (!snakehead::enter_and_poll()) [[unlikely]]                                                 \
        return snk_ret_();                                                                         \
    snakehead::activation depth_
#define SNK_POLLED() snakehead::safepoint()
// (in a program with threads: with the references that are used after it and have no slot, as SNK_GC_WITH)
#define SNK_POLLED_WITH(...) snakehead::shadow::polled_with(__VA_ARGS__)
#endif

// After a call, and after an operation whose failure only the flag shows.
#define SNK_CHECK(line) SNK_REQUIRE(!snakehead::raised(), line)

// After an operation whose own result says it failed (a null place, a false status).
#define SNK_REQUIRE(ok, line)                                                                      \
    do {                                                                                           \
        if (!(ok)) [[unlikely]] {                                                                  \
            SNK_HERE_(line);                                                                       \
            return snk_ret_();                                                                     \
        }                                                                                          \
    } while (0)

// The same in the body of a try whose clause cannot tell an exception from a jump (branch: docs/design/exceptions.md):
// none is made, and the clause's code runs after the guard where its flag is set.
#define SNK_MISSED(ok, flag)                                                                       \
    do {                                                                                           \
        if (!(ok)) {                                                                               \
            flag = true;                                                                           \
            return;                                                                                \
        }                                                                                          \
    } while (0)

// Where no entry is added: after a guard for an exception already pending inside it, after a
// bare raise.
#define SNK_PASS()                                                                                 \
    do {                                                                                           \
        if (snakehead::raised()) [[unlikely]]                                                      \
            return snk_ret_();                                                                     \
    } while (0)

// A safe point: the collector may run here.
#define SNK_GC() snakehead::shadow::safe_point()

// At a loop's back edge (the top of its body) in a function with a frame: KeyboardInterrupt,
// raised by the safe point, is pending.
#define SNK_POLL(line) SNK_REQUIRE(SNK_POLLED(), line)

// The two pairs that stand together most often.
#define SNK_CHECK_GC(line)                                                                         \
    do {                                                                                           \
        SNK_CHECK(line);                                                                           \
        SNK_GC();                                                                                  \
    } while (0)
#define SNK_GC_POLL(line)                                                                          \
    do {                                                                                           \
        SNK_GC();                                                                                  \
        SNK_POLL(line);                                                                            \
    } while (0)

// raise X, raise X from Y: after the object is made. The printer puts an object whose text has a
// comma outside brackets (a template's arguments) in parentheses.
#define SNK_RAISE(object, line)                                                                    \
    do {                                                                                           \
        snakehead::raise(object);                                                                  \
        SNK_HERE_(line);                                                                           \
        return snk_ret_();                                                                         \
    } while (0)

// The tests in a generator's machine, which leaves with the exception (raised_out): after a call; after an
// operation whose result says it failed; where no entry is added; and at a loop's back edge.
#define SNK_LEAVE_REQUIRE(ok, line)                                                                \
    do {                                                                                           \
        if (!(ok)) {                                                                               \
            snakehead::tb_here(&fn_, line);                                                        \
            state = -1;                                                                            \
            return snakehead::raised_out(this);                                                    \
        }                                                                                          \
    } while (0)
#define SNK_LEAVE_CHECK(line) SNK_LEAVE_REQUIRE(!snakehead::raised(), line)
#define SNK_LEAVE_UNLESS_(ok)                                                                      \
    do {                                                                                           \
        if (!(ok)) {                                                                               \
            state = -1;                                                                            \
            return snakehead::raised_out(this);                                                    \
        }                                                                                          \
    } while (0)
#define SNK_LEAVE_PASS() SNK_LEAVE_UNLESS_(!snakehead::raised())
#define SNK_LEAVE_POLL() SNK_LEAVE_UNLESS_(SNK_POLLED())

// try, except, else and finally, and with (snakehead::try_, with_: errors.hpp). Each block is a lambda's body, so a
// `return` in one leaves the block alone: the compiler writes the function's after it.
//
//     SNK_TRY {
//         ...
//     } SNK_EXCEPT(ValueError, e) {                       // except ValueError as e; SNK_EXCEPT(ValueError) without it
//         ...
//     } SNK_EXCEPT_OF(LookupError, (KeyError, IndexError), e) {   // except (KeyError, IndexError) as e: e is a LookupError
//         ...
//     } SNK_ELSE {
//         ...
//     } SNK_FINALLY {
//         ...
//     } SNK_END_TRY                                       // and an exception that is still pending: return
//
// SNK_END_GUARD ends one after which something else is to be done (or nothing may be pending).
#define SNK_BLOCK_ using snk_ret_ [[maybe_unused]] = void;
#define SNK_TRY snakehead::try_(([&] { SNK_BLOCK_
#define SNK_EXCEPT(T, ...) }), snakehead::except<T>([&](T* __VA_ARGS__) { SNK_BLOCK_
#define SNK_EXCEPT_OF(T, classes, ...) }), snakehead::except_as<T, SNK_REM_ classes>([&](T* __VA_ARGS__) { SNK_BLOCK_
#define SNK_ELSE }), snakehead::otherwise([&] { SNK_BLOCK_
#define SNK_FINALLY }), snakehead::finally([&] { SNK_BLOCK_
#define SNK_END_GUARD }));
#define SNK_END_TRY SNK_END_GUARD SNK_PASS();

//     SNK_WITH(manager, 12, T v) {
//         ...
//     } SNK_END_WITH
//
// SNK_WITH_ASKED, where __exit__ may suppress an exception: SNK_SUPPRESSED { } is what is done then.
#define SNK_WITH(manager, line, ...) snakehead::with_(snk_fn_, line, manager, [&](__VA_ARGS__) { SNK_BLOCK_
#define SNK_END_WITH });
#define SNK_WITH_ASKED(manager, line, ...) if (SNK_WITH(manager, line, __VA_ARGS__)
#define SNK_SUPPRESSED }))

// A class's tables for the collector and for reflection: the usual case (no base, no finalizer, and no __eq__, so that
// == of its objects is `is`), and a generator's.
#define SNK_CLASS_TABLES(C, name, module)                                                          \
    const snakehead::GcType C::gc_type{sizeof(C), &snakehead::trace_object<C>, nullptr, false,     \
                                       0, &C::descriptor};                                         \
    SNK_CLASS_DESCRIPTOR_(C, name, module)
// (one whose references are a word each: snakehead::by_words)
#define SNK_CLASS_TABLES_BY_WORDS(C, name, module)                                                 \
    const snakehead::GcType C::gc_type = snakehead::by_words(snakehead::GcType{                    \
        sizeof(C), &snakehead::trace_object<C>, nullptr, false, 0, &C::descriptor});               \
    SNK_CLASS_DESCRIPTOR_(C, name, module)
#define SNK_CLASS_DESCRIPTOR_(C, name, module)                                                     \
    const snakehead::Descriptor C::descriptor{name, nullptr, &C::gc_type, module,                  \
                                              snakehead::type_id(module, name),                    \
                                              snakehead::Kind::Class,                              \
                                              snakehead::DescFlags::identity_eq,                   \
                                              snakehead::object_offset_of<C>}
#define SNK_GENERATOR_TABLES(C, name)                                                              \
    const snakehead::GcType C::gc_type{sizeof(C), &snakehead::trace_object<C>, nullptr, true, 0,   \
                                       &C::descriptor};                                            \
    const snakehead::Descriptor C::descriptor{name, nullptr, &C::gc_type, nullptr, 0,              \
                                              snakehead::Kind::Class, 0,                           \
                                              snakehead::object_offset_of<C>}
