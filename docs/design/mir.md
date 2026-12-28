# MIR's middle level: extensible, for a JIT and ahead of time

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-28). Nothing here is built. The order of SPEC.md section 10 stands: MIR comes after 0.4,
with the JIT and the compiler ahead of time that need it.

[backend-experiment.md](backend-experiment.md) tested MIR's language-neutral core; [lir.md](lir.md) plans what is below it, and
[frontend.md](frontend.md) how other languages come to it. This note plans the level above it, where
an operation is still Python's. Four things are asked of it:

1. it can be extended without a change to the core;
2. a JIT and a compiler ahead of time both use it;
3. it suits a method JIT and a tracing JIT, both of them optimising and both to be built;
4. the register VM's bytecode can be translated to it, with types.

## In short

- **One data structure, several sets of instructions** (dialects). The middle level is MIR with the dialects `py` and
  `spec`; lowering removes them until only the core and `rt` are left. There is no second IR.
- **What differs between JIT and AOT is where a failed test goes, and how a symbol gets its address.** Neither
  is in the operations.
- **A method and a trace are the same thing to every pass:** a function whose parameters are the VM's registers at its
  entry. Both are made from one **general form**, in which a place whose types vary is one instruction, `spec::choose`.
- **The copy-and-patch JIT is the baseline below both.** It gathers the types they need, and is where their code leaves to (section 4).
- **A value's type says how its bits are read** (`int`, `any`, `ref`, `f64`, ...) and is checked. What else is known of the
  value (a `list[int]`, a class) is a *fact* beside it, which may be missing.
- **The bytecode already gives most types.** Of the instructions that write a register, 84% have an exact type
  today; 94% if the natives had signatures (section 6). A run's profile is needed for `Any`, not for typed code.

## 1. The dialects

| dialect | what is in it | who makes it | gone after |
|---|---|---|---|
| core | the experiment's 65 instructions: machine integers, floats, memory, branches, calls | anyone | the back end |
| `py` | Python's operations: `py::int::add`, `py::list::get`, `py::box`. None is dynamic: those are calls of the runtime | from the bytecode; from the HIR | lowering to the runtime |
| `spec` | what a compiler assumes: `spec::choose`, `spec::cached`, `spec::state`, `spec::guard`, `spec::exit` | a front end (`choose`), a JIT | lowering of choices and exits |
| `rt` | the runtime's contract: `rt::poll`, `rt::barrier`, `rt::alloc` | lowering of `py` | the back end, or its library functions |

A level is not a kind of module but a **property** the pass manager already knows how to hold: "no `py`", "no
`spec`". A pass requires and provides them as it does `legal` today. So a function may be half lowered, and
one text form, one verifier, one interpreter and one reducer serve every level.

A module's first lines name the dialects it uses and their versions (`use py 1`). One that the reader has not is an
error, not something to skip.

*Not taken:* a separate middle IR. It would need its own text, verifier and interpreter, and each pass (dead code, common
subexpressions, inlining) twice.

### What the extensions lack

The experiment's extension is an entry of the table with a meaning and a library function. That was enough for `gc::shade`
and `sat::add`. It is not enough here:

| | now (`backend/snkbe/`) | needed |
|---|---|---|
| **E1** types | `ty.py` has a closed list of kinds; `HANDLES` is two names | an entry adds a type: its name, the core type it lowers to, whether it is a reference |
| **E2** immediates | `Inst` has fixed fields (`pred`, `align`, `callee`...), `Part` a closed list | named immediates that the entry declares (an int, a name, a language type), printed and parsed by the declaration |
| **E3** effects | one of pure, read, write, end | a set: reads, writes (of which memory: fields, items, globals, frame), allocates, may collect, may raise, may run the program's code |
| **E4** lowering | a call of a library function | also an *expansion*: the instruction is replaced by blocks. A guard has to leave the function, which a call cannot |
| **E5** what passes ask | nothing | optional functions of an entry: fold constants, the fact of a result from the operands' |

