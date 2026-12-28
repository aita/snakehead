# Dialects of the language: program, system, kernel, staged

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: the direction is decided, the details are proposed** (2026-12-28; SPEC.md 3.8 says which is which). Built is only mini-C++'s system profile ([mini-cpp.md](mini-cpp.md)), which is held by a
test and not by the compiler.

A **dialect** says which part of the language a piece of code may use, and what the compiler can do with it for that. All of them are Python: CPython
runs each, and gives the same result. (MIR has dialects too, its sets of instructions, [mir.md](mir.md): these notes call them *MIR's dialects*.)

## In short

- **Four dialects, one mechanism:** a line at the top of a module, or a mark on one function.
- **`staged` is the subset for partial evaluation:** an interpreter written in it becomes a generator of MIR ([frontend.md](frontend.md)).
- **`system` is the subset with a direct form in MIR.** What staged code is to have *expanded* in the program's MIR is written in it.
- **`kernel` is the subset that runs for many elements at once**, on a CPU's vectors or threads or on a GPU.
- **The rules are part of the language**, as those of `@noalloc` are (SPEC.md 4.5): they accept neither more nor less in a cleverer compiler, and a rejection
  names the line and the reason.
- **A dialect is not the typing mode.** `# snakehead: dynamic` (SPEC.md 3.2) says what a missing hint means; a dialect says what may be written.

## 1. The four

| | for | takes away | adds |
|---|---|---|---|
| **program** | everything; the default | | |
| **system** | what runs below the runtime, or inside the generated code | the heap, exceptions, closures, generators, `Any` | raw memory, machine integers that wrap, unsigned ones |
| **kernel** | one function run for each element of arrays, in no order | what `system` takes away, but not raising; also recursion, calls through a value, raw addresses, and any write another element could see | the element's index, arrays as parameters, reductions |
| **staged** | the part of an interpreter that walks the program | section 3 | `Static[T]`, and `Env`, ways out and `choose` of the library |

`system` is mini-C++'s system profile seen from Python: the same operations by the same table, so that a function in it can go to mini-C++ or to MIR. A
function in it that has to allocate or to raise says so (`allocates`, `raises`); it is then a call of the runtime, or a flag beside the result, as
in MIR. Without the mark both are errors.

**`kernel` is `system` without raw memory and with rules on what elements share**, so the two have one checker and one way to MIR. What a kernel does with an array is
seen from its parameters: it is read, or written at the element's own index, or gathered into by a reduction. That is what lets the elements run in any order, and
what a GPU needs. Its operations are those *every* target has; `f64` and wide integers, which some GPUs lack, are asked for by name. **It may raise:** [exceptions.md](exceptions.md) has the rule
(the first block with a violation is run again element by element, so the exception is the same for any number of threads); how a GPU keeps it is open (D5). How a kernel is started, how arrays reach a
device and which targets come first belong to a design of kernels, which is not written (D5).

## 2. How it is asked for

Two questions, each with its own line at the top of a module:

| | the line | values |
|---|---|---|
| **typing mode**: what a missing hint means | `# snakehead: dynamic`, as today | typed (the default), dynamic |
| **dialect**: what may be written | `# snakehead: dialect=staged` | program (the default), system, kernel, staged |

**Dynamic goes with `program` only.** The others need every type: `system` and `kernel` to have a form in MIR, `staged` to know what is static. Both lines in one
module are an error, and `--dynamic` leaves modules in another dialect as they are. An interpreter *of* a dynamic language is typed code: its program's
values are a union or `Any`, written out.

A dialect can also be given to one function of a program's module. In a dynamic module such a function has all its hints, and is typed code:

```python
from snakehead import pragma

@pragma.system
def int_add(a: int64, b: int64) -> tuple[int64, bool]: ...
```

- The line sets what the module's functions are; a mark on a function goes before it.
- **A dialect combines with the claims** and hints of `snakehead.pragma` ([comptime.md](comptime.md), section 2):
  `op: Final = pragma.system & pragma.inline & pragma.noraise`. Two dialects at once are an error.
- `snakehead check` holds each module to its dialect; there is no build option that turns one off. What is made *from* a staged module, its generator, is a
  command of its own.

### Who may call whom

| | calls program | calls system | calls kernel | calls staged |
|---|---|---|---|---|
| **program**, typed or dynamic | yes | yes | started over arrays | yes: it runs, as an interpreter |
| **system** | no, but for what is declared to it | yes | as a function, for one element | no |
| **kernel** | no | what keeps to a kernel's rules, which the checker finds from its body | yes, for the same element | no |
| **staged** | a call in the program's MIR | **expanded** in the program's MIR, or a call where it is large | the start of it, in the program's MIR | its generator is called |

So an author begins with an interpreter whose runtime is ordinary code, and moves a function to `system` when it is seen to be slow. Nothing else changes.

## 3. The rules of `staged`

A value is either **static**, known when the program is compiled, or **the program's**, known when it runs. `Static[T]` is part of a value's type to the checker.

1. A static value may be used as the program's. The other way round is an error.
2. Functions, their parameters and results, and the fields of classes say `Static[T]`; a local variable has what it is given. Nothing else is worked out.
3. The program's values are held in local variables, tuples and `Env`; not in a list, a dict, a set, a closure or a module's variable.
4. A variable of the program is reached by `Env`; a way out is one of the library's, not a Python exception.
5. A recursive call gives a part of its static argument, and a loop that runs in the generator goes over a static collection. So the generator ends.
6. Nothing outside is read or written: no module's variable that changes, no file, no clock.
7. Static values are worked on by staged functions and by those claimed `pure`.

**The same split is in [comptime.md](comptime.md)** (C2): a decorator's plan is static, its templates are the program's. One checker of rules 1 to 3 may serve both (D2).

## 4. Marks, hints, claims

| | such as | if it is wrong | held by |
|---|---|---|---|
| **a mark** | `Static[T]`, a dialect | a compile error | the checker |
| **a hint** | `inline`, `cold`, `promote`, `likely`, `unroll`, `loop_head` | slower; **the result is the same** | a test that runs with all hints taken out |
| **a claim** | `noalloc`, `noraise`, `pure`, `immutable`, `rarely_changes` | a compile error, where it can be proved; else wrong code | the checker, and for what it cannot prove a debug build that tests it each time |

**Marks are closed. Hints and claims can be added by a library**, without a change to the compiler or to the tool of [frontend.md](frontend.md). The tool passes them on as
instructions and knows none of them.

```python
@hint
def promote[T](v: T) -> T:            # what it means, always: the value itself
    return v

@promote.optimised                    # what a JIT's optimised code has in its place
def _(m: Items, v: Val, site: Site) -> Val:
    seen = site.single_value()
    if seen is None:
        return v
    m.guard(m.is_same(v, seen))
    return m.constant(seen)
```

- **A hint is an `op`** ([mir-ops.md](mir-ops.md)) whose general expansion gives back what it was given. That is why it cannot change a result, unless an expansion of it is wrong; and the tests hold those
  to the general one.
- `general`, `ahead` and `optimised` may each have an expansion; where there is none, nothing is written.
- A claim's fact is carried beside the value ([mir.md](mir.md), section 2). `rarely_changes` is an assumption, and its end throws the code away (section 5 there).
- Expansions in Python are built into a language's JIT; those in MIR's text are data ([mir-ops.md](mir-ops.md), "In a JIT").
- **A hint that did nothing is reported**, with the reason ("`promote` at line 40: 7 values seen"). Otherwise they only ever grow in number.

`promote` and `pure` together do what they do in PyPy (`elidable` there): the class of an object becomes a constant behind a guard, and the lookup of a method in
it is done once, while compiling.

## 5. Order of work

| | step | done when |
|---|---|---|
| 1 | the rules of `staged`, checked for the small language of [frontend.md](frontend.md) (step 2 there) | each rule broken on purpose is refused, at its line |
| 2 | the module's line and the function's mark, for `staged`, `system` and `kernel` | each is refused or taken alike by either |
| 3 | `system` from Python: its operations, by mini-C++'s table | a function gives the same under CPython, by C++ and by MIR's interpreter |
| 4 | `kernel`: its checker, and the kernel as a plain loop on the CPU | the same by CPython, and with the elements in a random order. Vectors, threads and GPUs come with the design of kernels |
| 5 | hints and claims from a library | `promote` is written as one, outside the compiler |

## Open

- **D1. The names** `Static` and `promote`. (`dialect` and `staged` are decided. A *profile* is also what a run records, and the VM's defaults for a board.)
- **D2. One checker** for staged code and for comptime's plan and templates.
- **D3. Exceptions of the interpreted language** in staged code (F4 of [frontend.md](frontend.md)).
- **D4. How large** a system function may be and still be expanded without `inline`.
- **D5. The design of kernels:** starting one, devices and their memory, groups and barriers, exceptions on a GPU, the first target.
