# From the syntax tree to a typed HIR in two steps

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-28). Nothing here is built. Steps 2 to 4 wait until `check` is ported to Python (section 5).

Today the checker reads the syntax tree and writes the typed HIR: names, the unfolding of Python's forms and types are found in one walk. This note puts a form between them:

```
today:     syntax tree ── passes over the tree ──> syntax tree ── check ──> typed HIR
proposed:  syntax tree ── passes, names ──> HIR without types ── check ──> typed HIR
```

## In short

- **The typed HIR stays as it is.** Nothing after the checker changes, and every step is held to it: the same HIR for every program.
- **Half of it is there.** Some fifteen passes already rewrite the tree before the checker; what they leave has only no type of its own.
- **The checker keeps what needs a type.** A `for` is one thing in the untyped HIR, and becomes one of three when the type of what it walks is known.
- **Another language can come in before the checker**, not only after it. It needs rules of its own there; what it shares is the machinery.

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
| **kept, for the checker** | hints as written; operators, calls, attributes and subscripts, whose meaning needs a type; `for`, `match`, `with`, comprehensions; `isinstance` and the other tests that narrow |
| **always** | the place in the source, and what it was before it was rewritten, for the messages |

**The rule for what is unfolded early: when it is the same for every type.** A decorator is, or an `await` inside a larger expression; a `for` is not (a list, a range and an iterator are three statements of the typed HIR), nor a
`match` (what a pattern tests depends on whether the subject is a union). These stay whole and the checker unfolds them.

It is a type of its own, closed like the typed one: a missing case is still the compiler's to find.

**Dynamic code** (SPEC.md 3.2) goes the same way. A module that is refused as typed code and tried again as dynamic starts again from the tree, as today, because some passes differ.

## 3. The steps

| | step | size | needs |
|---|---|---|---|
| 1 | **the type:** what the last pass leaves becomes the untyped HIR, by one conversion at the end; the checker reads that. No pass moves | most of the checker's `match`es change their constructors, not what they do | a decision on section 5 |
| 2 | **names:** resolved in the conversion; the checker's own scopes read the answer | middle | 1 |
| 3 | **unfolding:** what `check.ml` rewrites without asking a type moves before it, one form at a time | small each | 1; 2 where names are made |
| 4 | **rules of the language** gathered behind one interface: what an operator gives, what may be assigned to what, how an attribute is found, which test narrows | large | a second language that wants it |

Each can be the last one. After 1 the cases that cannot come are gone from the checker; after 3 it holds only what needs types.

## 4. What holds them

- **The same typed HIR, byte for byte,** as `snakehead hir` writes it, for every `.py` of the repository (some 3,700 that check), node ids and places included. It takes minutes, and was used so for a fix of the checker.
- **The same errors:** the text and the place, for the programs the tests expect to be refused. This is the part most easily broken, as a form unfolded earlier is no more what the user wrote.
- **The time:** a second tree is made for each module. `snakehead check` of the port of the compiler takes 0.15 s; a step that makes that a tenth slower is looked at again.

## 5. When

**After the port of `check`** for steps 2 to 4. The port is right when it gives what the OCaml gives ([self-hosting.md](self-hosting.md)); a checker rebuilt meanwhile is a reference that moves. Once the compiler in Python is the
one that is worked on, the steps are done there, once.

**Step 1 may come before**, as it changes no behaviour, and the port would then have the better type to begin with. Against it: it touches much of `check.ml` just before that is translated (U1).

## 6. What another language gets

A front end for JavaScript, say, that gives this HIR would have the driver, the text, the messages, the inference's order of work, narrowing and generics, and after the checker everything there is. It would not have the *rules*: `1 + "2"` is a string
there and an error here, an empty array is true, `number` is a float. Those are step 4, one set for each language.

| where it comes in | what it can use | what it must bring |
|---|---|---|
| as Snakehead's Python, written out | everything, today | functions for what Python means otherwise; places and messages say Python |
| here, before the checker | the checker's machinery and all after it | its rules (step 4) |
| at the typed HIR's JSON ([hir-json.md](hir-json.md)) | all after the checker, today | its own checker |

**The first is the way to begin,** with a small typed subset of the language: what it cannot say well is the list of what steps 4 and [semantic-hir.md](semantic-hir.md) are for.

This is another question than that note's. There the typed HIR opens to several languages, for optimisation; here the checker does.

## Open

- **U1. Step 1 before the port of `check`, or with the rest.**
- **U2. The name.** "Untyped HIR" beside "typed HIR", or a name of its own.
- **U3. Hints:** resolved to types with the names (step 2), or kept as expressions until the checker, as today.
- **U4. The REPL and `Syntax.Made`:** both read from a name what the compiler made it of. With identities (step 2) that could be a field.
