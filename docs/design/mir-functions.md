# MIR's JIT: units that are functions

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: steps 1 and 2 of section 6 are built** (2026-12-31), as a trial and off by default; the rest is a design. Sections 9 and 10 have what came of them. The goal is the owner's: 「mIRの当面の目標はpypy, lua jitより早くする」. It follows [mir-calls.md](mir-calls.md), whose section 6 asks for it; the distance to PyPy and LuaJIT is in [mir-bench.md](mir-bench.md), section 5.

- **A function becomes a native one**: values go in and come out in the processor's registers, and a unit calls another directly.
- **The VM's frames are written only when a unit is left**, by each function on the way out. In a model by hand this takes half the time of writing them at each call.
- **Nothing new is asked of the collector**: today's units never run while it works, and that stays so.
- First came `Permute`, `Queens` and `Towers`, which were behind LuaJIT by 1.8 to 4.4 times and spent over nine tenths of their time in such calls.

## 1. What was measured for it

**What a call costs**: `Permute` written in C as a unit would do it, with all its tests (`backend/bench/frames.c`), ms, 7 runs each, the least and the median:

| | short functions called | short functions put in |
|---|---:|---:|
| frames written at each call | 20.1, 22.9 | 19.2, 21.3 |
| **frames written on the way out** | 12.7, 13.1 | **10.0, 11.2** |

Today's JIT takes 46, LuaJIT 10.2, PyPy 124. So level with LuaJIT is within reach here, and only in the second way. gcc is a better back end than ours: this is a bound, not a forecast.

**How often the collector wants a step** (its calls counted by a debugger): each 0.23 to 0.45 ms in `Havlak`, `Storage` and `DeltaBlue`, each 1.4 to 2.5 ms in `Json` and `CD`, once in all in `Permute`, `Towers` and `Richards`. Leaving some native frames that seldom costs next to nothing.

**What the functions hold**: of those of the 14 programs' own modules most have only instructions that a unit takes already: all of `Permute`'s, `Queens`' and `Storage`'s, 41 of `Richards`' 50, 40 of `Json`'s 61, 61 of `DeltaBlue`'s 90. (By the instruction alone; some are refused for their types.) What the others lack is mostly `raise`, which is seldom reached.

## 2. The form

```text
 the VM, today's JIT        entry: arguments from the VM's registers --> unit
 a unit                     call unit(its arguments, file, frame) --> value, status
                            status 0: go on          else: write my own frame and registers, return the status
```

- **Arguments and the result** have the machine form of the *declared* types: an int's word, a float, a reference, an `Any`'s word. That is known from the image alone, so a caller and a callee agree without having seen each other. What an `Any` holds is tested in the callee, as at a loop's head.
- **`file` and `frame`** are where the callee's VM registers and its frame would be. They are numbers on the way: nothing is written there while all goes well, but what an instruction of the VM's reads (`mir_do`).
- **The status** is 0, or what a unit answers today (the pc, and whether an exception is on its way) with a bit that says "left". One test after each call, as after `mir_do` today.
- **A call goes through a word of the callee's record**, `Func.unit`. So code can be replaced or dropped, and a method is called through the class's table as it is, however many classes there are: the 19 loops of mir-bench.md that a method of several classes stops need no record of types. All functions that can be meant have to have the same form of arguments; else the call is not taken.
- **Short functions still go in** where they do today.

## 3. The way out

The innermost function writes its registers and answers its pc, as now. Each caller, finding a status, goes to a cold block of that call: it writes the registers that are read later, the callee's frame (function, registers' place, the result's register, no way back into machine code) and its own `ip`, and returns the same status. The outermost sets `nframes` and `regs_used` once. The VM goes on in the innermost function, and each `RET` goes on in its caller by the interpreter.

- **This is `write_frames` and `clear_window` of today's units**, done by several functions in place of one.
- **What lives across a call** is in saved registers or on the native stack, where the allocator puts it. The collector never sees that: it takes a step only at a safe point, there a unit has left, and so have all that called it.
- **An exception** is the same way, with its bit.
- **After a way out the functions that were open end in the interpreter.** New calls enter units again at once; a loop that is still going does at its head, by its own unit.

