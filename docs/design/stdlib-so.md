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

`Driver.Std_library` writes a program of its own, a function for each thing that an image may ask for, and compiles it as one whose functions a host calls (`[exports]` of all of it): so nothing that the analyses find in it rests on who calls.

## 3. The same source

Both forms come from the same files of `stdlib/`. The digest of a module's source and of all standard modules that it imports (as `Syntax.Loaded.source` makes that of a loaded module) is in the library and in each image that calls it.

- `snakehead run` compares them before it compiles the image. Where they differ, or the library cannot be made, the image gets the bytecode. `SNAKEHEAD_LOAD_LOG=1` says so, and why.
- shvm compares them again when it loads the image: a library of other sources is an error there, before anything of the program runs, as that image has no bytecode for the module.
- What the runtime, the compiler and the collector must have in common is a text in both (`Loadable.key` without the compiler's own line), compared as well.

`SNAKEHEAD_VM_STD=0` takes the bytecode. `=image` lets `build --vm` make images that call the library, for the tests; without it, an image has all of its bytecode and runs on any shvm.

**Packaged with a VM.** shvm looks for `libsnakehead_std.so` beside itself, and `snakehead run` takes the one beside a VM that it did not build (`SNAKEHEAD_SHVM`, a release's) if the text of the key is in both and the sources are the compiler's. So a package needs no C++ compiler where it is used:

```bash
snakehead build --lib '<vm-library>' -o DIR/libsnakehead_std.so      # and DIR/std_key.cpp, the unit that the VM has to have
python runtime/vm/build.py --ship --loading --std-key DIR/std_key.cpp -o VM
strip --strip-debug DIR/libsnakehead_std.so                          # 0.7 MB; put it beside shvm
```

All with one clang on one machine. `SNAKEHEAD_LOAD_LOG=1` tells whether it is used: shvm names the library that it opened, and `snakehead run` says why it took the bytecode. A link to shvm is followed: the library lies beside the file itself.
An image that calls the library has no bytecode for these modules and is an error on a VM without it. Only `run` makes such images (`build/bytecode/`), so those are not for another machine; `build --vm` and `--standalone` have all of the bytecode. The library needs nothing of the system but the C library.

## 4. What may differ, and what checks it

The two forms are made of one checked program by two back ends, over one runtime. So what can differ is a fault of a back end's or of the crossing. `tests/std_so_test.py` runs each program of the tests whose image calls the
library in both forms, and wants the same output, exit status and stderr, tracebacks among it, and CPython's output. CPython's own tests of the standard modules (`cpython_lib_test.py`) and those of `re` (`re_test.py --vm`) run in both forms.

Not taken: running a call again as bytecode where the library raised. It would be right only for functions without any effect, which nothing proves.

**Why not all of the library.** The program itself stays on the VM, so there is a border in any case; the more of the library is behind it, the more classes, callbacks and generic containers have to cross, and each is a place where the two may differ. **Code that works on `Any`s** stays bytecode,
where the JIT sees the types that come: only typed modules are in the library.

## 5. Figures

**Measured** (2026-12-31, 4 cores of a cloud machine that others use too, clang 18, on one CPU by turns, the best of four runs), in µs:

| | bytecode, JIT | library | CPython 3.14 | compiled to C++, `--release` |
|---|---:|---:|---:|---:|
| `re.findall`, 6 KB | 218 | 40 | 94 | 27 |
| `re.sub`, 6 KB | 260 | 92 | 110 | 39 |
| a short `match` | 0.68 | 0.52 | 0.16 | 0.08 |
| `json.loads`, 17 KB | 510 | 187 | 129 | 71 |
| `re.compile`; `json.dumps` | | as before | | |

- **What rests on `re`** gains by its share: `configparser` 394 to 258 µs, `tomllib.loads` 929 to 782, `argparse` 90 to 86. No other operation of `bench/stdlib/b_text.py` changed by more than 4%.
- **A crossing** costs less than a call of the VM's own: 2 to 7 ns with an int, a str or a list, where a call of a small function in bytecode costs 5 to 24 (of a host's function linked into shvm; the JIT calls one of a shared library, which lies further away,
  through a helper, and that was not measured apart). By name and with `Any`s, as a loaded module is called, it is 119.
- **The library**: 9 seconds to make, once; 0.55 MB of code, 0.17 with `re._engine` alone.
- **Left as bytecode, by measurement**: `json.dumps()` of ints or of a small dict is as fast in both, before its values would be copied; the rest of `bench/stdlib` is 1 to 5 times C++'s time on the VM, mostly in short calls.

**Development builds of C++ do not get a library of this kind.** Linking is 0.09 of the 3.7 seconds of a second build with `re` and `json`, and that is all that a shared library would save: the objects are shared by all programs already ([check-cache.md](check-cache.md), section 7).
What was slow there was the code, which is not optimised. So `re._parser`, `re._compiler`, `json._scan` and `json._encode` are compiled as `re._engine` was (`Stdmods.engines`, `-O1`): `re.compile` 79 to 14 µs, `json.loads` 1,170 to 340, `json.dumps` of 1,000 ints 480 to 230. The first build on a machine that uses
`json` takes 3.4 s for 1.5, one with both 9.2 for 7.7. All of the shared library so was tried and not taken: a first build with `pathlib` took 15.5 s for 5.6.

## 6. Not there yet

- Programs that load modules, that have a C++ host, `snakehead test` and the REPL take the bytecode: their VM is built otherwise.
- `build --vm --standalone`: a bundle is one file, and the library would be a second one beside it.
- Windows, macOS and the mini collector.
- The start: `import re` alone takes `run` about half a second, nearly all of it the check of the library's source, which the library does not shorten.
- **More modules**, which comes after 0.5. Of those left, `base64` is the first to look at (`b32` and others take 3 to 8 times C++'s time on the VM). Its arguments are of several types, `bytes | bytearray`,
  so the calls into the library have to take such a union first.
