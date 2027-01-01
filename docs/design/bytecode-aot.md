# Bytecode that ahead of time can go through too

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: weighed and not taken: ahead of time, MIR is made from the HIR** (decided by the owner, 2026-12-30; section 11 and [ir-layers.md](ir-layers.md)). What holds of this page is 5.1, the JIT's record, 6.3, the ledger, and the measurements. **Built** (2026-12-31): the record in the VM and what writes and reads it, P0 and P1 of 5.1 (5.2 says how); nothing else. **P2 is not taken in 0.5** (decided by the owner, 2026-12-31, after 5.3's measurements). What is not named there is **[Proposed]**, `FIX` (B5) and where the facts are kept (B7) too. What the owner asked for: 「AOTもバイトコードをけいゆできるようにバイトコードを設計して」, a bytecode designed so that ahead of time can go through it as well.
He added: 「型情報は外部からプロファイルとしてわたすでもよい」, the types may also come from outside, as a profile (section 5). And, as a requirement: 「バイトコードからのAOTで必要な情報が失われないようにして」, no information that ahead of time needs is to be lost on the way through bytecode (section 6). And: 「jitのプロファイルをaotでも使えるようにしたい」, what the JIT records is to serve ahead of time as well (5.1).
The route to C++ from the HIR stays; this is about the route through MIR, for 0.6 or later. Sections 9 and 11 name proposed texts on other pages that this changes; they are not edited here.

Pages named without a link are on other branches: `mir-routes.md` (`claude/05-mir-step1`), `mir-step3.md` (`claude/05-mir-step3`), `typed-ops.md` (`claude/05-typed-ops`), `bytecode-opt.md` (`claude/05-inline`).
The image is at version 33 in 0.4 and at **34** on `claude/05-baseline-jit`, where a word after `LGETV`, `LSETV` and `LAPPENDV` names the kind of list; this page builds on 34.
Marks: **measured** (for this page, section 12 says how, or in the page named), **read** (in the code at `827bbb5d`), *est.* (a guess).

## 1. In short

**The result, by the owner's measure** (「設計が上がって大きなメリットがなければhirからmirを変換する」: without a large advantage in the design, the HIR is translated to MIR): **bytecode has no large advantage for ahead of time, and the way from the HIR is decided** (9.1). It gives no faster code, and takes
about twice the work or more, since nothing may be lost. This turns round what this page recommended before that requirement and that measure. What stays worth doing by itself is in 9.2: the natives' signatures, and the JIT's record, which both routes read in the HIR.

The rest of the page is the design that was weighed, kept for its measurements, and for the case that images without source are to be compiled some day.

- **Most of it is there.** In code without dynamic operations a walk forward finds the full type of 90% of the registers that are read, from today's image. Nearly all of the rest has four causes, each of them small (section 2).
- **What costs speed when it is lost is the ranges of ints**: C++ without them takes 1.35 times as long, up to 3.1. But most of them come from the function itself, and `ranges` of `mir-step3.md` finds such ranges on MIR
  again. Escapes were worth 1%.
