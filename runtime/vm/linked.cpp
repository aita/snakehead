// SPDX-License-Identifier: MIT
// What an executable with the VM is linked with beside the VM (vm_host.hpp's Linked): the build says
// which parts there are, a macro for each, and the others are null. (Not weak symbols, which
// Windows' object files have in another form, if at all.)
//
//   SNAKEHEAD_VM_LINKED_HOST        a program's host glue (`snakehead run` writes it): its natives and classes
//   SNAKEHEAD_VM_LINKED_SYSTEM      the system's functions that stdlib/ calls (system.py writes them)
//   SNAKEHEAD_VM_LINKED_PROGRAM     the glue has the program's image (build(main=...))
//   SNAKEHEAD_VM_LINKED_RUNNER      the glue has the host's function that runs the body (build(runner=...))
//   SNAKEHEAD_VM_LINKED_STACK_LEFT  the platform says how much of the C stack is left (runtime/mcu)
#include <cstddef>
#include <cstdint>

#if defined(SNAKEHEAD_VM_MODULES)
#include "snakehead/gc/gc.hpp"
#include "snakehead/gc/ref.hpp"
import snakehead;
#else
#include "snakehead/snakehead.hpp"
#endif
#include "vm_host.hpp"

#if defined(SNAKEHEAD_VM_LINKED_HOST)
extern const snakehead::vm::host::Entry snakehead_vm_host_natives[];
extern const snakehead::vm::host::Class snakehead_vm_host_classes[];
#endif
#if defined(SNAKEHEAD_VM_LINKED_SYSTEM)
extern const snakehead::vm::host::Entry snakehead_vm_system_natives[];
#endif
#if defined(SNAKEHEAD_VM_LINKED_PROGRAM)
const std::uint8_t* snakehead_vm_program(std::size_t* size);
#endif
#if defined(SNAKEHEAD_VM_LINKED_RUNNER)
int snakehead_vm_runner(void (*body)(), int argc, char** argv);
#endif
#if defined(SNAKEHEAD_VM_LINKED_STACK_LEFT)
extern "C" std::size_t snakehead_stack_left(void);
#endif

namespace snakehead::vm {

extern constinit const host::Linked linked{
#if defined(SNAKEHEAD_VM_LINKED_HOST)
    .natives = snakehead_vm_host_natives,
#endif
#if defined(SNAKEHEAD_VM_LINKED_SYSTEM)
    .system = snakehead_vm_system_natives,
#endif
#if defined(SNAKEHEAD_VM_LINKED_HOST)
    .classes = snakehead_vm_host_classes,
#endif
#if defined(SNAKEHEAD_VM_LINKED_PROGRAM)
    .program = snakehead_vm_program,
#endif
#if defined(SNAKEHEAD_VM_LINKED_RUNNER)
    .runner = snakehead_vm_runner,
#endif
#if defined(SNAKEHEAD_VM_LINKED_STACK_LEFT)
    .stack_left = snakehead_stack_left,
#endif
};

}  // namespace snakehead::vm
