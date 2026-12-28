# MIR's operations, defined in MIR: hygienic macros

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md). The syntax is [mir-syntax.md](mir-syntax.md)'s.

**Status: proposed** (2026-12-28). Nothing here is built. It is how the extensions of [mir.md](mir.md), section 1, are written.

**The aim:** anyone adds an operation to MIR, or a macro, without a change to MIR and nearly always without Python; and an operation
can be used anywhere without a thought for what is inside it.

## In short

- **One mechanism.** An `op` has a signature, what it promises, and a body in MIR. Expanded at once it is a macro; kept until a pass has
  done its work it is an instruction.
- **The body is the meaning.** MIR's interpreter runs it, so nothing is said twice.
- **It is hygienic, always.** There is no way to capture a name, and none to ask for one.
- **What has to be worked out is a procedural macro:** a function in Python from MIR to MIR, hygienic as well.
- **What is dynamic is made of these.** The core has no instruction for dynamic code; `choose` and `cached` are ops of the library.

## 1. An op

```rust
module sat;

#[pure]
pub op add<T: Int>(a: T, b: T) -> T {
    r, over = add_ovf(a, b);
    down = lt_s(a, 0);
    limit = select(down, T::MIN, T::MAX);
    select(over, limit, r)
}
```

| part | |
|---|---|
| `<T: Int>` | types it is given, each of a class; immediates too (`<const N: i64>`) |
| `#[pure]` | its effects (E3 of [mir.md](mir.md)) and laws (`commutes`). Passes read these and never the body |
| the last expression, or `return` | the results. `return` leaves the op |
| `out: Block(T)` as a parameter | a place to go that the user gives |

**When it is expanded** is said by the pipeline, not by the op: "expand `py`" is a pass, and "no `py`" what it provides. An op the target
knows is not expanded at all, as `sat::add` on a DSP.

Its effects are checked: a body that writes cannot be called `#[pure]`. A law cannot be checked so; the conformance test tries it on
edge values.

## 2. Hygiene

| the danger | the rule |
|---|---|
| a name of the body meets one of the user's | **values and blocks of the body are new at each use.** In memory they are objects, not names; the printer picks names that are free |
| a name of the body means something else where it is used | **Functions, globals, types and ops in the body are those of the place where the op is defined.** Names are of a module (`sat::limit`), and what only the body uses comes with it |
| an operand is worked out twice | cannot happen: an operand is a value, not an expression |
| the body jumps into the user's code | it ends with its value, or goes to a block **it was given**. Its `return` leaves the op, never the user's function |
| the body quietly uses what is around it | it sees its parameters only. **What it needs it asks for** (below) |
| a `slot` in a body used in a loop | the slot moves to the function's entry (the experiment's M9), and its content is unwritten at the start of each use |
| two uses share a place in the record of types | each use has a number of its own; an op within an op has its user's and its own (`site: 12.1`) |

**What it needs, it asks for.** An op with a guard needs a state to leave with; one that may raise needs somewhere to go. Taking the nearest one would
be a capture. So they are parameters, and the use shows them:

```rust
// in module any
pub op to_int(v: any, state: State) -> int { .. spec::guard(is, state: state); .. }

// where it is used
i = any::to_int(v, state: st);
```

There is no way out of hygiene, as `datum->syntax` is Scheme's. Whoever wants to share a value passes it.

An op may use others, not itself, by whatever way round. So expansion ends, and its size can be known.

## 3. Checked where it is defined

The body goes through the verifier **once, at its definition**, with each type its parameters allow (an `Int` is one of four). A use is checked against the
signature alone, so an error in the body is never the user's.

An instruction made by an expansion has two lines: that of the use, and that in the op. A report says both:

```
app.mir:41: in any::to_int (lib/any.mir:7): spec::guard: a write is between the state and the guard
```

## 4. Procedural macros

Some code has to be worked out: `choose` has as many tests as it is given cases, and a trace function has a line for each reference in a
struct. Loops and conditions for the expander would make MIR's text a second programming language, so it has none. Such a macro is **a
function in Python that takes MIR and gives MIR**, as Rust's procedural macros take and give tokens. It works on MIR's own data structure, never on text. **It is written in Python (decided)**, the
language of the library, not in the text's Rust-like syntax.

| kind | is given | gives | for |
|---|---|---|---|
| **op** | the operands' types and facts, immediates, blocks | instructions in the place of the use | `spec::choose`, `spec::cached`, an unrolled copy |
| **region** | the same, and a piece of code written at the use | instructions | a loop's body repeated, a piece that is timed or locked |
| **attribute**, on a function | the function | the function changed, and others beside it | an entry that tests its arguments, a count of calls |
| **derive**, on a struct | its layout | functions and globals | a collector's trace function, equality, a printer |

