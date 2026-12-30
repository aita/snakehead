# Bytecode that ahead of time can go through too

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: decided in part (section 10: B1 to B6), nothing is built** (2026-12-30). What is not named there is **[Proposed]**, where the facts are kept (B7) too. What the owner asked for: 「AOTもバイトコードをけいゆできるようにバイトコードを設計して」, a bytecode designed so that ahead of time can go through it as well.
He added: 「型情報は外部からプロファイルとしてわたすでもよい」, the types may also come from outside, as a profile (section 5).
The route to C++ from the HIR stays; this is about the route through MIR, for 0.6 or later. Sections 8 and 10 name proposed texts on other pages that this changes; they are not edited here.

Pages named without a link are on other branches: `mir-routes.md` (`claude/05-mir-step1`), `mir-step3.md` (`claude/05-mir-step3`), `typed-ops.md` (`claude/05-typed-ops`), `bytecode-opt.md` (`claude/05-inline`).
The image is at version 33 in 0.4 and at **34** on `claude/05-baseline-jit`, where a word after `LGETV`, `LSETV` and `LAPPENDV` names the kind of list; this page builds on 34.
Marks: **measured** (for this page, section 11 says how, or in the page named), **read** (in the code at `827bbb5d`), *est.* (a guess).

## 1. In short

- **Most of it is there.** In code without dynamic operations a walk forward finds the full type of 90% of the registers that are read, from today's image. Nearly all of the rest has four causes, each of them small (section 2).
- **What costs speed when it is lost is the ranges of ints**: C++ without them takes 1.35 times as long, up to 3.1. But most of them come from the function itself, and `ranges` of `mir-step3.md` finds such ranges on MIR
  again. Escapes were worth 1%. So **little has to be carried**: types where the walk stops, and ranges and effects at a function's border.
- **Three kinds of information, kept apart by the format**: *meaning* (the VM relies on it, a type check proves it), *claims* (each with a rule that proves it in one pass; ahead of time alone reads them, after the proof) and *hints*
  (they choose a test, never replace one). **What no rule can prove can only be a hint.**
- **The image need not change.** Claims and further types are in a file of facts beside the image, bound to it by a digest, which the VM never sees. So the interpreter and the JIT cannot get slower, and no image has a new version for it.
- **A profile of a recorded run is another file, of hints.** It chooses fast ways behind a test. It cannot take the place of a missing type: a register of the VM has no tag, so there is nothing to test (section 5).
- **What bytecode really loses is decided earlier**: a `set[int]` and a dict with tuples as keys are dynamic code in the VM, and `threading` does not compile for it at all. No table mends that (section 3).
- **Decided: bytecode is the one way into MIR**, for the JIT and for ahead of time, with a gate after step 3 (section 9). Not in place of C++, and with no promise that an image can be compiled years later.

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
| a **new list or dict**: `NEWLIST` has the storage kind, `NEWDICT` the keys' kind | 28,923 | the type at that `pc`, in the facts | 0 |
| a **parameter that says no type**: `self` of a generated `__init__`, the iterators of generated functions | 5,815 | its register's type, in the table that is there | 8 each |
| the value of a **generator** or of a **function value**: their types are `gen` and `func`, without their arguments | 4,393 | the arguments, in the facts | 0 |
| the rest | 812 | the type at that `pc`, in the facts | 0 |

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

