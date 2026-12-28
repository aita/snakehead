# From any AST to MIR: a generator made from an interpreter

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: the direction is decided, the details are proposed** (2026-12-28; SPEC.md 3.8). Nothing here is built. It comes after step 1 of [mir.md](mir.md).

**The aim:** somebody with a language and its tree writes an **interpreter** of it, in plain Python, and gets a compiler ahead of time and a JIT, in the way
that Graal's Truffle gives one to a language's author. A tool makes from the interpreter the **generator** that writes a program's MIR. All this
belongs neither to the HIR, which is Python's, nor to MIR, which knows no tree: it is a library above MIR, and MIR does not know of it.

```text
  the interpreter ---- the tool, once, when the compiler is built ---> the generator (Python)

  a program's tree --- the generator ---> MIR ---> passes ---> ahead of time, or a JIT
```

## In short

- **The meaning is written once, as an interpreter.** Run as it is, it is the language's reference; the generator is made from it and
  is not edited.
- **The tool runs when the compiler is built, never later.** Neither a compiled program nor a JIT has a partial evaluator in it.
- **The author marks what is known when a program is compiled**, with `Static[T]`. The tool checks the marks and does not guess them (decided).
- **The generator is Python that can be read.** Where the MIR is not what was hoped for, the line that wrote it is there to look at.
- **The tree is the author's own.** No base class, no table of nodes: the interpreter's functions `match` on it.
- **Decided: ahead of time, the method JIT and the tracing JIT; no meta-tracing.** A trace follows the program, never an
  interpreter of it.

## 1. Why the generator is generated

| | the author writes | |
|---|---|---|
| **a generated generator** (decided) | an interpreter, and marks | one meaning, that can be run by itself; compiling is as quick as by hand; the interpreter keeps to some rules (section 2) |
| a generator by hand | what each node's MIR is | nothing to build first; but it is a second meaning beside the interpreter's, if there is one |
| partial evaluation while compiling (Truffle) | an interpreter of the tree | the evaluator is in the JIT and reads the interpreter each time; where it does not get fast the reason is hard to find |
| meta-tracing (PyPy) | an interpreter and some marks | not taken |

In the terms of partial evaluation, the third row is Futamura's first projection (an interpreter and a program give the compiled program) and the
first row his second (an interpreter gives the compiler).

**Where it gains, and where not.** For a language with static types the best it can give is what a generator by hand gives, from one
meaning in place of two. Speed comes from what the marks take away (walking the tree, looking names up) and, for dynamic types,
from `choose` (section 3).

## 2. The interpreter, and what is made of it

A sketch; the names are not settled.

```python
# written by the author
def expr(env: Env, n: Static[Expr]) -> Value:
    match n:
        case Name(name):
            return env.get(name)
        case Add(left, right):
            a = expr(env, left)
            b = expr(env, right)
            return choose(n, (a, b), [((INT, INT), int_add), ((FLOAT, FLOAT), float_add)], dyn_add)
        case If(test, then, other):
            if truth(expr(env, test)):
                return expr(env, then)
            return expr(env, other)
```

```python
# made by the tool
def gen_expr(f: Fn, env: GenEnv, n: Expr) -> Val:
    match n:
        case Name(name):
            return env.get(name)
        case Add(left, right):
            a = gen_expr(f, env, left)
            b = gen_expr(f, env, right)
            return f.choose(n, (a, b), [((INT, INT), int_add), ((FLOAT, FLOAT), float_add)], dyn_add)
        case If(test, then, other):
            t = f.call(truth, gen_expr(f, env, test))
            return f.if_(t, lambda: gen_expr(f, env, then), lambda: gen_expr(f, env, other))
```

**One rule makes the one from the other:** what uses static values only stays as it is and runs in the generator; what touches a value of
the running program becomes code that writes MIR for it.

| in the interpreter | on static values | on the program's values |
|---|---|---|
| `match`, `if` | decided by the generator | both sides are written, and joined |
| a loop | runs in the generator: once for each statement of a block, say | a loop in MIR |
| a call of the interpreter's own function | a call of its generator | the same, if a parameter is `Static`; else a call in MIR |
| a call of the language's runtime | not allowed, but for functions claimed `pure` | a call in MIR; one in the `system` dialect is expanded |

### What the author keeps to

The subset is a dialect of the language, `staged`, checked by the compiler as `system` is to be: [dialects.md](dialects.md) has its rules, and the hints and
claims an author can add. In short:

| | the rule | why |
|---|---|---|
| **marks** | `Static[T]` on parameters, fields and results. A static value may be used as one of the program's; the other way round is an error, at the line where it happens | a small change to an interpreter cannot make its code slow in silence, as it does where a tool finds the static part by itself |
| **variables** | through `Env`: the names static, the values the program's | the generator makes them SSA and block parameters |
| **ways out** | `break`, `continue`, `return`, `finally` through the library's `env.loop()`, `env.leave(..)` and the like, not as Python's exceptions | every exit must be seen, with what runs on it |
| **an end** | a function that calls itself gets a *part* of its static argument, and a static loop goes over a static collection | the generator ends for every tree |
| **places** | a variable, a field or an item is a value of its own kind, apart from what it holds | assignment writes to it |
| **the language** | Snakehead's subset of Python, less what the tool does not know, which it names and refuses | the tool stays small |