**No unit is under way when the VM changes code.** A unit calls only units and `mir_do`, which runs no code of the program. So a unit can be dropped or made anew without asking who is in it. (By this thread. Several threads that share the code are an open question for today's loops too.)

## 4. Entry, limits, polls

- **Asked at a function's entry, once**: whether there is a frame and registers left, and whether the VM wants something (an interrupt, the collector). If so it is left before anything is done, and the VM does the call as ever: `RecursionError` comes from it. Loops ask at their heads as today.
- **The native stack** has a limit of its own, since a program may allow 50,000 calls: the entry from the VM sets the last frame that units may reach, at most 1,000 on. Then the same comparison is for both.
- **When one is made**: after so many calls from today's JIT, by a count at the function's entry (only where MIR's JIT is on). A callee that has no unit yet is asked for at once when a unit wants to call it; that way out is not counted as a failure.
- **A callee that cannot be a unit**: the caller is left before the call. If that is where it is always left, it is given up, as loops are.

## 5. What it does not solve

| | |
|---|---|
| `Havlak`, `Storage`, `DeltaBlue` | half to three quarters of the time is in the VM: new objects, the collector |
| `Bounce`, `Mandelbrot` | their loops are in MIR's code already; why it is slower was not looked at |
| `Richards`, 0.26 of PyPy | its loop calls a **function value**, and some 10% is tests of `Any`s in the VM: step 3, and hardly enough by itself |
| generators, handlers in a function, `*args` | refused, as today |

## 6. The order (**[Proposed]**)

Each step is measured before the next begins.

1. **Known functions**: entry, direct calls, recursion, the way out. `Permute`, `Queens`, `Towers`. **If `Permute` is not under 20 ms (it is 45), stop and look again.**
2. **`raise` on a cold way, methods through the class's table, loops that call units**: `Json`, `DeltaBlue`, `CD`.
3. **Function values**, whose captured values the callee takes from the object: `Richards`.
4. **Going on behind a call of what is no unit** (mir-calls.md, section 2): only if the measurements ask for it.

Apart from it, small, at any time: `sqrt` and `abs` as instructions (`NBody`, `Bounce`).

## 7. Is it right?

The tests of today's units, and for what is new:

- each guard made to fail at each depth of a recursion, so that ways out through several frames are met; random programs that call each other and themselves;
- a register or a frame's field forgotten on purpose must be noticed (`test.py lose`);
- `RecursionError` at the same depth, and tracebacks with the same lines, as by the interpreter;
- the collector made to want a step at each n-th poll, so that it runs at every kind of place. (With the stress collector no unit is ever entered, so it tests none of this.)

## 8. Open

1. **How much `mir_do` relies on the frame**: it is called for bodies that were put in today, without their frames; whether each helper still does right at any depth has to be read through.
2. **Whether a poll at each entry is felt** in the smallest functions. The model has it, and is fast enough.
3. **Compile time**: functions are more and longer than loops. The compiler still works on the program's own thread ([mir-thread.md](mir-thread.md)).
4. **Versions for the types of arguments** (an `Any` that is an int here and a float there): one unit for each function at first.

## 9. Step 1, built (2026-12-31)

`snkpy/unit.py` (`begin_whole`, `call_unit`, `way_in`, `last_words`), `runtime/vm/jit/mir.inc` (`mir_left`, `optimise`), the stencils `WHOLE` and `WHOLE_HOT`. The figures are in [mir-bench.md](mir-bench.md), section 6. **`Permute` with hints takes 15 ms, where 20 was the limit for going on.**

**As designed**: the arguments' form, the status, the frames, the entry's questions, the limit of 1,000. What differs, or was not foreseen:

- **A function without a loop or a call has a unit for other units only.** The way in from the VM costs more than such a function gains: `Richards` and `Json` were 15 to 30% slower until this.
- **A function that will have no unit, or such a one, loses the count at its entry**: calls go past it.
- **An `UNBOX` to a list, a str or an object of a class** was missing, and stopped nearly all code without hints. It compares the object's type with the one that was met there, as today's JIT does, and has the VM look at another.
- **A function that finds values in other registers than its parameters'** is refused: what a function value caught is there.
- **A callee without a unit yet** may be waited for 2,000 times; then it counts as one that has none.
- `SNAKEHEAD_VM_MIR=..,why,stats` says where functions' code was left most often.

**What the tests found**, all mended: two errors that loops had too. A constant that is an `Any`'s word was taken for a float where a field, a list or a native reads it; now it is refused if the reader is not known. And `print`'s `sep` and `end` were not known to be read.

**Tested**: `test.py functions`, which is new (recursion through exceptions, large ints, many arguments, the collector, tracebacks, `RecursionError`), in 146 ways with guards that fail; 370 random programs, 3 of them too slow; the repository's 1,714 programs, with 45,527 pieces of code in 1,202 of them; `tests/vm_jit_test.py` with it and without. Not tested: random programs that call themselves; the stress collector, as before; several threads.

**What stood in the way then**, by where code is left or refused (section 10 has what is done):

| | |
|---|---|
| `Richards` | a call of a function value; `==` of objects of a union; a global that is `None` or an object |
| `Json` | `==` of a str and `None` or a str (`_is_white_space` and its like): the VM could do it |
| `CD` | dynamic operations with a name (34), `free_var` |
| `Json`, `DeltaBlue`, `Storage` | **left at the entry while the collector marks**, tens of thousands of times: a function that stores a reference is not entered then. The barrier itself, in the cold code, would end that |
| all | `raise` is no instruction of a unit's: it is left there, which counts as a failure |

## 10. The collector, `==`, and step 2 (2026-12-31, later)

- **Code runs while the collector marks.** A stored reference is told to it (`shade`), behind one test of a byte. The call for it leaves every register as it was, so a loop's values stay where they are (`!` in `emit.py`). No loop or function asks at its entry any more whether the collector marks.
- **`==` of values of which not all is known**: two strs of at most 8 bytes, or of different lengths, are compared in the code. The VM answers for the rest (`mir_eqt`), unless an object's own `__eq__` might be asked: there the code is left. The VM's general comparison was no way: `Json` took 2.4 times as long with it.
- **A method** is called through the object's class, however many classes there are. The callee's record says how its unit takes its arguments (`unit_form`), and the caller compares that with what it passes. So a class of a module that is loaded later is no danger.
- **A block that ends in `raise`** is left without counting as a failure. `raise` itself stays the interpreter's.
- A function whose loop begins with its first instruction may be a unit too. It had been left out.
- `SNAKEHEAD_VM_MIR=..,upto=N` makes no more than N pieces of code: to find the one that is wrong.

**What the tests found**: a caller that was left wrote over the registers of the function it had called, where a `MOV` had made a copy before the call. That was in step 1 too, unseen until liveness was made more exact. `test.py methods` is new: classes that differ in a method, `==` of strs, `None`, numbers and objects with their own `__eq__`, references stored while the collector marks.

**Tested**: `functions`, `methods` and `same` in 146 ways each; 320 random programs; the repository's 1,713 programs (47,033 pieces of code in 1,205 of them); `tests/vm_jit_test.py` with it and without. What section 9 says is not tested is so still.

**What stands in the way next**:

| | |
|---|---|
| `Richards` | a call of a function value (step 3): the scheduler's loop is left there |
| `CD`, `DeltaBlue` | an attribute or a method of an `Any`: nearly all their functions without hints are refused for it |
| `Havlak`, `Storage`, `DeltaBlue` | new objects and the collector, in the VM |
| `Bounce` | its loop is in MIR's code; not looked at |

## 11. Values of no known type, and function values: step 3 (2026-12-31, night)

**What is in the code now**, where the type of what an `Any` holds is one of the two that were met there first (`known_class`, the cell of that place):

- **An attribute read and written.** The cell has the field's place and what it holds: an `Any`, an int, a bool or a float. A number is taken from the field as it is and made no `Any` in between. An object stored in a field that is declared for a class passes if one of its type did.
- **A method called.** The function is found by the object's type (`call_any`). A function has a third way in, `any_unit`, which takes `Any`s and gives one: it tests and converts what the unit wants, or says that it does not take it, with nothing done (`OTHER`). `mir_epoch` counts how often the objects of a class were given methods of their own; a cell of an older count is not believed.
- **A function value called** (`CALLF`): the first code for the place records the form of the function that it met; the next calls whatever comes with that form. An `Any` that is a function goes the way of a method.
- **Variables of the function around it**: the caller puts what the function value holds behind the arguments, where the interpreter has it too, and the unit reads it there. The box of one that is set inside too is a tuple of one. Where the image does not say its type, it is looked up where the function value is made (`closed`).
- `is`, a truth value, `None` where it may be, items of a list of `Any`s, comparisons of ints; functions made (`FUNC`, `BIND`).

**The VM does the rest, and comes back** (`mir_outside`). A unit asks it to run a function that has none, or an operation that may run code of the program. Before this **one function that could not be compiled took all that called it with it**: each left for it 200 times and was given up. That was the reason for most of what was slow without hints. What it needs:

- The frames of the units under way are not written, but count towards the recursion limit.
- The VM may give up the code of a unit that is under way: code and cells are freed once none is (`mir_free`).
- It goes 16 deep, for the native stack; beyond, the unit is left as before, which counts for nothing.

**What a refusal is kept by**: the instruction **and the types of what it reads**. One path on which a value was `None` had stopped the instruction for all others.

**A number that is met often makes the code anew**: a place whose value was only recorded, never tested, had kept its slow code. A place that met a number first and something else later is taken for no number from then on, in place of three tries and none.

**Errors found by the tests, all mended**:

| | |
|---|---|
| A register whose value is not known where two ways meet was written as 0 when the unit was left | since step 1. Now such a unit is refused, or the register is known to be dead: `RERAISE` was taken to read them all, and what a handler reads was wanted everywhere |
| `enter` with an edge that is not taken went on behind another block | since the first trial. An exception was lost: a division by zero, inlined, whose result nothing used |
| A store and a read by the VM shared one list of effects | a field read again after `x.a = ..` could be the old one |
| The compiler read the image after the interpreter had changed it (`QDYN`) | it refused what it knows |
| A class's hidden last field, `<attrs>`, was taken for the first field of a class below it | `Richards` gave a wrong answer |
| The number of a type was read as that of an operation (22: `is not`) | `Havlak` crashed. **No test had so many types**; `test.py anys` has now |

**Not done then** (section 12): a function that takes an object for one of a class below its declared one, without a word in the image, was refused where it reads a field (`fn` in `Richards`: two of four).

**Tested**: `values` and `anys` are new. They, `functions`, `methods`, `same` and `two` in 146 ways each; 170 random programs, 1 too slow; the repository's 1,713 programs (61,106 pieces of code in 1,245 of them); `tests/vm_jit_test.py` with it and without; each program of section 8 of [mir-bench.md](mir-bench.md) checks its own result. Not tested: what section 9 says; loading a module while a unit is under way; the native stack of a thread.

## 12. What `Bounce` and `Richards` wanted (2026-12-31, last)

**`Bounce`** had all its time in one loop's code. It was the code's quality, no missing optimisation:

- **A field was read by three instructions**: the address copied, the offset added, the load. A constant offset is now part of the load or store (`Allocation.fold` in `snkx64/alloc.py`). The loop's function went from 3,061 instructions to 1,661.
- `x | 0`, `x + 0` and their like are left out (`flat.py`, `NEUTRAL`).
- **`abs` called the VM**: 15% of the time.
- **Two polls in each round**: the way back from a body that was put in was taken for a loop.

What is left is branches that are hard to foresee, and the polls.

**`Richards`**: the compiler gives a parameter the class that all its values' classes have above them, and lets the function read the fields of the one below that it means. The image said only the first. Now the variable's register has the class whose fields it is asked for (`taken_for` in `vmgen.ml`), unless it is asked for those of two that are not above each other. **The image's form did not change.** Images that the verifier looks at are as before: they say it in another way.

The last call that was left there was an error: a function value's form was recorded in the first version of a block only.

**Tested**: as section 11, on this code: the six programs in 146 ways each (`two` before the last changes), 80 random programs, 1 too slow, the repository's 1,713; `tests/vm_test.py` for the images; `tests/vm_jit_test.py`. There the bound for the code that a REPL leaves behind is 4 KB with MIR, where it was 2: the pieces are smaller and fill the holes in another order. It does not grow: the same after 60 definitions and after 200.

## 13. New objects in the code, and the code itself (2026-12-31, night)

**What `Storage` and `Havlak` wanted**: new objects. Before, each was a call of the VM's (`mir_do`), and `[None] * n` made two lists.

- **The code takes the cell itself** (`unit.py`, `cell`, `makes`), as the collector's `allocate()` does: a free one or the page's next, its bit in the page, the bytes counted. So do objects of up to 14 fields, lists and tuples of up to 14 items, `[x] * n` of a known n, and function values with what they hold. **While the collector marks or sweeps, or wants a step, the VM makes them**, so its rules are in one place. The collector itself is as it was. `static_assert`s in `mir.inc` hold the layout that the code relies on.
- **`[x] * n` is one list** (`list.fill`). That is the VM's part of `claude/05-gc-speed`, taken over as it is there.
- **`Dictionary.at` called the VM five times for one key**: the types of a union as objects, and the test itself. A type is one object now for all the code that names it, and an int, a `None` or an object of the type that passed before passes in the code.
- `==` of objects of classes without an `__eq__`, bound methods as values, `list.own` and `free_var` are in the code, or are a short call.
- `SNAKEHEAD_VM_MIR=1000,why,stats` lists what the VM did for the code, by instruction, and how often. That showed all of the above.

**What `Bounce` and `Richards` wanted**: better code. All of it is in the back end, or in passes that know nothing of Python:

| | |
|---|---|
| the value that is **used least** goes to memory, where it was the one needed last (`alloc.py`): a use counts by the loops around it | what a loop reads was in memory all through it |
| a value may live across a call in a register that the call changes, and is **saved at the call**, if it is used more often than that | floats across any call were always in memory |
| the VM's variables and functions are reached **from the code's own place**, with no address in a register (`NEAR`) | each poll took two instructions more |
| a load, its test and the branch are one instruction; so are a comparison and the choice by it, and an address with an index | |
| **a block that only asks** which way to go, of what each way in brings, is gone past (`tidy.py`, `go_past`) | a bool was made, stored and asked again |
| where ways meet that each know a place's value, the block **gets it as a parameter** if it is read (`loads.py`) | it was read again |

Compiling takes about 10% longer than before these (0.31 s for `Havlak`'s 102 pieces, 0.28 before), and the code is 17% smaller.

**Tested**: `test.py makes` is new: objects of many sizes, lists of all kinds, function values, kept and dropped while the collector works. It and the six before it in 146 ways each; 360 random programs, 1 too slow and 2 that do not compile; the repository's 1,713 programs (61,184 pieces of code in 1,245 of them) and `tests/vm_jit_test.py` with it and without. In a run before, one program differed: it prints a set of strs, and does so without any JIT as well. Not tested: what section 9 says is not.

**What is left**: the figures are in [mir-bench.md](mir-bench.md), section 10. `Havlak` spends about 40% of its time in the collector, whose pace is looked at on `claude/05-gc-speed`: with `SNAKEHEAD_GC_PACE=8` it takes 445 ms where it takes 612. Each step of the collector still leaves all units that are under way, some 160,000 times in one round of `Havlak`; what that costs was not measured.

## 14. What stopped other programs (2026-12-31, last)

`are-we-fast-yet` alone had shown what to do until then. The reasons that the compiler gives, counted over a quarter of the repository's programs and `pyperformance`'s, showed other things:

- **A native that may run code of the program is called by the VM** (`mir_outside`), and the code goes on behind it: dicts, sets, sorting, `min` and `max`, what is true. One such call had given up the loop. Natives that run none, but had no effects written in `natives.sig`, are called as the others are (`no_code`, `may_call`). What looks at the frames, or collects, is still refused (`exc.`, `sys:`, `vm.` and others).
- **The other operations of `Any`s** (`in`, slices, `str`, `**`, ..) go the same way (`OF_VM`).
- Large constants, the first item appended to an empty list, a variable declared for a class below that of what it is given, the default of an argument left out.
- `allocate()` divides no more where the size is not known when it is compiled (`gc.hpp`, `cell_index()`). Nothing was gained by it that can be told from the noise.

`pyperformance`, the fastest iteration of two runs, ms:

| | section 13 | now | PyPy | PyPy / now |
|---|---:|---:|---:|---:|
| richards | 2.82 | 1.32 | 1.27 | 0.96 |
| nqueens | 35.9 | 35.7 | 31.4 | 0.88 |
| fannkuch | 131 | 113 | 64 | 0.57 |
| nbody | 5.85 | 5.91 | 6.77 | 1.15 |
| chaos | 6.72 | 6.86 | 6.66 | 0.97 |
| deltablue | 0.48 | 0.40 | 0.36 | 0.90 |

**So here MIR's JIT is level with PyPy at best, and not twice as fast**: these six are what to look at next, more than `are-we-fast-yet`. `Storage` with hints takes 48 ms (58).

**An error found by the tests**: `x == n`, an `Any` beside a number, read the number as an object's address. It was there before, behind an instruction that stopped such code.

**Tested**: as section 13, on this code: eight programs in 146 ways each, 240 random ones (3 too slow, 1 that does not compile), the repository's 1,713 (68,485 pieces of code in 1,257 of them; `dyn_typed_sets.py` differs, which prints a set of strs), `tests/vm_jit_test.py` with it and without, `tests/vm_test.py`, the collector's 141.

**What stops loops now**, in those programs: generators (`RESUME`, the most by far), more than 62 registers, `YIELD`, `LGETV`, `print`. In `fannkuch` the time is in slices, `pop` and `insert` of the runtime's.

## 15. What `Permute` and `Havlak` wanted (2026-12-31, after that)

- **Code that has recorded enough is made anew without recording** (`recorded_as`, `settles`). An `Any` that was no number was recorded each time, for ever. The counter of failures counts these words too, a failure as 64 of them. After six codes nothing is asked for any more (`NO_MORE`).
- **The new code asks for the type that an `UNBOX` met**, as a constant, and is left for another (`MET`), where the old one had a way through the VM beside it. So the next test of the same object is known.
- **What was worked out, or asked, in a block above is not again** (`loads.py`). An address and a constant are one with the load; `(x | 8) & 1` is `x & 1`.
- **A negative index is not looked for until one is met** (`NEGATIVE`, `item`).
- A short function's body goes in, once, where it calls itself (`inline.py`, `ITSELF`). Loops begin at a multiple of 16: the same code of `Sieve` had taken 28 or 33 ms by where it lay.

| fastest, ms | section 14 | now | PyPy | LuaJIT |
|---|---:|---:|---:|---:|
| Permute | 23.2 | 11.9 | 120 | 9.2 or 12 to 13.5 |
| Queens | 23.7 | 15.3 | 79 | 40 |
| Towers | 18.7 | 13.9 | 116 | 18 |
| Json | 52.1 | 47.8 | 67 | 62 |
| Havlak | 631 | 581 | 501 | 2496 |
| Havlak, with `claude/05-gc-speed`'s `gc.cpp` | | **469** | 501 | |

- **The mean of the 14 is 2.57 of PyPy's** (one run by turns).
- **`Permute` is level with LuaJIT**: that has two speeds, by the process: 9.2 ms in two of eight, 12.2 to 13.5 in six. This code took 11.8 to 12.0 in all eight.
- **`Havlak` is ahead of PyPy only with the collector's changes of `claude/05-gc-speed`** (its commit 347df4d2; it waits longer since, which was not measured here). They are not on this branch.
- Compiling takes a quarter longer for `Havlak` (0.37 s, 118 pieces), as code is made anew more often.

**Tried and taken out**: the frame made, and registers saved, only where a function goes on to call something. `Permute` 4% slower, `Towers` and `List` 3 to 6% faster: no gain on the whole for 130 lines.

**Tested**: eight programs in 146 ways each, 120 random ones, the repository's 1,712 with the same result, `tests/vm_jit_test.py` with it and without. Two differed: `dyn_typed_sets.py` (a set of strs, as ever), and `std_re_assertions.py`, which took more than the 5 s that a program has there when four run at once and every guard fails; alone it takes 4.3 s and is right. That is the compiler's time.

## 16. Generators, `fannkuch`'s lists, and the collector while code runs (2026-12-31, on `claude/05-mir-objects`)

- **A generator's body is a unit of its own** (`gen_pc`, printed as -2; `begin_gen`, `yields`). It is entered at the start or behind a `YIELD`, by a jump over the places; its registers stay in the generator's object, and
  a `YIELD` writes back what was changed. `for x in gen()` calls the unit straight (`RESUME`: `stepped`, `resumes`); a list, a range, `enumerate`, `zip` and their like are stepped in the code or by `mir_step`.
  Generators are never put into their callers. `forget()` drops the unit and what the cells know (`mir_epoch`).
- **Functions that take the values themselves** (`QUICK`, `vm 60` on; `quick`): slices, copies, `extend`, a slice's store, `pop`, `insert`, `fill`, methods of sets and lists, `pow`, `int()`, `random()`. They answer 0
  where the case is not theirs, and the VM does the instruction as before.
- **A slice that is only stored or added at once is no list** (`held_from`, `mir_held`): its items are in a place of the VM's until then. If a guard fails between, the code goes back to the slice (`redo`).
- **A tuple of numbers, strs and objects that goes to an `Any` is boxed only there** (`boxed_tuple`); `UNBOX` to a tuple looks at its items' types.
- **`isinstance`, `len`, method calls on an `Any`** have a cell for up to four types each (`instance`, `length`, `mir_target`).
- **The collector takes its steps while code is under way** (`collects`, `mir_step_gc`): the call keeps every register, the C stack is scanned, and the code goes on behind it. Before, all units under way were left.
  `CD` and `Havlak` gain most. Such calls lie behind the rest of the code (`snkgen/write.py`); within it they made `Sieve` and `Richards` slower.
- **Objects are made in the code while the collector sweeps too** (`Q_TAKEN`): a cell of a page that it has not come to is marked. Only while it marks does the VM make them.
- **A parameter that is a union** is passed as an `Any`, and tested once, by a cell (`for_any`, `mir_param`). `DeltaBlue` had 45 ms, and has 19.
- **An error found in `ranges.py`**: what is no int, given for an int's parameter, counted as 0. It has the full range now.

`Bounce` and `Mandelbrot` have nearly all of their time in one loop with no call. `Bounce` takes about 10 cycles for a ball: leaving out its question for the collector (a tenth of its instructions) changed nothing
(24.1 and 24.2 ms), so that was taken out again. PyPy's code for these two is as good.

The times are in [mir-bench.md](mir-bench.md), section 11.

**After that: `xs[a:b] = ys[c:d:±1]` is one call** (`splice`, `mir_splice`). Nothing is done at the slice; the store has all of its bounds, at most three. Up to 8 words are read, mixed with what is behind them and written
with no jump that depends on how many they are, all read before one is written: so a list turns itself round in place. `fannkuch`: 44.7 ms, now 39.1 (PyPy 63.7: 1.63). What is left of a step is a chain: the first item says how much is turned next.

**What `pyperformance`'s `richards` and `deltablue` wait for** (profiles with `SNAKEHEAD_VM_MIR=1000,code`; with `why` the counting itself is in them):

- `richards` (1.19): 85% is in the machine code, 33% in `Task.runTask` alone, at the call of `self.fn`: one of four functions, found by object, type, table, function, unit, each load waiting for the one before. A test of the type for the
  four that were met, with a straight call for each, would know sooner where it goes. Some 8% goes to `for i in BUFSIZE_RANGE`, a range in an `Any`: its iterator is made by `mir_outside` and `dyn_exec`.
- `deltablue` (1.04): nothing has more than 14%. `mir_target` 5%, `"v%s" % i` (`TOSTR`, `JOIN`) and the growing of lists by the VM about 10% together, and many calls of short functions.

## 17. What `richards` and `deltablue` wanted (2026-12-31, on `claude/05-mir-objects`)

The two that section 16 ends with. The times are in [mir-bench.md](mir-bench.md), section 12.

**A method of a few classes is told by the object's type** (`inline.py`, `told_apart`, `cases`; `unit.py`, `call_unit`). Before, the way was object, type, table, function, unit, each load waiting for the one before. Now the type is compared with those of the
classes that the image makes objects of, at most four, and each has a call of its own. **That by itself gained nothing that could be measured**; what gained is what it makes possible:

- **The method's body goes in for each of these classes** (`Func.cases`, a region of its own for each; the call stays for the others). The class is known in the body, so its fields are. A function is not put into itself, and
  no more go in once 1,000 words did (`MOST_WORDS`).
- **A function that calls others may go in too**: those calls stay, and count as 20 instructions each. So `schedule` has `runTask` in it.

**Methods that dynamic code calls by name** (`by_name`; `told_by_type`): most of `deltablue`'s, as `Constraint` does not have what is called on it. The compiler guesses the classes from the methods' names in the image.
**The VM looks at each guess when it puts the code in place** (`mir_made`, 13): a property, a method that something hides, or one that wants more than its arguments as they are gets a type that no object has, and the call goes the old way. The code also compares `mir_epoch`
with what it was then, for objects that are given a method of their own later.

**`a or (not b and c)` is one branch** (`snkbe/either.py`), where all are fields of an object that was read already, or other work of a few instructions. It knows nothing of Python. It also says behind a branch what the branch asked, so the same is not asked again.

**`iter()` of a range or a list that is an `Any`** makes the iterator in the code (`iterates`).

**What was met is kept by the function** (`Session.shared`), not by the unit: a function that goes into five others is not learnt five times. `deltablue` has 70 pieces of code where it had 119. **A unit that is left for good within a body that went in
is made again without that body** (`avoids`). Before that, `CD` took twice its time: one body with an instruction that is refused had taken all of `_RedBlackTree` with it.

**What the tests found**, all mended:

| | |
|---|---|
| `x is f` was wrong for a function of a module | an error from before, in `moved`: the mark of `FUNC` that says "a module's" was moved with the registers. Three of the repository's programs showed it once more bodies went in |
| code that was left behind a body, where its int is made an `Any`, gave the VM a pc that the function does not have | it did not come back, or crashed. `test.py cases` has it |
| methods within methods within methods | compiling took seven times as long, until a function no longer went into itself |

**What it costs: the compiler's time.** `deltablue` 0.25 to 0.5 s in all, `DeltaBlue` 0.28 to 0.8 s, with two to three times the code; `richards` 30 to 45 ms. A program that runs for less than a second or so gains nothing or loses.
The registers' allocation walked the same values many times; without that it is 10 to 20% less, the same code to the byte. The thread ([mir-thread.md](mir-thread.md)) is what would help.

**Tested**: `test.py cases` is new, three programs. It and the ten before it in 146 ways each; some 860 random programs, 200 of them on the last code (1 too slow, 1 that does not compile); the repository's 1,800 programs (89,283 pieces of code in 1,603 of them), of which
two differ that print a set of strs, as they do without any JIT; `tests/vm_jit_test.py` with it and without; `tests/vm_test.py --repl` with it; `cases`, `makes`, `generators` and `mixed` with the stress collector. Not tested: several threads; a program that holds the VM.

**What is left**:

- `richards` calls `runTask` 66,000 times in 0.63 ms: some 20 to 25 cycles for each, with all that it does. Nearly all of it is in the machine code, spread over some hundred places. To be twice as fast as PyPy it would have to
  take about 0.47. No counter of the processor's can be read on these machines, so how much of it is branches that were foreseen wrongly is not known. `HandlerTask.fn` (17%) is still called: its body with what it calls is too long (`LONGEST_CASE`).
- `deltablue`: `"v%s" % i` and the lists' growing, about 15% together, and `list.pop(0)` of typed lists, by the VM.

## 18. What `nbody` and `nqueens` wanted (2026-12-31, on `claude/05-mir-objects`)

The times are in [mir-bench.md](mir-bench.md), section 13. Both by a profile that names the pieces of code: where the time was is said first.

**`nbody`: 63% is the library's `pow`**, for `x ** -1.5`, and stays so. For some hours (`774c000e1` to `a27a8d96c`) such powers were worked out by `sqrt` and FMA, to the same bits, which took `nbody` to 3.8 ms. **The owner had it taken out** (2026-12-31:
「powのコードを変えるのはずるでは」, 「powの置き換えを外して」): what a program's `pow` is worked out by is not to be exchanged for a benchmark's sake. What is left is the compiler's:

- **An unpacked list is not asked for its length again**: `[x, y, z]` compares the length as a tagged int, `shl(n, 1)`. `ranges.py` now says of `n` what a branch says of `shl(n, k)`, where `n` is small enough; that it is, the load says (`of: count`: 0 to 2^47).
- **An index that is a number is a part of the address** (`snkgen/select.py`): `xs[1]` was a `lea` and a load. The three pieces of code are 7.1 KB where they were 10.7.

**`nqueens`: the VM was asked fourteen times for each permutation**, eight of them for `pool[i]`, a tuple's item whose index is not known to be small. In the code now:

- a tuple's or a list's item by an int of a list, or an Any (`any_op`: the index is made a number first);
- `tuple()` of a list of Anys, and `set()`, by functions of their own (`mir_tuple_of`, `mir_new_set`); `len()` of a tuple and of a set;
- the first value and the number of values of `reversed(range(x, y))` (`of_range`).

**Compiling** takes 0 to 4% longer, by the fastest of 7 to 9 (`deltablue` 380 to 388 ms, `nqueens` 68 to 71).

**Tested**: `backend/vm/test.py` has `powers` in `values` (which stays) and `items`, `sizes`, `backwards` in `mixed`; all sixteen programs in 146 ways; 600 random programs over the three states; the repository's programs; `cases`, `mixed`, `makes` and `generators` with the stress collector; `are-we-fast-yet`, with its own check of the results.
Not tested: several threads.

**What is left**: `nqueens`: `set.add` is 19% (`mir_method`), and a set grows from 8 slots each time; a new list grows at its first item (`LAPPEND`, once for each permutation). `nbody`: 60% is `pow`, 31% the code, 7% `mir_pow`, which asks whether the operands and the result are finite;
the call saves ten registers around it. By the compiler alone: those questions in the code, and the call straight to the library; values that live across a call in registers that it keeps, where there are free ones.

## 19. On the tree of `claude/05-next` (2026-12-31, merged at `b7c09f5c0`)

What the merge asked of MIR's JIT, for whoever merges next:

- **The image is version 36**: `LGETV`, `LSETV`, `LAPPENDV` have a second word; `FIX`, `APPEND`, `SHARE` are new; the types 24 (a dict that dynamic code has too: refused) and 25 (a function of known types: read as any function value). 47 natives more, one less.
- **A function value is 64 bytes** (`FN_SIZE`), a list that the VM makes has its items in its own cell. The code still makes lists of 40 bytes with a block beside them, and found no free cell of that size ever, as the VM took none: every list was made by the VM (`Storage` 1.7 times slower). `mir_do` makes a list as the code does now.
- The commands are `snakehead run`, `build --vm`, `emit cpp`; `backend/vm/build.py`, `test.py` and `bench/vm_jit/mir.py` use them.

(Section 20 has done what follows here.) **Not translated**: a loop over a dict, since `dict.walk` writes a[1], a[2], a[5] and a[6] beside its result (`may_call` refuses it; before, it was three natives with one result each); `s += t` of a str in a loop (`APPEND`). The baseline runs such units. `py_test.py`, `NOT_YET`, has the two.

**Slower than before the merge**, by one run each, not looked into: `Json` 54 to 67 ms, `Bounce` 50 to 60, `Towers` 5.1 to 6.9. The compiler puts small functions into others itself now (`inline.ml`), so the units are of other forms.
`Json` has the VM do `STRLEN` and `SGET` 22 million times, and one unit of it is dropped. The other eleven are within 10%; `pyperformance` has 1.91 of PyPy (1.93 before).

## 20. What the merge had made slower, loops over dicts, and strs that grow (2027-01-01, on `claude/05-mir-objects`)

**Why three programs were slower than before the merge.** The compiler puts small functions into others itself now, so a unit has other forms; each of the three met something else. Both VMs by turns, each with its own compiler's images, the fastest of three runs, ms:

| | before the merge | merged | now | why |
|---|---:|---:|---:|---|
| `Json` | 53.3 | 63.5 | 55.1 | **an error**: `IS r6, r6, r8`, whose result goes where an operand was. The result's type was written first, and the operand then looked like a truth value: refused, and the unit that reads numbers was dropped. So with the length and the operations of an `Any`; all are asked by the types before now (`checks`) |
| `Bounce` | 47.4 | 58.1 | 50.2 | the whole benchmark went into the loop around it, and the inner loop's values no longer had registers. **A way out that makes no call was not known as one** (`alloc.py`, `is_exit`), so what it reads lived through the loop. Who builds the unit says now which blocks are ways out (`Flat.exits`) |
| `Towers` | 5.1 (6.3) | 6.5 (7.3) | 6.3 (6.7) | `_move_disks` has 115 instructions with what the compiler put in, and went into itself up to 60 (`inline.py`, `ITSELF`): 125 now. In brackets the median of later rounds; run on, it is 7.1 before and now: the 5.1 is one round, the second |

The mark of the ways out is a gain of its own: `Sieve` 45.1 to 39.7, `fannkuch` 52.3 to 48.3. `Bounce` stays 6% behind, not looked into.

**An instruction may write registers beside its own** (`opcodes.py`, `beside`): a generator's step did already, and had its own lines in three places; now all go by that list: what is read later, what a loop touches, registers that hold the same.

- **A loop over a typed dict** (`dict.walk`; `unit.py`, `walks`). Where the next entry is alive it is read in the code, from the dict's own table (`mir.inc`, `mir_walkable`, says what has to be where; a dict of dynamic code has entries of 32 bytes, the others of 24). Else `mir_walk` looks for the next.
  Where the dict changed meanwhile nothing is done, and the VM does the instruction, and raises. Where none is left the code goes straight to where the loop ends, without the branch that asks.
- **`s += t`** (`APPEND`, `SHARE`): by functions of two results, the str and how long its object may be. That length is no int of the VM's, so its register is a word of which nothing is known (`rooms`).

| ns | the baseline | MIR before (the baseline runs the loop) | MIR | PyPy | C++ |
|---|---:|---:|---:|---:|---:|
| `for k, v in d.items()`, 1,000 entries | 15.6 | 8.6 | 2.7 | 3.4 | 2.2 |
| `for k in d` | 15.2 | 8.5 | 2.8 | 2.5 | 1.8 |
| `s += "ab"`, to 2,000 bytes | 23.7 | 13.7 | 11.3 | 105.7 | 10.3 |

A loop over a dict of no known type goes by an iterator, as before: `for k in d` by the VM, `d.items()` is refused ("a generator").

**`x ** 2.0` is the compiler's matter** (the owner: 「最適化はコンパイラ側でやって」). `pow()` in the runtime no longer asks whether its exponent is 2. Where a compiler sees a constant 2 it calls `fsquare` (C++) or `mir_square` (the JIT): the product, where its error says that `pow` gives the same, else `pow`.
`x * x` alone is another number for 102 thousand of 120 million floats; `fsquare` for none of 240 million. The interpreter and the baseline call `pow`, which makes `x ** 2.0` slower there (not measured).

**What the VM asked for can be done again without it**: `SNAKEHEAD_VM_MIR_KEEP=FILE`, then `backend/vm/replay.py FILE`: the same units by CPython, with where each value is, the instructions, or Python's profiler.

**Tested**: `test.py entries` is new, two programs, 146 ways each; the others; 700 random programs; the repository's programs (1,980 the same, none differs, 13 differ from themselves); `py_test.py`, `x64_test.py`, `alloc_test.py`, `vm_jit_test.py` with MIR's JIT and without; `float_pow_last_digit.py` and
`dynamic_pow_last_digit.py` in eight ways. Not tested: several threads; the stress collector with the new programs.

## 21. How often units are made anew, and what a record of types would save (2027-01-01, measured, nothing built)

The question: what is the JIT's record of types ([bytecode-aot.md](bytecode-aot.md), 5.2, P0) worth to MIR's JIT? Today it begins without one: an `Any` from a field, a list or a call is recorded by the unit itself, and the unit is made anew with what was met.

**How**: 32 programs (`are-we-fast-yet` with hints and without, `pyperformance`), 1,000 rounds before a unit is made, one run each. Each request to the compiler was kept with its time (`SNAKEHEAD_VM_MIR_KEEP`). "All known": the same program again, where the compiler is given from the start what the run before had learnt in the end;
the best that any record could do. "Today's record": of that only what P0 notes, which are results of dynamic operations, operands of tests and conversions, and the functions called.

| | units made | of these again | compiling, ms |
|---|---:|---:|---:|
| as it is | 729 | 212 (29%) | 2,745 |
| with today's record | 686 | 172 | 2,567 |
| all known | 525 | 19 | 1,679 |

- **To make units again is 44% of the compiler's time**, as large units are made again more often. It is the programs without hints: `DeltaBlue` 43 of 92, `deltablue` 27 of 71, `CD` 26 of 66, `Havlak` 25 of 71, `nqueens` 10 of 17. Of the 24 others 14 have none.
- **A full record saves 39% of it, and the first ten rounds take less**: `Havlak` 4.9 to 3.3 s, `DeltaBlue` 0.82 to 0.52, `deltablue` 0.17 to 0.10, `nqueens` 0.26 to 0.20, `Towers` 0.18 to 0.09; the others within 10%. (One run each: below 10% that says nothing. The fastest rounds were not compared.)
- **Today's record saves little: 6%.** It knows 506 of the 1,085 places, and one that is missing is enough to make a unit again. What is missing is what fields, items, globals and calls give: `GETF` alone is 236 places. That agrees with what [bytecode-aot.md](bytecode-aot.md), 5.3, says to look at next.
- **Of 167 units that were made again for what an `Any` held, 56 learnt nothing that the code could use** (271 ms of 959): objects, `None` and bools at places that are read as `Any`s all the same. They were made again only to be rid of the recording. 52 learnt a number, 59 a class at a test.
- Other reasons: a place that met a second type 29 times, a body that was taken out 12, an index 4.

**[Proposed]**, by what it is worth for its cost: 1. no new unit where nothing useful was learnt (up to 10% of the compiler's time; no record needed); 2. the baseline notes what fields, items, globals and calls give, one word each, and the first unit reads that: most of the 39%; 3. P0's sample as it is: not for this.

**Not measured**: a record that was made by another input, which may be wrong; what noting costs the baseline; larger programs.

## 22. No new unit where nothing was learnt (2027-01-01, on `claude/05-mir-objects`)

Proposal 1 of section 21, built. What a unit met is of use if there is a number among it, or if an `UNBOX` met objects of one type alone (`mir.inc`, `mir_useful`). Else the same code goes on, and the places that met something record no more: each has a byte near the code that it asks before it records (`vm.notes`).
What records lies behind the rest of the code (`Flat.seldom`), so a place costs two or three instructions from then on.

The 20 programs without hints (`are-we-fast-yet` and the edited `pyperformance`), one run each, 1,000 rounds before a unit is made, answers waited for:

| | before | now |
|---|---:|---:|
| units made | 417 | 392 |
| of these again | 151 | 126 |
| compiling, ms | 1,908 | 1,821 |
| code, MB | 7.5 | 7.2 |

- **5% less compiling, and not the 10% that were the most to hope for.** `Json` gains most: 16 units again before, 3 now, and a third less compiling. Others that learn nothing at one place learn something at another soon after.
- The first ten rounds and the fastest ones are within 8% of before, either way, which is the noise (one VM, by turns, 9 and 6 runs: `,anew` makes units again as before, to compare).
- **The noting has to end by place, not for the whole unit.** With one byte for all of it `CD` took 820 ms for its first ten rounds where it had 680: a place that the code reaches only later never learnt of its numbers.

## 23. The baseline notes what it met (2027-01-01, on `claude/05-mir-objects`)

Proposal 2 of section 21, built; only where MIR's JIT is on.

- **Behind an instruction that gives an `Any` the baseline's code stores the word at a place of that instruction's** (the stencil `NOTE`, `jit.inc`, `note`): fields, items, globals, calls, natives, and of dynamic code attributes, items, methods and calls. What an `UNBOX` met is in its cell already.
- **With a request the compiler gets what it was not told yet**, of the function and of those that ran half as often as a unit takes, as they may go into it (`mir_gather`, `snkmir_note`, `Session.note`): a number, that it was an object, or the one type that an `UNBOX` met. `None` and bools are left out, as the next is often another: the unit records there as before.
- **What a unit itself met goes before a note.** A note is no proof, as all that is met: the code asks.

The 20 programs of section 22, answers waited for; the last column is before sections 22 and 23:

| | with notes | without (`,blank`) | before both |
|---|---:|---:|---:|
| units made | 336 | 392 | 417 |
| of these again | 73 | 126 | 151 |
| compiling, ms | 1,508 | 1,846 | 1,908 |
| code, MB | 6.0 | 7.2 | 7.5 |

**The first ten rounds**, ms, medians of nine runs by turns in one VM, with the thread, without notes and with: `Json` 633 and 590, `DeltaBlue` 655 and 570, `CD` 652 and 577, `chaos` 74 and 61, `Permute` 160 and 145, `Storage` 389 and 371; `nqueens`, `Richards`, `Towers` and `Queens` within 3%. Once warm all are as fast as before.

- **What noting costs the baseline** (no unit made, three runs by turns): 3% in the mean of 20 programs, each of which is up to 20% off either way, so no more than that is known. Without MIR's JIT there is none.
- **The types of an `UNBOX` have to be among the notes, lists too**: with the words alone units were no longer made again, but never learnt those types, and `Permute`, `Queens` and `Towers` were 25 to 40% slower once warm.
- **21 said 39% for a full record; this is 18%.** Not looked into: what the 73 units are still made again for.

**An error found by it**: an `Any` of a list that had just been made (`LGET`) had no type in `flow.py`, so where it was known to be a number and the VM had to make the call, its register got the number as it is and not as an `Any`. `LGET` gives an `Any` always now, and a register of which the types say nothing is not taken for a number.
One program of the repository showed it (`dynamic_list_method_values.py`), by a wrong answer; a unit that had met the number itself could have had it before. `test.py corpus` has a way more, 30 rounds before a unit, so that there are notes.

**Tested** (sections 22 and 23): `test.py`'s programs in 158 ways each, with notes and, six of them, without; some 800 random programs; the repository's (1,980 the same; one differs by the order of a set, as NEXT.md says); the stress collector on `mixed` and `cases`, before the last mending; `py_test.py`, `vm_jit_test.py` with MIR's JIT and without.
`vm_test.py`: one fails, `dynamic_stored_nested.py`, which does not compile, and did not before this work.

## 24. What the originals of `pyperformance` wanted (2027-01-01, on `claude/05-mir-objects`)

Only the originals count ([mir-bench.md](mir-bench.md), 17, has the figures). In the order of what was done:

- **An operator and a call of an object by the methods of classes.** `a - b`, `v @ w` and `f(x)` of `Any`s go by what the place met, as `x.name(..)` does: up to two classes are asked for, and the method's body goes into the loop (`inline.py`, `having`, `answers`).
  A method that may say `NotImplemented` is left where it does, and the VM goes on from there with the other operand's (`mir_outside`, `to` is 1). `settles` says which methods never do, by what they give. `chaos` lives on this: `Spline.__call__`, `GVector.__sub__`.
- **`and`, `or` and `not` of `bool`s of `Any`s are worked out on the words** (`snkbe/truths.py`): these are 0 or 2, so `a or (not b and c)` is a few instructions and one branch. The pass knows loads that are `of: bool`, and nothing of Python. `richards`' `schedule` asks this at each round.
- **The type of an object is compared with memory** behind the code (`cmp [r], [rip+..]`) and is no `movabs` any more. **Only addresses are there.** With all large ints in it `Permute`, `Queens` and `Towers` were 7 to 9% slower: these are `movabs` as before.
- **Slices**: `xs[:]`, `xs[a:b]`, `xs[a:b] = ys` of lists copy or move the words (`mir_splice_of`); `pop(0)` and `insert(0, x)` move them too. `fannkuch` is made of these.
- **`set.add`** of small ints and strs by a function of its own (`mir_set_add`), and a new set's table is filled once: `nqueens`.
- **Ints beside `Any`s**: `==` and `<` of a number with an `Any` are in the code. The text of a small int and short texts put together are made without the formatter.
- **A constant that is read as an `Any` behind a branch** is one from the start (`flow.py`, `anys`); it was a float there, and the unit was refused.

**Errors found by running all of it once more**:

- **No function with an `except X:` was ever made a unit.** Such a clause, without a name and with no `raise` in it, keeps no exception, and its handler's register is 65535. The compiler ended with an `IndexError`, which looked like a refusal:
  1,128 units of the repository's programs (each loop and function made at its first round), 39 functions of `richards`' image. They are made now, and **`,stats` prints an exception of the compiler's own**, so that each of `test.py`'s programs fails by it. `alloc_test.py` with images had shown it, and had not been run.
- **A generator wrote behind its own registers**, seen only once these units were made: a body that goes into it and ends in a `raise` reads all registers there (the way out), those of the body too, so they were live at the yield, and the generator's object has no room for them.
  Where a body begins nothing is in its registers now but what was passed (`front.py`, `passed`); and a yield refuses what it has no room for. With a clause that does keep its exception it could have happened before.
- **The new quick paths for slices took a bound below 0 for one within the list** (`xs[:-1]`, `xs[-3:-1] = ys`): a list of length -1, and a write before the list. Never pushed. The programs of `slices` had such bounds and did not show it; `slices_bounds` has all from -10 to 10.
- Two more of the compiler's own exceptions came to light so (`datetime`'s comparisons: `==` with what is known to be `None`; `http.cookies`: a field of a constant), and are mended. The repository's programs give none now.
- `test.py corpus` gives each program a directory of its own: two that write files of one name had run in the same.

**Tried, and not kept**: an object is asked for by its high bits and a shift (`shr; jne`) instead of a comparison with a constant: 1% slower in the mean.

**Known then**: `Towers` was 9% slower than before this section (5.0 and 5.5 ms), not explained; on the merged tree (27) it has 5.1.

**Tested**: `test.py`'s programs in 158 ways each, with four new ones (`operators`, `truths`, which is generated, `dropped`, and `slices_bounds` among `slices`); 240 random programs; the repository's; `py_test.py`, `natives_test.py`, `alloc_test.py` with six images, `x64_test.py`, `vm_jit_test.py` with MIR's JIT and without. The stress collector was not run.

## 25. On the tree of `claude/05-next`, and what 0.5 wants (2027-01-01, merged at `d6043aec8`)

- **An iterator of dynamic code has one of seven types now**, by its kind. The code asks for two: a range's (`RANGE_STEPS`), and the one of lists and generators; the VM steps the others.
- **`real`**, which the compiler puts before a function of `math` that is given an `Any`, is the value itself where that is a float.
- **The code and what it calls are for x86-64**, and `mir.inc` was part of every VM with a JIT: with what it has of SSE and assembly it would not have been built on arm64. There `mir_none.inc` is in its place, and the baseline's code is all there is. Tried on x86-64 with `-DSNAKEHEAD_VM_UNITS=0`; not built on arm64.

**What 0.5 wants still**, if the JIT stays one that is asked for (`SNAKEHEAD_VM_MIR`):

| | | work |
|---|---|---|
| The build | **Done** (2027-01-01, later): `runtime/vm/build.py --mir EXE`, with `--ship --loading` too; without it nothing changes. What is given to users gets it by the session that makes the distributions (the VM in the compiler, not the small one for bundles). Also by GCC 13 alone, but for the stencils, which want a clang as before | – |
| The size | `shvm` has 3.95 MB, and 8.36 with the compiler in it (x86-64, stripped). **Decided**: it goes into the VM (the owner, 「VM に同梱する」): the one that the compiler has in itself, and not the small one for a user's bundles | – |
| CI | **Done**, and not run there yet: `tests/vm_mir_test.py`, which builds and runs all; `vm-mir` on each push (some 13 minutes on 4 processors), `vm-mir-checks` (stress) and `vm-mir-gcc` by night. `vm_jit_test.py` in the job `arm64` shows that `mir_none.inc` builds | – |
| Windows | no JIT there at all, as before | none |
| The stress collector | **Done**: each of `test.py`'s programs, in `vm-mir-checks` | – |

**If it were on by default**, besides: a limit of the code that is kept and of the time that a program's start may lose (`deltablue` compiles for 0.4 s, `re` 1 to 2 s, on the other thread); memory: the compiler's heap is a second one; a program that runs for days; the debugger and the REPL, which were not looked at.

## 26. What the way by C++ has and MIR's JIT has not (2027-01-01; **[Proposed]**, read from both, nothing measured)

| | by C++ | in the JIT | would help | work |
|---|---|---|---|---|
| 1 | Objects taken apart where they do not leave (`split_objects`, `escape.ml`) | tuples that are taken apart at once, slices that are only stored | `chaos` (`GVector`s between operators), `richards` little | large: a way out has to make the object |
| 2 | Questions taken out of loops (a list's type, its length; a field read once) | what was asked before in the same pass is not asked again (`loads.py`), within a round alone | `nbody`, `fannkuch`, `Sieve` | middle; a pass of `snkbe`, for ahead of time too |
| 3 | The range of an index against a length (`bounds.ml`, `claude/05-typed-speed`) | ranges of ints alone (`ranges.py`) | `fannkuch`, `nqueens`, `Sieve` | middle, with 2; of `snkbe` too |
| 4 | Lists and dicts written to straight | reads, writes and appends of lists; of dicts reads of int and str keys | `deltablue` (lists that grow) | small |
| 5 | The short case of a function that calls itself, in the caller | no | `Permute`, `Towers` | middle |
| 6 | One test of the barrier for several stores | no | `richards`, `deltablue` | small |
| 7 | A `raise` that is caught in the same function, as a jump | left to the VM | none of the twelve | middle |

Frames and the shadow stack are no matter here: a unit writes its frame only where it is left. 2 and 3 first: they know nothing of Python.

## 27. Where its code was slower than the baseline's, and going back (2027-01-01, on `claude/05-mir-objects`)

The owner (passed on): 「悪化したら戻すor最適化するようにしたい」, where it gets worse, go back or optimise; 「起動直後でも同じスレッドでコンパイルするのはおかしい」, to compile on the program's thread is odd, even right after the start.

**How it was.** Code was given up when its *guards* failed too often, and never because it was slower. The programs that are compared with PyPy showed nothing of it; the 58 small loops of `bench/vm_jit` did: 23 were more than 5% slower than with the baseline's code alone, up to 2.5 times.

**What was mended**, each by its cause:

| | | slower by, before | now |
|---|---|---:|---:|
| `%` and `//` by a constant | a division of the processor's; now a product's upper half (`rules.py`, `divide_by`), and one correction for what is below 0, which goes where the number is known not to be | 1.9 | 0.8 |
| lists that grow, in the collector's steps | a register left over from the round before had the place of a list's items, and the collector then took them for anything and looked at each (`mir_step_now`) | 1.75 | 0.7 |
| a loop that was refused for good | the baseline's code counted its rounds on for ever: it jumps over the count now (`mir_quiet`) | 1.1 to 1.2 | 1.0 to 1.1 |

**What is measured now** (`mir_pays`, `mir_give_up`): what leaves the code without a guard and costs more there than in the baseline's, an exception or a generator that the VM has to run, is counted, 4,096 times. Then the clock is asked: if they came less than 250 ns apart in the mean the code is given up for good, and the baseline's runs; else it counts anew.
In code that is not left so it costs nothing. `d[k]` under an `except KeyError` that every other round needs was 2.5 times as slow, and is level now; a generator that gives on what another gives was 1.4. `,stats` says how many were given up, `,throws=N` is for tests.

**What is left**: 12 of the 58 are more than 5% slower, 9 of them by less than 20%; ints that grow large (`factorials`) 1.29, a dict of strs that is counted in (`words`) 1.1 to 1.3, exceptions through several frames 1.17.

**[Proposed], not built: to measure every unit.** The baseline's time for a round is to be had for nothing, between two questions of its count. For the unit's own a count at its loops' heads is needed for the first rounds, which is taken out of the code after them. A single comparison would throw away good code, as rounds are not alike; so the two would have to run by turns, and the unit go only if it loses twice.

**Which thread**: MIR's compiler has had its own from its first request on ([mir-thread.md](mir-thread.md), 6), but with one processor, where the program waits. What compiles on the program's thread is the **baseline**, 20 to 40 µs a function.

## 28. Threads, arm64, and what the runs of all tests found (2027-01-01, on `claude/05-mir-objects`)

- **Threads of the program's** ([vm-threads.md](vm-threads.md)). One runs at a time, and what belongs to a run is put aside with the turn. Three things of MIR's were not (`threads.inc`, `change_units`): how far a unit may reach (`unit_last`); by how much the limits of frames are lowered while the VM works for a unit;
  and the exception at hand, whose address, one of the **thread's own**, stood in code that all threads share: a generator that went on in another thread read what a thread that had ended had left. That crashed about one run in a hundred of `test.py threads`, which is new.
  Now: 210 runs of it, 113 programs of the repository with threads in four ways three times each, and the stress collector, where a turn ends at nearly every safe point; none differs.
- **arm64 was broken by MIR's part three times**, though none of it is used there: SSE's header, its instructions in `mir.inc`, a register of x86's in a stencil. Now it builds (`--target aarch64-linux-gnu`), and under an emulator (`qemu-aarch64-static`) `vm_jit_test.py` passes, but for two tests that see the emulator and not the VM. macOS was not tried.
- **`//` by a constant was wrong** for a day's part, for ints near -2**62: a sum went beyond 64 bits (section 27's first row). A random program showed it; `test.py divided` has the ends of all sizes now. It is `~(~x // d)` below 0.
- **Two faults of the baseline's, mended here**: `x **= p` of dynamic code gave a NaN where it is a complex number; `vm_jit_test.py`'s "functions defined anew" had a limit that was too tight.
- The order of sets of strs is fixed in the tests (`SNAKEHEAD_HASH_SEED=0`), so no program of the corpus is known to differ any more.

## 29. What a shvm with MIR's JIT costs where it is off (2027-01-01, on `claude/05-mir-objects`)

- **Its compiler's runtime started before `main`**, in every run: it took a second range of 256 GiB of addresses for a heap that nothing used, and where a process may not have that much (`ulimit -v`), the second found nothing left and the program ended with "out of memory", without `SNAKEHEAD_VM_MIR` too.
  Now what the runtime's files do before `main` stands in a section of another name (`mir_starts`: `backend/vm/build.py`), and the compiler's thread does it at its first request (`shim.cpp`, `start_runtime`). Without room for a second heap nothing is compiled, and the VM goes on with its baseline.
  `vm_mir_test.py` runs a program with 1.5 GB of addresses, MIR's JIT off and on.
- How it was found: `loading_test.py` runs damaged images in 1.5 GB of addresses, and with this shvm each of them "ran out of memory", which the test takes for the program's own. `vm_mir_test.py --set checks` has that test too now, with `SNAKEHEAD_VM_MIR=1`.

## 30. The lists that a loaded module shares (2027-01-01; with `claude/05-module-sharing`, `d6386c873`)

- **The image is version 37.** `LGETV` and `LSETV` with bit 31 of their word are of an `Any` (an int or a float is its item): only a program that loads modules, and whose lists lost their hints for that, has them. They are refused, and the baseline does them; what the first gives is known to
  be the type in its word. Two natives more: `dyn.holds_list`, `dyn.typed_list_of`.
- Nothing else of the code had to follow. A `LooseList` or a `FieldListW` has a type of its own, so no test for a list of `Any`s or of ints takes it for one, and the VM is asked; a list changes its type only into one of `Any`s (`loosen`). What a loop of typed code is given is a plain typed list.
- **What it costs**: with MIR's JIT, once its units are there, the loops of `bench/loading/lists.py` take 0.5 to 0.75 of the baseline's time (a dict as before), and most of `ops.py` less too. Three of its operations take 1.3 to 1.5 ns **more** each, as the VM is asked where
  the baseline has them in its code: `len(self.items)`, `self.items[i] = x`, a step of `for x in o.items`. Not done: these three in the code.

## 31. New objects with the collector that gives runs of cells (2027-01-01; with `claude/05-moving-front`, `1c27765b7`)

- **A new object is an addition**: the code takes the next cell of the run that its size's class is in (`cell` in `unit.py`, `take_cell` in `gc.hpp`), and asks the VM where the run is at its end. The list of free cells, the bit in the page, the count of bytes and the mark while the collector sweeps
  are gone from the code: the collector does them for a whole run. `may_make` asks only whether it marks and whether a step is due.
- **Cells go in steps of 8 bytes**: an object with an odd number of fields, a list (40 bytes) and its block take 8 bytes less than before.
- A collector by generations (`gc = "generational"`) is refused by `#error`: the code's stores do not tell it (`changed`). The VM is not built with it.