```python
@derive("gc::trace")
def trace(m: Items, s: Struct, name: FnName) -> None:
    with m.function(name, [PTR, PTR], []) as f:
        obj, tracer = f.params
        for field in s.fields:
            if field.type.is_reference:
                f.call(m.here("gc_visit"), [tracer, f.load(field, obj)])
        f.ret()
```

```rust
#[derive(gc::trace as trace_Node)]
struct Node { next: ref, item: ref, key: i64 }
```

(A sketch; the names are not settled.)

### They are hygienic too

- Values, blocks, private functions and globals come from the builder, which makes new ones. It has no call that takes a name as text.
- `m.here("gc_visit")` is looked up **where the macro is defined**. What belongs to the user reaches the macro as an argument, already looked up.
- **A name the user is to see is given by the user**, as `trace_Node` above. Rust's macros may make up such names; here the use would not show where one
  comes from.
- A region is a value to be placed, once, often or not at all. Its names stay the user's, and the macro cannot ask for them. What the two
  exchange goes through the region's parameters and its value.

### What holds for them

- **They see what they are given and nothing else:** not the function around the use, no files, no clock. The same input gives the same output, so
  a result can be kept.
- **Their output is verified at each use**, since it cannot be before. An error names the macro and the use; `--expand` prints what it wrote.
- A macro reports a wrong use itself, at the operand or field concerned.
- They may use ops and macros. Depth and size have a limit, since nothing else ends them.
- Attributes and derives run first, in the order written, before the module is verified as a whole. Ops and regions run when their dialect is expanded.

An op may have several expansions, by what they are for (`general`, `ahead`, `optimised`), in text or in Python. **One is its meaning, `general`**,
and the tests hold the others to it.

### In a JIT

The compiler inside the VM is compiled code and loads no Python. The macros that a JIT expands while the program runs (`choose`, `cached`, a
language's own) are **built into it**; none is loaded into a running JIT (decided). All others have run before: the general form a program carries has none of them left. A
language's author who writes a macro of the first kind builds a JIT with it in; ops written as text are data and need no build.

## 5. What is built in

Only what an op cannot be made of:

| | |
|---|---|
| the core | [backend-experiment.md](backend-experiment.md)'s instructions |
| `spec::state`, `spec::guard`, `spec::exit` | leaving |
| `spec::record(v, site: 12)` | writes down what came to a place; lowered to nothing ahead of time |

## 6. Dynamic code

**No instruction is of a dynamic operation** (`any::add`, `any::getattr`): it is a call of the runtime, whose declaration has its effects. Around it are two ops of
the library, which know no language:

```rust
r = spec::choose(a, b, site: 12, state: st) { (int, int) => int_add, _ => dyn_add };
off = spec::cached(cls, by: find_field, site: 13, state: st);
```

| | `spec::choose` | `spec::cached` |
|---|---|---|
| for | a few cases known before: int, float | any number of answers: the place of `x` in each class |
| means | the first case whose tests hold, or the last arm | the call. The function must give the same result for the same operands |
| general | tests in order; records what came | looks at what is recorded for the place, else calls and records |
| ahead of time | tests in order | the call, or a small cache |
| optimised | a guard, and the case inlined | a guard that the operand is the one seen, and the result as a constant |

If a class can change, the cached function gives with its result what it assumed, which goes on the unit's list ([mir.md](mir.md), section 5).

**How a value of any type is held** is each language's: the VM's NaN-box, the C++ path's 16 bytes, a tag in the low bits. It gives a type with its size, and
ops for "is it a T", boxing and unboxing. That unboxing what was just boxed gives the value back is a `rule`
beside them ([mir-syntax.md](mir-syntax.md), section 3), and no pass has to know of boxes.

**An operation of known types stays an op**, `py::int::add` or `py::list::get`: a pass has to see that it is an addition of integers of any size to prove a range or drop a
box.

## 7. Order of work

This is most of step 1 of [mir.md](mir.md): the text of ops and its verifier; expansion with the rules of section 2; `sat::add` and `gc::shade` written so, their
meanings in Python gone; then procedural ops, with `choose` and `cached`; then derives, with `gc::trace`. Regions and attributes wait for a use.

**The test of hygiene** is random: ops whose names are those of their users, ops in ops, in loops, with blocks given. Expanding at once, late, or
never (the interpreter runs the body) must give the same output.

## Open

- **P1. The code's size.** An op used often is copied often. Whether a body may be made a function by a mark, or by a pass that finds it large.
- **P2. Where ops live.** A file of ops that a module uses; its version, and what happens when two modules use two of them.
- **P3. The types of classes with many members** (any pointer, any vector): checking a body with each is not possible, so it has to be checked for the class.
