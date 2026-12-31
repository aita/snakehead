# One bytecode for both language modes?

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: [Decided], a module keeps the mode of its build; nothing built** (2026-12-30). It answers the owner's question on section 9 of [types-and-options.md](types-and-options.md) (*TO* below), which had the REPL build an image again from its tree where the two modes differed:
「バイトコードは共通にできない？」, and the instruction 「共通化を調べて、だめならモジュールのビルドに合わせる」. The answer is no, so the second half of that line decides it. TO's section 9 says so now; "TO 9 as it stood" below is the form before. Points 1 and 2 of section 7 are **[Decided]** too, and its point 3 is **[Proposed]**.

Marks: **measured** (for this page, section 9 says how), **read** (in the code at `b3a50e65`), *est.* (a guess). Pages without a link are on other branches.

## 1. In short

**No. So a module runs in the mode it was built in, in the REPL as everywhere [Decided].**

- **It can be done in one way only: with the `cpython` code.** Code that is right for any value is right for a `snakehead` module too, once its literals are marked and its hints are tested at the border. The reverse is not so: typed code has dropped what the other mode needs.
- **The price falls on `snakehead` modules, which gain nothing by it.** On the VM they would take **2.3 times as long**, with the JIT and without (geometric mean of 14 programs; from the same time up to 7 times), and up to 28 times where ints are longer than 48 bits (**measured**). Boards pay too, and never have a REPL of the other mode.
- **"A typed instruction that falls back when it meets something else" is that same form**, not a cheaper one. An int in a register is a bare word today; nothing tells it from an address. To be able to ask, every value has to carry its type, and then nothing is left of the typed form but a guess about which type comes first.
- **What the choice gives up is small and already accepted in two places**: the standard library keeps its modes in the REPL (TO 12, line 15), and so does every module that a program loads (TO 8). With this it is one rule without exceptions, images carry no tree, and the REPL needs no second lowering.
- **What it costs the user**: at a `cpython` prompt, a `snakehead` module refuses a value that its hints refuse. The one case that would be met daily is an int for a `float`, `geometry.area(2)`: there the literal is converted (section 7).

## 2. What the one code would have to be

The two modes ask for different things at the same place in the text (TO 5, 6, 8):

| | `snakehead` | `cpython` | in one code |
|---|---|---|---|
| a value in a register | known when compiling | anything | the value says what it is |
| `x: float = 0` | `0.0` | `0` | a mark at the constant |
| a misfit from outside | `TypeError` | runs on, as CPython | a test that is asked in one mode |
| a text that is no `snakehead` program | the build fails | accepted | a flag: "passes" or the errors |

So it would be the `cpython` module's code, with a table beside it: hints for a parameter and a result, the marks of literals, whether the text passed. Four of the points asked about are then settled easily, and two are not.

## 3. Point by point

