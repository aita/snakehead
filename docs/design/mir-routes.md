# MIR's routes: ahead of time beside C++, and a VM and a JIT in Snakehead

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: the direction is the owner's, the details are [Proposed]** (2026-12-30). Nothing here is built. It adds to `mir.md` (sections 5 to 7, O1), `frontend.md`
(F5) and `dialects.md`, drafts that are not in this tree yet. It changes nothing in SPEC.md or in [jit.md](jit.md) 9.10; section 5 (V3) sets a date for their order.

What the owner said, as passed on by the session that coordinates the work:

| | the words | when |
|---|---|---|
| **R1** | 「AOTはC++とは別にMIR経路も作る」: ahead of time gets a route through MIR beside the one through C++ | 「0.6 以降にする」: 0.6 or later |
| **R2** | 「vmやjitはsnakeheadでかけるようにしたい」: it should be possible to write the VM and the JIT in Snakehead | 「0.6」 |

## 1. Two ways into MIR

```text
  HIR (ahead of time) --------+                          +--> C, WebAssembly, native code
                              +--> py, rt --> the core --+
  bytecode (the VM's JIT) ----+                          +--> code made in the process
  HIR --> C++                      (stays; it is what ships)
```

**Decided by the owner** (2026-12-30, passed on by the session that coordinates the work): ahead of time starts from the HIR, from its typed form H2. Between H2 and MIR there is to be a flat list of instructions (L2), in memory, from which the VM's image is made too.
A trial on seven functions compares that with going from H2 at once (L1), and settles it. The layers are in `ir-layers.md`, on the branch `claude/05-bytecode-design`. The VM and the JIT start from bytecode.

The two meet in the dialect `py`. What is above it differs, and what is below it is written once.

**Shared**

| | |
|---|---|
| the operations `py::..` and `rt::..`, with their bodies | ops in MIR's text ([mir-step1.md](mir-step1.md)): what an addition of two ints does is written once, for both |
| what an operation may do | the set of effects, found from the body or checked against it |
| language types (`py::any`, `py::int`) | one line each, erased at the same place |
| passes on `py` and on the core | they ask the table, and not which way a function came |
| the verifier, the text, MIR's interpreter | also the test that joins them: **the same function by both ways gives the same results** |
| the back ends | one register allocator and one table for a processor |

**Not shared**

| | from the HIR | from bytecode |
|---|---|---|
| types | all known, with ranges and effects | T1 to T3 of `mir.md` (section 6), and what a run recorded |
| variables | names, made SSA | registers, each of several types in turn, made SSA |
| a test that fails | goes to a general arm in the same function | leaves by a state to the interpreter |
| `spec::state`, `spec::guard`, `spec::exit` | none | needed |
| references while the collector runs | in a frame of roots that the function makes | in the VM's registers, which the VM traces |
| an exception | a flag and a branch, to a handler of the function | the same within a unit; else the pc, with the exception pending |
| a symbol's address | the linker's | known, or in the unit's table |
| time to compile | seconds are allowed | microseconds: about 1 for each value (step 0) |

**So making variables SSA is one part with two users**, as `frontend.md` has it (section 4), and the rest of a front end is its own.

**What the route from the HIR asks of MIR that the JIT does not:** facts (the ranges the compiler proved are lost without them), debug information, a frame of
roots, and files that link with C++ code: modules by the one route have to call modules by the other, so names, calling convention, objects' layouts and
the pending exception are the C++ route's. **C++ stays the reference for its results**: every program of `tests/corpus` by both.

## 2. The JIT in Snakehead

**The optimising JIT is taken to be typed Python, compiled by Snakehead and linked into the VM.** Step 0 of MIR tried it: 51 µs a loop where 300 are compiled, against 54 for
the C++ experiment, and 1.7 and 2.8 times today's JIT's speed on two loops (its report is on the branch `claude/05-mir-step0`). It is ordinary code, dialect `program`: it may allocate,
since it has a runtime and a heap of its own. That costs 1.25 MB, most of it the second runtime.

What it still lacks:

| | today | wanted |
|---|---|---|
| the image and the records of types | lists of numbers, copied in, with the image's whole table of constants | a view of memory that is the VM's, read only |
| code | bytes copied out; C++ patches and places them | the same. Memory that can be run is an operating system's matter, and stays in the port layer |
| the second runtime | whole, with operations on `Any` that are never used | the parts it uses |
| another thread | not tried | **a premise since 2026-12-30** (「jit用のスレッドがいりそう」): it compiles on a thread of its own, built together with the optimiser (「同時に作る」), [mir-thread.md](mir-thread.md) |

