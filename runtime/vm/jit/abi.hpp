// SPDX-License-Identifier: MIT
// What the stencils (stencils.cpp) and the VM (vm.cpp, through jit.inc) agree on: the layouts a
// stencil reads, as plain structures, and the helpers it calls. jit.inc checks each layout against
// the VM's own type with static_assert, so the stencils need none of the runtime's headers and
// compile in a second (docs/design/jit.md).
#pragma once

#if __STDC_HOSTED__
#include <cstddef>
#include <cstdint>
#else   // (the stencils: always for Linux, whose C++ library a Mac does not have; clang's own headers are enough)
#include <stddef.h>
#include <stdint.h>
namespace std {
using ::int32_t, ::int64_t, ::size_t, ::uint8_t, ::uint16_t, ::uint32_t, ::uint64_t, ::uintptr_t;
}
#endif

namespace snakehead::vm::jit {

union W {
    std::int64_t i;
    std::uint64_t u;
    double f;
    void* p;
};

// vm.cpp's Frame
struct F {
    const void* fn;
    const std::uint32_t* ip;
    W* base;
    std::uint16_t ret;
    std::uint8_t mode;
    void* gen;
    void* jret;   // where a RET of this frame goes on in the caller's compiled code (null: by the interpreter)
};

// a ListObject<T>: its HeapVec's block, count and capacity (private there: checked when the JIT
// starts, on a list)
struct L {
    const void* type;
    void* data;
    std::size_t size;
    std::size_t capacity;
};

// an iterator of dynamic code (DynIter), as far as a step over a list reads it
struct Walk {
    const void* type;
    W src, count;
    std::int64_t index, stop, step;
    std::int32_t kind, mode;
    bool back;
};
constexpr std::int32_t walks_sequence = 0;   // DI_SEQ

// a function value (FnObj); what it captured follows
struct Fn {
    const void* type;
    const void* fn;
    void* self;
    std::uint32_t captures;
    const void* wraps;
    const void* attrs;
    const void* typed;
    bool loose;
};

// where a bytes' items begin: after its type, its size and its hash (BytesObject; jit.inc compares)
inline constexpr int bytes_head = 24;

struct TupleHead {
    const void* type;
    std::uint32_t n;   // its items
};

// A method a call of dynamic code goes to, for objects of one class. Never changed once made but for `cls` (hides), and one for
// a class and a function (jit.inc: target_of): a cell takes another in one store.
struct Target {
    const void* cls;       // the objects' type; with `converts` in it where the arguments are converted at the call (h_convert):
                           // so the first test never finds it, and the cold code does
    const void* callee;    // the function
    std::uint32_t end, args;   // its registers and its parameters, in bytes
    std::uint32_t mode;        // the frame's mode where Frame has it, beside `ret`: its result is made an Any (M_BOXRET), or 0
};
constexpr std::uintptr_t converts = 1;
// An instruction's inline cache (dynamic code): what it learnt of the first classes it met. Data, not
// code: the VM fills it while the code stays read-only. One word a class, so that a thread that reads it
// finds a class and what belongs to it, never halves of two. The instruction's own code compares the first;
// the others are asked in the cold code (ATTR_MORE and its like).
constexpr int ways = 4;
struct Cell {
    // the class's type (its low 48 bits) and in the high 16 an attribute's place in the object, in words, or nothing (==);
    // 0: none. An attribute that takes more than the place has other_way in the low bits, so that the first test
    // never finds it, and above them the field's number, a Boxes less 1 << how_shift and `recorded`
    std::uint64_t place[ways];
};
constexpr std::uint64_t other_way = 1;
constexpr int how_shift = 8;
constexpr std::uint32_t recorded = 1 << 10;   // the class records its fields' writes: the field's bit says whether it is set
struct CallCell {
    const Target* target[ways];    // a method's, never null (a target of no class at first)
};

// A loop's head, where the trial of MIR's JIT is on (mir.inc): its count and its code. Data, as a cell is.
struct Loop {
    std::int64_t left;       // the rounds left before the compiler is asked; negative: ask, or run `code`
    const void* code;        // its own code (null: none)
    std::int64_t fails;      // how often that code may still leave by a guard
};
// Where a page of the heap has its cells and which of them are taken (gc.hpp, PageHeader)
constexpr std::size_t gc_page_header = 1584, gc_page_alloc = 40;

// How a function's result becomes the Any that dynamic code expects, by its return type
enum Boxes : std::uint8_t { box_int_ = 1, box_bool_, box_float_, box_same, box_asked };   // (box_asked: by the VM's function)

// What compiled code answers when it leaves (in rax): the pc to go on from by the interpreter, or
// with `raised_bit` the pc of an instruction that left an exception pending.
constexpr std::uint64_t raised_bit = std::uint64_t{1} << 32;
// ... and what the code of a whole function answers that came to its end: the result is in its register 0
constexpr std::uint64_t unit_done = std::uint64_t{1} << 34;

using Code = std::uint64_t (*)(W* R, F* fr, std::int64_t t, double f);

}  // namespace snakehead::vm::jit
