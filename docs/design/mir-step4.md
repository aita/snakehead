# MIR, step 4: guards, without an instruction for them

A report on step 4 in the order of work of `mir.md` (a draft that is not in this tree yet), for typed code. It builds on [mir-step3.md](mir-step3.md). The code is an experiment in `backend/`, which nothing in the compiler uses.

**The step's condition is met for the 16 functions of step 3**: each of their 185 guards was made to fail in turn, what is left was done by the general form, and the result was the VM's.

**The note's `spec::state`, `spec::guard` and `spec::exit` were not needed.** Leaving is a call.

## 1. A guard is a test and a call

A function has two forms, both made from its bytecode (`snkpy/front.py`):

- the **general** one does each operation on whatever it meets;
- the **guarded** one has only the usual case of each: small ints, an index that is in the list. Where that fails, it calls the general form *from that instruction on*, with what the registers hold there, and returns what that returns.

```rust
r, over = add_ovf(s, x);
if over { return call f$18(s, x, i); }      // f from pc 18: the interpreter, in a VM
```

- **What the registers hold is the call's arguments.** So a value lives as long as an exit needs it, by the rules that hold for any call; no pass has a rule for states.
- **A test always comes before the instruction does anything**, so doing it again in the general form is right.
- MIR's interpreter, its verifier and the C back end took it as it is. In a JIT the callee is not code: the call is lowered to writing the registers and going to the interpreter. That is not built.
- Int parameters are tested once at the entry, so a loop does not ask whether its bound is small.

Each macro is written as a try (`py::int::try_add`: the result, and whether it failed), and the general one (`py::int::add`) is the try, and then the runtime.

**One pass was added**, `thread.py`, which knows nothing of guards: `return r, 0` and `return a, 1` in a macro are followed by a test of the second result, and each way is sent straight to where that test leads. `ranges` learnt that `or(a, b) & 1 == 0` says something of `a` and `b`.

## 2. What it gives

Instructions run by MIR's interpreter, for one input of each:

| | general | general, int parameters known to be small | guarded |
|---|---|---|---|
| `int_loop` | 2,360 | 1,475 | **1,078** |
| `float_loop` | 1,088 | 423 | 486 |
| `fib` | 2,222 | 1,029 | 1,302 |
| `sieve` | 4,414 | 4,408 | **3,318** |
| `matmul` | 19,646 | 12,042 | 13,185 |
| `signs` | 2,981 | 1,826 | **1,154** |
| `words` | 1,821 | 1,006 | 1,127 |

It is better than the second column where a sum may grow in a loop, and a little behind it elsewhere, by its tests at the entry.

**But through C the time is the same.** Compiled by clang at `-O2`, the fastest of 9 runs, milliseconds:

| | general, `ranges` left out | general | guarded |
|---|---|---|---|
| `int_loop`, 4.5 million rounds | 8.6 | 5.9 | 5.7 |
| `float_loop`, 9 million | 36.4 | 36.5 | 38.5 |
| `fib(30)` | 3.9 | 3.9 | 4.3 |

The slow paths that a guard takes away are never run here, and a test that always goes the same way costs a processor next to nothing. So **for typed ints `ranges` gains, and guards on top of it do not**, with a compiler like clang behind them. With a simple
back end of a JIT, which moves nothing and keeps fewer values in registers, it may differ; that was not measured. What guards are for is still to come: an `Any` whose type is taken for granted, a small function put in the place of its call.

## 3. What was tested

- 170 results in four forms of each function: the VM's (`shvm`), errors included;
- 185 guards, each failing at the first, the second or the fifth time it is asked, in the code as the passes leave it: 393 runs that left the code, the same results. In `sieve`, `matmul`, `words` and `counted` for small inputs alone;
- `thread` on 60 random programs of any flow graph, with the other passes.

One fault of judgement was found so: `%` by a negative number was not among the usual cases, and `signs` left its code in the first round each time. **A guard that always fails is worse than none**, and nothing here notices it; a record of types would.

## 4. Not done

- `Any`, and types that a run recorded; functions put in the place of their calls (then an exit has two frames to write).
- **Leaving to the VM itself**: writing its registers and its pc.
- Guards that fail again and again. The VM gives up after some number; here nothing counts.
- **Size**: the general form from each exit on is a function of its own, 37 of them for `matmul`. In a VM they are the interpreter; ahead of time they would have to be one function with several ways in.
- `thread` works out the flow graph again after each change, and is slow on long functions.