- **Nothing may be lost** (the owner's requirement). Section 6 lists all that the route to C++ uses, 34 kinds of facts over the whole program among it, and where each is to be: in the instructions, in the image, in the facts, or found again. A test compares the two routes fact by fact.
- **What the VM cannot run, bytecode can still say.** All 109 programs that the VM refuses for `threading` compile to bytecode once ten functions of the runtime have a name there (**measured**). So ahead of time gets a *full image*, in the same
  instructions, that the VM need not run (6.1): typed sets, any dict, threads, `ffi`, hosts. Ahead of time does not wait for the VM.
- **If bytecode is taken: one rich form from the generator, and a translator in the compiler that makes the VM's image of it** (6.4), in place of two modes. Translating while the VM loads would cost little time, but the VM, its check and boards would have to be rebuilt.
- **Three kinds of information, kept apart by the format**: *meaning* (the VM relies on it, a type check proves it), *claims* (each with a rule that proves it in one pass; ahead of time alone reads them, after the proof) and *hints*
  (they choose a test, never replace one). **What no rule can prove can only be a hint.**
- **The VM's image need not change.** Claims, finer types and what the VM has no form for are in the full image, which the VM never sees. So the interpreter and the JIT cannot get slower.
- **What the JIT records while a program runs is written to a file, and both routes ahead of time read it** (the owner's requirement; 5.1): a profile, of hints. It chooses fast ways behind a test. It cannot take the place of a missing type: a register of the VM has no tag, so there is nothing to test (section 5).
- **Decided at first (B1) and replaced since: bytecode as the one way into MIR**, for the JIT and for ahead of time, with a gate after step 3 (section 10). Not in place of C++, and with no promise that an image can be compiled years later.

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

**What is lost before any table** (6.1 says how it is kept)

- **Representations chosen for the VM.** In 1,020 programs that write neither `Any` nor `dynamic`, 433 of 12,142 functions (3.6%) have dynamic operations (**measured**), nearly all from sets and from dicts whose keys are no strs or ints. `s.add(x)` of a
  `set[int]` is a `BOX` and a call by the method's name. C++ has a table of ints. No fact beside such code mends it: the code itself has to say the typed operation.
- **What does not compile for the VM.** 121 of the 1,655 programs that pass `check` (7%): 109 use `threading`, 9 `snakehead.ffi`, 3 others. A host's C++ classes work through glue, as `Any`s; `int = 64` and `32` do not work.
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

### 4.2 Where the facts are

```text
app.shbc     the VM's image, as it is
app.shfull   the full image (6.1): the same format, form 3, and behind it n of (kind u16, version u16, offset u32, size u32)
  TYPE       finer types: at a pc, of a parameter, a result, a field
  CLAIM      summaries of functions, fields and variables
  DEBUG      variables' names, columns
```

- **They are of this image alone**: functions, fields and types by index, places by `pc`. Everything in them is checked.
- A pass that changes the code (`inline.ml`) runs before they are written.
- A build makes the full image in the build directory, where ahead of time reads it. Boards and `--vm --standalone` never have it. The VM refuses form 3.
- A reader skips a part of a kind or a version that it does not know. That costs speed and never a result, but for `TYPE`: without it ahead of time refuses the functions that need it.

**A file of its own for the facts was the proposal before the requirement of section 6**, so that the VM's image stays untouched. It stays untouched this way too, since the full image is another output; and one file cannot be parted from its facts, so no digest is needed.

### 4.3 Finer types

The image's type stays what the VM goes by, and `TYPE` says more about it:

| in the image | in `TYPE` | the check |
|---|---|---|
| `int` | `u32`, `i8` ...: a range | every value that comes there is in it |
| `float` | `f32` | every value that comes there was cut to it |
| `gen` | yielded, sent and returned types | the generator function's record and its `YIELD`s |
| `func` | parameters' and result's types | where the function value is made, and each store and call of it |
| a list, a dict just made | its items' types | of the storage that the instruction names; what goes in later fits |

In the full image the type table says most of this itself (`FIXED`, `GEN`, `FUNC`, `SET`, `HOST`); `TYPE` is then left for what depends on a `pc`.

### 4.4 Instructions and records

- **`FIX`**, the arithmetic of fixed widths as one instruction, from `typed-ops.md`. It says the width where it is needed, and makes the interpreter 1.2 to 2.4 times as fast at it.
  The only new instruction, and not a condition for ahead of time: the constant before `fixed.op` says the same. The JIT has most of the gain without it by now (`claude/05-baseline-jit`), so it is for the interpreter and boards. It would make image version 35 (B5).
- **`self`'s type** of a generated `__init__`, in the table of registers' types, where that of every other method is.
- **A generic's origin** (the source function and the type arguments): in the full image's records.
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
| `effects(f)` | does not raise, does not allocate, changes no length, stores into these fields | each instruction and native does no more than that, and each callee's claim is within it; for `CALLV` all methods in that slot. RecursionError stands apart, as in `--report=effects` |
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

| | **facts** (in the full image, 4.2) | **a profile** (a file of its own) |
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

**So a profile cannot replace the types, and can replace some claims**: ranges of parameters and results. A claim is found for nothing at run time and costs no second version; a profile also helps where nothing can be proven. Step 4 of section 10 measures both.

**A failed test ahead of time goes to the general arm in the same function**, for there need be no interpreter to go back to. The JIT leaves for the interpreter there. That is the one difference between the two in using a profile, and `mir-routes.md` has it already (section 1).

### 5.1 The JIT's record, for ahead of time too

**The requirement** (the owner, 2026-12-30): the JIT's profile can be used ahead of time. Decided before: a build from a recorded run comes before the optimising JIT and shares one record with it ([SPEC.md](../../SPEC.md) 10, "After 0.4", item 2; [jit.md](jit.md) 9.9, step 1; 9.10).
**The profile is that record written to a file, and nothing of its own.** What follows is the plan; 5.2 is what was built of it, and where that differs.

```text
the VM and its JIT --> raw record: by pc --+--> snakehead's reader --> the profile: by the source --+--> HIR --> C++
                       (a file a run)      |    + the table of places                               +--> HIR --> full image --> MIR
                                           +--> MIR, for an image without source                    +--> the JIT, to start warm (later)
```

**What is recorded**

| | today (**read**, `jit.inc`, `vm.cpp`) | jit.md's step 1 adds |
|---|---|---|
| the class at an attribute, a method, `==`, `isinstance`, a call of a value: the function | a cell for each instruction, up to four, an old one pushed out by a fifth | that there were more than four |
| operands of arithmetic, an index, an item read | nothing | a few bits an instruction: int, float, other |
| parameters and results | nothing | a set of kinds in the function. For ahead of time also the size of an int: up to 2^31, up to 2^47, more |
| how often | a function's countdown | the second count: calls, and rounds of loops |

"Ints alone" is told by bits that were never set (jit.md 9.3). So the record also has to say that the place was reached, which the counts do for its function: a function that did not run has no entry.

**How it is written out**

- **Asked for by name**, by an option of the run or the environment, never by itself: a profile says what the program worked on. `--record` is the record of inferred hints, and `profile` means dev and release, so the names are PGO's (5.2).
- **When**: at the program's end, also by `sys.exit()` or an uncaught exception; and when the program is asked, for one that does not end. A crash writes nothing.
- **What the JIT lets go is kept.** `forget` and `free_retired` free a function's cells with its code; their content is first joined to the function's record. A function that was only interpreted has the interpreter's slots (`QSlot`).
- **By the VM, and simple**: the image's digest; then for each function its name, counts and kinds; for each `pc` its bits and the names of its classes and functions. Pointers become names here, as only the VM can do that. It knows nothing of the source.
- **One file for each process**, written under another name and then renamed. The reader joins them.
- **From a loaded module** in a compiled program the same: that program holds the VM. A VM without the JIT, a board's too, can write what its interpreter keeps. Compiled C++ writes none; that could come later.

**From `pc` to a place in the source**

| | |
|---|---|
| a place is | module, qualified name of the function, digest of the function's text; then line and column from the function's first line, the operation (`getattr x`, `add`, `call m`), and a number where one expression has several of a kind |
| why not `pc` | each change of the compiler moves it, and the route to C++ has none |
| why from the function's first line | a line added above a function changes nothing for it |
| where it comes from | each expression of the HIR has its place already (`loc`, [hir-json.md](hir-json.md)). Code that the compiler copies has the same place with a mark in the column: the copies' records are joined |
| the table from `pc` to place | the generator writes it while it makes the image, into the build directory with the image's digest. **It is not in the image**, whose line table has lines alone. If it is gone, the same source and compiler make it again, and the digest says whether it is the same |
| rewrites and inlining | an instruction keeps the place of the expression it was made for, in `opt/` and in `inline.ml`. One that has none (made by the compiler) has no entry |

**How ahead of time uses it: read once, in the HIR**, right after the checker. What it gives is ordinary typed HIR behind a test, so the route to C++ and the full image both have it, and the two routes cannot differ in what they made of a profile.

| used by | there today | with the profile |
|---|---|---|
| a method or attribute of an `Any` | `known_classes.ml` asks for each class of the program that has the name, where these are few | the classes that came, the most frequent first; also where many have the name |
| an inner loop on `Any`s written twice | `typed_loops.ml` guesses the kinds from what the loop does | the kinds that came, also for items, attributes and results, which it does not reach |
| **a function in two versions** | not built ("block versions", [faster-than-node.md](faster-than-node.md), 2) | a test at the entry: classes, "a small int" |
| a call of a function value, small functions taken in | | the function that came, compared, then called directly |
| which code is worth it | size alone (`small.ml`) | counts: no second version of what ran seldom, and cold code told to clang |

For **MIR** two things stay: the counts go along as hints of blocks, and an image from outside, which has no source, is compiled with a raw record of that very image, by `pc`.

**The test decides, always.** A profile, right, old or hostile, changes speed and size and no result. So the number of versions a place is limited (2 to 4) and a function's growth too.

**Old records**

| what changed since | what happens |
|---|---|
| another function, or lines above this one | nothing: the entry holds |
| **this function's text** (the digest) | its entries are dropped, all of them; the others keep theirs. Matching what is alike is not tried: a wrong match would only cost time, but nobody could say why a build got slower |
| a class or function that is named is gone or renamed | that name is dropped from the entry |
| a class has got a subclass | nothing: a test is for exactly the class that came |
| types that inference finds now | the entry is not used: there is no `Any` left to test |
| the compiler | the format has a version, and operations are named: what the reader does not know is dropped. A raw record needs its table of places, so it is turned into a profile right after the run |

- **Several profiles are joined**: kinds as sets, counts added; for a function with several texts, that of today's.
- **The build says how much was used**: "412 of 430 functions, 96% of the calls", and warns below half. An old profile is slow in silence otherwise.
- **A build stays repeatable**: the profile is an input like a source file, its digest is in the build cache's key, and its text is sorted, so that it can be kept beside the source and compared. A build never takes one that it was not given.

**When.** Decided by the owner (2026-12-30): 「記録と書き出しは 0.5、C++ は測ってから決める」, P0 and P1 in 0.5, P2 after a measurement. After it (2026-12-31): 「推奨どおりで」, P2 is left out of 0.5. It waits for no full image, and is the same whichever way leads to MIR:

| | step | when | goes on if |
|---|---|---|---|
| P0 | **the record in the VM** (jit.md 9.9, step 1), with ints' sizes and "more than four". **Built** (5.2) | 0.5 | the JIT and the interpreter are not slower by section 7's rule, with recording off and on |
| P1 | **writing it out**, the table of places, the reader that makes the profile. **Built** (5.2) | 0.5, after P0 | two runs of a program give the same text but for counts; over the corpora every recorded `pc` has one place, or is named as the compiler's own; the freed code's cells are there |
| P2 | **the route to C++ reads it**, in the HIR (5.3 has what was measured): first the order and choice of classes and the loops' kinds, then versions of functions | **not in 0.5** (the owner, 2026-12-31, after 5.3); if it is taken up again: the build that SPEC.md 10 has decided | the programs without hints of are-we-fast-yet, with and without a profile, beside their typed copies; **the same output with a right, an old, a shuffled and an empty profile**; growth of the program's size |
| P3 | **MIR has it too**: from the HIR at once, by the full image if there is one | with ahead of time by MIR, no work of its own but the counts | the ledger (6.3) has what the profile gave, by both routes |
| P4 | raw records on MIR, for images without source; the JIT starts warm | with step 6; after the optimising JIT | |

**To measure for P2**, before it is built: for the programs without hints of are-we-fast-yet, how many of the `Any` operations that ran, weighted by the counts, met one class or kind, and for how many of these the compiler's own guess was missing or wrong; then two of the programs with their C++ edited by hand.

P0 and P1 are one piece of work with the JIT's plan, and no second one. **Not known: what it gains.** jit.md's step 0 asks the same first. With hints the 12 programs run 3.01 times as fast compiled ([jit.md](jit.md) 9.9), which bounds what better types can do, not what tests reach of it.

**Not one file for both.** A profile lives for many builds, may come from users' machines and is never believed. Facts live for one image and are proven. In one file, a reader would have to ask of each line which it is. What they share is the reader's code and the way to write a type.

### 5.2 As built: P0 and P1

```bash
snakehead run --pgo-generate=app.pgo app.py            # run it, and write what types came, by the source
snakehead build --vm --pgo-generate app.py -o app.shbc # app.shbc, and beside it app.shbc.places: the table of places
SNAKEHEAD_PGO_GENERATE=runs/r shvm app.shbc            # writes runs/r.PID, the raw record, at the end
kill -USR1 PID                                         # ... or now, for a program that does not end
snakehead merge-pgo app.shbc.places runs/r.* old.pgo -o app.pgo   # joined
```

The names are PGO's, as the record is a part of its data (the owner, 2026-12-31): the first line of a `.pgo` file says its version and what is in it, `types` so far. `--pgo-use=PATH`, for a build that reads it, comes with P2; `build --pgo` stays as it is. Files: `runtime/vm/record.inc`, the stencils `COUNT` and `COUNTED`, `compiler/ocaml/src/vm/places.ml` and `seen.ml`; test: `tests/vm_record_test.py`.

```text
function  k2  read  64ee19a30d5de9f2  4025              module, qualified name, digest of its text, calls
param     0   class:k2.A  class:k2.B
result    int31
at        1   11  getattr x  0  4025                    line from the def, column, operation, number; how often
first     class:k2.A  class:k2.B  class:k2.C  class:k2.D  more
```
(fields are parted by tabs)

**It is a sample, not a record of everything.** The plan was that compiled code sets a bit where a float or a helper's case comes. Built so, operations that are always a helper's were slower by up to 1.33 times (`x ** 2`), which the rule of section 7 forbids. Instead:

| | |
|---|---|
| **with the JIT** | a run that records has a copy of the dispatch loop of its own. While a **window** of a function is open, another jump table leads each instruction to `note()` first; outside one nothing is asked |
| **a window** | a function's first 64 counts (a call, a return into it, a loop's round), then 8 counts after every 63, 127, ... 32,767. The numbers are odd, so that what a program does by turns of two or four is not always met at the same turn |
| **compiled code** | counts down, one instruction and a jump at a function's entry and at a loop's end. At the end of a period it leaves for the interpreter, which opens a window |
| **typed code** | a loop, or a function, without a dynamic operation in it, or with tests and conversions of an `Any` alone, is not counted once it is compiled: tight loops were 1.15 times slower. Its count is "at least" (`1003+`), and its types are those of before |
| **without the JIT** | the plain loop runs, and another copy in a window, which is for all functions then. The first instruction of each function is a trap until it is called: that opens a window of 64 counts; every 16,384th round of a loop and every 4,096th return, which the plain loop counts anyway, one of 16. How often something ran is about what the windows say (`2094~`). A loop that recorded with counters of its own was 1.09 to 1.19 times slower |
| **classes at a cell** | no sample: one that is new to a cell is noted where the cell learns of it. So the freed code's cells need no joining: what they held is with the function already |
| what is noted | of each dynamic operation the kinds of its operands (ints by size: 31 bits, 47, more) and of its result, the classes, the functions called; each up to four and `more`; of a function its parameters and its result |

So a kind that comes seldom may be missing, an operation that no window met has no entry, and none of this can make a program wrong, since the test decides. The windows go by counts, not by time or addresses: two runs give the same text.

**The conditions of P0 and P1**

| | |
|---|---|
| **P0**: not slower | the fastest of 6 to 15 runs in turns, against `claude/05-next` at `4a2f323a9`, a machine with 4 CPUs. **32 public programs**, JIT: off 1.002, on 1.005 of the time; interpreted (without the JIT in the VM), 26 to 31 of them: off 0.97 to 1.00, on 0.98 to 1.01. **`bench/vm_jit`**, 41 parts, JIT: off 1.003, on 1.003; interpreted: off 0.98, on 0.98. Over 2% in every measurement, with the stack at another place too: `pyp.richards` with the JIT (off 1.03, on 1.04), whose instructions are the same but for 0.01% (counted): the place where the VM's code lands; interpreted `DeltaBlue` (off 1.02, on 1.05). Parts of 2 to 6 ms move by their clock's step of 0.1. (The means with the JIT are of the build before two last changes, which count less; what was over 2% was measured again after them.) The VM's code is 4% larger (142 KB; 3% without the JIT); a board's VM has none of it |
| **P1**: two runs, one text but for the counts | the corpora, 2,122 of 2,155 programs, those that compile and run, with the JIT as always and with every function compiled at its first call: the same. Half of them without the JIT too. Not compared are 171 with threads, random numbers or other processes, which are different programs each time |
| **P1**: each recorded `pc` has one place, or is the compiler's own | the reader refuses a record with an instruction that has none: no program of the corpora had one. Of the instructions that may be recorded 193,221 have a place in the source and 27,611 are the compiler's own, most of them the test whether a local has a value |
| **P1**: the freed code's cells are there | a REPL's function that was compiled for `A`, met `B` once and was defined anew: both are in the record |

- **An image is the same with and without a table of places**, and the VM's image version stays.
- **How often an instruction ran** is not counted but taken from the loop around it, or the calls: an operation behind an `if` has more than it ran.
- **A function that stands in the place of its calls** (`inline.ml`) has its places and its count by the loops around these.
- **The digest of a module's own code is that of the whole file**: any change drops its entries. What runs there runs once, as a rule.
- **A body of `finally`** is written once for each way out and has no mark in its columns: its copies have the numbers 0, 1, ... and are not joined.
- **Not there**: a VM for a board, which has no record; the REPL has no table of places; a program compiled to C++ writes what the modules that it loads met, not its own code. `compiler/python/vm` makes the same images and no table of places.

### 5.3 What P2 would gain: measured, not built

The 14 programs without hints of are-we-fast-yet, recorded on the VM (2 to 4 iterations), the operations weighted by how often they ran.

**How much is there, and is it of one kind?** "One" is one class or kind of each operand (the sizes of ints are one kind), and one function called.

| program | `Any` operations that ran | met one | tests and conversions of the compiler's guess | the general way |
|---|---:|---:|---:|---:|
| Havlak | 61,800,000 | 91% | 15% | 85% |
| Queens, Permute, Towers | 26,000,000; 8,800,000; 3,900,000 | 100% | 100% | 0% |
| Richards | 6,600,000 | 58% | 25% | 75% |
| CD | 5,700,000 | 88% | 48% | 52% |
| DeltaBlue | 1,000,000 | 66% | 29% | 71% |
| Json | 240,000 | 100% | 0% | 100% |
| Bounce, List, Sieve, Storage, Mandelbrot, NBody | 1,800 or fewer | | | |

In six of the 14 inference leaves no `Any` that matters. How often is an upper bound (5.2), and so are the shares of what stands behind an `if`.

**What did the compiler guess, and was it right?** The classes that `known_classes.ml` asks for in the C++ of the same programs, at each attribute and method of an `Any`, against the classes that came:

| | right | asks for a part of them | wrong | no guess; what came was one class |
|---|---:|---:|---:|---:|
| Json, CD | 100% | 0% | 0% | 0% |
| Richards | 90% | 0% | 0% | 10% |
| Havlak | 81% | 0% | 0% | 19% |
| DeltaBlue | 77% | 0% | 0% | 23% |

The guess was never wrong. Where there is none, the class is of a module that the place's does not import (`custom_hash` in `som/dictionary.py`, which meets `havlak._BasicBlock`), or the method takes arguments that `plain` refuses (DeltaBlue's `_Strength`).

