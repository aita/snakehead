# From the syntax tree to a typed HIR in two steps

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: decided for 0.5** (2026-12-28; SPEC.md, section 10); how is proposed. Nothing here is built.

Today the checker reads the syntax tree and writes the typed HIR: names, the unfolding of Python's forms and types are found in one walk. This note puts a form between them:

```
today:     syntax tree ── passes over the tree ──> syntax tree ── check ──> typed HIR
proposed:  syntax tree ── passes, names ──> HIR without types ── check ──> typed HIR
```

## In short

- **The typed HIR stays as it is.** Nothing after the checker changes, and every step is held to it: the same HIR for every program.
- **Half of it is there.** Some fifteen passes already rewrite the tree before the checker; what they leave has only no type of its own.
- **What names alone decide is said there:** a loop over `range`, a function that is a generator. **The checker keeps what needs a type:** a `for` over any other value is one *iteration*, which it makes a loop over a list or an iterator.
- **The rules of a language can be exchanged, and passes added** (decided, 2026-12-28), without a change of the checker's machinery or of the other passes; and the checker itself can be exchanged: sections 4 to 6.
- **Another language can come in before the checker**, not only after it: with rules of its own.

## 1. What is wrong today

**The passes give the type they take.** `front.ml` runs them in this order (some only in typed code, or only in dynamic code):

| | passes in `syntax/` |
|---|---|
| reject only | `cpython_warnings`, `walrus` |
| simpler expressions | `suspend`: a `yield` or an `await` inside a larger expression |
| classes and functions taken apart | `nested`, `ctxmgr`, `decorate`, `iterclass`, `overloads`, `exit_args` |
| forms of `typing` | `new_types`, `old_generics`, `typing_forms`, `read_params` |
| names | `implicit_import`, `threads`, `twins`, `mangle` |

After `suspend` no `yield` stands inside a larger expression, but the type of the tree still allows one. So the checker has a case for it, or an error that cannot come, and
nothing but a comment says which. A pass put at the wrong place in the order is found by a test, if by anything.

**The checker writes syntax to check it.** `check.ml` (16,098 lines) builds pieces of tree in some 350 of its lines and gives them to itself: a `match` becomes comparisons and `isinstance`, a comprehension
loops. Part of that needs the types, part does not, and the code does not say which.

**Names are found while types are.** Which variable a name is, and what a function captures, could be known, and tested, before.

## 2. The HIR without types

| | |
|---|---|
| **gone** | everything the passes of section 1 remove; imports, for a name says what it is; the names in `del`, `global` and `nonlocal`; the forms of `typing` that others stand for |
| **resolved** | each name is a local, a captured variable, a name of a module, or a built-in; each variable has an identity and the function it belongs to |
| **kept, for the checker** | hints as written; operators, calls, attributes and subscripts, whose meaning needs a type; an iteration over a value, `match`, `with`, comprehensions; `isinstance` and the other tests that narrow |
| **said by a form of its own** | a loop over `range(..)`, once `range` is found to be the built-in; a function with a `yield` in it, as a generator, and an `async def`; a generator expression |
| **always** | the place in the source, and what it was before it was rewritten, for the messages |

**The rule for what is decided early: what is the same for every type, or follows from the names.** So are a decorator, an `await` inside a larger expression, a loop over `range`
(whether its arguments are ints is asked later), and which functions are generators. An iteration over a value `xs` is not: over a list and over an iterator it is two statements of the typed HIR. Nor
is a `match`, as what a pattern tests depends on whether the subject is a union. These have one form each here, and the checker makes the typed ones of them.

It is a type of its own, closed like the typed one: a missing case is still the compiler's to find.

**Dynamic code** (SPEC.md 3.2) goes the same way. A module that is refused as typed code and tried again as dynamic starts again from the tree, as today, because some passes differ.

## 3. The steps

| | step | size | needs |
|---|---|---|---|
| 1 | **the type:** what the last pass leaves becomes the untyped HIR, by one conversion at the end; the checker reads that. No pass moves | most of the checker's `match`es change their constructors, not what they do | section 8 |
| 2 | **names:** resolved in the conversion; the checker's own scopes read the answer | middle | 1 |
| 3 | **unfolding:** what `check.ml` rewrites without asking a type moves before it, one form at a time | small each | 1; 2 where names are made |
| 4 | **passes** declared and ordered by one runner (section 6); those that need names move from the tree to the untyped HIR | middle | 1; 2 for those that move |
| 5 | **the checker behind an interface** (section 5), and the verifier of the typed HIR beside it | middle | 1, 4 |
| 6 | **rules of the language** behind one interface (section 4), one group at a time: operators, then assignment, then attributes and calls, then what narrows | large | 3, as what is unfolded before needs no rule |

