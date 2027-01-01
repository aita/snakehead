// SPDX-License-Identifier: MIT
/* Words of no known kind, for a user of the incremental collector that has some (Snakehead's register VM: its
 * temporaries, and the C++ frames under a nested call of its loop; docs/design/vm-in-programs.md, 4). The collector
 * itself never asks: nothing moves, so a word taken for a reference by mistake keeps an object and does no other harm.
 * Built with SNAKEHEAD_GC_CONSERVATIVE alone (gc.cpp). */
#pragma once

#include <cstdint>

#include "gc.hpp"

namespace snakehead::gc::conservative {

/* Whether p is the address of an object of the current heap: its header's, or its start's where that is a vtable's. */
bool is_object(const void *p) noexcept;
/* The object of the current heap whose address the word is, plain or plus 1 (a big int's word); null: none. */
const Object *object_of(std::uintptr_t word) noexcept;
/* The object of the current heap that has address a in it; null: none. */
const Object *holder_of(std::uintptr_t a) noexcept;
/* Marks what a word in [lo, hi) may refer to: any address in an object, and one past its end. An object of the type
 * `block` (a container's storage, which only its owner traces) has its own words marked as object_of() finds them. */
void mark_range(Tracer &t, const void *lo, const void *hi, const Type *block) noexcept;

/* A whole collection asked for by C++ beneath the register VM's loop, whose references the VM has scanned on the
 * stack; false where none may run. Null until a VM runs. */
inline constinit bool (*collect_beneath)() = nullptr;

}  // namespace snakehead::gc::conservative