**With the C++ edited by hand**, so that these places ask for the class that came (the general way behind it), `--release`, the fastest of 35 iterations in 7 processes, in turns:

| ms | as it is | edited | |
|---|---:|---:|---|
| DeltaBlue, 6000: 8 calls of `stronger`, `weaker`, `weakest`, the looks before them, and 4 places in the methods | 49.7 | 46.6 | 1.07 |
| Havlak, 1: `custom_hash` | 629 | 648 | 0.97, within the noise (629 to 719) |

**So the first part of P2, the order and choice of classes, gains little on these programs**: what a profile knows of classes the compiler mostly knows already.

**The other two gains**, measured the same way (4a2f323a9, the fastest iteration of 4 to 14 processes in turns, the outputs compared). The same source built twice differs by up to 5% here, so only what is above that says something.

*The function that a function value is*, by hand in the C++: `run_task` of Richards tests for the four functions that came and calls them directly. `for_each` (and `has_some` of Havlak) is made once for each caller, which calls its closure directly.

| ms | as it is | direct calls | |
|---|---:|---:|---|
| DeltaBlue, 6000: 6 callers of `for_each` | 47.9 | 42.0 | **1.14**; 1.05 to 1.12 by the medians |
| Havlak, 1: 9 callers of `for_each`, 2 of `has_some` | 632 | 594 | 1.06, 1.03 by the medians: within the noise |
| Richards, 10: one of four | 14.2 | 14.5 | 0.98, within the noise |