`Env` and the rest are one interface with two forms: one that computes, for the interpreter, and one that writes MIR, for the generator. The library
also gives each instruction its source line.

- **There is no type inference in it.** Languages differ most there. A language with static types has them in its tree, as static
  values; it picks the case itself and never calls `choose`.
- **An operation of the language's own** (a table lookup, a message send) is an `op` of its own, a hygienic macro written in MIR
  ([mir-ops.md](mir-ops.md)), expanded as late as it likes. Its body in MIR is also what the interpreter runs.

### How it is tested

A program gives the same **by the interpreter and by MIR's interpreter from the generator's MIR**. Random programs of the language are run both ways; a
difference is a fault of the tool or the library, since the author wrote the meaning once.

## 3. One general form, several ways to run

`choose` writes one instruction, `spec::choose` ([mir.md](mir.md), section 3). Passes make the rest of it, so **a running program needs neither the tree
nor the generator**, only the general form.

| | what becomes of `spec::choose` |
|---|---|
| **general form** | every case behind its test, then `otherwise`; in a JIT it also records which types came |
| ahead of time | the same without the record; with a recorded run, the cases it saw come first, the rest is behind them |
| the method JIT | the cases that were seen, behind guards; a failed guard goes to the general form |
| the tracing JIT | the one case the trace took, behind a guard |

The other forms are tested against the general form, with each guard made to fail in turn.

**The tiers of a language made this way** are the general form, interpreted or compiled with LIR's plain methods
([lir.md](lir.md)), then the method JIT and the tracing JIT of [mir.md](mir.md), which are the VM's too. A language's author does nothing for them but say
which calls are of the program's functions and which of the runtime's.

**What this costs:** a program with a JIT carries its general form, so MIR needs the [binary form](mir-binary.md) the experiment left out; and an interpreter cannot
say something else for the optimised code than for the general one, but as a case.

**Leaving.** With the plain allocation each value of the general form has a slot, so leaving is filling the slots and going on at the
place. For this a state's place is not always a VM's pc ([mir.md](mir.md), "Leaving").

## 4. Who would use it

| | |
|---|---|
| a small language for the documentation | dynamic types, functions, a loop: it shows every part |
| the C compiler SPEC.md 10 speaks of | static types; places, `goto`, `switch`; never `choose` |
| Snakehead's HIR to MIR | the compiler ahead of time; its types are settled, so it is as C here |
| the register VM's bytecode to MIR | at first only the part that makes variables SSA: a register is a variable. Whether the VM's instructions could be written once in this way, for its interpreter and for MIR, is on hold (F5) |

Four users of different kinds keep it from taking one language's shape. Python's AST does not go to MIR past the HIR: without the HIR's types
nearly everything would be an `Any`.

## 5. What a JIT needs beside the generator

Counting, the record of types, the code cache, the list of what code assumes and its end: the VM has some of these for itself. [mir.md](mir.md)
sections 3 to 5 say what they do; **they are to be a part of their own, with the VM as one user**, not written twice.

The framework brings **no collector**. A language without one uses plain memory; one that wants Snakehead's uses `rt`; one with its own states
its barriers and its safe points as instructions of its own MIR dialect.

## 6. Order of work

| | step | done when |
|---|---|---|
| 1 | the library: variables to SSA, structured control, ways out | random structured programs give what a direct interpreter gives |
| 2 | the small language: its interpreter, and its generator **by hand** | both agree on random programs. This shows what the tool has to write |
| 3 | the tool, for that interpreter | the generator it makes takes the place of the one by hand and gives the same MIR; each rule of section 2 broken on purpose is refused, at its line |
| 4 | the small language ahead of time, through C and WebAssembly | it runs, and its interpreter is short enough to be read in one sitting |
| 5 | `choose` and the record; MIR's binary form | the small language's types are recorded, by a program without its tree |
| 6 | the method JIT | faster than the general form; the same output with every guard failing. After step 6 of [mir.md](mir.md) |
| 7 | the general form that records; the tracing JIT | the same. After step 7 of [mir.md](mir.md) |
| 8 | HIR to MIR on it | section 7 of [mir.md](mir.md) |

1 to 4 need no JIT and no LIR.

## Open

- **F1. What holds the shared part of section 5?** The VM is C++ and this library is Python. It depends on O1 of [mir.md](mir.md), which the trial answers.
- **F2. Closures, and functions that `yield`.** Whether the framework offers them or each language makes its own.
- **F3. How an interpreter says its cases:** a list as above, or functions with marks. To be settled with the small language.
- **F4. Exceptions:** a flag and a branch, as MIR has it, is one way; whether a language may choose another.
- **F5. The VM's instructions: on hold** (decided, 2026-12-28). Written once as such an interpreter, with the bytecode static, they could give both the VM's loop and the way from bytecode to
  MIR. The VM's loop is C++ and is tuned by hand; nothing in section 6 waits for this.
- **F6. `goto`,** and a `switch` that jumps into the middle of a block, for C. A tree walked by parts of itself (section 2, "an end") cannot say them. Proposed: an operation of the library that makes the code
  at a label once, however many ways lead there. Labels are finite in number, so the generator still ends.
- **F7. Languages with objects and a collector,** dynamically typed ones above all, have another way in, by the HIR, which finds types and has a runtime: [semantic-hir.md](semantic-hir.md). Nothing here needs it.
