# MIR ahead of the plan: a report

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: experiment** (checked 2026-12-25). It is in `backend/` and connected to nothing: no HIR, no LIR, no runtime.
MIR is the middle level: HIR is above it, LIR (a machine's instructions and registers) below (SPEC.md, section 10); the draft
named here had an LIR above MIR.

The backend note (`backend.md`, a draft that is not in this tree yet) puts MIR after self-hosting, and that order stands. This is the
report of an experiment made before it, to test the design of MIR while it is cheap to change:
the language-neutral core, its interpreter, a direct WebAssembly writer and MIR to C, in
[backend/](../../backend/README.md).

The note's decided points are left as they are. What this report would change in them is under
"Proposed", for the owner to take or refuse.

## In short

- **The design holds.** One table of instructions, blocks with parameters, extensions with a
  default lowering, and the interpreter as the reference all worked as written, and nothing needed
  a redesign.
- **Both back ends agree with the interpreter** on everything run ("What was run").
- **It is smaller than estimated**: the core is 3,700 lines and MIR to C 600.
- **It is inside Snakehead's subset already.** The library passes `snakehead check`, and compiled
  by today's compiler it writes the same WebAssembly and the same C as under CPython.
- **The note leaves gaps** that a specification has to fill: the type of a condition and of a bare
  constant, what is undefined, NaN's bits, source lines, and the memory's byte order and
  alignments. One gap goes deeper: a pointer does not say what it points at, which the logical
  mode (D11) needs.

## What was built

| Asked | Built | Left out |
|---|---|---|
| Core, text, verifier | All of it; 65 core instructions and 2 sample extensions | The binary form (Q6). `f16`, vectors and handles are types that print and parse; no instruction computes with them. Atomics, thread-locals, tail calls, weak and COMDAT linkage, aggregates by value |
| Interpreter | Memory with bounds, lifetimes, written and unwritten parts, and the object each pointer came from; a report with the call stack | Races, since there are no threads |
| WebAssembly | Module writer, Beyond Relooper, shared locals, a line table, two modules sharing a memory | The runtime (W2) and error reports (W3) themselves |
| MIR to C | C11 through labels and `goto`; `#line` | Address units, byte orders and address spaces other than the usual ones |
| Pass manager | Order, properties, the verifier and the text round trip after each pass, `--print-after` | `--explain`, the HTML view, plugins |

There are no optimising passes.

## What held

- **One table (X1).** The parser, the printer, the verifier and the interpreter have no list of
  instructions. `sat.add` is one entry and ran on both back ends with no change to them. The
  conformance test is generated from the table, so a new instruction is tested without writing a
  test. Calls, `ret` and `slot` are the exceptions: the interpreter's walk knows them by name. Each
  back end naturally has its own code per instruction.
- **An extension is three things.** The default lowering is best written as *a MIR function*: the
  pass replaces the instruction by a call and adds the function once. Control flow inside a
  lowering then needs no rewriting of blocks. The core uses the same way for the overflow of a
  64-bit product, which neither WebAssembly nor standard C has.
- **Blocks with parameters.** On WebAssembly a branch pushes its arguments and pops them into the
  parameters' locals, which is a parallel copy with no temporaries.
- **Beyond Relooper (W1).** The walk is about 150 lines and needs a stack of its own, since a
  3,000-block function nests deeper than Python calls. It takes reducible graphs only; a pass of
  100 lines puts a dispatcher block in front of a loop entered at several places. SPIR-V will need
  the same pass.
- **No assumption of 8-bit bytes or of one address space (D9).** The interpreter runs a module with
  a 16-bit address unit, big-endian words, 16-bit data pointers and 32-bit flash pointers
  (`tests/cases/spaces.mir`). It cost one parameter.
- **A pointer's size is a parameter (D4).** The same text runs as wasm32 and as 64-bit C with only
  its `layout` line changed.
- **Random programs were worth their 500 lines.** The hand-written modules passed on WebAssembly at
  the first full run; the first 100 random ones then found a fault in how locals are shared.
  `tests/reduce.py` cut a failing program from 187 lines to about 50, which showed the cause.

## Proposed

Each is what the experiment does now, unless it says otherwise.

| | The note | Proposed | Why |
|---|---|---|---|
| **M1** | Comparisons give a value of no stated type | A condition is an `i8`, and anything but 0 is true | The list of types has no boolean. An `i8` is free on WebAssembly and right for an 8-bit CPU. SPIR-V, which has a boolean type, would compare again |
| **M2** | `add %i, 1` | A bare constant takes its type from the other operands or the signature; where nothing gives it, it is written: `add i64 1, 2` | Without a rule, `add 1, 2` and `sext i64 5` mean nothing |
| **M3** | SSA | A value is also written *above* its uses in the function | Parser, verifier and passes then need one walk. A front end that emits blocks in reverse postorder does it already |
| **M4** | Integer operations "that also give the overflow flag" | Signed and unsigned forms: `add.ovf`, `add.ovfu`, and the same for `sub` and `mul` | The tagged word needs the signed ones; breaking an `i64` into carries on a small CPU needs the unsigned ones |
| **M5** | A signature returns one value in every example | Several results | A result with its error flag is what tested errors (D5) return. WebAssembly has them; C returns a struct |
| **M6** | Nothing | An instruction carries a source line, `!12` | W3's table, DWARF and `#line` all need one, and it has to pass through every pass |
| **M7** | The data layout gives pointer sizes and the address unit | It gives the byte order too, **and each type's alignment (not built)** | A 32-bit x86 aligns `i64` to 4 in a struct, an AVR everything to 1; the experiment takes a type's size as its alignment |
| **M8** | Typed layouts of structs and arrays | A field may state its offset: `struct Word { i32 bits at 0, f32 value at 0 }` | One rule gives unions and the GPU's std140 and std430 |
| **M9** | Stack slots | `slot` only in the entry block | A call's frame has one size, and a slot in a loop has one meaning |
| **M10** | Passes require and provide properties | They also say what they *break* | Making loops reducible adds a `switch`, which undoes "no switch has arguments" |

### What is undefined

The note says only that undefined behaviour stops the interpreter with a report. The experiment had
to choose, and kept the list short, since each entry is a duty for every front end:

| Undefined: the interpreter stops | Defined |
|---|---|
| Division by zero; the least integer divided by -1 | Integer arithmetic wraps; the least integer `srem` -1 is 0 |
| A load or store out of bounds, after the object's end, or misaligned | A shift count is taken modulo the width |
| A load of what was never written | Moving a pointer anywhere; only the access is checked |
| An index past a counted array in an access chain | Float to integer truncates and saturates; a NaN gives 0 |
| `memcpy` of overlapping parts; a store into a constant | `memmove`; copying unwritten bytes |
| An indirect call through another signature | `trap` stops the program on every back end |
| Reaching `unreachable` | |

**A NaN's sign and payload are left open**, neither undefined nor fixed: engines and CPUs differ.
The tests make every NaN the one NaN before its bits can be seen.

## Sizes, against the note's estimates

Lines of files, comments and blank lines included; no line is generated.

| Part | Estimate | Measured |
|---|---|---|
| MIR with its verifier and passes | 8,000 to 12,000 | 3,700: the core, text form, verifier, interpreter, and 5 files of passes and their manager, with no optimisation |
| MIR to C (rung 1) | about 1,000 | 610 |
| WebAssembly (W1) | none given | 1,460 |
| A pass | at most about 1,000 | the longest is 104; the longest file is the table, 764 |
| Tests, generator and reducer | none given | 1,700 |

The first row is not like for like: optimising passes, the binary form, vectors, atomics and the C
calling convention are missing. The estimate looks safe, not proved wrong.

### The code they write

`bench/measure.py`, on a shared 4-core Linux container with node 22 and clang 18. The times varied
by up to a third between runs, and WebAssembly's include what node's own compiler does.

| Kernel, ms | Direct | MIR to C, clang to wasm -O0 | -O2 | MIR to C, clang native -O0 | -O2 |
|---|---|---|---|---|---|
| `fib` (calls) | 22.0 | 43.9 | 12.5 | 21.8 | 11.7 |
| `sieve` (bytes) | 4.7 | 26.9 | 5.4 | 15.6 | 4.9 |
| `matmul` (floats) | 11.8 | 119.8 | 11.0 | 45.6 | 11.7 |
| `checked` (overflow tests) | 99.3 | 275.3 | 178.4 | 135.5 | 27.6 |
| `states` (a state machine) | 91.3 | 203.0 | 111.0 | 192.2 | 91.9 |

- **Speed:** with no optimising pass, the direct code is between 1.8 times slower than clang -O2's
  WebAssembly (`fib`; not looked into) and 1.8 times faster (`checked`, where clang calls a
  128-bit product, here a C function of the script's).
- **Size:** for 60 random programs the code section is 85,017 bytes, against 61,830 from clang -Os,
  69,533 from -O2 and 754,798 from -O0.
- **Speed of the library** under CPython: about 34,000 instructions a second parsed, 48,000 written
  as WebAssembly. Compiled by Snakehead it was run, not timed.

## Written in Snakehead (D2)

The library was typed Python from the start, yet about 30 places had to change before the compiler
accepted it. None made the code worse. These were met, some of them closed since:

- not in the subset: the statement `type X = ...`, the `struct` module (the bits of a float are now
  computed with `frexp` and `ldexp`), `int.bit_length`, `float.hex`, `[*a, *b]`, `range()` as a
  value, `None` in a tuple, unpacking a list, `x or y` as a value of an object type (the `type` statement,
  `struct`, `int.bit_length`, `[*a, *b]`, `None` in a tuple, unpacking a list and `x or y` of objects are in it now);
- unions: an attribute that every member has cannot be read from the union (it can now), and a value cannot be
  compared with one that may be None;
- a callable in an optional field has to be read into a local before the call;
- `__init__` may not call a method before every field is set.

**`int` was 64 bits when this was written** (it is a big integer now, 64 bits with `--int=native`), so the interpreter keeps an integer as its *signed* value and unsigned
operations work from that. It is a good rule in any case: a constant prints one way.
`snakehead check` looks only at what the program reaches, so checking a library takes a program
that uses all of it (`tests/subset_main.py`).

## Questions

Settled, as far as an experiment can:

- **Can MIR be one language for a stack machine, C and a checking interpreter?** Yes, with no
  instruction for one of them alone.
- **Is the interpreter fast enough to be the reference in CI?** Yes: 400 random programs run on it
  and under node in about 20 seconds on four cores.
- **Can the program and the runtime be two modules without a linker (W2)?** Yes, for a small pair
  that shares memory, table and stack pointer. The owner of the table has to leave room for the
  other's functions, and entry 0 has to stay empty as the null function.

Raised, for the specification (B1):

- **E1. What does a pointer point at, in the logical mode?** MIR's pointers are opaque, and SPIR-V's
  are typed. A slot, a global and an access chain say their layout; a function's or a block's
  parameter does not. Proposed: a parameter may state it (`ptr %p of [f32]`), required only in the
  logical mode. The experiment only refuses raw pointers there, so **D11 is not proved by it**.
- **E2. Is an address computed out of bounds undefined?** Now only the access is. This is the
  simplest rule, but MIR to C must then compute addresses as integers, which hides them from the C
  compiler's alias analysis. Proposed: leave it, and measure on real programs.
- **E3. What happens when the stack runs out?** MIR has no word for it, and random programs with
  large frames hit it. The writer puts the stack below the globals, so running out traps instead of
  overwriting them. Proposed: a defined trap where a target can do it.
- **E4. Is division by zero undefined or a trap?** WebAssembly and x86 trap, Arm does not, C leaves
  it open. Snakehead tests the divisor itself in either case. Proposed: undefined, as now.
- **E5. What may a back end import (D10)?** The two here use the module, layouts, flow graph, table,
  pass manager and lowering, and nothing of each other. That list is the first draft of the backend
  API. A test enforces only that the library imports nothing from outside.
- **E6. Do the names of locals and blocks belong in the output?** They cost bytes in a release and
  make a debugger readable. Only functions' names are written now.

## What was run

On the final code, with CPython 3.14.6, node 22.24, clang 18.1.3 and gcc 13.3 on x86-64 Linux:

- Random programs, each called three times: 3,000 as WebAssembly (1,082,152 lines of outcome) and
  300 as C (93,371 lines), with no difference from the interpreter. Earlier states of the code ran
  about 6,200 more as WebAssembly and 770 as C after the one fault was mended, with none either.
- Every random program was verified, printed, read back and printed again to the same text. About
  one function in six (37 of 227 counted) had a loop entered at several places.
- 48 of 48 computing instructions on every type and edge value, 93,712 calls, on each back end.
- 14 hand-written modules on the interpreter: 6 of them run as WebAssembly and 5 as C, and 7 are
  modules the verifier or the parser has to refuse.
- Each C program was compiled twice: by clang at -O2, and by gcc with its checks for undefined
  behaviour and bad addresses, which found none.
- `mypy --strict` on the library, the tests and the benchmark.
- By hand, not by a test: `snakehead check` and `snakehead run` of `tests/subset_main.py`, with the
  compiler built from this branch by OCaml 5.3 and its C++ by g++ 15.

**Not run:** Windows, macOS, MSVC, Arm, a 32-bit C target, browsers and wasmtime; the compiler's own
test suite, since nothing of the compiler was changed. The random programs never contain `ptoi`,
`itop`, `memcpy`, `unreachable` or `gc.shade`; the hand-written modules do.