A pass never tests for an instruction by name if the entry can answer. The test of the design is then: **a new
operation is one definition, and no pass is edited.** [mir-ops.md](mir-ops.md) says how it is written: as an `op` with a body in MIR, a
hygienic macro that may be expanded late. The body is both the meaning and the lowering, so E4 and the meaning in Python become one thing. The table is put together when the
compiler starts; nothing is loaded while it runs, so it stays in Snakehead's subset.

An instruction with a meaning only the runtime has (a dict lookup) is a call to the interpreter's host, as `gc::shade` is.

## 2. The types of the middle level

Three words of 64 bits look alike in the VM's registers and are read differently. Mixing them up is the error this level
has to catch, so they are types, and the verifier refuses one for another:

| type | bits | lowers to |
|---|---|---|
| `int` | Int's word: twice the value, or a big integer's address + 1 | `i64` |
| `any` | the VM's NaN-box | `i64` |
| `ref` | an object of the collector's heap, or null for None | `ptr`, a reference |
| `word` | **not known**: it can be moved, kept in a frame and passed on, nothing else | `i64` |
| `i64`, `f64`, `i8` | the core's: an unboxed integer, a float, a bool | themselves |

The layouts are the VM's. The C++ path holds an `Any` in 16 bytes, and other languages have other ways, so a type is given with its
size and its ops for testing, boxing and unboxing ([mir-ops.md](mir-ops.md), section 6).

**Facts.** A value may have a language type beside its own: `xs: ref`, a `list[int]`. Rules:

- a fact is an index into the module's table of language types, whose entries are those of the VM's image (`TypeDesc`);
- it is true wherever the value is. What a test proves holds only after it, so the test gives a **new value** with the
  fact: `let o2 = guard::class(o, Ship, st);`;
- dropping every fact leaves a correct program, only a slower one. The tests can do just that;
- facts are for passes. An instruction whose *meaning* depends on a type names the type in an immediate.

This keeps "how do I read it", which must be right, apart from "what do I know", which may be nothing.

## 3. JIT and AOT

| | ahead of time | JIT |
|---|---|---|
| unit | the program's modules | one function or trace, its callees as symbols |
| a function's name | a relocation | an address in the running process |
| what the VM may change (a method given anew, a class that hides one) | not assumed, or tested | assumed, listed with the code, which is dropped when it changes |
| a failed test | goes to the general path, in the same function | leaves for the baseline's code, or the interpreter |
| types seen in a run | read from a file, of the last run | read from the caches, now |
| time to compile | seconds | about a microsecond an instruction in today's JIT; see "Open" |

The rows are handled in two places only.

**A place whose types vary** is one instruction, for the VM's `DYN` and for any language's ([frontend.md](frontend.md)):

```rust
let r = spec::choose(site(12), st) match (a, b) {
    (int, int)     => int_add,
    (float, float) => float_add,
    _              => dyn_add,
};
```

`site(12)` names the place in the record of types. A case is an ordinary MIR function, whose operands have the types its tests proved. The
last arm is always right, whatever comes. Passes lower it:

| for | to |
|---|---|
| ahead of time | the tests in order, then the last arm; with a recorded run, the cases it saw first |
| a JIT's general form | the same, and the record of what came |
| optimised code | the cases that were seen, inlined behind a guard |

For answers that cannot be listed before, as the place of a field in each class, there is `spec::cached`. Both are ops of the library
([mir-ops.md](mir-ops.md), section 6), not built in.

**The environment** is an interface the compiler is given: address or relocation of a symbol, profile of a place, "may I assume
this". The IR has names. An object's address is never in it, as compiled code holds none today: the collector moves
objects, so a constant is read from a table.

**A test that may fail is written in one of two ways:**

- `if fits { goto 'fast } else { goto 'general }`: the general path is there. For AOT, for a build from a recorded run (SPEC.md 10), and for a JIT
  at a place with several types.