| Point | What there is (**read**) | Shared? |
|---|---|---|
| **Typed instructions with a way back** | An `int` is twice its value, or the address of a big one plus 1; a `float` is its 64 bits; an object its address. No tag. `ADDI` on a str's address adds. The verifier and the compiler's types are what keeps it right | **Only by giving up bare words**: every register, field, item and global becomes an `Any` (a NaN box, [microcontroller.md](microcontroller.md), 9.7), and `ADDI` is then `DYN2 Add` with ints asked first, which is what the JIT's `DADD` is already |
| **Types and the check's result beside the code** | Images have types of registers, parameters, results and fields | **Yes, and cheap.** As hints they choose a guard. The result of the check is a flag, and its errors can be kept |
| **The mark for `0` and `0.0`** | An int literal at a float is `LOADI` and `I2F`, or a float constant | **Mostly.** One mark at each such constant, applied when the image is loaded. It fails where one function has several types: `t = 0; for x in xs: t += x` without hints is one body for `list[int]` and `list[float]` in the shared code, and the literal is a float in one of the two. Such a function keeps a copy for each, or passes the answer along |
| **A method by its slot** | `CALLV` takes slot *n* of the object's class | **No.** The object may be of any class, and in `cpython` code `C.m = f` must be seen. A look-up by name with a cache; the JIT's `DCALL` is that. (A loaded module's functions and classes cannot be replaced from outside today, [loading.md](loading.md), 9) |
| **The shape of a class** | Fields at a fixed place, of a type; a dictionary beside it for names that no class declares | **The places yes, the types no.** Each field is a boxed word and each access has a cache. `Box[int]` and `Box[str]` are two classes with two sets of methods in typed code and one class in CPython |
| **How an int is held** | A register or a list has 63 bits in place, then a big int | **No.** An `Any` has 48 bits, and a longer int is an object on the heap. Hashes, random numbers and masks of 64 bits live there |
| **Lists and dicts** | `list[int]` is bare words, with an instruction for each kind | **Only as lists of `Any`**, or with the kind asked at each access. A `snakehead` list that refuses a misfit at the store then needs its type in the object, as today |
| **Fixed widths** | `i32` wraps | No, but they need not: a `cpython` module that has one fails its build (TO 7) |

**What typed code has already thrown away** (**measured** on small programs). This is why the shared code cannot be the typed one with something added when it is loaded:

- **Branches.** `if isinstance(x, int): ... elif isinstance(x, str): ... else: print("neither")` with `x: int | str`: the image has no `else`, and does not ask the second question. Run as it is with `1.5`, it would answer as for a str, where CPython prints `neither`.
- **The general body.** A function without hints that is called with ints and with strs is there twice, `first[int]` and `first[str]`, and there is none for a tuple.
- **Functions that nothing calls** are not compiled, but `cpython` must have them.
- **Which method was meant.** `d.get` is a native found when compiling (585 natives, `bytecode-aot.md`). Each would need its way back to a name.

## 4. What it costs

### 4.1 Speed

The same source in both forms on today's VM. **Shared** is what `build --lib --vm` writes, the existing form for callers that are not known. **Locals inferred** is a better one: hints off, called with ints, floats and strs, so that parameters are open and inference types the rest. Milliseconds, the fastest of 9:

| | interpreter: typed | locals inferred | shared | ratio | JIT: typed | locals inferred | shared | ratio |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| fib | 25.0 | 30.1 | 30.1 | 1.2 | 8.1 | 11.2 | 11.2 | 1.4 |
| float_loop | 39.0 | 39.1 | 37.8 | 1.0 | 17.5 | 17.4 | 17.4 | 1.0 |
| int_loop | 63.4 | 65.7 | 65.8 | 1.0 | 19.9 | 19.7 | 17.8 | 0.9 |
| sieve | 73.8 | 243.4 | 258.9 | 3.5 | 34.0 | 240.9 | 236.9 | 7.0 |
| matmul | 17.1 | 21.7 | 86.1 | 5.0 | 7.8 | 10.9 | 22.3 | 2.9 |
| words | 25.8 | 27.3 | 71.2 | 2.8 | 21.1 | 23.2 | 59.5 | 2.8 |
| objects | 48.0 | 77.9 | 103.5 | 2.2 | 19.0 | 35.0 | 42.0 | 2.2 |
| lcg | 9.3 | 9.3 | 9.5 | 1.0 | 3.1 | 3.1 | 3.2 | 1.0 |
| bodies | 22.6 | 40.0 | 55.4 | 2.5 | 7.9 | 11.8 | 26.9 | 3.4 |
| table | 19.9 | 20.0 | 46.8 | 2.4 | 17.3 | 17.0 | 38.8 | 2.2 |
| tokens | 30.3 | 29.6 | 129.3 | 4.3 | 25.6 | 25.1 | 131.9 | 5.2 |
| nbody | 71.8 | 356.1 | 424.5 | 5.9 | 22.2 | 97.9 | 101.1 | 4.6 |
| bintrees | 71.6 | 202.3 | 147.3 | 2.1 | 31.0 | 98.1 | 36.8 | 1.2 |
| aobench | 39.6 | | 178.3 | 4.5 | 16.9 | | 76.0 | 4.5 |
| **geometric mean, 14** | | | | **2.4** | | | | **2.3** |
| the first 13: locals inferred / typed | | 1.5 | | | | 1.6 | | |

- **The three at 1.0** are inner loops over local numbers, which general code already has twice, once typed behind a test ([dynamic-speed.md](dynamic-speed.md), 5). So this trick is in the figures; it does not reach fields, items, calls and results.
- **Part of the gap is work that dynamic code lacks**, and will shrink: `claude/05-any-lists` takes a `for` over such a list from 13.3 to 3.0 ns an item. Its own figures still leave 1.2 to 1.9 times between a list of `Any`s and a typed one in most loops, 3 for `%` of floats.
- **The floor.** To see what the *tests alone* cost, without the runtime behind them: a small interpreter written for this page, the same hand-made instructions on bare words, on boxes with "test, else the general way", and with one instruction for all types.

| ms, the fastest of 9 | bare words, as today | typed instruction, test, way back | one general instruction |
|---|---:|---:|---:|
| fib | 9.0 | 8.8 (0.97) | 9.0 (1.00) |
| int loop | 20.8 | 27.8 (1.34) | 25.0 (1.20) |
| float loop | 23.6 | 27.8 (1.18) | 34.6 (1.47) |
| list items | 22.8 | 30.4 (1.34) | 28.1 (1.24) |
| fields, with a cache | 24.1 | 38.0 (1.58) | 33.2 (1.37) |
| **geometric mean** | | **1.26** | **1.24** |

**So a quarter is lost to an interpreter even if everything around it were perfect**, and typed instructions that can go back are no faster than general ones that ask the usual type first. A machine-code tier can move tests out of loops; today's JIT works by the instruction and cannot.

**Ints past 48 bits**: a hash of 58 bits kept in a field and returned by a method, 400,000 rounds:

| ms | interpreter: typed | shared | JIT: typed | shared |
|---|---:|---:|---:|---:|
| all values long | 19.1 | 185.1 (**9.7**) | 6.1 | 168.3 (**28**) |
| kept short, but a sum on the way is long | 22.3 | 169.7 (7.6) | 7.4 | 105.9 (14) |

This is the box itself and not something to be tuned. A word of 64 bits cannot hold 63 bits of int and say that it is one, beside a float. Tagging ints in the lowest bit, as `int` does, would box floats in their place.

### 4.2 Size

| | typed | shared | |
|---|---:|---:|---|
| 757 ordinary programs of the tests that compile both ways, images | 6.11 MB | 7.60 MB | 1.24 times |
| instructions alone, five of the benchmark files | | | 1.4 to 1.8 times |
| 303 programs that import nothing, bytes a line of source | 86 | 100 | |

A tree is some 71 bytes a line (`check-cache.md`, 2.2: 0.12 MB for `json`'s 1,685 lines, by OCaml's `Marshal`). So the image of TO 9 as it stood would be about 1.8 times today's, and one with both codes about 2.2 times (*est.*, from these). For a board the size counts, and 256 registers a function: three of the test programs exceed that only in the shared form.

### 4.3 Results

The same 757 programs, both forms run: **688 give the same output, 69 do not.** Of the 69, 41 are refused by the check of loaded modules, which does not know their natives yet, 8 end in an error, and 20 print something else. I did not follow up all of those 28. Seen among them: missing dynamic operations (`append` of an exception's notes, `range()` past 64 bits),
fixed widths that no longer wrap, `Stack[int]` that cannot be subscripted, iterators closed at another moment. A further 344 programs do not compile as a loaded module, most for want of an import that it may not have.

So general code is near to right for `snakehead` texts. Meaning is not what stops it. (These programs print what CPython prints, so they say nothing about the literal of section 2.)

### 4.4 The size of the work (*est.*)

| | |
|---|---|
| the shared form as the only one: literal marks, tests at the border by mode, copies for functions with several types, natives and operations that dynamic code lacks | 2,000 to 4,000 lines |
| what it would let go: the typed instructions in the VM, the check and the JIT | a large part of `vm.cpp`, `verify.cpp` and the 3,900 lines of `runtime/vm/jit`; only if boards and `snakehead` programs on the VM accept 4.1 |
| getting the speed back: a record of types, guards and versions of blocks, compiled by MIR | the optimising JIT, 0.6 or later, x86-64 first, never on boards |

## 5. What it does to the parts

- **The interpreter.** 4.1. Boards and iOS have nothing else.
- **Today's JIT.** Its dynamic stencils are what the shared form would run on, so nothing is new and nothing is gained: the ratio stays 2.3.
- **MIR.** A trial of guards says (`mir-any.md`): worth it for `Any`s, not for typed ints, whose types need no guard. A shared form makes every module the first case: a record has to be gathered, each guard needs its exit, and a list whose items are mixed gains nothing. **Ahead of time by MIR is not touched**: it starts from the HIR (`ir-layers.md`, decided).
- **A program in C++ that loads modules** ([vm-in-programs.md](vm-in-programs.md)). Each image keeps its mode there (TO 9), so sharing serves nothing, and it closes a door: lists of ints, strs and objects are the same objects on both sides, while an `Any` is 16 bytes in C++ and a word in the VM. The planned call that passes ints, floats and objects as they are ([jit.md](jit.md), 9.6) needs a module that
  holds them so.
- **What is shared already**, and stays: the format, the instructions, the natives, the check, the JIT and the collector. One VM runs modules of both modes side by side. Only the *content* is by mode, as two languages would have it.

## 6. The ways, side by side

| | | The REPL's requirement (TO 12, line 7) | Price | |
|---|---|---|---|---|
| **S1** | one content, general, for both modes | met, but for literals in functions of several types | 2.3 times the time of `snakehead` modules on the VM, 1.24 times the size | no |
| **S2** | typed instructions with a way back, on boxed values | the same | 1.26 at the very best in an interpreter; ints of 48 bits. It is S1 with another order of tests | no |
| **S3** | typed code turned into general code when the image is loaded | not met: section 3, what is thrown away | a table for 585 natives and most of the 157 instructions, in C++ | no |
| **S4** | both codes in an image, one chosen at import | met for a `snakehead` image at a `cpython` prompt, which is the usual case, and without the compiler; the reverse needs the check | every image 2.2 times as large | no; better than the tree if the requirement is wanted after all |
| **S5** | the tree in the image, lowered again (TO 9 as it stood) | met | 1.8 times the size; the compiler; 30 to 50 ms for a module of 50 to 140 lines (**measured**, `build --lib --vm` from source, the process's start included); two results for one image | no |
| **B** | **a module keeps the mode it was built in** | **given up** for built modules | `TypeError`s of a `snakehead` module at a `cpython` prompt | **decided** |

## 7. Decided: B, the mode it was built in

**The rule**: *a module has one mode, wherever it runs.* The REPL's mode is that of what is typed. Between the two is TO 8's border, as between any two modules.

| Image | Prompt | What happens |
|---|---|---|
| the prompt's mode | | the image's code as it is |
| `snakehead` | `cpython` | the image's code as it is. Its functions refuse what their hints refuse, a `TypeError` that names the parameter; its lists refuse a misfit. What it gives back is used freely |
| `cpython` | `snakehead` | the image's code as it is; it is never checked as `snakehead`, so **the import no longer fails**. A result has the type of its hint and is tested as it comes back; without a hint it is an `Any`, which the prompt narrows |

**What got simpler in TO**: P2 holds without "the REPL is the one place"; the four rows about rebuilding, the `ImportError`s for an image without a tree or of a text that does not pass, and the exception for the standard library all go; an image has no tree (`check-cache.md`'s H1 stays in the compiler's cache alone); the REPL needs no second code beside an image.

**What the user loses**: trying a `snakehead` module with values that it was not written for. The way to do that is to build the source as `cpython`, where its text does not say `mode=snakehead`.

**Three things to settle with it** (1 and 2 were TO 13's questions 10 and 11, now decided):

1. **A module found as source, not as an image, that says no mode.** There the REPL is what builds it, and TO 5.2 has the order already: the file, the project file, `--mode`, whose default in the REPL is `cpython`. **[Decided]** A source that the REPL imports directly and that says no mode is taken in the REPL's mode. A script without hints can then be imported at a `cpython` prompt as in CPython, which keeps most of line 7. The other answer, `snakehead` as in
   `run`, gives a file one mode in both, but refuses such scripts at a prompt that is there for them.
2. **An int for a `float`.** `geometry.area(2)` at a `cpython` prompt is a `TypeError` by TO 6 ("at a border there is no literal"), and mypy and CPython both take it. **[Decided]** Where the compiler knows the callee and its parameter is a `float`, an integer *literal* that a `cpython` caller gives it is converted to a `float`, since the place is the `snakehead` module's; `n = 2; area(n)` stays a `TypeError` that says to write
   `float(n)`. This holds for any `cpython` module that calls a `snakehead` one, not at the prompt alone, and it is needed for the standard library's `float` parameters whatever is chosen here. It is an exception to the policy of line 10 (「互換は 0 のまま」).
3. **To see which it is.** The `TypeError` says that the module is `snakehead`, and the REPL shows a module's mode when asked. Without that the rule is right and puzzling.

**What would turn this round**: that running `snakehead` modules freely at the prompt matters more than the size of images. Then S4 for `snakehead` images, not S1: only the size is paid, and only where it is asked for (an option of the build).

## 8. What would change elsewhere


- **types-and-options.md**: changed with this page (1, P2, 9, 10.2, 12, 13, 14). The decisions on the literal and on sources are in its 1, 5, 6 and 9.
- **`check-cache.md`** (`claude/05-check-cache`): changed too. Its section 3 has H1 in no image, and its section 8 a loaded module that keeps its mode in the REPL.

## 9. How it was measured

A shared 4-CPU virtual machine (Xeon, 2.8 GHz), clang 18, the compiler and `shvm --loading` of `b3a50e65`. A few per cent between runs are noise.

- **Programs**: `bench/vm_jit/typed.py` (fib to objects), `nbody` and `bintrees` of `tools/bench_drafts`, `tests/corpus/aobench.py` with a small random generator of its own in place of `random`, and two written for this (lcg, bodies, table, tokens; the hash). "Shared": the file compiled by `build --lib --vm`, loaded by a program of four lines that calls its `main()`. Both forms ran by
  turns in one VM, the JIT on and `SNAKEHEAD_VM_JIT=off`; outputs were compared. aobench ran apart from the others, and has no "locals inferred": that form did not compile.
- **Results and sizes**: every file of `tests/cases`, `tests/vm/cases` and `tests/corpus` (1,887), once; 1,101 compile for the VM and are not marked `dynamic`. Interpreted, `if __name__ == "__main__"` made true.
- **The small interpreter**: 130 lines of C++, threaded code, no collector, no calls into a runtime, so its ratios say what the tests cost and not what the VM would show.
- The scripts are not in the tree.

**Not measured**: a board; memory while running (a boxed long int is an object more); the shared form with the lists of `claude/05-any-lists` in it; a tree in today's image format; the work of 4.4.
