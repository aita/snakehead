# Bytecode that ahead of time can go through too

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: [Proposed], nothing is built** (2026-12-30). What the owner asked for: 「AOTもバイトコードをけいゆできるようにバイトコードを設計して」, a bytecode designed so that ahead of time can go through it as well.
The route to C++ from the HIR stays; this is about the route through MIR, for 0.6 or later. Sections 7 and 9 name decided and proposed texts that this would change; none is changed here.

Pages named without a link are on other branches: `mir-routes.md` (`claude/05-mir-step1`), `mir-step3.md` (`claude/05-mir-step3`), `typed-ops.md` (`claude/05-typed-ops`), `bytecode-opt.md` (`claude/05-inline`).
Marks: **measured** (for this page, section 10 says how, or in the page named), **read** (in the code at `827bbb5d`), *est.* (a guess).

## 1. In short

- **Most of it is there.** In code without dynamic operations a walk forward finds the full type of 90% of the registers that are read, from today's image. Nearly all of the rest has four causes, each of them small (section 2).
- **What costs speed when it is lost is the ranges of ints**: C++ without them takes 1.35 times as long, up to 3.1. But most of them come from the function itself, and `ranges` of `mir-step3.md` finds such ranges on MIR
  again. Escapes were worth 1%. So **little has to be carried**: types where the walk stops, and ranges and effects at a function's border.
- **Three kinds of information, kept apart by the format**: *meaning* (the VM relies on it, a type check proves it), *claims* (each with a rule that proves it in one pass; ahead of time alone reads them, after the proof) and *hints*
  (they choose a test, never replace one). **What no rule can prove can only be a hint.**
- **The instructions hardly change.** Claims and further types stand in sections behind the image, which the VM does not read. So the interpreter and the JIT do not get slower, and a board's image leaves them out.
- **What bytecode really loses is decided earlier**: a `set[int]` and a dict with tuples as keys are dynamic code in the VM, and `threading` does not compile for it at all. No table mends that (section 3).
- **My recommendation: yes, make bytecode the one way into MIR**, for the JIT and for ahead of time, with a gate after step 3 (section 8). Not in place of C++, and with no promise that an image can be compiled years later.

## 2. What the image says about types today

1,530 images of the tests' and benchmarks' programs, a function that several share counted once. A register that is read has:

| | functions without dynamic operations (22,009) | with them (5,787) |
|---|---|---|
| its full type | **90.1%** | 93.5% (`Any` is a full type) |
| a part: "a list", of what is not said | 4.5% | 3.5% |
| none | 5.4% | 3.0% |

Where it is lost, in the functions without dynamic operations (**measured**):