- `spec::guard(fits, st)`: no general path; leave. Only where the VM can go on. It is an instruction and not a branch, so
  that a trace stays one line, whose guards a pass can move and join. AOT may use it only in a program
  that carries the VM; the property "no `spec`" holds for the others.

`py::int::add` therefore has two expansions, chosen by the pipeline:

```rust
// ahead of time
    let small = int::both_small(a, b);
    if small { goto 'fast } else { goto 'slow }
'fast: {
    let (r, over) = add_ovf(a, b);
    if over { goto 'slow } else { goto 'next(r) }
}
'slow: {
    let q = snk_int_add_big(a, b);
    goto 'next(q)
}

// JIT
    let small = int::both_small(a, b);
    spec::guard(small, st);
    let (r, over) = add_ovf(a, b);
    spec::guard(icmp::eq(over, 0), st);
```

**Exceptions** are as in the experiment: tested. An operation that may raise gives a flag as its last result, and an `if`
goes to the handler or out. A JIT whose handler is not compiled leaves with the exception pending, as today's does.

## 4. Method and trace

### The tiers

| tier | what it is for |
|---|---|
| the interpreter | the first runs; recording a trace |
| copy-and-patch ([jit.md](jit.md)) | speed at once; **gathering types**; going on where optimised code leaves |
| the method JIT, on MIR | typed code, functions with many branches, loops over numbers |
| the tracing JIT, on MIR | hot loops through several calls, with many `Any`s |

The baseline cannot stand in for an optimising method JIT: it writes each result to its VM register and sees one instruction at a time.
`nbody` and `aobench` take 3 and 6 times C++'s time with it. The last two tiers share the translator, the passes, the
register allocator and the exits, and differ in what they take as a unit.

**The baseline has to record more than it does.** An attribute's or a method call's cache keeps the last class alone, and
arithmetic on `Any`s keeps nothing. The method JIT needs, for each such place, the *set* of the types seen, small and with an
"anything" at its end. A tracing JIT sees the values as it records, and needs none of it.

**Which of the two takes a loop** (proposed): the method JIT first; a loop whose code keeps many guards on `Any`s or many calls
is then traced. The rule is to be tuned by measuring, and the IR does not depend on it.

### One unit

A compiled unit is a MIR function whose parameters are the VM registers live at its entry, each with its type:

| unit | entry | what follows a branch |
|---|---|---|
| a method | pc 0 | both sides |
| a loop entered in the middle | the loop's head | both sides, from there |
| a trace | the loop's head | the side that was taken; a guard for the other |
| a side trace | a guard's exit | as a trace |

A trace is one loop, or a line that ends in another unit, and passes need no case for it. It needs one instruction the
experiment left out: **a tail call**, by which a unit goes on in another one. Exits are counted, so an exit is
`patchable`. One taken often becomes a tail call to a side trace; in a method, the function is compiled again with the general path there.
Both have a limit, after which the code is left to the baseline.

### One general form, two drivers

`translate(pc, registers) -> registers` writes the MIR of one bytecode instruction. It holds the meaning, so there is one of it. Applied to a
function's blocks in reverse postorder, a register at a join becoming a block's parameter, it gives the **general form**: right for every
input, with `spec::choose` where types vary. A front end for another language gives the same form.

Both drivers go from there, MIR to MIR, and know no bytecode:

- The **method driver** takes the whole function, or a loop of it. A call it inlines is the callee's general form, copied in.
- The **trace driver** takes a recording: which way each `if` and `match` went, which case each `spec::choose` took, which function each
  call reached. It copies the instructions on that way, puts a guard where another was possible, and goes into the calls.

| who records | how |
|---|---|
| the VM | its interpreter, at the pcs the translator noted for those instructions |
| a language made with the framework | a second build of the general form that notes them, made by a pass when a loop is hot. It has the same slots, so one goes from one to the other at the loop's head |

