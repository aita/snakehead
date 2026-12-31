# MIR's JIT: units that are functions

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: a design, not built** (2026-12-31). The goal is the owner's: 「mIRの当面の目標はpypy, lua jitより早くする」. It follows [mir-calls.md](mir-calls.md), whose section 6 asks for it; the distance to PyPy and LuaJIT is in [mir-bench.md](mir-bench.md), section 5.

- **A function becomes a native one**: values go in and come out in the processor's registers, and a unit calls another directly.
- **The VM's frames are written only when a unit is left**, by each function on the way out. In a model by hand this takes half the time of writing them at each call.
- **Nothing new is asked of the collector**: today's units never run while it works, and that stays so.
- First come `Permute`, `Queens` and `Towers`, which are behind LuaJIT by 1.8 to 4.4 times and spend over nine tenths of their time in such calls.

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
