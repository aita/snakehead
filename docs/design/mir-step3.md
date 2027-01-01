# MIR, step 3: Python's operations as an extension, from the VM's bytecode

A report on the first part of step 3 in the order of work of `mir.md` (a draft that is not in this tree yet). The code is an experiment in `backend/`, which nothing in the compiler uses.

**The step's condition is met on MIR's interpreter**: the seven functions of `bench/vm_jit/typed.py` are translated from their bytecode and give the VM's results. Nine more of
`backend/tests/py_programs.py` do too (ints that grow large, signs, the ends of lists, what raises). Loading and calling them from the VM is not part of it.

**And a question is answered: need the optimiser know Python's operations? No, as far as this shows.** It gets the same code, or better, after they are expanded.

## 1. What there is

| | |
|---|---|
| `snkpy/ops.py` | the extension: two types (`py::int`, `py::ref`) and 14 operations, all macros in MIR's text |
| `snkpy/image.py`, `snkpy/front.py` | an image read; a function's bytecode to MIR, with types found going forward |
| `snkbe/ranges.py`, `snkbe/params.py` | two passes that know no language: what integers a value can be; block parameters that are always the same |

**`snkbe` does not import `snkpy` and has none of its names**; a test holds that.

The operations are the few that `mir.md`'s dialect `py` came down to: `add sub mul mod and or xor eq lt to_f64` of ints, `len index get set` of lists. Everything else is core MIR (floats, fields) or a call of the runtime with its signature. `x <= y` is `y < x` turned round, `-x` is `0 - x`.

```rust
pub op add(a: py::int, b: py::int) -> py::int {
    x: i64 = reinterpret(a);                  // twice the value, or the odd address of a large int
    y: i64 = reinterpret(b);
    if eq(and(or(x, y), 1), 0) {
        r, over = add_ovf(x, y);
        if over { br 'slow; }
        return reinterpret::<py::int>(r);
    }
    br 'slow;
    'slow { return call snk_int_add(a, b); }
}
```

## 2. Before or after the operations are expanded? After

`ranges` finds the least and greatest value of each integer and how many of its low bits are 0, and takes out the tests this decides. It ran in two ways:

- **before**: on `py::int::add` and its like. The extension says what each gives and which has a cheaper form (some 70 lines of Python, and 9 more ops);
- **after**: on the plain instructions they expand to. The extension says nothing.

Calls for large ints left in the function, and instructions run by the interpreter for one input. "Small" takes it that the function's int parameters are below 2^40, as a version of it behind a test at its entry could:

| | no `ranges` | before | after |
|---|---|---|---|
| `int_loop` | 10, 4,995 | 4, 2,360 | 4, 2,360 |
| `int_loop`, small | 10, 4,995 | 2, 1,475 | 2, 1,475 |
| `float_loop`, small | 3, 1,088 | 0, 423 | 0, 423 |
| `fib`, small | 4, 2,222 | 1, 1,029 | 1, 1,029 |
| `sieve` | 10, 6,395 | 8, 5,389 | 8, **5,116** |
| `matmul`, small | 37, 22,729 | 4, 17,148 | **3, 13,890** |
| `words`, small | 10, 1,761 | 6, 1,156 | 6, **1,066** |
| `signs`, small | 17, 2,756 | 16, 2,676 | **9, 1,551** |
| `counted`, whose bounds are numbers | 8, 196,508 | 1, 35,408 | 1, 35,408 |

- **After was never worse in 16 functions, and better in 9 of them.** What an operation does inside (a list's test of its bounds, the correction of `%` for a negative number) can be seen then, and cannot before.
- **Both together gave what "after" gives.**
- **After costs more time**: `ranges` took 2 to 6 times as long, since the code is longer. Under CPython; not measured compiled.
- **The analysis was the reason for it to be equal**: it takes the slow path to be unreached until something reaches it, and so does not meet its result.

**Decided by the owner** (2026-12-30): 「py 命令の最適化用の知識を外す、py命令はマクロ命令としてあつかう」. What the extension told the optimiser is taken out, with the nine cheaper ops: **an operation of
`py` is a macro**, a body written once, for the JIT and for ahead of time, and expanded before any other pass. The code of the comparison is in 6707006bf7.

**What this does not show:** boxing of an `Any` and its undoing; reads of a list's length moved out of a loop; and what a guard that leaves the code gives, where a loop's sum is small for as long as it goes on. The sums of `int_loop` and
`signs` keep their tests for that reason.

## 3. What was tested

- 336 results in the comparison, and 168 since, each function with and without `ranges` and with and without small parameters: the VM's own output (`shvm`), errors included;
- `ranges` and `params` on 60 random programs of any flow graph, and on the ops of `backend/tests/ops.mir`: the same output;
- `snkpy` is accepted by `snakehead check`, and compiled it prints what it prints under CPython.

Three faults were found on the way, all in `backend/`: attributes before an `extern` block were dropped in silence (now refused); a value could be left above its definition when a parameter was taken out
(random programs found it); and loops with a number as their bound kept their tests, until `ranges` was made to stop at numbers that the function speaks of.

## 4. Not done

- Functions with handlers, generators, closures, `Any`, and most instructions: they are refused. `range`-like loops, lists, dicts of plain use, fields and calls are taken.
- **The natives have no signatures** (step 2). Four are written by hand in `front.py`.
- The poll in loops, the write barrier as an op, and the VM's frame: nothing leaves the code.
- The same function from the HIR.