*Functions in two versions*, by the source: each function that ran 1,000 times or more and met one class for a parameter, where inference has `Any` or a wider class, has its body twice, the first behind `isinstance` of these parameters. What inference finds for the rest of the program stayed the same.

| ms | as it is | two versions | | the typed copy of the program |
|---|---:|---:|---|---:|
| Richards, 10: 4 closures | 14.3 | 12.9 | **1.10** | 1.09 |
| DeltaBlue, 6000: 5 functions | 47.7 | 47.2 | 1.01 | none |
| Havlak, 1: 7 functions | 615 | 622 | 0.99 | 1.40 |
| CD, 100: 11 functions | 53.9 | 55.3 | 0.97 | 2.29 |

Json has no such function. The modules' object files grow by 2 to 5%. The compiler already writes such a version for some functions ("the quick way" in the C++, with its own guess of the class: `compare_to` of CD), which is one reason why a second one adds little. Not in it: three functions of CD, `_Vector2D.plus` among them, whose second body made inference lose types elsewhere, and parameters whose class the module cannot name (`_Sym`, `_BasicBlock` in `som`).

- **What makes the typed copies faster is not the parameters.** What is left are the types of results, fields and items, which neither gain gives; how much each of them is worth was not measured. With the general body replaced by a `raise`, so that results may have a type too, CD stays at 0.97, Havlak at 1.03, and Richards comes to 1.15.
- **A profile is not the whole truth**: with that `raise`, DeltaBlue ended with the TypeError, since `add_constraint` meets a class that the record, a sample, did not see. The general way behind a test must stay.
- **A few hints from a profile, written into a source, can make it slower**: inference then found less of the rest of the module. Richards with the profile's parameters as hints took 155 ms in place of 15.6.

Not looked at: programs that load modules, and larger ones, where a name has more classes than `known_classes.ml` asks for (3, or 6 for a method).
**In short**: each of the two gains is there in one program of those tried (1.14 and 1.10), and within the noise in the others.
**Decided** by the owner (2026-12-31), on the recommendation made with these figures: P2 is not built in 0.5. What to look at next, if anything, is the types of results, fields and items.

### Compared

