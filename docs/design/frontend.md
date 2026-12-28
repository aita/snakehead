# From any AST to MIR: a framework for front ends

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-28). Nothing here is built. It comes after step 1 of [mir.md](mir.md).

**The aim:** somebody with a language and its AST writes what each node means, once, and gets a compiler ahead of time and a JIT, in the way
that Graal's Truffle gives one to a language's author. It belongs neither to the HIR, which is Python's, nor to MIR, which knows no
AST: it is a library above MIR, and MIR does not know of it.

## In short

- **The author writes rules, not an interpreter:** a function that takes a node and writes its MIR.
- **The rules run once.** They give the general form, in MIR; ahead of time, the method JIT and the tracing JIT all start from it.
- **The AST is the author's own.** No base class, no table of nodes: rules are ordinary functions with `match`.
- **Decided: ahead of time, the method JIT and the tracing JIT; no meta-tracing.** A trace follows the program, never an
  interpreter of it.

## 1. Why rules

| | the author writes | |
|---|---|---|
| **rules** (proposed) | a node's MIR | easy to build and to follow; the meaning is in one place if the general form of it can be run too |
| partial evaluation (Truffle) | an interpreter of the AST | nothing else to write; but the interpreter itself must become MIR first, and where it does not get fast the reason is hard to find |
| meta-tracing (PyPy) | an interpreter and some marks | not taken |

Partial evaluation is not planned. It is not shut out: on MIR it would be a pass that folds a constant AST, inlines and unrolls. It
needs all that an interpreter uses to go from HIR to MIR, which is the last thing to be ready.

## 2. What a rule looks like

A sketch; the names are not settled.

```python
def expr(f: Fn, n: Expr) -> Value:
    match n:
        case Name(name):
            return f.get(name)
        case Add(left, right):
            a, b = expr(f, left), expr(f, right)
            return f.specialize(n, [a, b], [
                Case([IS_INT, IS_INT], int_add),
                Case([IS_FLOAT, IS_FLOAT], float_add),
            ], otherwise=dyn_add)


def stmt(f: Fn, s: Stmt) -> None:
    match s:
        case Assign(name, value):
            f.set(name, expr(f, value))
        case While(test, body):
            with f.loop() as loop:
                loop.leave_unless(truth(f, expr(f, test)))
                block(f, body)
        case Break():
            f.break_()
```

| the framework | the author |
|---|---|
| variables read and written become SSA and block parameters | the parser and the AST |
| blocks of `if`, loops, `break`, `return`, short circuits | names and types, if the language has them |
| what must run on the way out (`finally`, `defer`), at every exit | what each node means |
| values apart from places (a variable, a field, an item) | how its types are held in MIR's |
| the source line of each instruction | its runtime functions |
| `specialize`: its cases made functions, and one `spec::choose` | which cases are worth having |

- **There is no type inference in it.** Languages differ most there. A language with static types picks the case itself and never
  calls `specialize`.
- **An operation of the language's own** (a table lookup, a message send) is an `op` of its own, a hygienic macro written in MIR
  ([mir-ops.md](mir-ops.md)), expanded as late as it likes.
- Without help from the framework the experiment's `Builder` leaves all of the left column to the author.

## 3. One general form, several ways to run

`specialize` writes one instruction, `spec::choose` ([mir.md](mir.md), section 3). Passes make the rest of it, so **a running program needs neither the AST
nor the rules**, only the general form.

| | what becomes of `spec::choose` |
|---|---|
| **general form** | every case behind its test, then `otherwise`; in a JIT it also records which types came |
| ahead of time | the same without the record; with a recorded run, the cases it saw come first, the rest is behind them |
| the method JIT | the cases that were seen, behind guards; a failed guard goes to the general form |
| the tracing JIT | the one case the trace took, behind a guard |

The general form is MIR, so MIR's interpreter runs it: **a language works as soon as its rules are written**, and that is also its reference. The
other forms are tested against it, with each guard made to fail in turn.

**The tiers of a language made this way** are the general form, interpreted or compiled with LIR's plain methods
([lir.md](lir.md)), then the method JIT and the tracing JIT of [mir.md](mir.md), which are the VM's too. A language's author does nothing for them but say
which calls are of the program's functions and which of the runtime's.

**What this costs:** a program with a JIT carries its general form, so MIR needs the [binary form](mir-binary.md) the experiment left out; and a rule cannot
write something else for the optimised code than for the general one, but as a case.

**Leaving.** With the plain allocation each value of the general form has a slot, so leaving is filling the slots and going on at the
place. For this a state's place is not always a VM's pc ([mir.md](mir.md), "Leaving").

## 4. Who would use it

| | |
|---|---|
| a small language for the documentation | dynamic types, functions, a loop: it shows every part |
| the C compiler SPEC.md 10 speaks of | static types; places, `goto`, `switch`; never `specialize` |
| Snakehead's HIR to MIR | the compiler ahead of time; its types are settled, so it is as C here |
| the register VM's bytecode to MIR | only the part that makes variables SSA: a register is a variable |

Four users of different kinds keep it from taking one language's shape. Python's AST does not go to MIR past the HIR: without the HIR's types
nearly everything would be an `Any`.

## 5. What a JIT needs beside the rules

Counting, the record of types, the code cache, the list of what code assumes and its end: the VM has some of these for itself. [mir.md](mir.md)
sections 3 to 5 say what they do; **they are to be a part of their own, with the VM as one user**, not written twice.

The framework brings **no collector**. A language without one uses plain memory; one that wants Snakehead's uses `rt`; one with its own states
its barriers and its safe points as instructions of its dialect.

## 6. Order of work

| | step | done when |
|---|---|---|
| 1 | variables to SSA, structured control, ways out | random structured programs give what a direct interpreter gives |
| 2 | the small language, ahead of time, through C and WebAssembly | it runs, and its front end is short enough to be read in one sitting |
| 3 | `specialize` and the record; MIR's binary form | the small language's types are recorded, by a program without its AST |
| 4 | the method JIT | faster than the general form; the same output with every guard failing. After step 6 of [mir.md](mir.md) |
| 5 | the general form that records; the tracing JIT | the same. After step 7 of [mir.md](mir.md) |
| 6 | HIR to MIR on it | section 7 of [mir.md](mir.md) |

1 and 2 need no JIT and no LIR.

## Open

- **F1. What holds the shared part of section 5?** The VM is C++ and this library is Python. It depends on O1 of [mir.md](mir.md), which the trial answers.
- **F2. Closures and generators.** Whether the framework offers them or each language makes its own.
- **F3. How a rule says its cases:** a list as above, or functions with marks. To be settled with the small language.
- **F4. Exceptions:** a flag and a branch, as MIR has it, is one way; whether a language may choose another.
