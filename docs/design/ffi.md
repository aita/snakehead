# snakehead.ffi in the register VM: what it would take

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md). What
`snakehead.ffi` is, on the C++ path, is in [docs/hosts.md](../hosts.md).

**Status: proposed** (checked 2026-12-25). `snakehead vm` refuses a program that calls a C function or makes a cdata, and
names the place ("not supported by the VM yet").

**What is there.** A C function is a host function to the checker, so its call is one in the HIR, and the
VM has a way to call those: `snakehead vm` writes the C++ glue of the host functions a program uses, and
`shvm` is built with it (`Host_glue`, `runtime/vm/vm_host.hpp`). A cdata is a heap object of the
runtime's, which the VM can hold in a register as it holds a host object. The mini collector, which the
VM uses, pins what a cdata points into.

**What is missing**, with the program's glue (way A):

1. *The C functions.* The glue has to hold what `Lower.Ffi_cpp` writes into an importing module: each
   library's and symbol's lookup, the wrappers, the C types' constants. `runtime/vm/build.py` has to
   compile the C translation unit (`Ffi.c_unit`) and link it as `snakehead build` does. Functions of
   numbers alone need no more.
2. *The operations of a cdata*: about 40 functions of `ffi.hpp`, most of them templates over a C type
   (`item<int>`, `new_item<T>`, `field<T, L, K>`). One native for each instantiation the program uses,
   written by the glue from the call's own C++ name and its arguments' types, as for a host function.
3. *A struct bound to a name* (`o = p[i]`), which the C++ path keeps as a view of two words
   (`Cdata_views`): the VM leaves that pass out, and `o` is a cdata.
4. *Callbacks.* C calls a function of the image: the glue sets the C unit's pointer to one that enters
   the VM, as a function value given to a host does, under a host entry of its own.
5. *Any, and dynamic code*: a cdata in an Any is refused on the C++ path too.

**A prebuilt `shvm`** (way B: the REPL, an image sent to a device or to a shipped program) cannot be
built with a program's glue. On a desktop the C translation unit could be a shared library beside the
image, as cffi's extension module is beside a program: it would export one function of one C type per
C function, `void call(const uint64_t *args, uint64_t *result)`, and the structs' layouts. The VM would
then need one set of about 40 natives that go by the `CType` at run time, and no libffi. The image
would carry the C types. A device has no shared libraries: way A is the only one there.

**Sandbox.** An image that may call any C function is no sandbox: a VM that runs code it does not trust
refuses an image with C functions when it loads it, whichever way they are called.

**Proposal.** Way A, 1 first (it makes programs that only call functions of numbers run), then 2 and 3
together, then 4. Way B only when the REPL is to have `snakehead.ffi`: its natives by `CType` could then
serve A as well, for smaller glue, at a switch on the C type for each access.

**Open.** Whether a program that uses `snakehead.ffi` is wanted on the VM at all, where the C++ path has it;
the cost of a call, which is not measured; the size of the glue on a microcontroller.
