// SPDX-License-Identifier: MIT
// What the stencils (stencils.cpp) and the VM (vm.cpp, through jit.inc) agree on: the layouts a
// stencil reads, as plain structures, and the helpers it calls. jit.inc checks each layout against
// the VM's own type with static_assert, so the stencils need none of the runtime's headers and
// compile in a second (docs/design/jit.md).
#pragma once

#include <cstddef>
#include <cstdint>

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

// An instruction's inline cache (dynamic code): what it learnt of the class it met last. Data, not
// code: the VM fills it while the code stays read-only.
struct Cell {
    const void* cls;       // the objects' type, or null
    std::uint64_t ofs;     // an attribute's place from the object, in bytes
    const void* callee;    // a method's function
    std::uint32_t end, args;   // its registers and its parameters, in bytes
};

// What compiled code answers when it leaves (in rax): the pc to go on from by the interpreter, or
// with `raised_bit` the pc of an instruction that left an exception pending.
constexpr std::uint64_t raised_bit = std::uint64_t{1} << 32;

using Code = std::uint64_t (*)(W* R, F* fr, std::int64_t t, double f);

}  // namespace snakehead::vm::jit
