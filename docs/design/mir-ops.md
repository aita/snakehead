# MIR's operations, defined in MIR: hygienic macros

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-28). Nothing here is built. It is how the extensions of [mir.md](mir.md), section 1, are written.

**The aim:** anyone adds an operation to MIR, or a macro, without a change to MIR and nearly always without Python; and an operation
can be used anywhere without a thought for what is inside it.

## In short

- **One mechanism.** An `op` has a signature, what it promises, and a body in MIR. Expanded at once it is a macro; kept until a pass has
  done its work it is an instruction.
- **The body is the meaning.** MIR's interpreter runs it, so nothing is said twice.
- **It is hygienic, always.** There is no way to capture a name, and none to ask for one.
- **What is dynamic is made of these.** The core has no instruction for dynamic code; `choose` and `cached` are ops of the library.

## 1. An op

```
op sat.add<T: int>(T %a, T %b) -> T pure {
    %r, %over = add.ovf %a, %b
    %down = icmp slt %a, 0
    %limit = select %down, T.min, T.max
    %s = select %over, %limit, %r
    yield %s
}
```

| part | |
|---|---|
| `<T: int>` | types it is given, each of a class; immediates too (`<n: number>`) |
| `pure` | its effects (E3 of [mir.md](mir.md)) and laws (`commutes`). Passes read these and never the body |
| `yield` | the results, and the end of the body |
| `block @out(T)` as a parameter | a place to go that the user gives |

**When it is expanded** is said by the pipeline, not by the op: "expand `py`" is a pass, and "no `py`" what it provides. An op the target
knows is not expanded at all, as `sat.add` on a DSP.

Its effects are checked: a body that writes cannot be called `pure`. A law cannot be checked so; the conformance test tries it on
edge values.

## 2. Hygiene

| the danger | the rule |
|---|---|
| a name of the body meets one of the user's | **values and blocks of the body are new at each use.** In memory they are objects, not names; the printer picks names that are free |
| a name of the body means something else where it is used | **`$functions`, globals, types and ops in the body are those of the place where the op is defined.** Names are of a module (`sat.limit`), and what only the body uses comes with it |
| an operand is worked out twice | cannot happen: an operand is a value, not an expression |
| the body jumps into the user's code | it ends in `yield`, or goes to a block **it was given**. It cannot return from the user's function |
| the body quietly uses what is around it | it sees its parameters only. **What it needs it asks for** (below) |
| a `slot` in a body used in a loop | the slot moves to the function's entry (the experiment's M9), and its content is unwritten at the start of each use |
| two uses share a place in the record of types | each use has a number of its own; an op within an op has its user's and its own (`#12.1`) |

**What it needs, it asks for.** An op with a guard needs a state to leave with; one that may raise needs somewhere to go. Taking the nearest one would
be a capture. So they are parameters, and the use shows them:

```
op any.to_int(any %v, state %st) -> int { ... spec.guard %is, %st ... }

%i = any.to_int %v, %st
```

There is no way out of hygiene, as `datum->syntax` is Scheme's. Whoever wants to share a value passes it.

An op may use others, not itself, by whatever way round. So expansion ends, and its size can be known.

## 3. Checked where it is defined

The body goes through the verifier **once, at its definition**, with each type its parameters allow (an `int` is one of four). A use is checked against the
signature alone, so an error in the body is never the user's.

An instruction made by an expansion has two lines: that of the use, and that in the op. A report says both:

```
app.mir:41: in any.to_int (lib/any.mir:7): spec.guard: a write is between the state and the guard
```

## 4. When a body has to be worked out

`choose` has as many tests as it is given cases. Loops and conditions for the expander would make MIR's text a second programming language,
so it has none. Such an op has a signature in MIR and an **expansion in Python**, a function that is handed a builder:

- it sees the operands' types and facts, the immediates, and what the record says of the place. It does not see the function around it;
- the builder gives only new values and blocks, so it is as hygienic as text. It has no call that takes a name;
- the same input gives the same output;
- what it writes is verified at each use, since it cannot be before.

An op may have several expansions, by what they are for (`general`, `ahead`, `optimised`), in text or in Python. **One is its meaning, `general`**,
and the tests hold the others to it.

## 5. What is built in

Only what an op cannot be made of:

| | |
|---|---|
| the core | [backend-experiment.md](backend-experiment.md)'s instructions |
| `spec.state`, `spec.guard`, `spec.exit` | leaving |
| `spec.record #n, %v` | writes down what came to a place; lowered to nothing ahead of time |

## 6. Dynamic code

**No instruction is of a dynamic operation** (`any.add`, `any.getattr`): it is a call of the runtime, whose declaration has its effects. Around it are two ops of
the library, which know no language:

```
%r   = spec.choose #12 (%a, %b), %st [ (is_int, is_int): $int_add ] else $dyn_add
%off = spec.cached #13 $find_field(%cls), %st
```

| | `spec.choose` | `spec.cached` |
|---|---|---|
| for | a few cases known before: int, float | any number of answers: the place of `x` in each class |
| means | the first case whose tests hold, or `else` | the call. The function must give the same result for the same operands |
| general | tests in order; records what came | looks at what is recorded for the place, else calls and records |
| ahead of time | tests in order | the call, or a small cache |
| optimised | a guard, and the case inlined | a guard that the operand is the one seen, and the result as a constant |

If a class can change, the cached function gives with its result what it assumed, which goes on the unit's list ([mir.md](mir.md), section 5).

**How a value of any type is held** is each language's: the VM's NaN-box, the C++ path's 16 bytes, a tag in the low bits. It gives a type with its size, and
ops for "is it a T", boxing and unboxing. The law `unboxes`, that unboxing what was just boxed gives the value back, is all
that the pass which removes boxes needs.

**An operation of known types stays an op**, `py.int.add` or `py.list.get`: a pass has to see that it is an addition of integers of any size to prove a range or drop a
box.

## 7. Order of work

This is most of step 1 of [mir.md](mir.md): the text of ops and its verifier; expansion with the rules of section 2; `sat.add` and `gc.shade` written so, their
meanings in Python gone; then `choose` and `cached`.

**The test of hygiene** is random: ops whose names are those of their users, ops in ops, in loops, with blocks given. Expanding at once, late, or
never (the interpreter runs the body) must give the same output.

## Open

- **P1. The code's size.** An op used often is copied often. Whether a body may be made a function by a mark, or by a pass that finds it large.
- **P2. Where ops live.** A file of ops that a module uses; its version, and what happens when two modules use two of them.
- **P3. The types of classes with many members** (any pointer, any vector): checking a body with each is not possible, so it has to be checked for the class.