| cause | reads | what mends it | bytes in an image |
|---|---|---|---|
| the result of a **native** that has no signature (585 natives, 224 in `verify.cpp`'s table of rules, a few more by a case of their own) | 23,695 | signatures, in the natives' table of the VM | 0 |
| a **new list or dict**: `NEWLIST` has the storage kind, `NEWDICT` the keys' kind | 28,923 | the type at that `pc` | 4 each |
| a **parameter that says no type**, mostly `self` | 5,815 | the word is there, and 0 is written in it | 0 |
| the value of a **generator** or of a **function value**: their types are `gen` and `func`, without their arguments | 4,393 | the arguments in the type table | some words a type |
| the rest | 812 | the type at that `pc` | 4 each |

If each of the first four is mended, over 99% of the reads have their type (*est.*: what is found may show new gaps behind it).

**What the types themselves leave out** (**read**, `base_ty` and `type_index` in `vmgen.ml`):

| in the HIR | in the image | matters for |
|---|---|---|
| `u32`, `i16`, `f32` ... | `int`, `float`; the width is only in the constant before a `fixed.op` | a register of 32 bits, and a range for nothing: a `u32` parameter is any int |
| `set[T]`, `frozenset[T]`, `dict[K, V]` with a key that is no str, int or bool | `Any` | everything (section 3) |
| `Callable[[A], R]`, `Iterator[T]`, `Generator[..]` | `func`, `gen` | calls and `for` without boxes. (A generator function's record does say what it yields) |
| `int \| None`, `int \| str` | an `Any` with its members | the form: C++ has a pair, the VM a boxed word |
| a host's class, a future | `Any` | calls of a host |
| `Literal`, an enum | the base type; an enum has a type of its own but is an int in registers | little |

**Generics** are in good order. `first[int]` and `first[str]` are two functions with exact types, as C++'s templates give, and so is each instance's class. What is lost is that they come from one:
the name says so (`first[int]`), and nobody should have to read names. One body for all references, which would make programs smaller, needs it said.

**Fields** have their types, in the class's record. `GETF` names a field by its index, and the object's class comes with the register. (`bytecode-opt.md` found it lost where a call is taken in; that is mended by a type at that `pc`, too.)

## 3. What else is lost, and what it is worth

C++ from the HIR, built with one thing left out at a time (**measured**; times as long as with everything, the fastest of 15 runs, clang 18, `--release`):

| | with all, ms | without ranges | without relations (index in range, divisor not 0) | without escapes | without the HIR's rewrites | the first three | the VM's JIT |
|---|---|---|---|---|---|---|---|
| fib | 4.6 | 1.00 | 1.00 | 1.00 | 1.00 | 1.00 | 1.2 |
| float_loop | 14.6 | 1.06 | 1.01 | 1.01 | 1.01 | 1.05 | 1.2 |
| int_loop | 2.6 | 1.54 | 1.04 | 1.04 | 1.00 | 1.19 | 3.1 |
| sieve | 5.4 | 1.85 | 1.57 | 1.00 | 1.00 | 1.93 | 3.4 |
| matmul | 1.6 | 3.06 | 1.25 | 1.00 | 1.00 | 3.62 | 3.5 |
| words | 5.9 | 1.07 | 1.07 | 1.02 | 1.59 | 1.02 | 3.2 |
| objects | 0.7 | 1.57 | 1.00 | 1.00 | 1.00 | 1.57 | 22 |
| nbody | 8.2 | 1.35 | 1.05 | 1.01 | 1.02 | 1.43 | 3.5 |
| bintrees | 25.3 | 1.02 | 1.02 | 1.01 | 1.03 | 1.04 | 1.9 |
| aobench | 6.0 | 0.95 | 1.00 | 0.98 | 0.98 | 0.98 | 5.1 |
| **geometric mean** | | **1.35** | 1.09 | 1.01 | 1.05 | 1.35 | 3.2 |

Ten small programs on a shared machine: under 5% is noise. "Without ranges" still has the machine int that counts a `range` loop, and the ranges of fields.

**One by one**, what the HIR's route has and today's bytecode has not:

| information | in the bytecode | can MIR find it again? | proposed |
|---|---|---|---|
| **an int's range, within a function** | no | **yes**: from constants, masks, tests and lengths, which are all in the code. Not a sum bounded by its loop's count (`s` in `for i in range(len(xs)): s += xs[i] & 0xFFFF`), which `ranges` does not do yet | carry nothing; make `ranges` better, which the JIT gains from too |
| **a range at a function's border**: parameters, results, fields, variables of a module | no. The compiler has it for fields alone ([program-ranges.md](program-ranges.md)) | only by a fixed point over the whole program | **a claim** |
| **an index in range, a divisor not 0** | no | the simple ones, from the range and the length. The others need inequalities between values | later, a claim with its certificate ([relations.md](relations.md), 8) |
| **what a function may do**: raise, allocate, change lengths or fields | no | yes, over the whole call graph | **a claim**: the check is one pass, and it serves a part of a program too |
| **an object that stays in its frame** | no: `NEW` is on the heap | yes, where it is known which parameters a callee keeps | that one bit a parameter, a claim; the rest is found again |
| **a class held by value** | no: `NEW`, 22 times C++'s time in `objects` with the JIT. Held on the heap in C++, `objects` takes 5 times as long (3.8 ms for 0.7) | **yes, from a whole image**: nothing stores into a field after `__init__`, no `is`, no class below it, no `Any` made of it | found again; nothing to carry |
| **who owns a big int, what is last used** | no | yes: liveness of registers | nothing |
| **the HIR's rewrites** (`fuse`, `concat`, `simplify`) | **they are done before the bytecode is made** | | nothing |
| `d[k] += 1` as one lookup, `d.get(k, 0) + 1` | two lookups | yes, as a pair of operations with the same key | nothing yet; an instruction if step 3 shows the loss |
| `for b in data` of bytes | a list of ints is made first (`b.to_list`) | no | mend `vmgen.ml`: the VM gains as well |
| **the form of a value** | an `Any` or a union is a NaN-boxed word | the types of its members are there, so ahead of time can choose another | nothing |
| **what no other thread can reach** | nothing: the VM has no threads | | with threads in the VM |
| names of variables, columns | parameters' names and lines | no | a debug section, optional |

**What a table cannot mend**

- **Representations chosen for the VM.** In 1,020 programs that write neither `Any` nor `dynamic`, 433 of 12,142 functions (3.6%) have dynamic operations (**measured**), nearly all from sets and from dicts whose keys are no strs or ints. `s.add(x)` of a
  `set[int]` is a `BOX` and a call by the method's name. C++ has a table of ints. To close this the VM needs typed sets and dicts, instructions or natives that name the type. Until then such a function has to go by C++.
- **What does not compile for the VM.** 121 of the 1,655 programs that pass `check` (7%): 109 use `threading`, 9 `snakehead.ffi`, 3 others. A host's C++ classes work through glue, as `Any`s; `--int 64` and `32` do not work.
- **256 registers a function.** One program of the corpus is over it. Bodies that generated code makes will be too.

## 4. The design

### 4.1 Three kinds of information

| | meaning | claims | hints |
|---|---|---|---|
| for instance | the type of a register, of a new list; a width | a parameter's range, "raises nothing" | "mostly ints", "this loop is long" |
| where | the code, the type table, records, section `TYPE` | section `CLAIM` | section `HINT` |
| if it is wrong | the image is not valid | the claims are dropped, or the build stops (4.6) | time is lost |
| who may rely on it | the VM (its own program's images; of others once they are checked), ahead of time once it is checked | ahead of time, once it is proven | nobody |
| the JIT | reads it | does not read it | may read it |

A new fact goes in as a claim only with the rule that proves it. Without a rule it is a hint. **There is no mark "trusted" on an image**: whoever makes a hostile one would set it.

### 4.2 The image

```text
header     magic, version 34, form, the offset of the directory (0: none)      <-- changed
           constants, types, functions, classes, references, sources           as today, with 4.3 and 4.4
directory  n, then n of (kind u16, version u16, offset u32, size u32)          <-- new, all below it too
  TYPE     types at a pc that a walk forward does not find
  CLAIM    summaries of functions, fields and variables
  HINT     from a recorded run (jit.md 9.4)
  DEBUG    variables' names, columns
```

- The VM's loader stops before the directory, and copies nothing of it into RAM. Boards get images without one.
- A section names functions, fields and types by their index and places by `pc`, so it is of this image alone. A pass that changes the code (`inline.ml`) runs before the sections are written.
- A reader skips a section of a kind or a version that it does not know. That costs speed and never a result, except for `TYPE`: without it ahead of time refuses the functions that need it.

### 4.3 The type table

New or changed entries. The VM's loader makes of each what it has today, so nothing behind it changes:

| entry | is for the VM |
|---|---|
| `FIXED w`: i8 to u64, f32, f64 | `int`, `float` |
| `GEN y s r`: yielded, sent, returned | `gen` |
| `FUNC r p...`: result and parameters | `func` |
| `SET e`, `FROZENSET e`, `DICT k v` for any key, `HOST name` | `Any`, until the VM has typed ones |

The type table is 0.4% of the images' bytes today, so this costs little.

### 4.4 Instructions and records

- **`FIX`**, the arithmetic of fixed widths as one instruction, from `typed-ops.md`. It says the width where it is needed, and makes the interpreter 1.2 to 2.4 times as fast at it. The only new instruction at first.
- **`self`'s type** in the parameter's word, where 0 stands today.
- **A generic's origin** in a function's and a class's record: the index of the source function's name and the type arguments.
- **No range in an instruction, and no "unchecked" form of `LGETI`.** The interpreter would have to believe it.

**One table for what an instruction and a native are**, beside `opcodes.def` and `natives.def`, read by the compiler, the VM's check, the JIT and ahead of time. Today each has its own: `vmgen.ml`, `verify.cpp` (224 natives), `front.py` (4 natives), the JIT.

```text
ADDI        A:int   <- B:int, C:int          allocates
LGETI       A:int   <- B:list[int], C:int    raises IndexError
CALLN dict.get      V <- dict[K, V], K, V    keeps 2             # argument 2 may live on in the result
CALLN list.pop      T <- list[T], int?       raises IndexError, resizes 0
```

This is step 2 of `mir.md` ("natives' signatures"), and most of what is missing in section 2. It is of the VM's version, so an image holds nothing of it.

### 4.5 `TYPE` and `CLAIM`

**`TYPE`**: for each function, `(pc, register's type)` where the walk of 4.4's table does not find it. The compiler runs the same walk and writes only what that lacks: new lists and dicts, and where ways join with two types. Java's class files
do the same with their `StackMapTable`. Checking stays one pass, with no search for a fixed point. Each entry is checked too: a new list may be of any type whose storage is `NEWLIST`'s, and what the join says has to take both sides.

**`CLAIM`**, the first ones:

| claim | says | the check, one pass over each function |
|---|---|---|
| `effects(f)` | does not raise, does not allocate, changes no length, stores into these fields | each instruction and native does no more than that, and each callee's claim is within it; for `CALLV` all methods in that slot. RecursionError stands apart, as in `--effects` |
| `keeps(f, i)` | whether parameter `i` may outlive the call | the register goes into no field, container, result or keeping parameter |
| `range(f, param i)`, `range(f, result)` | the least and the greatest value | each call passes such a value, each `RET` gives one; within `f` the parameter has that range |
| `range(field)`, `range(variable)` | the same | each store in the program, and the value it has before the first store |

**Why one pass is enough**: all claims are taken to hold while each function is checked. The first event that broke one would be an instruction in some function, and the check has looked at that instruction. So the search (widening, 24 rounds for fields today)
is done once by the compiler, and need not be trusted.

- **A function that others can call** (exported, taken as a value, called by dynamic code) has no claim about its parameters, or it gets an entry that tests them.
- **A claim about the whole program holds for a whole image alone.** Where the program loads modules or reflects, fields that they can reach have none. The compiler has these rules already ([program-ranges.md](program-ranges.md)).
- **Later, if measured to be worth it**: `linear(pc, ...)`, an inequality between registers with its certificate, for sums bounded by a loop's count and for indexes. `tests/certificates.py` shows how small such a checker is; its terms are of the HIR and would have to name registers.

### 4.6 The check, and whom ahead of time trusts

**Ahead of time checks every image, its own compiler's too.** It has seconds, and a fault of the compiler's is found by it as well. The VM keeps today's rule: it verifies what comes from outside, and takes its own program's images as they are.

| what fails | an image of this build | one from outside |
|---|---|---|
| structure, types, `TYPE` | internal error, the build stops | refused, with the place |
| a claim | internal error, the build stops | all of the image's claims are dropped, and it is compiled without them; a warning |
| a hint's index out of range | the same | the section is dropped |

- **The types first, the claims after them**: a claim's rule assumes that the registers hold what their types say.
- **What is proven is what is used.** The translator takes types and ranges from the check's own result, not from the bytes again.
- **Limits** on time and size, as in `verify.cpp` (4 million states, 400 million steps). That check takes about 3 ms for `difflib`'s image of 111 KB (**measured**), so time is no obstacle.
- **What the check does not give**: that the author means well. A compiled image has the program's rights, more than one in a VM whose host refuses modules ([loading.md](loading.md), 6). Which natives it may call has to be a list, as for loaded modules.
- **`verify.cpp` is not enough as it is.** It accepts loaded modules, dynamic code, and refuses typed enums, protocols, typed natives without a rule and anything named outside the module. For ahead of time the check is to be written
  in Python, from the table of 4.4, in one piece with the walk that `front.py` does already. The test for it: 1,530 images accepted, and those broken on purpose refused.

## 5. The interpreter and the JIT do not get slower

| | why | shown by |
|---|---|---|
| sections | not read, not copied | 0 to 200 KB of other bytes behind an image: the JIT's times are within 2%, the interpreter's within 11% both ways. (One size, 4 KB, made one program 1.2 times as slow and no other size did: the place where the copy lands. So the loader is to copy the front alone, and measurements are to try several places) (**measured**) |
| types in the table | turned into today's at load | nothing new in the loops |
| `FIX` | replaces three moves and a call | faster (`typed-ops.md`) |
| the JIT | may use the types of `TYPE` and `GEN`, `FUNC` later | no claim is read, so nothing is in need of a check there |

**What would make them slower, and is not proposed**: types in the instructions' words that have to be masked out, wider instructions, SSA in the image, `phi` moves, ranges tested at entry.

The rule for a change of the code stream: `bench/vm_jit/measure.py` for both engines and the 32 public programs, no program over 2% slower that is still so with the image at another place, and the size of a board's image no larger by more than 1%.

## 6. Size and versions

The 1,530 images have 44.1 MB: code 31%, functions' records (names, lines, handlers, registers' types) 40%, classes 11%, source lines 8%, the rest 10%.

| new | how many in them | bytes | of the images |
|---|---|---|---|
| `TYPE`: new lists and dicts | 18,808 | 4 each, and a word a function that has some | 0.2 to 0.5% |
| `effects`, `keeps`, ranges of parameters and results | 83,700 functions, 131,000 parameters | 8 a function | 1.5% |
| fields' ranges | 29,800 fields, few with one | 10 each | under 0.3% |
| later, certificates for indexes | 28,200 indexings | 16 to 30 each | 1 to 2% |

So **2 to 4% with everything** (*est.*), and 0 on a board. `FIX` makes images smaller. The inlining of `bytecode-opt.md` costs 11%, for comparison.

**Versions.** The VM and ahead of time take images of their own version alone, as today. What changes meaning (4.3, 4.4) raises the image's version. A new kind of claim raises that section's version alone, so claims can be tried without
breaking an image that somebody has. The hash of the instructions' names, which loaded modules have, is to cover the natives' signatures and be in every image.

**No promise that an old image can be compiled.** Java and .NET promise it, and pay with formats that they can never mend. The natives' names, 585 of them, change with the runtime. Who ships a plug-in as an image compiles it again for a new version, as for the VM today.

## 7. Beside the HIR's own way to MIR

`mir-routes.md` has two ways into MIR, one from the HIR for ahead of time and one from bytecode for the JIT. The choice is between that and one way:

| | from the HIR | from bytecode |
|---|---|---|
| **types, forms** | all of them; sets, tuples and unions as they are | after 4.3 and 4.4 nearly all; sets and other dicts only once the VM has them typed |
| **facts** | all that the compiler proves, straight from memory, no check | ranges, effects, keeps; each needs a format and a rule. The rest is found again or lost |
| **front ends to write** | a second one: some 50 kinds of expressions with evaluation order, `finally`, `with`, comprehensions, generators, defaults. The names of the built-ins are C++'s (272 of them, [hir-json.md](hir-json.md), "To decide") | **one, which the JIT needs in any case.** 157 instructions, the control flow already made simple, natives with names of their own |
| **tests** | the two ways have to agree: C++, the VM, and a third meaning | one meaning, the interpreter's; the VM is the reference for every function |
| **threads, `ffi`, hosts** | as soon as MIR can | after the VM can. For threads that is decided, before the optimising JIT |
| **images without source** | no | yes: plug-ins compiled where making code while running is not allowed (iOS, consoles), a cache that is an image |
| **a wrong fact** | a wrong program | found by the check |
| **what it holds back** | nothing | each change of the bytecode has one more user; the VM's needs (256 registers, small images) press on ahead of time |
| **speed in the end** | the best possible | *est.* the same where types and ranges come back; worse for sets, tuples as values and `int \| None` until these are done |

**What I recommend: bytecode as the only way into MIR**, for four reasons. The JIT's front end has to exist, and all that is mended for ahead of time is a gain for it. The ranges, the largest loss, come back mostly by a pass that the JIT wants as well. The interpreter is a reference
that can be run on each function. And C++ from the HIR stays, so whatever bytecode cannot do has a way.

**What speaks against it, honestly**

1. **If the best code ahead of time is all that counts, the HIR is the better source.** Bytecode is a form made for an interpreter, and ahead of time then undoes a part of it. I would choose the HIR if no JIT on MIR were planned.
2. **The type of a set, and tuples and `int | None` as plain values, are the real test**, not tables. If the VM never gets typed sets, 3.6% of the functions of typed programs stay with C++ for good.
3. **It joins two plans in time**: threads by MIR would wait for threads in the VM.
4. **Claims are easy to add and hard to be rid of.** Each is code in two compilers and a check. So none goes in without a measured gain (section 8).
5. **It changes a decision's surroundings**, though no decision: `mir-routes.md` has "the HIR to `py`" as step 5 of section 4. And [jit.md](jit.md) 9.4 says "Proofs do not go in", since nothing would test them when it runs. That reason holds for the JIT, which
   does not read claims here; the sentence would need "for the JIT".

**Not recommended: both ways into MIR**, or the HIR as JSON inside the image (15 times the source's size) for ahead of time to read. The first is the most work, and the second is the HIR's way with a detour.

## 8. Steps, and what each has to show

Each is useful if the next is never taken. Steps 0 and 1 serve the JIT and the VM's check alone.

| | step | when | measured | goes on if |
|---|---|---|---|---|
| 0 | **The table of 4.4**: instructions and natives with types and effects, read by `verify.cpp`, the JIT's front end and a test. `self`'s type. `for` over bytes without a list | 0.5 | reads with their full type (90.1% now), by section 10's walk; natives without a rule (some 350 of 585 now) | over 97%, no native without a rule that a typed program uses |
| 1 | **Image version 34**: `FIXED`, `GEN`, `FUNC`, `FIX`, the directory, `TYPE` | 0.5 | both engines on 32 programs; size, a board's too; a load's time | nothing slower (section 5), under 1% larger without claims |
| 2 | **The check in Python** for a program's images, from the table | 0.5 or 0.6 | images of the corpora accepted; those broken on purpose refused (the fuzzing of `tests/loading_test.py`); its time | all accepted, 100,000 broken ones neither crash nor pass and misbehave |
| 3 | **Ahead of time without claims**: bytecode, MIR, then C by `snkbe/cgen.py`, so without waiting for the native back end. First functions on numbers, lists, fields and calls, then handlers and generators | 0.6 | the corpus's output against the VM and C++; the share of functions translated; time beside C++ on section 3's ten programs and are-we-fast-yet with hints | **the gate**, below |
| 4 | **Claims**, one kind at a time: ranges of fields, of parameters and results, then effects, then `keeps` | 0.6 | C++'s way of section 3: with and without each | a kind stays if it gives 3% over the programs or 10% on two of them |
| 5 | **Typed sets and dicts** of any key in the VM; tuples and `int \| None` as plain values on MIR | 0.6 or later | functions of typed programs with dynamic operations (3.6% now) | |
| 6 | **Images from outside** compiled ahead of time | after 0.6 | hostile images; the wrong claims of 4.6 | |

**The gate after step 3.** Times beside C++ from the HIR, geometric mean, both compiled by the same clang:

- **up to 1.35** (what C++ loses without ranges): go on with step 4;
- **above that**, and the profile says that it is lost forms and not missing passes: ahead of time gets its own way from the HIR, as `mir-routes.md` has it. Steps 0 to 2 stay useful, and only the claims are not built.

## 9. For the owner

- **B1. One way into MIR, or two?** I recommend one, from bytecode, with the gate. It takes the place of step 5 of `mir-routes.md`, section 4.
- **B2. Claims in the image, for ahead of time alone, each with its check.** I recommend yes, and that jit.md 9.4 ("Proofs do not go in") then says "for the JIT".
- **B3. Does ahead of time check its own compiler's images too?** I recommend yes, always.
- **B4. No promise for old images.** I recommend compiling again for each version, as today. A promise would be the largest change to this design.
- **B5. `FIX` and image version 34 in 0.5?** I recommend yes. It would then be better to change the version once, together with the marks of `bytecode-opt.md`.
- **B6. Typed sets and dicts in the VM**: before the gate or after it? I recommend after, as the gate can be measured without them.

## 10. How it was measured

At `827bbb5d` (0.4), on a shared virtual machine with 4 CPUs, clang 18. The scripts were not kept in the tree.

- **Images**: `snakehead vm` on the 1,676 files under `tests/corpus`, `tests/cases`, `bench` and `demos`. 1,532 gave an image, 121 passed `check` and were refused for the VM, 23 did not pass `check` by themselves. Two images with reflection's facts are not read by `tests/image_listing.py`.
- **Types**: a walk forward over each function, to a fixed point, from the parameters, the registers' types, fields, callees' results and `verify.cpp`'s natives. A function of the same name and length in several images counts once. The
  walk is a prototype, not itself checked. It stops at the first gap, so what lies behind one is not known.
- **Section 3's table**: a copy of the compiler in which the lowering and the effects are told that no int has a range, or that no object stays in its frame; `--no-relations` and `--no-opt` for the others. The outputs of all builds, of the interpreter and of the JIT were the same.
- **Classes by value**: `SNAKEHEAD_VALUE_CLASSES=off`, 7 runs.
- **Not done**: no bytecode was compiled ahead of time, no section was written, and no claim was checked. All about the speed of that route is a guess until step 3.
