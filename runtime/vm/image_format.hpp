// SPDX-License-Identifier: MIT
// What an image is made of, by number: the instructions (opcodes.def), the types' tags, the kinds of lists and
// of resumptions (docs/design/microcontroller.md, 3.3). For the VM (vm.cpp) and for the check of an image that
// comes from outside the program (verify.cpp).
#pragma once

#include <cstdint>

namespace snakehead::vm {

enum Op : std::uint8_t {
#define OP(name) name,
#include "opcodes.def"
#undef OP
    op_count
};

// The words that follow an instruction (opcodes.def's "W").
constexpr std::uint32_t words_after(Op op) noexcept
{
    switch (op) {
    case EQT: case ORD: case LFIND: case CMPIF: case CALL: case CALLV: case CALLM: case CALLN: case NOTNONE: case FUNC: case BIND: case BINDV:
    case RESUME: case NEWLIST: case LIN: case DITEMS: case NEWTUP: case TOSTR: case REPR: case TRUTH:
    case NEWEXC: case ISINST: case ECHO: case BOX: case ANYIS: case DYN: case DYN2: case QDYN: case DYNTO:
    case JFEQI: case JFNEI: case JFLTI: case JFLEI: case JFGTI: case JFGEI:
    case JFEQF: case JFNEF: case JFLTF: case JFLEF: case JFGTF: case JFGEF:
    case FORLT: case FORGT:
        return 1;
    case UNBOX:
        return 2;
    default:
        return 0;
    }
}

inline const char* op_name(Op op) noexcept
{
    static const char* const names[] = {
#define OP(name) #name,
#include "opcodes.def"
#undef OP
    };
    return names[op];
}

// What a list keeps its elements as
enum ListKind : std::uint8_t { K_W, K_I, K_F, K_B, K_R, K_I8, K_U8, K_I16, K_U16, K_I32, K_U32, K_F32 };

enum TypeTag : std::uint8_t { T_INT, T_FLOAT, T_BOOL, T_NONE, T_STR, T_LIST, T_DICT, T_CLASS, T_OPT, T_TUPLE, T_EXC, T_GEN, T_FUNC, T_ANY,
                              T_TUPOF,  // tuple[T, ...]: a list of its items (a), shown and compared as a tuple
                              T_ENUM,   // an enum's member (an int: its position): a its name's const, b its kind (0
                                        // Enum, 1 IntEnum, 2 StrEnum; 16: its values strs, else ints), items its
                                        // members' name and value consts
                              T_VIEW,   // a typed dict's keys(), values() or items() view (b: 0, 1, 2), an object of
                                        // one word, the dict (of type a): read as the dict is now
                              T_TYPE,   // a type object: its Descriptor's address (static, or of the image's
                                        // classes: no heap object)
                              T_KIND = 19, // only ANYIS's: any dict (a: 0), set (1) or frozenset (2), of
                                        // whatever types (18: in the image, an Any with its members)
                              T_UNION = 21,   // only a parameter's: a union, items its members' types
                              T_PROTOCOL, // only a parameter's: a Protocol, a its name's const, items its
                                        // members (a field: its name's const, 0, its type + 1; a method: its
                                        // name's, 1 + its parameters, its result's type + 1, then theirs; a
                                        // property: its name's, 2^31, its type + 1)
                              T_TAGGED   // a dict of dynamic code that typed code holds, its keys and values Anys, by
                                        // the types that its hint gives them (a, b): only an Any's member, or a
                                        // parameter's (docs/design/typed-tables.md)
};

// DYNTO's C: a snakehead::dyn::Given, or this: what a dict or a set of typed code holds, which typed code put there, is
// only read
constexpr std::uint32_t given_held = 5;

// How a generator was resumed (RESUME's mode word): what its yield, its end or an exception
// leaving it gives the resumer.
enum ResumeMode : std::uint8_t {
    M_NEXT,    // next(g): the value; at the end StopIteration
    M_FOR,     // a for loop, next(g, d), yield from: the value and R[A+1] = 0; at the end
               // R[A] = the return value and R[A+1] = 1
    M_SEND,    // g.send(v): as next
    M_THROW,   // g.throw(e): e raised where it is suspended, then as next
    M_CLOSE,   // g.close(): GeneratorExit raised there; its end or GeneratorExit: None;
               // a yield: RuntimeError
    M_DROP,    // a for loop letting go of it (break, return, an exception): as close, but an
               // exception or a yield is reported as ignored and dropped, as CPython does
    M_FORANY,  // a for loop of dynamic code (dynamic.inc, DynIter): as M_FOR, the value yielded
               // boxed as an Any by what the generator function yields
    M_FORTHROW,  // yield from passing on what was thrown into it: e raised where the generator
                 // it delegates to is suspended, then as M_FOR
    M_BOXRET,  // not a generator's: a call dynamic code made in the loop (DYN), its result
               // boxed as an Any by the function's return type
};

}  // namespace snakehead::vm