**Fields** have their types, in the class's record. `GETF` names a field by its index, and the object's class comes with the register. (`bytecode-opt.md` found it lost where a call is taken in; that is mended by a type at that `pc`, too, but where the JIT is to gain, it has to be in the image.)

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
| where | the image; finer types in the facts, `TYPE` | the facts, `CLAIM` | the profile |
| if it is wrong | the image is not valid | the claims are dropped, or the build stops (4.6) | time is lost |
| who may rely on it | the VM (its own program's images; of others once they are checked), ahead of time once it is checked | ahead of time, once it is proven | nobody |
| the JIT | reads what the image has | does not read it | may read it |

A new fact goes in as a claim only with the rule that proves it. Without a rule it is a hint. **There is no mark "trusted" on an image**: whoever makes a hostile one would set it.

### 4.2 The file of facts

```text
app.shbc     the image, as it is
app.shfacts  magic, version, digest of the image, then n of (kind u16, version u16, offset u32, size u32)
  TYPE       finer types: at a pc, of a parameter, a result, a field
  CLAIM      summaries of functions, fields and variables
  DEBUG      variables' names, columns
```

- **It is of this image alone**: functions, fields and types by index, places by `pc`. With another digest it is ignored. That guards against a mistake and not against an attacker, so everything in it is checked all the same.
- A pass that changes the code (`inline.ml`) runs before it is written.
- A build makes it beside the image in the build directory, where ahead of time reads it. Boards and `--kind=bundle` never have it. To hand on both, one archive holds them.
- A reader skips a part of a kind or a version that it does not know. That costs speed and never a result, but for `TYPE`: without it ahead of time refuses the functions that need it.

**Why not in the image.** Both were weighed, and the bytes are the same. Behind the image there would be one file and no digest, but a new image version, a loader that knows where to stop, and boards' images to be stripped. A file beside it touches nothing that is built.

### 4.3 Finer types

The image's type stays what the VM goes by, and `TYPE` says more about it:

| in the image | in `TYPE` | the check |
|---|---|---|
| `int` | `u32`, `i8` ...: a range | every value that comes there is in it |
| `float` | `f32` | every value that comes there was cut to it |
| `gen` | yielded, sent and returned types | the generator function's record and its `YIELD`s |
| `func` | parameters' and result's types | where the function value is made, and each store and call of it |
| a list, a dict just made | its items' types | of the storage that the instruction names; what goes in later fits |

`Any` for a `set[int]` cannot be made finer so: the object is a set of dynamic code, which any holder may add to. That needs a set of another kind in the VM (section 3).

### 4.4 Instructions and records

- **`FIX`**, the arithmetic of fixed widths as one instruction, from `typed-ops.md`. It says the width where it is needed, and makes the interpreter 1.2 to 2.4 times as fast at it.
  The only new instruction, and not a condition for ahead of time: the constant before `fixed.op` says the same. The JIT has most of the gain without it by now (`claude/05-baseline-jit`), so it is for the interpreter and boards. It makes image version 35, in 0.5 (B5).
- **`self`'s type** of a generated `__init__`, in the table of registers' types, where that of every other method is.
- **A generic's origin** (the source function and the type arguments): in the facts.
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
| a claim | internal error, the build stops | all claims are dropped, and it is compiled without them; a warning |
| a hint's index out of range (section 5) | the hint is dropped | the same |

- **The types first, the claims after them**: a claim's rule assumes that the registers hold what their types say.
- **What is proven is what is used.** The translator takes types and ranges from the check's own result, not from the bytes again.
- **Limits** on time and size, as in `verify.cpp` (4 million states, 400 million steps). That check takes about 3 ms for `difflib`'s image of 111 KB (**measured**), so time is no obstacle.
- **What the check does not give**: that the author means well. A compiled image has the program's rights, more than one in a VM whose host refuses modules ([loading.md](loading.md), 6). Which natives it may call has to be a list, as for loaded modules.
- **`verify.cpp` is not enough as it is.** It accepts loaded modules, dynamic code, and refuses typed enums, protocols, typed natives without a rule and anything named outside the module. For ahead of time the check is to be written
  in Python, from the table of 4.4, in one piece with the walk that `front.py` does already. The test for it: 1,530 images accepted, and those broken on purpose refused.

## 5. Types from outside: facts and a profile

"From outside" can mean two things, and the difference is not where the bytes are but what a wrong one does.

| | **facts** (4.2) | **a profile** |
|---|---|---|
| who writes it | the compiler, from what it proved | a run of the program: the VM, or compiled code that counts |
| what it says | "always" | "so far" |
| how it is used | checked once, then code without a test | code with a test, and the general way beside it |
| if it is wrong | found by the check, not used | time is lost |
| if it is missing | the function is refused (`TYPE`), or slower | slower |
| after a change of the source | worthless: made anew with the image | mostly still good, if it names places by the source |
| cost in the code | none | a test, and a second way: size |

### What a test can make up for

A test needs something to look at. **The VM's registers have no tags** ([microcontroller.md](microcontroller.md), 4.1): a word that is an int cannot be told from a float or an address. So:

| information | as a profile? | |
|---|---|---|
| what a register holds (int, float, reference), where the image does not say | **no**: nothing to test, and a wrong guess is a fault in memory | a fact, or the function is refused |
| what an `Any` or a union holds | **yes**: it has a tag. The main use | |
| the class of an object, of a union's or a base class's | **yes**: its header | direct calls, and small functions taken in |
| the items' type of a list | the storage kind and the type of each item read, yes; "all items", no | a fact |
| a parameter's range | **yes**: one test at the entry, and two versions | in `mir-step3.md`, parameters taken as below 2^40 leave 3 calls for large ints of 37 in `matmul` |
| a loop's count, a branch seldom taken | **yes**, and without a test: only the order of the code depends on it | |
| a field's range | at each read; so seldom worth it | a claim |
| raises nothing, allocates nothing, keeps no argument, is held by value | **no**: a test would come too late | a claim, or found again |

**So a profile cannot replace the types, and can replace some claims**: ranges of parameters and results. A claim is found for nothing at run time and costs no second version; a profile also helps where nothing can be proven. Step 4 of section 9 measures both.

**A failed test ahead of time goes to the general arm in the same function**, for there need be no interpreter to go back to. The JIT leaves for the interpreter there. That is the one difference between the two in using a profile, and `mir-routes.md` has it already (section 1).

### One record with the build from a recorded run

That build is decided ([SPEC.md](../../SPEC.md) 10, "After 0.4", item 2), and so is that it comes first and shares one record with the JIT ([jit.md](jit.md) 9.9, step 1; 9.10). **The profile here is that record written to a file, and nothing of its own.**

| | |
|---|---|
| what it holds | what jit.md 9.3 names: classes and callees at an instruction, a few bits for its operands' kinds, kinds of parameters and results. New: the size of int parameters (up to 2^31, 2^47, more), rounds of loops |
| who reads it | the route to C++, through the HIR (the build that is decided); MIR from bytecode; the JIT, to start warm |
| how it names a place | **by the source, not by `pc`**: module, function, a digest of the function's text, and which operation of its kind it is in the function. The compiler numbers them in the HIR, and writes the table from number to `pc` with the image. A function whose digest is another loses its entries, the others keep theirs |
| what is needed for that | the number has to live through rewrites and inlining: an operation copied has its original's number |
| its types | by name (`app.Node`, `list[int]`), as indexes are an image's own |
| several runs | added up: sets of kinds joined, counts summed |
| trust | none. A name that is not there is dropped. It may come from anywhere, but it does say what the program worked on, so it is not written unless asked for |

**Not one file for both.** A profile lives for many builds, comes from users' machines and is never believed. Facts live for one image and are proven. In one file, a reader would have to ask of each line which it is. What they share is the reader's code and the way to write a type.

### Compared

| | in the image | facts beside it | a profile alone |
|---|---|---|---|
| image version | a new one | the same | the same |
| the VM and the JIT | loader changes | untouched | untouched; may read it |
| all functions translated | yes | yes | **no**: those where a type is missing (5.4% of the reads today, about 1% with the natives' signatures) are left to C++ or the VM |
| speed | the best | the same | tests and second versions; no effects |
| an image from outside | carries all it has | the second file is sent along or missing | made where it runs |
| what can go wrong | | two files that do not belong together: the digest | an old profile: slower code |

**I recommend facts beside the image, and the profile in addition**, from the record that is planned anyway. If only one is to be built first, the facts: without them there is no route, while a profile makes a route that exists faster.

## 6. The interpreter and the JIT do not get slower

| | why |
|---|---|
| facts | in a file that the VM does not open |
| the profile | written by a VM that is told to; the record itself is jit.md's step 1, which must cost nothing that can be measured |
| `self`'s type | in a table that is there |
| `FIX` | replaces three moves and a call: faster (`typed-ops.md`) |

Had the facts been put behind the image: with 0 to 200 KB of other bytes there the JIT's times are within 2%, the interpreter's within 11% both ways. One size, 4 KB, made one program 1.2 times as slow and no other size did: the place where the copy
lands (**measured**). So measurements of the interpreter are to try several places.

**What would make them slower, and is not proposed**: types in the instructions' words that have to be masked out, wider instructions, SSA in the image, `phi` moves, ranges tested at entry.

The rule for a change of the code stream: `bench/vm_jit/measure.py` for both engines and the 32 public programs, no program over 2% slower that is still so with the image at another place, and the size of a board's image no larger by more than 1%.

## 7. Size and versions

The images stay as they are. For the size of the facts beside them: the 1,530 images have 44.1 MB, code 31%, functions' records (names, lines, handlers, registers' types) 40%, classes 11%, source lines 8%, the rest 10%.

| in the facts | how many | bytes | beside the images |
|---|---|---|---|
| `TYPE`: new lists and dicts | 18,808 | 4 each, and a word a function that has some | 0.2 to 0.5% |
| `effects`, `keeps`, ranges of parameters and results | 83,700 functions, 131,000 parameters | 8 a function | 1.5% |
| fields' ranges | 29,800 fields, few with one | 10 each | under 0.3% |
| later, certificates for indexes | 28,200 indexings | 16 to 30 each | 1 to 2% |

So **2 to 4% of the image's size with everything** (*est.*), and nothing of it is shipped. `FIX` makes images smaller. The inlining of `bytecode-opt.md` costs 11%, for comparison. A profile's size is not estimated.

**Versions.** The VM and ahead of time take images of their own version alone, as today: 34 once `claude/05-baseline-jit` is in. **Nothing on this page needs another**, but `FIX`, which would be 35, in 0.5 (B5), together with the marks of `bytecode-opt.md` if these are taken.
The facts have a version of their own, and each kind in them too, so claims can be tried without breaking an image that somebody has. The hash of the instructions' names, which loaded modules have, is to cover the natives' signatures and go into the digest. A profile names things by the source and outlives them all.

**No promise that an old image can be compiled.** Java and .NET promise it, and pay with formats that they can never mend. The natives' names, 585 of them, change with the runtime. Who ships a plug-in as an image compiles it again for a new version, as for the VM today.

## 8. Beside the HIR's own way to MIR

`mir-routes.md` has two ways into MIR, one from the HIR for ahead of time and one from bytecode for the JIT. The choice is between that and one way:

| | from the HIR | from bytecode |
|---|---|---|
| **types, forms** | all of them; sets, tuples and unions as they are | after 4.3 to 4.5 nearly all; sets and other dicts only once the VM has them typed |
| **facts** | all that the compiler proves, straight from memory, no check | ranges, effects, keeps; each needs a format and a rule. The rest is found again or lost |
| **front ends to write** | a second one: some 50 kinds of expressions with evaluation order, `finally`, `with`, comprehensions, generators, defaults. The names of the built-ins are C++'s (272 of them, [hir-json.md](hir-json.md), "To decide") | **one, which the JIT needs in any case.** 157 instructions, the control flow already made simple, natives with names of their own |
| **tests** | the two ways have to agree: C++, the VM, and a third meaning | one meaning, the interpreter's; the VM is the reference for every function |
| **threads, `ffi`, hosts** | as soon as MIR can | after the VM can. For threads that is decided, before the optimising JIT |
| **images without source** | no | yes: plug-ins compiled where making code while running is not allowed (iOS, consoles), a cache that is an image |
| **a wrong fact** | a wrong program | found by the check |
| **what it holds back** | nothing | each change of the bytecode has one more user; the VM's needs (256 registers, small images) press on ahead of time |
| **speed in the end** | the best possible | *est.* the same where types and ranges come back; worse for sets, tuples as values and `int \| None` until these are done |

**Decided (B1): bytecode as the only way into MIR**, for four reasons. The JIT's front end has to exist, and all that is mended for ahead of time is a gain for it. The ranges, the largest loss, come back mostly by a pass that the JIT wants as well. The interpreter is a reference
that can be run on each function. And C++ from the HIR stays, so whatever bytecode cannot do has a way.

**What speaks against it, honestly**

1. **If the best code ahead of time is all that counts, the HIR is the better source.** Bytecode is a form made for an interpreter, and ahead of time then undoes a part of it. I would choose the HIR if no JIT on MIR were planned.
2. **The type of a set, and tuples and `int | None` as plain values, are the real test**, not tables. If the VM never gets typed sets, 3.6% of the functions of typed programs stay with C++ for good.
3. **It joins two plans in time**: threads by MIR would wait for threads in the VM.
4. **Claims are easy to add and hard to be rid of.** Each is code in two compilers and a check. So none goes in without a measured gain (section 9).
5. **It changes a proposal**: `mir-routes.md` has "the HIR to `py`" as step 5 of section 4. [jit.md](jit.md) 9.4 says "Proofs do not go in" the image; with the facts beside it that stays true.

**Not recommended: both ways into MIR**, or the HIR as JSON inside the image (15 times the source's size) for ahead of time to read. The first is the most work, and the second is the HIR's way with a detour.

## 9. Steps, and what each has to show

Each is useful if the next is never taken. Step 0 serves the JIT and the VM's check by itself.

| | step | when | measured | goes on if |
|---|---|---|---|---|
| 0 | **The table of 4.4**: instructions and natives with types and effects, read by `verify.cpp`, the JIT's front end and a test. `self`'s type. `for` over bytes without a list | 0.5 | reads with their full type (90.1% now), by section 11's walk; natives without a rule (some 350 of 585 now) | over 94% (the rest needs `TYPE`), no native without a rule that a typed program uses |
| 1 | **The file of facts**: digest, `TYPE`. Apart from it `FIX`, image version 35 (B5) | 0.5 | reads with their full type, with the facts; the size of both. For `FIX`: both engines on 32 programs, a board's size | over 99%; images as large as before; for `FIX` section 6's rule |
| 2 | **The check in Python** for a program's images, from the table | 0.5 or 0.6 | images of the corpora accepted; those broken on purpose refused (the fuzzing of `tests/loading_test.py`); its time | all accepted, 100,000 broken ones neither crash nor pass and misbehave |
| 3 | **Ahead of time without claims**: bytecode, MIR, then C by `snkbe/cgen.py`, so without waiting for the native back end. First functions on numbers, lists, fields and calls, then handlers and generators | 0.6 | the corpus's output against the VM and C++; the share of functions translated; time beside C++ on section 3's ten programs and are-we-fast-yet with hints | **the gate**, below |
| 4 | **Claims**, one kind at a time: ranges of fields, of parameters and results, then effects, then `keeps`. **Beside them the profile**, once jit.md's step 1 has the record: parameters' ranges and `Any`s behind a test | 0.6 | with and without each; ranges by a claim against a test at the entry, in time and in the code's size | a kind stays if it gives 3% over the programs or 10% on two of them |
| 5 | **Typed sets and dicts** of any key in the VM; tuples and `int \| None` as plain values on MIR | 0.6 or later | functions of typed programs with dynamic operations (3.6% now) | |
| 6 | **Images from outside** compiled ahead of time | after 0.6 | hostile images; the wrong claims of 4.6 | |

**The gate after step 3.** Times beside C++ from the HIR, geometric mean, both compiled by the same clang:

- **up to 1.35** (what C++ loses without ranges): go on with step 4;
- **above that**, and a look at where the time goes says that it is lost forms and not missing passes: ahead of time gets its own way from the HIR, as `mir-routes.md` has it. Steps 0 to 2 stay useful, and only the claims are not built.

## 10. Decided, and what is open

By the owner, 2026-12-30, as passed on by the session that coordinates the work: 「推し通りにして」, as recommended.

- **B1. One way into MIR: decided**, from bytecode, for the JIT and for ahead of time, with the gate after step 3 (section 9). It takes the place of step 5 of `mir-routes.md`, section 4. C++ from the HIR stays.
- **B2. Claims for ahead of time alone, each with its check: decided.** When it was asked they stood in the image; where they stand is B7.
- **B3. Ahead of time checks every image, its own compiler's too: decided.**
- **B4. No promise for old images: decided.** They are compiled again for each version, as today.
- **B5. `FIX` and its image version in 0.5: decided.** 34 is taken by `claude/05-baseline-jit`, so it is 35, in one change with the marks of `bytecode-opt.md` if these are taken. It was asked before that branch gave the JIT most of the gain; what is left is the interpreter's and the boards', and section 6's rule holds for it.
- **B6. Typed sets and dicts in the VM after the gate: decided.**

**Open:**

- **B7. Where the information is.** Facts in a file beside the image, checked, and the recorded run's profile as a second file, of hints? I recommend both, the facts first (section 5). The owner has said that types may come from outside, as a profile; not yet that there are two files.

No step is begun.

## 11. How it was measured

At `827bbb5d` (0.4), on a shared virtual machine with 4 CPUs, clang 18. The scripts were not kept in the tree.

- **Images**: `snakehead vm` on the 1,676 files under `tests/corpus`, `tests/cases`, `bench` and `demos`. 1,532 gave an image, 121 passed `check` and were refused for the VM, 23 did not pass `check` by themselves. Two images with reflection's facts are not read by `tests/image_listing.py`.
- **Types**: a walk forward over each function, to a fixed point, from the parameters, the registers' types, fields, callees' results and `verify.cpp`'s natives. A function of the same name and length in several images counts once. The
  walk is a prototype, not itself checked. It stops at the first gap, so what lies behind one is not known.
- **Section 3's table**: a copy of the compiler in which the lowering and the effects are told that no int has a range, or that no object stays in its frame; `--no-relations` and `--no-opt` for the others. The outputs of all builds, of the interpreter and of the JIT were the same.
- **Classes by value**: `SNAKEHEAD_VALUE_CLASSES=off`, 7 runs.
- **Not done**: no bytecode was compiled ahead of time, no file of facts and no profile was written, and no claim was checked. All about the speed of that route is a guess until step 3.