A trace follows the *program*. A call of the language's own functions is followed; a call of the runtime's (`dyn_add`) is not. So this is
no meta-tracing: nothing traces an interpreter.

It ends where it began, at another trace, or when it is given up: too long, out of the function it began in, or in an operation that cannot
be left. A loop given up a few times is not tried again.

*The cost:* the functions a trace passes through are translated whole. Their general form is kept, and the method JIT needs it too.

### Leaving

A `spec::state` says where the VM goes on, and with what. The baseline uses the interpreter's frames and can be entered at the
instructions it has code for, so one form serves both:

```rust
let st = spec::state(total @ pc(8) { r1: s, r2: x, r4: i });
```

- **It means "go on at this pc with these registers"**, never "in the middle of an instruction". Today's stencils do the same:
  they leave before changing anything. After an operation that had an effect, the state is that of the next pc.
- **The place is an instruction of the general form**, from which the optimised code was made, so the two cannot disagree. For the VM
  it is written as the pc it came from; for a language made with [frontend.md](frontend.md) it is the instruction itself. Passes only carry it.
- A list of frames from the start, the outermost first: an inlined call has more than one, in a trace nearly always. Each has its function, pc and registers, and the
  register its result goes to.
- Each value keeps its type, so the exit knows how to make the VM's word of it: an unboxed `f64` in an `any` register is
  boxed there, on the way out, not in the loop.
- Only live registers are listed. One that is not listed still holds an older value; the collector reads a variable's register by
  its type, so the frame must never hold one of another type.
- **The verifier's rule:** no effect between a state and a guard that uses it. It makes a wrong move of a guard an
  error at compile time, not a wrong result in one run in a thousand.

**The first version can be simple:** write every result to its VM register, as the JIT does now. The states are then
nearly empty, and the collector needs nothing new. Keeping values in machine registers across a loop is a pass that comes later,
"frame stores to states", and only it needs the full form. It is not optional in the end: much of what a trace gains is the
boxes and stores it removes. While the collector scans the C stack conservatively and pins what
it finds, no stack maps are needed. One rule makes them possible later: no address *inside* an object lives across
an instruction that may collect.

### Which first

**The method JIT, then the tracing JIT.** A method has joins, loops within loops and values live across both; a trace is the
special case without them. Passes and a register allocator written for lines alone would have to be written again. The method JIT can
also be compared with the baseline function by function, and it needs no recorder.

The VM's recorder is a second jump table of the interpreter's, so that a VM that records nothing pays nothing. 0.4 plans one for the JIT's flag
([jit.md](jit.md), section 7).

## 5. The VM's frames, and what code assumes

### Calls

**A unit runs in the VM's frame**, as the interpreter and the baseline do. A call pushes the callee's VM frame, and
its result goes to a VM register.

| | the VM's frames (proposed) | frames on the C stack |
|---|---|---|
| a call from one tier to another | one form for all | a conversion at each border |
| leaving | write the live values back | build the frames |
| the collector, exceptions, the recursion limit | as they are | need stack maps and tables, from every back end |
| cost | a call writes to memory | much more to build |

The baseline does so and takes 1.2 times C++'s time on `fib` ([jit.md](jit.md), section 3), so calls are not where the time is.

- **An inlined call has no frame** until its code leaves; the state has what is needed to make it.
- **Values that do not fit in machine registers are kept in the VM's frame too**, above its own registers, and a callee's window begins above
  them. The collector reads them conservatively, as it does temporaries.
- To a back end all of this is loads and stores.

### Objects that were never made

`objects` and `bintrees` spend what time is left in allocation, so an optimising JIT has to do without some objects. When it leaves,
they must exist. A state may therefore say how to make one:

```rust
let st = spec::state(step @ pc(14) { r2: new Vec { x: a, y: b } });
```

An object named twice is made once, and one may hold another. The form is there from the start, since the verifier, the interpreter and
the exits all read it; the pass that uses it comes later.