Each can be the last one. After 1 the cases that cannot come are gone from the checker; after 3 it holds only what needs types; after 6 only what every language it serves needs.

## 4. Rules that can be exchanged

The checker is two things today, in one text: **machinery** (scopes, the order functions are inferred in, joining what several paths give, narrowing kept over statements, generics made
into instances, messages) and **Python's rules**. The rules become an object that the machinery asks:

| it asks | Python's answer |
|---|---|
| `binary(op, a, b)`, `unary`, `compare` | by the numbers' table, else `__add__`, `__radd__`; an operation of the typed HIR |
| `assign(value, to)` | whether, and with what conversion: an int to a `float` |
| `attribute(value, name)`, `call(f, args)`, `item(value, key)` | the class's order of bases, properties, bound methods; how arguments meet parameters |
| `truth(value)`, `iterate(value)` | `__bool__`, `__len__`; a loop over a list, or over an iterator |
| `join(a, b)`, `literal(c)` | a union only where one is written; `1` is an `int` |
| `narrows(test)` | `isinstance`, `is None`, a `match`'s patterns |
| `own(op, operands)` | none: for a language's own forms, below |

- **An answer is typed HIR and a type, or a fault.** It is not a type alone: `a + b` on two ints and on two objects are different operations, and only the rule knows which.
- **A rule asks back** through the machinery (check this operand as a `float`; join these two), and keeps no state of its own. So the machinery may ask twice, as it does when a function is inferred again.
- **One set for each language, chosen by the module,** and complete: a language that lacks an answer does not compile, rather than getting Python's. A set can begin from another's and replace some.
- **It is no switch for a program.** Python's rules are CPython's (SPEC.md 3.1); a project cannot turn one off or add an operator.
- **Forms a language has and Python has not** (`===`, `switch` that falls through) come as one kind of node, *own*: a name, operands and blocks, which the language declares, and which its `own` rule turns into typed HIR. All other kinds stay
  closed, and the compiler still finds the case that a rule or a pass forgot.

What cannot be said in typed HIR at all cannot be said by a rule: `undefined`, or an object that grows fields, need values that the runtime has. That is [semantic-hir.md](semantic-hir.md)'s question.

## 5. A checker that can be exchanged

Decided, 2026-12-28; how is proposed. The rules of section 4 change what the shared checker answers. A language whose types are found in another way than it works needs another checker, so the checker itself is a part with an interface:

```python
class Checker(Protocol):
    name: str
    requires: list[str]                                     # properties of the untyped HIR: "names"

    def interface(self, m: untyped.Module, imports: Imports) -> Interface | Faults: ...
    def check(self, m: untyped.Module, imports: Imports, rules: Rules) -> typed.Module | Faults: ...
```

| | who chooses it |
|---|---|
| **a language** names its checker: the shared one with its rules, or another | the front end |
| **`--checker=NAME`** takes another for the same language | who works on the compiler: the OCaml's and the translated one side by side, or a new one before it is the default |
| a program | cannot: whether a Python program is accepted is said by SPEC.md, not by a choice of checker |

**What every checker owes:**

- **Typed HIR that the verifier accepts.** The verifier is no part of any checker: it asks of each operation whether its operands' types and its result agree, whether each name is bound, whether each node has a place. A wrong checker is then stopped before a back end.
- **An interface of each module** in one form for all (functions, classes, fields, their types), so that a module checked by one can be imported by one that another checked. A type the form cannot say does not cross.
- **Faults in the one form:** a place, a text, notes at other places. So the editor, the REPL and `snakehead check` know no checker.
- **The same answer for the same input,** as the cache of builds needs; the checker's name and version are in its key.
- **The mode** ([semantic-hir.md](semantic-hir.md), section 4): with `static` it gives no general operation, which the verifier holds.

**The shared checker's parts are a library** (types and whether two are equal, generics and their instances, what holds where paths meet, messages), so that another takes what suits it and need not start from nothing.

The first two to stand behind the interface are the checker in OCaml and its translation ([self-hosting.md](self-hosting.md)): the interface is tried on them, over JSON on both sides, and `--checker` compares the two.

## 6. Passes that can be added

One runner for the passes over the untyped HIR and for the rewrites of the typed one ([hir-opt.md](hir-opt.md)), as MIR has one ([mir.md](mir.md)). A pass says of itself:

```python
@hir_pass(
    level="untyped",
    requires=["names"],                 # what must hold before
    provides=["no-await-inside"],       # what holds after, and until a pass says otherwise
    breaks=[],                          # what it may undo
    when=lambda m: m.has("await"),      # else the module is not walked
)
def suspend(m: Module) -> Module: ...
```

