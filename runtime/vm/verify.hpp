// SPDX-License-Identifier: MIT
// The check of an image that comes from outside the program (verify.cpp), where the VM is built to load
// modules (SNAKEHEAD_VM_LOADING). It takes nothing from the runtime's headers: verify.cpp is compiled with C++
// exceptions, and the runtime, which may be a C++ module, without.
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace snakehead::vm {

// The dynamic operations, as snakehead::dyn::Op numbers them (loading.inc compares the two)
#define SNAKEHEAD_DYN_OPS(X) \
    X(Add) X(Sub) X(Mul) X(MatMul) X(TrueDiv) X(FloorDiv) X(Mod) X(Pow) X(LShift) X(RShift) X(And) X(Or) X(Xor) \
    X(Eq) X(Ne) X(Lt) X(Le) X(Gt) X(Ge) X(Contains) X(NotContains) X(Is) X(IsNot) \
    X(Neg) X(Pos) X(Invert) X(Abs) X(Truth) X(Len) X(Str) X(Repr) X(Int) X(Float) \
    X(Format) X(GetAttr) X(SetAttr) X(CallMethod) X(Call) X(GetItem) X(SetItem) X(AsList) X(BoxList) X(Next) X(Iter) X(GetSlice) X(SetSlice) \
    X(DelItem) X(DelSlice) X(Unpack) X(Builtin) \
    X(IAdd) X(ISub) X(IMul) X(IMatMul) X(ITrueDiv) X(IFloorDiv) X(IMod) X(IPow) X(ILShift) X(IRShift) X(IAnd) X(IOr) X(IXor) X(Count)
enum class CheckedOp : std::uint8_t {
#define X(name) name,
    SNAKEHEAD_DYN_OPS(X)
#undef X
};
// How many ways a list may be given to typed code (snakehead::dyn::Given)
constexpr std::uint32_t given_ways = 5;

// What the check asks of the runtime
struct Known {
    // the exception class of that name, and whether the VM can make one; null: there is none
    const void* (*exception)(std::string_view name, bool* makes);
    bool (*subtype)(const void* a, const void* b);   // of two of them
    bool (*type)(std::string_view name);             // whether a built-in type has that name
};

// Why the image may not be loaded as the module (or the package) `name`; empty: it may.
// unreached: gets where the words are, in bytes from the image's start, of the instructions that no run comes to. The
// check says nothing of those, and the JIT compiles a function whole: the loader writes NOPs over them.
std::string verify_image(const std::uint8_t* bytes, std::size_t size, const std::string& name, const Known& known, std::vector<std::size_t>* unreached = nullptr);

}  // namespace snakehead::vm