### When an assumption ends

A function defined anew in the REPL, or an attribute that hides a method, ends what code was compiled under.

- Each unit has a **list of what it assumes**. What changes such a thing finds the units by it and marks them.
- A marked unit's entry goes to the baseline.
- It **looks at its mark after each call and at a loop's head** (the same test as `rt::poll`'s), and leaves. So there is a state
  after every call.
- Its memory is freed when no frame returns into it.

### What a write spoils

A read can leave a loop if no write in the loop changes it. The effects of E3 name the memory: each class's field, a list's items by their kind, a
list's length, each global, the frame. An operation that may run the program's code spoils all of it. A list's items and
its length are apart, so storing an item does not bring back the test of the next index.

**With threads**, SPEC.md 5.3 T7 is the rule. Only a program compiled ahead of time has them: the register VM runs one thread and refuses
`import threading`. An object another thread can reach may change at any moment, so what is known of its length, or of a field that a test
narrowed, does not last. A value just read or stored may be used again while nothing in between can order the thread's operations with another's.
So an operation has one more effect, "synchronises", and a value one more fact, "no other thread reaches it".

## 6. Bytecode to MIR: the types

### What the bytecode knows

The registers have no tags, but the *instructions* are typed: the compiler knew every type and chose `ADDI` or
`ADDF`. The image also has the types of parameters, results, fields, globals and variables' registers. So most of
this is reading back, not guessing.

Two questions, with different answers:

- **How are the bits read?** The instruction that *uses* a register says: `ADDI` reads an `int`, `ADDF` an `f64`. An
  unknown source stays a `word` until then. This is never a guess, and it never needs a guard.
- **What is it?** (which list, which class) From the four sources below. It may stay unknown.

| | source | gives | guard? |
|---|---|---|---|
| **T1** | the instruction: `ADDI`, `LGETF`, `CONCAT`, `LLEN` | the result's type | no |
| **T2** | the image's tables: `CALL`'s result, `GETF`'s field, `GETG`, `UNBOX`, a variable's register | the declared type | no |
| **T3** | the flow: `MOV`, an item of a list whose type is known, `R is None` and the jump after it | a fact | no |
| **T4** | a run: the types the baseline recorded at the place (section 4), a trace's recording | what was seen | **yes** |

T1 to T3 are one forward pass to a fixed point, before any MIR is written. T4 is asked only where the value is an `any`, or
a `ref` whose class matters.

### Measured

The images of `tests/cases` and `tests/corpus`, compiled by the compiler of `e3b0c0eb`; each function counted once. For every reachable
instruction that writes a register: is the result's type known without a run? The analysis was a script made for this note; it
counts, it does not prove that a type is right. It read 841 of 905 images, and 121 of the 123 of modules marked `# snakehead: dynamic`. The rows
with an "if" are upper bounds: they take it that each signature gives one exact type.

| of the writes | ordinary modules (386,642) | marked dynamic (56,586) |
|---|---:|---:|
| the instruction alone, or a variable's register (what the loader knows) | 39% | 37% |
| **T1 to T3, exact** | **84.1%** | **83.4%** |
| ... a reference, of what is not known in full | 3.3% | 4.1% |
| ... not known | 12.6% | 12.4% |
| exact, if every native had a signature | **94.1%** | **92.5%** |
| exact, if also what a generator yields and a function value returns were known | 95.3% | 93.5% |
| of all: an `Any` ("exact", but its content is for T4) | 4.3% | 30.3% |

So:

- **Give the natives signatures.** They are nearly all of what is missing: `natives.def` has names only. Its lines
  get the result's type and the effects of E3. The table is the VM's and the compiler's, so **no image grows and its version
  stays**. Some results depend on an argument (`dict.get`); those need a rule, not a type.
- **T4 is for `Any` alone**: 4% of the writes in ordinary modules, 30% in marked ones.
- What the image leaves out, for when it is next changed: what a generator yields and a `Callable`'s signature (`T_GEN` and
  `T_FUNC` say neither), and the element types of `NEWLIST` and `NEWDICT` (they give a storage kind).