**Passes and rules are written in Python** (decided, 2026-12-28), in the subset that Snakehead compiles, over the classes of the HIR as Python has them ([self-hosting.md](self-hosting.md), "On Snakehead's runtime"). Until the compiler in Python is the one
that is used, the same record exists in OCaml, for the compiler's own.

| how it is run (proposed) | for |
|---|---|
| **compiled in:** listed with the compiler's own, and the compiler built again | what ships; no cost of its own |
| **loaded:** `snakehead check --pass=my_pass.py`, run by the VM inside the compiler | trying a pass without building the compiler |
| the compiler itself under CPython | debugging, with a Python debugger |

The three give the same result, as for any program of the subset. The runner and its checks are the same, so a loaded pass that breaks a property is named too. The cache of builds has the pass's text in its key.


- **The order follows from what they require and provide.** Two that do not say how they stand to each other run in the order they are listed; a circle, or a requirement nobody provides, is an error when the compiler is built.
- **A property is tested, not believed:** each has a check that looks for what it forbids (`no-await-inside` looks for one). A debug build of the compiler runs them after every pass; so a pass at the wrong place is named by the first run, not by a wrong program.
- **What a pass makes has a place in the source**: the node's it was made from, unless it says another. The runner refuses nodes without one.
- **`snakehead hir --after=suspend`** writes the module after a pass, and `--print-passes` the order. The untyped HIR has a text for this, and JSON beside, as the typed one.
- **A pass over the typed HIR** keeps the rules of hir-opt.md besides: the program is judged before, and the analyses run again after.

| who may add one | |
|---|---|
| the compiler | in its list |
| a front end | in its own list, for its language; it may name properties of its own |
| a tool outside | on the JSON, between two runs of the compiler, as with the typed HIR today (`--from-hir`) |
| a program or a library | no (proposed): what it may change is said in the language, by decorators and comptime ([comptime.md](comptime.md)), which the REPL, CPython and an editor see too. `--pass` is for work on the compiler |

## 7. What holds them

- **The same typed HIR, byte for byte,** as `snakehead hir` writes it, for every `.py` of the repository (some 3,700 that check), node ids and places included. It takes minutes, and was used so for a fix of the checker.
- **The same errors:** the text and the place, for the programs the tests expect to be refused. This is the part most easily broken, as a form unfolded earlier is no more what the user wrote.
- **The time:** a second tree is made for each module. `snakehead check` of the port of the compiler takes 0.15 s; a step that makes that a tenth slower is looked at again.

## 8. When

**In 0.5: all six steps** (decided, 2026-12-28), in their order. Step 6 is held by Python alone at first: the same typed HIR through the interface as before it. Whether the interface is right for another language is seen
with a second set of rules, for a small typed subset (section 9), and that may come later.

The port of `check` is made by a translator ([self-hosting.md](self-hosting.md)), so neither has to wait for the other: whatever `check.ml` is, it is translated again. Better is the translated checker first, for then a step is held
by two programs. If it does not run yet when 0.5 begins, the steps are taken in the OCaml all the same.

## 9. What another language gets

A front end for JavaScript, say, that gives this HIR would have the driver, the text, the messages, the inference's order of work, narrowing and generics, and after the checker everything there is. It would not have the *rules*: `1 + "2"` is a string
there and an error here, an empty array is true, `number` is a float. Those are its set of section 4.

| where it comes in | what it can use | what it must bring |
|---|---|---|
| as Snakehead's Python, written out | everything, today | functions for what Python means otherwise; places and messages say Python |
| here, before the checker | the checker's machinery and all after it | its rules (section 4) |
| at the typed HIR's JSON ([hir-json.md](hir-json.md)) | all after the checker, today | its own checker; so for an experiment, not the way for a language (decided, 2026-12-28): static ones are checked from the untyped HIR too |

**The first is the way to begin,** with a small typed subset of the language: what it cannot say well is the list of what section 4 and [semantic-hir.md](semantic-hir.md) are for.

This is the first part of the framework for languages of [semantic-hir.md](semantic-hir.md): there it goes on to the typed HIR and the runtime.

## Open

- **U1. The name.** "Untyped HIR" beside "typed HIR", or a name of its own.
- **U2. Hints:** resolved to types with the names (step 2), or kept as expressions until the checker, as today.
- **U3. The REPL and `Syntax.Made`:** both read from a name what the compiler made it of. With identities (step 2) that could be a field.
- **U4. Rules asked often:** a call through an object for each operator, in the hottest part of the checker. To be measured on the largest programs before the second group is moved.
- **U5. Messages:** a rule's fault says what Python says. Whether the machinery's own messages name Python's things (`Optional`, `None`), and how a language replaces those.
- **U6. What an extension may rely on:** the classes of the HIR change with the compiler. Proposed: a version, as the JSON has, checked when a pass is loaded; no promise from one version to the next before 1.0.