| | in the VM's image | in the full image | a profile alone |
|---|---|---|---|
| image version | a new one | the same | the same |
| the VM and the JIT | loader changes | untouched | untouched; may read it |
| all functions translated | yes | yes | **no**: those where a type is missing (5.4% of the reads today, about 1% with the natives' signatures) are left to C++ or the VM |
| speed | the best | the same | tests and second versions; no effects |
| an image from outside | carries all it has | the full image is what is sent | made where it runs |
| what can go wrong | | two outputs of the generator that differ: 6.3 | an old profile: slower code |

**I recommend the facts in the full image, and the profile in addition**, from the record that is planned anyway. If only one is to be built first, the facts: without them there is no route, while a profile makes a route that exists faster.

## 6. Nothing is lost

**The requirement** (the owner, 2026-12-30): ahead of time by bytecode lacks nothing that the HIR's way or the route to C++ can use. For each thing it says where that is, and a test shows that it arrives.

Four places, in the order of preference:

| | when |
|---|---|
| **code**: the instruction or the native says it | it decides what the program does |
| **image**: the type table, a record of a function, class or variable | it is true of the thing as a whole |
| **fact**: `TYPE`, `CLAIM`, checked | the compiler found it by a search, and one pass can check it |
| **again**: ahead of time works it out | it follows from the three above |

**A thing that can be neither checked nor found again is an open row**, and not taken on trust (B3). A function that needs an open row goes by C++ and the build names it: never slower in silence.

### 6.1 The full image

The VM's image has two duties that disagree: to be small and quick to interpret, and to say all. So there are two forms; who makes them is compared in 6.4, and this section is written for a second mode of the generator. **Same instructions, same tables, same version; more words in the vocabulary.** What the VM comes to know later
moves over, and in the end the two may be one.

| | the VM's image | the full image |
|---|---|---|
| `s.add(x)` of a `set[int]` | `BOX`, `DYN CallMethod 'add'` | `CALLN set.add`, `s` a `set[int]` in the type table |
| `d[(n, 1)]` of a `dict[tuple[int, int], int]` | `BOX`, `DYN2 GetItem`, `DYNTO` | `CALLN dict.item`, by the same kind of types |
| `threading`, `snakehead.ffi`, a host's functions | refused, or by glue | `CALLN` of a name, with its signature, whether it calls back, waits or allocates; a C function with its C types |
| `d[k] += 1`, `d.get(k, 0) + 1` | two lookups | `CALLN dict.update_add`, `dict.add_or`, as in C++ |
| `for b in data` of bytes; `print(x)` | a list first; a text first | the byte at a place; `CALLN print` of typed values |
| more than 256 registers | refused | a prefix word with the operands' high bits |
| `int = 64`, `32` | refused | said in the header; the instructions mean that size |
| rewrites of the HIR | the VM's choice: a sum of floats is left alone, chains of at most 32 pieces, bodies of at most 200 registers | the C++ route's |

**That it is enough was tried for the largest group** (**measured**): with ten functions of `snakehead::threading` taken for natives by their name, and one test in the generator taken out, all 109 programs of the corpus that are refused for `threading` gave an image. None was run. What the VM
lacks there is the functions and its own threads, not a way to write them down. The other 12: 9 use `ffi`; one has more than 256 registers; one binds a Protocol's method as a value, which needs a native; one has a generic class whose method names a larger instance of itself, where the
generator has to make instances only as they are reached.

**What it costs**: a second mode in the generator and its port, natives that exist as a signature before they exist in the VM, and that **the interpreter is no reference for code that it cannot run**. For that code the reference is C++ (6.3) and MIR's interpreter.

### 6.2 Where each thing is

"Today" is the VM's image at version 34. Names `like-this` in the second table are the kinds that the lowering records as it reads them (`semantic/facts.ml`).

**What the program is**

| what C++ uses | in the VM's image today | place | how ahead of time comes to trust it |
|---|---|---|---|
| **generics**: an instance for each type, constrained ones checked apart | there | code | types |
| that instances have one origin | in the name | image | the types of the two bodies compared, where one body is to serve several |
| types of parameters, fields, variables, results | there, but for 4.3 | image | types |
| types of temporaries, new containers, joins | 90% (section 2) | `TYPE` | types |
| fixed widths; `Callable`, generators, coroutines, jobs; `Literal`, `T \| Any`; hosts' classes | the base type, `func`, `gen`, `Any` | image: the type table | types |
| **sets, dicts of any key** | `Any` | code and image (6.1) | types |
| tuples, `int \| None`, unions **as values** without a box | the members' types; the register says `Any` | image: the register's type | again: the form is ahead of time's own choice |
| **a class held by value** | "frozen" for dataclasses | image: a bit; for ordinary classes too | again: every use looked at, over the whole image |
| virtual methods, overrides, what a dataclass generates, reflection's records | there | image | types; overrides again |
| fields that may not be set, their order; names that may be unbound | there (`GETFC`, `SETFS`, tests in the code). `unset-..`, `init`, `class-attribute-only` | code and image | types |
| a **counter** field, which ends the program past 62 bits | an int | image: a bit of the field, as it changes what happens | every store is a step |
| evaluation order, `finally`, `with`, a generator closed when its loop is left | done in the code | code | |
| a list lent to typed code by dynamic code (`given.ml`) | there (`DYNTO`'s C) | code | again |
| host calls that take an array instead of a tuple or list | | again | the tuple goes nowhere else |
| **threads, `ffi`, hosts, int size, over 256 registers** | refused, or in part | code and header (6.1) | types; the native's signature |
| the rewrites (`fuse`, `concat`, `bounds`, `probe`) | mostly done | code (6.1) | |
| lines; columns and names of variables | lines | image; `DEBUG` | not needed for a result |

**What the compiler found out**

| what C++ uses | place | how ahead of time comes to trust it |
|---|---|---|
| what may be raised, by class; whether a call has to be tested: `raises`, `fails`, `fn-raises`, `value-raises`, `generator-raises`, `resumed-raises`, `job-raises` | `CLAIM effects`, with the exceptions' classes | one pass |
| `allocates`, `may-stop`, `publishes-nothing`, `carries`, and what a call may change (`touches.ml`) | `CLAIM effects` | one pass |
| `recursive`, `generated-recursive`, `counts`, `polls`, `polls-at-entry`, `steps`, `virtual-steps`, `small` | again, from the calls | the rules are SPEC.md 4.3's in part, so they have to give the same answers: 6.3 |
| **ranges within a function** | again; `CLAIM range(pc, register)` for what is not found again | one pass |
| ... of a **sum bounded by its loop's count** | `CLAIM linear`: `s <= 65535 * i` at the loop's head | one pass, with the certificate |
| ranges of **fields** (`field-range`), later parameters and results | `CLAIM range` | one pass |
| **index in range, divisor not 0, list not empty** (`relations`) | again where a range says it; else `CLAIM linear` | the certificate: factors, added up |
| **escapes** (`escape-frame`) | `CLAIM keeps` for parameters; the object itself again | one pass |
| who owns a big int, last uses, roots for the collector (`eager.ml`, `shadow.ml`) | again: liveness | |
| `unshared-class`, `own-variable`, and fields read once with threads (`keep.ml`) | again, from types, calls and what a `Thread` is given; needs the whole image | open whether the walk gives the same on bytecode: 6.3 |
| side-effect levels | not needed: the order is in the code | |
| the quick copy of a loop, the classes a dynamic call may meet (`quick.ml`, `known_classes.ml`) | again. These are passes and no information: each tests what it assumes | |

**So this changes what sections 3 and 5 say of the amount.** By the gain alone, escapes, effects and certificates could stay out. By the requirement they go in, each with its rule; the measurements only say which first.

**The hard rows** are three: the certificates over registers, as they exist for the HIR's terms alone; the thread facts; and the analyses that ahead of time does again, some 10 of them, which exist in OCaml and in Python for the HIR (`compiler/python/semantic`) and not for bytecode.

### 6.3 How it is shown

**1. The ledger.** The lowering to C++ writes down each whole-program fact that it reads, with its value (`Facts`, of `--timings`). In 267 of the corpus's programs 479,870 were noted, of 32 of the 34 kinds (**measured**; the analyses' own questions counted too). Ahead of time writes the same ledger from the full image: function, kind, value. A test holds one against the other:

- **equal, or stronger** (a smaller range, fewer exceptions): fine;
- **weaker or missing**: the test fails, with the function and the fact.

`Facts` does not have what is found within one function: ranges, relations, frames given back, big ints owned. These are added to it first.

**2. No row forgotten.** A list beside the code has a row for each constructor of the HIR, each field of its records and each kind of the ledger: its place, or the reason why it is not needed. A new one without a row fails the build, as
[hir-json.md](hir-json.md) has it for its writer.

**3. The two images.** A function without a word that only the full image has, has the same instructions in both, but for the rewrites. And the VM runs the full image's functions where it can, with the same output.

**4. The results.** Every program of the corpora by C++ and by ahead of time: output, tracebacks, the depth of `RecursionError`, with threads the stress tests.

**5. The speed**, which finds what no list has: a program that is slower than by C++ is looked into until the reason has a name, a row or a pass.

### 6.4 Two forms, or one that the VM translates

The owner asked to compare a redesign of the bytecode for the compiler and the interpreter together (「再設計の案を比較して」, 2026-12-30). Three designs; all have the same words and tables (6.1, 6.2) for ahead of time. They differ in who makes what the interpreter runs:

```text
A  two outputs      generator --+--> full image --> ahead of time
                                +--> VM's image --> VM
B  one form,        generator ----> rich form --+--> ahead of time
   translated                                   +--> VM: check, translate while loading, run
   at load
C  one form,        generator ----> rich form --+--> ahead of time
   translated                                   +--> translator, in the compiler --> VM's image, as it is now --> VM
   in the build
```

A is what 6.1 proposed. B is the redesign as asked. **C is B with the translation at another time**, and came out of the comparison.

**Measured: what translating at load costs.** A throwaway translator in C++ (section 12) over the corpus's 1,530 images and over the largest program at hand, the port of the VM's generator (some 100 modules, 64,000 instructions, 1.14 MB), with two kinds of rich form:

| | registers as the VM has them | virtual registers, one for each value |
|---|---|---|
| the work | read, write other instructions, set the jumps | the same, and blocks, liveness, a linear scan, arguments moved into place |
| for an instruction | 14 to 19 ns | 98 to 119 ns |
| an image of the corpus: a load takes about 84 us today | + 5 us | + 25 us |
| the large program: 4.1 ms today | **+ 0.9 ms** | **+ 6.3 ms** |
| instructions made | the same | a third more words, as moves are not joined. That would slow the interpreter down, by how much was not measured |
| memory while it runs, for the largest function | little | 0.4 MB |

The check is not in these times; B has to check the rich form first where it comes from outside. **So the registers' numbers are to stay the generator's**, in B and in C. SSA is what MIR makes for itself, quickly enough.

**Size** (**measured**, on the same images): written with short numbers, and with a type for every value that an instruction makes, the code takes 14.1 MB, for 13.7 MB as words without the types. So a rich form is no larger than what is shipped now, about 1% of an image more. The claims come on top (section 8).

| | A: two outputs | B: translated at load | C: translated in the build |
|---|---|---|---|
| **the generator** (`vmgen.ml` 5,100 lines, its port 8,800 without the natives' table) | a second mode, in both: each set, dict, thread and register limit asks which | one mode, changed to the rich words; code for the VM's ways moves out | as B |
| **the translator** | none | new, C++, in the VM: 800 to 1,500 lines (*est.*) | new, in the compiler: as many. In OCaml too, as long as that compiler is the reference |
| **the VM** (17,500 lines) | untouched | the loader (510 lines) and the REPL's chunks new; the loop as it is | untouched |
| **the JIT** | untouched | untouched, if it goes on reading the VM's inner form | untouched |
| **the check** | `verify.cpp` for loaded modules, another for full images | **one**, of the rich form, whose types make it simpler; what the VM made itself needs none. `verify.cpp` (2,400 lines) is written anew | as A at first |
| **ahead of time** | reads the full image | reads the rich form | reads the rich form |
| **a load** | as now | as measured, and the check | as now |
| **memory** | as now, or in flash | the VM's form in RAM, always; for the large program 300 KB of code. The optimising JIT would want the rich form as well | as now |
| **boards** | as now: read from flash | **not as asked**: 264 KB of RAM hold no translated program of any size, and flash is written once. So their image is translated on the host, which is C | as now |
| **an inner instruction changes** (as version 34: a word that is only the JIT's hint) | new image version | the rich form's version stays: only the VM knows | new image version, but the rich form's stays |
| **what is shipped** | the VM's image; the full one where ahead of time is wanted | one file for everything | the VM's image, or the rich form |
| **can the two forms differ?** | **yes**: two modes of a generator, held together by tests (6.3, point 3) | no | no: one is made from the other |
| **the VM as a reference for ahead of time** | of the other mode's code | of the same code, translated | of the same code, translated |
| **step by step?** | yes | hard: loader, check, REPL, loading and boards change at once | **yes**: at first the translator changes nothing, and the test is that every image is the same, byte for byte. Then one group of words after another |
| **beside the HIR's own way to MIR** | the full image is a side product and the argument for bytecode is weakest | bytecode is the one form of a compiled program | as B |

**All three come nearer to the HIR**, which is the price of the requirement. What still tells the rich form from the HIR: a flat flow of control, evaluation order done, natives with names and signatures, and types that a check proves in one pass. That is what MIR's front end and a loader need, and the HIR has none of it. If the
gate of section 10 fails, B has cost the most, since the VM was rebuilt for it. A and C leave the VM alone.

**Of these three I recommend C.** Whether any of them is worth it is 9.1's question.

- It has what the redesign is for: one form, one generator without two modes, nothing that can drift apart. And it does not touch the VM, the JIT, boards or a load's time.
- **It leaves B open.** The VM is to be written in Snakehead in the end (`mir-routes.md`, R2), and the translator is Python then. The same code can be linked into a VM, for loaded modules on a desktop, so that one file is shipped. It is the time to decide on B, with the cost above known.
- **Against it**: a translator is one more part. Two things that the generator decides for the VM today have to be decided by the translator: which temporaries a `BOX` and a `DYN` need for one `set.add`, and rewrites that only the VM takes otherwise (sums of floats, chains of over 32 pieces). And a function that the VM cannot have (threads, over 256 registers) is refused later, with a place in the source still.
- **Against B**: not the time, which is small, but that the VM, its check, its loader and boards are rebuilt for something that ahead of time does not need.
- **When A would be right**: if the gate were near and the full image a trial. It has the least to build at first, and is the worst to keep.

With C, "the full image" of this page is the rich form, step 1 of section 10 builds the translator in place of a second mode, and its first condition is the byte for byte test. Nothing of B1 to B4 and B6 changes.

### 6.5 Where calls are taken in

Small functions in the place of their calls (`bytecode-opt.md`, on `claude/05-inline`) wait for this page's outcome. That pass gives the VM 1.11 times the speed without hints and 1.17 with, on 32 programs, in the JIT.

| | where the pass is | what ahead of time sees |
|---|---|---|
| **from the HIR** (9.1) | in the VM's generator, on its own code before it is written, as `bytecode-opt.md` proposes for its next step | nothing of it: MIR takes calls in by itself, by its own measure of size; C++ leaves it to clang (`small.ml`) |
| A | in the VM's mode alone | nothing |
| B | in the VM, after it has translated; so it costs time at each load | nothing |
| C | in the translator, last | nothing |

**It never belongs in what ahead of time reads.** A call that is gone can hardly be made again; the limit of 60 instructions is the VM's; and marks for tracebacks and the types of registers would have to be understood by every reader. Doing it once in the HIR for all was looked at too: a traceback's lines and
the depth of recursion would then be each back end's to repair, where today clang and MIR have them for nothing.

**So it depends on no choice here**: in each case it is a last step on the way to the VM's image. It can be decided for 0.5 as it stands, with one condition from 5.1: an instruction that was taken in keeps the place in the source it came from, for the JIT's record.

## 7. The interpreter and the JIT do not get slower

| | why |
|---|---|
| facts, and what only the full image can say | in a file that the VM does not open |
| the profile | written by a VM that is told to; the record itself is jit.md's step 1, which must cost nothing that can be measured |
| `self`'s type | in a table that is there |
| `FIX` | replaces three moves and a call: faster (`typed-ops.md`) |

Had the facts been put behind the image: with 0 to 200 KB of other bytes there the JIT's times are within 2%, the interpreter's within 11% both ways. One size, 4 KB, made one program 1.2 times as slow and no other size did: the place where the copy
lands (**measured**). So measurements of the interpreter are to try several places.

**What would make them slower, and is not proposed**: types in the instructions' words that have to be masked out, wider instructions, SSA in the image, `phi` moves, ranges tested at entry.

The rule for a change of the code stream: `bench/vm_jit/measure.py` for both engines and the 32 public programs, no program over 2% slower that is still so with the image at another place, and the size of a board's image no larger by more than 1%.

## 8. Size and versions

The VM's images stay as they are. For the size of the facts in the full ones: the 1,530 images have 44.1 MB, code 31%, functions' records (names, lines, handlers, registers' types) 40%, classes 11%, source lines 8%, the rest 10%.

| in the facts | how many | bytes | of the images |
|---|---|---|---|
| `TYPE`: new lists and dicts | 18,808 | 4 each, and a word a function that has some | 0.2 to 0.5% |
| `effects`, `keeps`, ranges of parameters and results | 83,700 functions, 131,000 parameters | 8 a function | 1.5% |
| fields' ranges | 29,800 fields, few with one | 10 each | under 0.3% |
| certificates for indexes | 28,200 indexings | 16 to 30 each | 1 to 2% |

So **2 to 4% of the image's size with everything** (*est.*), without the types and signatures of 6.1, and nothing of it is shipped. `FIX` makes images smaller. The inlining of `bytecode-opt.md` costs 11%, for comparison. A profile's size is not estimated.

**Versions.** The VM and ahead of time take images of their own version alone, as today: 34 once `claude/05-baseline-jit` is in. **Nothing on this page needs another**, but `FIX`, which would be 35 (B5), together with the marks of `bytecode-opt.md` if these are taken.
The full image has the same version and another form. Each kind of facts has a version of its own, so claims can be tried without breaking an image that somebody has. The hash of the instructions' names, which loaded modules have, is to cover the natives' signatures and be in every image. A profile names things by the source and outlives them all.

**No promise that an old image can be compiled.** Java and .NET promise it, and pay with formats that they can never mend. The natives' names, 585 of them, change with the runtime. Who ships a plug-in as an image compiles it again for a new version, as for the VM today.

## 9. Beside the HIR's own way to MIR

`mir-routes.md` has two ways into MIR, one from the HIR for ahead of time and one from bytecode for the JIT. The choice is between that and one way:

| | from the HIR | from bytecode |
|---|---|---|
| **types, forms** | all of them | all of them, by the full image (6.1, 6.2) |
| **facts** | all that the compiler proves, straight from memory, no check | ranges, effects, keeps; each needs a format and a rule. The rest is found again, by analyses written for bytecode |
| **front ends to write** | a second one: some 50 kinds of expressions with evaluation order, `finally`, `with`, comprehensions, generators, defaults. The names of the built-ins are C++'s (272 of them, [hir-json.md](hir-json.md), "To decide") | **one, which the JIT needs in any case.** 157 instructions, the control flow already made simple, natives with names of their own |
| **tests** | the two ways have to agree: C++, the VM, and a third meaning | one meaning, the interpreter's, for all that the VM can run; and the ledger |
| **threads, `ffi`, hosts** | as soon as MIR can | the same, by the full image. Without the interpreter as a reference until the VM can |
| **images without source** | no | yes: plug-ins compiled where making code while running is not allowed (iOS, consoles), a cache that is an image |
| **a wrong fact** | a wrong program | found by the check |
| **what it holds back** | nothing | each change of the bytecode has one more user; the VM's needs (256 registers, small images) press on ahead of time |
| **speed in the end** | the best possible | *est.* the same where types and ranges come back; 6.3 has to show it |

### 9.1 Is there a large advantage? No

The owner's measure is whether bytecode, in two forms or redesigned, is much better for ahead of time than translating the HIR to MIR. **What gets better, and by how much:**

| hoped for | by how much | large? |
|---|---|---|
| **faster programs** | not at all. The passes on MIR and the back end are the same, and the facts are at best the same. Where a row of 6.2 stays open, slower | **no** |
| **one front end, not two** | some 4,000 to 6,000 lines not written (*est.*; the VM's generator, which does the same kind of work, has 5,100) | real, but eaten up by the next table |
| **the checks**: a wrong fact is found | a fault of the compiler's found in the build and not in a program. No such fault is known to have been the reason for anything here, and the HIR's facts have checkers as well: certificates (`tests/certificates.py`), `formal/` | middle |
| **images without source** compiled ahead of time | the one thing that the HIR's way cannot do. Nobody has asked for it: shipped native modules are not planned ([loading.md](loading.md), 5), and extensions are bytecode for the VM | none today |
| **the VM as a reference** for the same code | the VM and C++ give the results to compare with in both cases; bytecode allows it function by function | small |
| **shared with the JIT**: `py`'s operations, passes, back end | shared in both cases, since they meet in `py` (`mir-routes.md`, section 1) | none |
| **the JIT's record** | read in the HIR in both cases (5.1) | none |

**What it takes** (lines, *est.*, but for what is there; Python, and OCaml where the reference needs it):

| | from the HIR | from bytecode, by C of 6.4 |
|---|---|---|
| front end to MIR | 4,000 to 6,000, new | 3,000 to 4,000 (633 are there, for a part of the instructions). The JIT needs perhaps half of it in any case |
| the generator's changes | 0 | 1,000 to 2,000, in two languages |
| the translator to the VM's image | 0 | 800 to 1,500, in two languages |
| the facts written, and their check | 0: they are read from memory | 2,000 to 3,000 (`verify.cpp` has 2,400) |
| analyses for calls, escapes, ownership, roots, threads | **0**: they are there for the HIR, 12,900 lines with their lowering's part, and ported to Python in large part | 3,000 to 5,000, written again for bytecode |
| signatures of natives and built-ins | needed | needed |
| tests | the corpus by three ways | the same, the ledger, images broken on purpose |
| **together** | **4,000 to 6,000** | **10,000 to 15,500**, of which the JIT needs about 2,000 |

Lines are a poor measure and these are guesses; but each row of the right column is there because of the way through bytecode, and the largest ones because of the requirement that nothing be lost. From the HIR nothing is lost to begin with.

**So: no large advantage, and I recommend the HIR to MIR**, as `mir-routes.md` had it (section 4, step 5).

**Why this page said otherwise.** Its first recommendation took it that little had to be carried, as the ranges come back on MIR, and that what does not may be slower. Then the one front end was worth it. Once nothing may be lost, the saving is spent several times over. The page's own measurements support this: by speed alone half of 6.2
would not have been needed.

**What would turn it round again**: images without source that have to be compiled, for a store or a console where a plug-in comes as an image; or an optimising JIT that turns out to need the rich form for itself. The first would be a reason for 6.4's C, and steps 0 to 2 of section 10 would be the start.

**What is not known**: the size of a front end from the HIR. A trial on `bench/vm_jit/typed.py`'s seven functions, as `mir-step3.md` did it from bytecode, would show it early, and by the test that joins the ways: the same function by both, the same results.

### 9.2 What stays, whichever way is taken

| | why |
|---|---|
| **the table of instructions and natives with types and effects** (4.4; step 0) | the JIT's front end has 4 natives by hand and `verify.cpp` 224 of 585; the HIR's built-ins need the same signatures for MIR |
| **the JIT's record**: P0 and P1; P2 was measured and is not in 0.5 (5.1, 5.3) | the owner's requirement; the HIR's way makes it simpler |
| **`self`'s type** in a generated `__init__`; `for` over bytes without a list | the JIT and the VM gain |
| **the ledger** (6.3) | C++ and MIR from the HIR ask the same analyses, so it is a cheap test that MIR's front end asks for all of them |
| calls taken in (6.5) | apart from all this |

`FIX` (B5) is as before: for the interpreter and boards alone. The full image, claims, their check, the translator and typed sets *for ahead of time's sake* are not built. Whether the VM gets typed sets for its own speed is a question by itself.

### 9.3 For and against bytecode, as weighed before

**The case for it** (B1 was decided on this): the JIT's front end has to exist, and all that is mended for ahead of time is a gain for it. The ranges, the largest loss, come back mostly by a pass that the JIT wants as well. The interpreter is a reference that can be run on each function. And C++ from the HIR stays.

**What speaks against it, honestly**

1. **If the best code ahead of time is all that counts, the HIR is the better source.** Bytecode is a form made for an interpreter, and ahead of time then undoes a part of it. I would choose the HIR if no JIT on MIR were planned.
2. **The requirement of section 6 takes away a part of the advantage.** To say all, bytecode becomes nearly as rich as the HIR, the generator gets a second mode, and some 10 analyses are written again for it. From the HIR all of this is there. What is left on bytecode's side is the one front end,
   the check, and images without source. 9.1 weighs that.
3. **For code that the VM cannot run the reference is C++**, as it would be from the HIR.
4. **Claims are easy to add and hard to be rid of.** Each is code in two compilers and a check. By the requirement they go in all the same, so each needs its row, its rule and its test.
5. **It changes a proposal**: `mir-routes.md` has "the HIR to `py`" as step 5 of section 4. [jit.md](jit.md) 9.4 says "Proofs do not go in" the image; the VM's image keeps to that.

**Not recommended in any case**: the HIR as JSON inside the image (15 times the source's size) for ahead of time to read, which is the HIR's way with a detour.

## 10. Steps, and what each has to show

These are the steps of the way through bytecode. If 9.1 is followed, step 0 is left of them, and P0 and P1 of 5.1.

The profile has steps of its own, P0 to P4 in 5.1, which wait for none of these but P3. Each is useful if the next is never taken. Step 0 serves the JIT and the VM's check by itself.

| | step | when | measured | goes on if |
|---|---|---|---|---|
| 0 | **The table of 4.4**: instructions and natives with types and effects, read by `verify.cpp`, the JIT's front end and a test. `self`'s type. `for` over bytes without a list | 0.5 | reads with their full type (90.1% now), by section 12's walk; natives without a rule (some 350 of 585 now) | over 94% (the rest needs `TYPE`), no native without a rule that a typed program uses |
| 1 | **The full image**: the generator's second mode, the type table, natives by name for sets, dicts, threads, `ffi`, hosts, the prefix for registers, `TYPE`. The list of 6.3, point 2. Apart from it, if it is wanted, `FIX`, image version 35 (B5) | 0.5 | reads with their full type; programs that pass `check` and give a full image (92.6% give the VM's now); functions of typed programs with dynamic operations (3.6% now) | **all programs give one**; typed code has no dynamic operation that C++ does not have; over 99% of reads typed and the rest named; the VM's images byte for byte as before (but for `FIX`, by section 7's rule); each constructor of the HIR has its row |
| 2 | **The check in Python** for full images, from the table | 0.5 or 0.6 | images of the corpora accepted; those broken on purpose refused (the fuzzing of `tests/loading_test.py`); its time | all accepted, 100,000 broken ones neither crash nor pass and misbehave |
| 3 | **Ahead of time without claims**: bytecode, MIR, then C by `snkbe/cgen.py`, so without waiting for the native back end. First functions on numbers, lists, fields and calls, then handlers and generators | 0.6 | the corpus's output against the VM and C++; the share of functions translated; time beside C++ on section 3's ten programs and are-we-fast-yet with hints; the ledger for the kinds that are found again | the same output and tracebacks for each program translated; **the gate**, below |
| 4 | **Claims**, one kind at a time, in the order of their gain: ranges, effects, certificates, `keeps`. The analyses done again; thread facts. Ranges by the profile beside them (5.1, P2 and P3) | 0.6 | the ledger; each kind's gain and cost; ranges by a claim against a test at the entry | **the ledger has no weaker or missing entry over the corpora**, no row of 6.2 is open, and time beside C++: 1.05 as the mean and no program above 1.15 |
| 5 | **The VM learns the full image's words**: typed sets and dicts of any key, then threads | after the gate (B6); threads as decided | functions that the VM can run in both forms, compared | the same output |
| 6 | **Images from outside** compiled ahead of time | after 0.6 | hostile images; the wrong claims of 4.6 | |

**The gate after step 3.** Times beside C++ from the HIR, geometric mean, both compiled by the same clang:

- **up to 1.35** (what C++ loses without ranges): go on with step 4;
- **above that**, and a look at where the time goes says that it is lost forms and not missing passes: ahead of time gets its own way from the HIR, as `mir-routes.md` has it. Steps 0 to 2 stay useful for the JIT and the check, and the claims are not built.

The gate says whether to go on, and step 4's condition whether the requirement is met. Until it is, a function with an open row goes by C++.

## 11. Decided, and what is open

By the owner, 2026-12-30, as passed on by the session that coordinates the work.

**What holds:**

- **B9. Ahead of time, MIR is made from the HIR**, by the measure of 9.1 and with the layers of [ir-layers.md](ir-layers.md) (I1, L2): from H2, by way of a flat form in the compiler's memory. The VM and the JIT start from the VM's image, as now.
- **No rich bytecode as a file** (I4 there), so none of A, B and C of 6.4 is built (B8). What was good in C, one form and one generator, is the flat form.
- **The JIT's record serves ahead of time too**, C++ included (5.1): P0 and P1 in 0.5; P2 was measured and is not in 0.5 (5.3).
- **No information is lost** (section 6). It is met by facts that are handed over in memory; the ledger of 6.3 is its test.

**What was decided first and has no object any more**: B1, bytecode as the one way into MIR, is replaced by B9. B2 (claims with a check), B3 (every image is checked), B4 (no promise for old images, where it was about ahead of time) and B7 (where the facts stand) were about compiling images. They count again if images without source are ever to be compiled.

**Open:**

- **B5. `FIX` in 0.5?** For the interpreter and boards alone: 34 is taken by `claude/05-baseline-jit`, so it would be image version 35, and that branch gave the JIT most of the gain. I recommend it only if that gain is wanted, in one change with the marks of `bytecode-opt.md`, under section 7's rule.
- **B6. Typed sets and dicts in the VM.** It was to be "after the gate" of section 10, which is gone with B1. It is now a question of the VM's own speed.
- **The options' names** for the JIT's record (5.1), and calls taken in for the VM in 0.5 (6.5).

No step is begun here.

## 12. How it was measured

At `827bbb5d` (0.4), on a shared virtual machine with 4 CPUs, clang 18. The scripts were not kept in the tree.

- **Images**: `snakehead build --vm` on the 1,676 files under `tests/corpus`, `tests/cases`, `bench` and `demos`. 1,532 gave an image, 121 passed `check` and were refused for the VM, 23 did not pass `check` by themselves. Two images with reflection's facts are not read by `tests/image_listing.py`.
- **Types**: a walk forward over each function, to a fixed point, from the parameters, the registers' types, fields, callees' results and `verify.cpp`'s natives. A function of the same name and length in several images counts once. The
  walk is a prototype, not itself checked. It stops at the first gap, so what lies behind one is not known.
- **Section 3's table**: a copy of the compiler in which the lowering and the effects are told that no int has a range, or that no object stays in its frame; `-X no-relations` and `-X no-opt` for the others. The outputs of all builds, of the interpreter and of the JIT were the same.
- **Threads in bytecode** (6.1): the same copy, with `threading` let through and the runtime's functions that have no native taken by their C++ name. The images were written and not run.
- **Translating** (6.4): a program of 80 lines of C++, `-O2`, from arrays in memory, the fastest of 5 runs of each image. Virtual registers were made from the images' own, a new one for each value that stays in its block, so that there are fewer than a generator would make. Its output was counted and not run. A load is `load_image` timed in a VM without the check, the fastest of 3 to 5; 84 us is the median of 40 programs.
- **The ledger** (6.3): the same copy, printing what `Facts` notes, `snakehead emit cpp` on every sixth of the tests' programs.
- **Classes by value**: `SNAKEHEAD_VALUE_CLASSES=off`, 7 runs.
- **Not done**: no bytecode was compiled ahead of time, no full image and no profile was written, and no claim was checked. All about the speed of that route is a guess until step 3.