- **One real ambiguity:** `LOADK` of a constant with tag 1 is a float, or the bits of an `Any` (`KRaw` in `vmgen.ml`). The
  translator cannot tell them apart. It needs a tag of its own.

### Registers and joins

- **A temporary's register holds several types in turn.** SSA splits it into values, and that is all.
- **At a join** where the types differ, the parameter is a `word`. That is right for a register that is dead there, the usual
  case. If something reads it, the reading instruction says how. It is **never boxed** to make the types meet: a box needs to
  know what it boxes.
- **`int | None` is an `any`** in the bytecode already, so no join has to make one.
- **A variable's register may hold 0 before its first assignment.** T2 therefore gives a `ref` its class but not "is no None";
  that comes from T1 (`NEW`), from T3, or from a test.
- **A register that is not live gets no parameter**; liveness runs first.
- **A handler's entry:** variables' registers have their declared types, temporaries are `word`s, the exception's
  register is a `ref`.

### If the image is wrong

`verify_registers` checks only what an instruction fixes by itself, and leaves calls, fields and items to the collector's check. T1 to T3
find such errors too. **Where two sources contradict each other the function is not compiled**, and the VM interprets it. A debug build
reports it. The same pass could later be the loader's complete check.

### `int`

An `int` of the bytecode is of any size. `py::int::add` keeps that meaning; "small" is something to be learnt:

1. the expansion tests both operands' tag bits and the overflow (section 3), as the stencils do;
2. a result that passed is known to be small, so the next operation need not ask;
3. a loop's parameter whose every source is small is small: the test moves in front of the loop;
4. only then is it worth holding the plain value in an `i64`, which is a pass of its own.

The compiler proves many ranges (`snakehead check --ranges`) and the image drops them. Whether they are worth a table in the
image is a later question, to be asked with numbers from step 3.

### An example

```python
def total(xs: list[int]) -> int:
    s = 0
    for x in xs:
        s += x
    return s
```

The loop's bytecode today, and each result's source:

```
 4  LLEN  r6 r3          int   T1
 5  JFLTI r4 r6 -> 11    reads two ints
 7  LGETI r2 r3 r4       int   T1; r3 is a list[int] by T3 (MOV of r0, a parameter)
 8  ADDI  r1 r1 r2       int   T1, T2 (r1 is s)
 9  ADDI  r4 r4 r5       int   T1
10  LOOP  -> 4
```

The method's loop in the middle level (a sketch; nothing parses it yet):

```rust
'head(s: int, i: int): {
    rt::poll();
    let n = py::list::len(xs);                      // xs: ref, known to be a list[int]
    let more = py::int::lt(i, n);
    if more { goto 'body } else { goto 'done }
}
'body: {
    let (x, raised) = py::list::get_int(xs, i);
    if raised { goto 'out } else { goto 'go }
}
'go: {
    let s2 = py::int::add(s, x);
    let i2 = py::int::add(i, 1);
    goto 'head(s2, i2)
}
```

A trace of it has a guard on `more` in place of the `if`, and is otherwise the same. In dynamic code whose `xs` and `s` are
`Any`s, only the translation of `DYN2` differs. It is a `spec::choose`, and with T4 a guard and the same `py::int::add`:

```rust
let st = spec::state(total @ pc(8) { r1: s, r2: x, r4: i });
let si = any::to_int(s, st);                        // any -> int, or leave
let xi = any::to_int(x, st);
let t = py::int::add(si, xi);
let s2 = any::of_int(t);                            // gone where the next turn unboxes it
```

With nothing seen at the place the last arm is left: `dyn_add(s, x)`, of the runtime.

## 7. From the HIR