**The baseline JIT is another matter.** Its stencils are C++ that clang compiles with `musttail` and a fixed set of registers (`runtime/vm/jit/`, 1,500 lines, and 2,300 that patch and place them).
To write them in Snakehead, the core needs guaranteed tail calls, a calling convention that holds the VM's state in registers, and holes, constants filled in later. Until then they stay as they are.
**The aim is that both parts go to Python** (section 5, V2), and they are two pieces of work:

- **what patches and places the code** (`jit.inc`) needs raw memory and the port layer, so `system` is enough for it;
- **the stencils** need the three things above. They are compiled when the VM is built and not while it runs, so what makes them may be slow, but it has to be
  MIR's native back end, or C++ that Snakehead writes for clang with `musttail`. The second needs no back end, and can be tried first.

A stencil has to stay as short and its compile as quick as today: some tens of microseconds for a function ([jit.md](jit.md) 9.8).

## 3. The VM itself

`vm.cpp` and `dynamic.inc` are 17,500 lines of C++. Its loop cannot be written as the JIT is: it holds the program's own objects while the program's collector runs. So the VM
is code of the dialect **`system`** (`dialects.md`: raw memory and machine integers; no heap, exceptions, closures or `Any`, but where it is said), and what allocates or raises is a declared call.

What is missing for it, in the language and in MIR. "MIR" is `backend/snkbe` as it is on this branch:

| | the VM does | the language | MIR |
|---|---|---|---|
| **raw memory** | registers, frames, the image; words that are an int, a double or a pointer | `system` from Python is not built. Its operations exist for C++ (`snakehead/low.hpp`) | there: `load`, `store`, `addr`, structs with fields at fixed places, `bitsf`, `ptoi` |
| **layouts shared with C++** | `Frame`, a list's block, an object's header | a struct whose layout is said, checked against C++'s as `jit.inc` does with `static_assert` | there, `#[at(8)]`; the check is not |
| **machine integers** | wrap, unsigned, overflow asked for | the same table as mini-C++'s | there; no product of double width |
| **roots** | its registers are a root that it traces itself; dead ones above the top frame are left out | a function given to the collector as a tracer | a function's address, there |
| **safe points** | at ways back and calls; what a C++ local holds is not seen | a mark on functions that may collect, and an error where a reference is held in a local across one | `collects` is an effect; `rt::poll` is not written, and nothing checks what lives across it |
| **the write barrier** | on every store of a reference in an object, while a mark is under way | a store of a reference is another operation than a store of a word | an op, like `gc::shade`; a type marked `#[reference]` is told apart from `ptr`, but a plain `store` still takes it |
| **dispatch** | computed goto, a `switch` where that is not to be had; a second table for compiled code | a `match` in a loop, said to be the dispatch | `switch`, one jump for all instructions. Not there: a jump in each instruction's end, and guaranteed tail calls (`become` is a reserved word alone) |
| **the state in registers** | `ip`, the register file, the frame | nothing to say | needs the calling convention of section 2, or an allocator that is told |
| **cold paths** | out of the loop | `cold`, a hint | `cold` and `noinline` on functions; not on a branch |
| **exceptions** | an instruction leaves one pending, and the loop looks for the handler | a call that may raise gives a flag | the same, by hand |
| **threads** | none yet; [jit.md](jit.md) 9.11 asks that nothing be in their way | atomics, by mini-C++'s table | no atomic operation |
| **the runtime's types** | lists, dicts and strs as C++ templates, used everywhere in it | calls of the runtime with plain arguments, or containers written in `system` | calls, there |
| **code and pages** | `mmap`, `mprotect` | the port layer, called | calls, there |
| **small boards** | the loop in fast memory, sizes chosen by macros | constants of the build; a section for a function | no section |

**The runtime's types are the largest gap**; the rest are single additions. The VM's natives reach into the C++ runtime by templates at every step, and `system` code cannot. So the loop, the frames and the calls can move long before the natives do.

**What moves first pays for itself in another way, too.** An instruction written once in `system` has a form in MIR. The JIT can expand that form in place of a second description of the instruction. This is
F5 of `frontend.md`, which is on hold.

## 4. Order of work

No step belongs to step 1 of MIR, and none is begun. Each is useful if the next is never taken.

