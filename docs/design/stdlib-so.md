# Standard modules that the register VM has compiled to C++

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built for the register VM on Linux** (2026-12-31). The owner's words: 「標準ライブラリも.soを使うようにして」 (the standard library is to use `.so` files too),
and on which part of it: 「一部を so にして、両方の試験で確かめて / 元のソースが同じなことをある程度保証したい」 (make a part of it an `.so` and check it by the tests in both forms; that both are of the same
source is to be ensured to some extent). What is not named there is **[Proposed]**. For development builds of C++ see [check-cache.md](check-cache.md), section 7.

## 1. What there is

`snakehead run` compiles a program and the standard modules that it uses to one image. Of some modules it now takes compiled C++: `libsnakehead_std.so`, one library for all of
them, made once for each version of Snakehead, of the C++ compiler and of `stdlib/`, and kept in the user's cache. No bytecode of these modules is in the image.

| module | why |
|---|---|
| `re._engine` | the matcher: `re`, and with it `configparser`, `textwrap`, `argparse`, `tomllib`, ... |
| `json._scan` | `json.loads()` where no hook is given |

The table is `Vmgen.Std_so.modules`. What decides is a measurement (section 5): a module whose work is a few long calls gains; one that is called for a moment, whose values are of any type, or that calls back does not.

## 2. How a call crosses

By a native of the VM, as a host's function is called ([microcontroller.md](microcontroller.md), 9.13), and not as a loaded module is ([loading.md](loading.md)): no name is looked up and no
`Any` is made. An argument is the VM's word as it is, so only types cross that both sides hold alike (`Std_so.crosses`): ints, floats, bools, strs, bytes, fixed widths, lists of ints, floats, bools and strs, and an `Any` that is none of the
VM's containers. Another type in a signature that an image uses means that the program takes the module's bytecode.

- **Classes** of such a module (`State`, `Scanner`) are to the VM what a host's are: an object that it holds, whose methods and fields are natives. They derive from nothing, and nothing of the VM's derives from them.
- **A tree of lists and dicts** that the library makes (`json.loads()`) is copied into the VM's form when it is returned, as an `Any` is 16 bytes in C++ and one word in the VM (`word_of_tree`).
- **Exceptions**: the pending exception is one of the thread's, in both. A class of exceptions of the module's own does not leave it: `Scanner` says `failed` where it raised to its caller before.
- **The recursion limit** counts the VM's calls below a call of the library's too (`Below` in `std_entry.hpp`).
- **Tracebacks** have no line of the standard library's in either form, and none of the entries.
- **The collector, threads, Ctrl-C** are the VM's: the library has nothing of the runtime's in it and calls the executable's functions.

`Driver.Std_library` writes a program of its own, a function for each thing that an image may ask for, and compiles it as one whose functions a host calls (`build(register=True)`): so nothing that the analyses find in it rests on who calls.

## 3. The same source

Both forms come from the same files of `stdlib/`. The digest of a module's source and of all standard modules that it imports (as `Syntax.Loaded.source` makes that of a loaded module) is in the library and in each image that calls it.

- `snakehead run` compares them before it compiles the image. Where they differ, or the library cannot be made, the image gets the bytecode. `SNAKEHEAD_LOAD_LOG=1` says so, and why.
- shvm compares them again when it loads the image: a library of other sources is an error there, before anything of the program runs, as that image has no bytecode for the module.
- What the runtime, the compiler and the collector must have in common is a text in both (`Loadable.key` without the compiler's own line), compared as well.

`SNAKEHEAD_VM_STD=0` takes the bytecode. `=image` lets `build --vm` make images that call the library, for the tests; without it, an image has all of its bytecode and runs on any shvm.

## 4. What may differ, and what checks it

The two forms are made of one checked program by two back ends, over one runtime. So what can differ is a fault of a back end's or of the crossing. `tests/std_so_test.py` runs each program of the tests whose image calls the
library in both forms, and wants the same output, exit status and stderr, tracebacks among it, and CPython's output. CPython's own tests of the standard modules (`cpython_lib_test.py`) and those of `re` (`re_test.py --vm`) run in both forms.

Not taken: running a call again as bytecode where the library raised. It would be right only for functions without any effect, which nothing proves.

**Why not all of the library.** The program itself stays on the VM, so there is a border in any case; the more of the library is behind it, the more classes, callbacks and generic containers have to cross, and each is a place where the two may differ. **Code that works on `Any`s** stays bytecode,
where the JIT sees the types that come: only typed modules are in the library.

## 5. Figures

FIGURES

## 6. Not there yet

- Programs that load modules, that have a C++ host, `snakehead test` and the REPL take the bytecode: their VM is built otherwise.
- `build --vm --standalone`: a bundle is one file, and the library would be a second one beside it.
- Windows, macOS and the mini collector.
- The start: `import re` alone takes `run` about half a second, nearly all of it the check of the library's source, which the library does not shorten.