The compiler ahead of time writes `py` from the HIR, which has every type, the ranges and the effects. It needs none of section 6.
Both ways meet in `py`, so what follows is shared, and one checks the other: **the same function by both ways must
give the same results** on MIR's interpreter.

C++ stays the path that ships (SPEC.md 10); this replaces nothing.

## 8. Order of work

### First, one thin path to the end

The steps below build layer on layer, and the first number for speed would come some ten steps in, those of [lir.md](lir.md) counted. Three
things would be unknown until then, each dear to find out late: whether `backend/` can run inside the VM (O1), whether it compiles
fast enough, and whether MIR, LIR and the VM's frames meet as planned. So step 0 is a trial that goes all the way, for one
function with a loop over numbers:

```
bytecode -> MIR (`py` for int and float alone) -> LIR (x86-64, some fifteen instructions) -> run in shvm
```

| | in it | not in it |
|---|---|---|
| types | `int`, `f64`, `i8` | `Any`, objects |
| exits | a state of one frame | inlining, objects never made |
| allocation | the least linear scan | the interfaces of [lir.md](lir.md), the tool that compares |
| unit | a method, entered at its start or at the loop's head | traces |

It is done when

1. `int_loop` and `float_loop` of `bench/vm_jit/typed.py` give the interpreter's results, also with each guard made to fail in turn;
2. it is known how fast they run, how long they take to compile, what is added to the VM's size, and whether the compiler's objects can be kept off
   the program's heap. **It has to be faster than the baseline**, which takes 1.1 times C++'s time on `float_loop` and 1.9 times on
   `int_loop` ([jit.md](jit.md), section 3): the second is where a gain can show.

**Its code is thrown away.** What it teaches goes into these notes. Kept, it would become the ground of everything without
having been made to be extended or read.

### Then the layers

Each step is useful if the next is never taken; 1 to 4 make no machine code.

| | step | done when |
|---|---|---|
| 1 | Extensions E1 to E5 in `backend/` | `sat::add` and `gc::shade` are ops with a body ([mir-ops.md](mir-ops.md), section 7), and a type and an expansion are added with no edit to the core or a pass |
| 2 | Signatures and effects in `natives.def`; the constants' tag | the count of section 6 is run again, by a script in the tree |
| 3 | `py` for ints, floats, lists and calls; the translator and the method driver | `bench/vm_jit/typed.py`'s functions run on MIR's interpreter and give shvm's results |
| 4 | `spec`: choices, states, guards, exits | **every guard made to fail in turn**, the VM going on from its state, gives the same output |
| 5 | The baseline records the types seen at a place | its speed is the same within the noise, or the loss is known |
| 6 | A back end that makes code in the process ([lir.md](lir.md)), with a register allocator for any flow graph: the method JIT | typed and dynamic code against the baseline: speed, and time to compile |
| 7 | The trace driver on the general form, the VM's recorder: the tracing JIT | measured against 6 on dynamic code |

Step 4's test is the reason for having states in the IR before there is a JIT: it finds errors that otherwise show up only when a rare type arrives.

## Open

- **O1. What runs the compiler inside the VM?** The library is typed Python. Compiled by Snakehead to C++ it could be linked into shvm:
  one compiler for everything, but its objects must be kept off the heap of the program being run. The other way is C++ by hand,
  with its table of instructions generated from this one, which changes how step 1 writes the table and keeps experiments ([lir.md](lir.md)) out of the JIT. **Step 0 is to
  answer it.** If `backend/` cannot be linked into shvm, the trial's compiler runs in a process beside it, so that the rest is still learnt.
- **O2. Is it fast enough to compile?** The experiment names values and blocks by strings, which suits text and not a JIT. Proposed in
  step 1: numbers in memory, names in a side table for printing.
- **O3. A check of facts.** The verifier cannot see a wrong fact (section 2), and code built on one is wrong. Proposed: a debug mode that turns
  each fact into a test when the program runs.
- **O4. More than one thread**, and freeing code: 0.4 settles them for the stencils, and this takes what it settles.