| | step | done when | needs |
|---|---|---|---|
| 1 | (0.6, after self-hosting) `system` from Python: its operations, structs with a said layout | a function gives the same under CPython, by C++ and by MIR's interpreter (`dialects.md`, step 3) | |
| 2 | the JIT's translator and passes in Python, in the tree | step 3 of `mir.md`: `bench/vm_jit/typed.py`'s functions on MIR's interpreter give the VM's results | |
| 3 | **a trial of the VM's loop**: some 20 instructions with calls, in `system`, through C++ | it runs `bench/vm_jit/typed.py` at today's interpreter's speed within 5%, or it is known what is missing for that | 1 |
| 4 | the frame, the calls, handlers, roots and barriers | the VM's tests pass with that part in Snakehead, also under the stress collector | 3 |
| 5 | the HIR to `py`, for functions on numbers | the same results as by C++ on MIR's interpreter | 2 |
| 6 | a function ahead of time by MIR in a program that is otherwise C++ | the corpus by both routes | 5, and a native back end |
| 7 | the natives, one group after another | each group: its tests, its size, its speed | 4 |
| 8 | the baseline's part that patches and places | the JIT's tests and its time to compile are as before | 1 |
| 9 | the baseline's stencils | the same code size and speed within 5%, on each processor there is one for | tail calls, the convention and holes in the core; 8 |

**Step 3 decides the most for the least.** The VM's loop is tuned by hand, and whether Snakehead's C++ for it is as good is not known.

C++ stays the way in which a VM in Snakehead is built, at first: a program's VM is compiled today on whatever has a C++ compiler, small boards included, and that must not be lost.

### What has to be there by 0.6

```text
0.5   the compiler compiles itself
0.6     +----------------------------> `system` from Python --------> the VM's loop, a trial --> the VM's loop, calls, handlers, roots
      the record of a run (jit.md 9.9, steps 0 and 1) -------------------+
      steps 2 to 4 of mir.md (natives' signatures, `py`, `spec`) -------+--> the optimising JIT
      MIR's native back end (lir.md) ------------------------------------+
      threads in the VM --------------------------------------------------+
```

- **The JIT does not wait for the build from a recorded run** (`bytecode-aot.md` 5.1, P2: the route to C++ reads the record; the owner, 2026-12-31, V3 below). The record itself (P0) it needs.
- **The JIT does not wait for the VM's loop in Snakehead**, nor the loop for the JIT: they share the language and MIR's text alone. So either can be late without the other.
- **The JIT's own thread is not among them**: it runs no code of the program, so it need not wait for threads in the VM ([mir-thread.md](mir-thread.md)).
- **Threads touch both.** The JIT is designed with them from the start (jit.md 9.10), and a loop written anew should be. So they come before step 4 of the table above.
- **The first to begin** after 0.4 are what waits for nothing: the recorded run, the natives' signatures, and `py`.
- **It is much for one version.** If something has to give, step 4 can be cut down to the loop alone, as nothing else needs it.

## 5. The owner's answers

Asked as five points on 2026-12-30, and answered: 「3まで、4は保留、5はせるふほすとしてから、0.5でやりたい」. Read here as: the first three as proposed, the fourth on hold, the fifth in 0.5, once the compiler compiles itself.

- **V1. What "the VM" in 0.6 covers: decided.** The loop, calls, handlers, and the border to the collector: steps 1 to 4 of section 4. The natives (step 7) come later.
- **V2. The baseline JIT: decided.** It stays in C++ for 0.6, and **is to be in Python in the end, as the whole VM is**, the natives included (「vmもベースラインjitもいづれpythonにしたい」, the same day). No version is
  set for that. Steps 7 to 9 of section 4 are the way there.
- **V3. The optimising JIT and what comes before it: decided, all by 0.6** (「前提も0.6までに済ませたい」, the same day). The order of SPEC.md 10 and [jit.md](jit.md) 9.10 stays as it is; what is new is the date.
  Before the optimising JIT come MIR's native back end, the record of a run, and threads in the VM. SPEC.md does not say so yet.
  **Changed on 2026-12-31: the build from a recorded run (P2) is no longer among them** (「P2 を前提から外して JIT を先に進めて」); it is to be looked at again later. So item 1 of [jit.md](jit.md) 9.10, which has that build before the JIT, no longer holds.
- **V4. F5** (an instruction written once, for the VM and for the JIT): **decided, on hold** until step 3 of section 4 has its answer.
- **V5. The dialect `system`: decided.** It is built in the compiler in Python alone, **in 0.6, after that compiler compiles itself** (it was to be 0.5; the owner moved it on 2027-01-01: 「systemは0.6に送る」). The OCaml one does not get it. So step 1 of section 4 is 0.6's, and steps 3 and 4 follow it.
