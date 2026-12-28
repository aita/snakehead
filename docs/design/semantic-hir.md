# A semantic HIR for several languages: a common core and dialects

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: proposed** (2026-12-28). Nothing here is built, and it is not begun before two languages have been made with [frontend.md](frontend.md) (section 6).

The question: can Snakehead's HIR, which is Python's, become one that several languages share and each extends, as MLIR's dialects do? **Yes, but not by making the
HIR of today general.** A small core is made beside it, and Python may come to it as one dialect among others.

*Dialect* here is a set of types and operations of this HIR, as MIR has them ([mir.md](mir.md), section 1). It is not a dialect of the language ([dialects.md](dialects.md)).

## In short

- **The core holds what has no language in it:** functions, variables, places, structured control, source positions, the text, the verifier.
- **A dialect brings a language's types and operations**, and each operation answers a few questions about itself. A pass of the core reads the answers and knows no operation.
- **An operation means what its interpreter does**, written in `staged`; the generator of MIR is made from that.
- **Meanings are not merged.** Python's `+` and C's are two operations.
- **Structure is what tells it from MIR:** loops, scopes and ways out are still there. Once they are blocks and branches it is MIR.
- **The core is taken out of what two languages turned out to share**, not designed before them.

## 1. The HIR of today

`compiler/ocaml/src/hir/hir.ml`:

| | kinds | how much is Python's |
|---|---|---|
| types | 33 | most: generators, views of a dict, exceptions' types |
| expressions | 48 | about half: a call and a comparison are anybody's, a chain of comparisons and a comprehension are not |
| statements | 25 | little: `if`, `while`, `return`; but also `with` and `yield from` |
| built-in operations | 53 | nearly all |

The checker and the analyses that make it are 51,000 lines (without a table of C macros), the lowering to C++ 12,000 and the VM's back end 5,500. **They rely on its being closed:** when a kind is added,
OCaml names each `match` that lacks it. An open HIR gives that up, everywhere at once, for a second language that is not there yet.

## 2. When it is worth having

**Not for reaching MIR:** a language with a tree of its own has a generator without it. It is for what several languages would otherwise each write, or could not do at all:

| | why MIR is too late, or a tree of one's own too little |
|---|---|
| loops joined, objects that never leave their function, the shape of a class | the structure or the types are gone in MIR |
| a call from one language into another, inlined | both sides must be in one form |
| the text form, the verifier, positions for a debugger, tools for an editor | each language would write them again |

If two languages show no such need, the note ends here and nothing is built.

## 3. The core

| | in it | not in it |
|---|---|---|
| names | functions, variables with a scope, modules, what is seen from outside | classes, overloads, imports |
| places | a variable, a part of a place, a place behind a value; read, write, address | what a field or an item is |
| control | a block, `if`, `loop`, leaving a named block, what runs on the way out | `for` over something, exceptions, `yield`, `goto` |
| types | `bool`, machine integers and floats, functions, "a type of a dialect" with its arguments | all others |
| all | the position in the source, a type on each value | |

**Control is the narrowest part, on purpose.** What a language has besides is an operation of its dialect with *regions* (pieces of code inside it), and
the dialect says how control goes through them.

## 4. What an operation answers

| the question | who asks |
|---|---|
| what does it read, write or allocate; may it be dropped, or done twice | removal of dead code, common subexpressions, motion out of a loop |
| may it raise, or not come back; which named block can it leave | whatever moves code across it; what runs on the way out |
| which places does it touch, and does it keep a reference to an operand | escape analysis |
| how does control go through its regions: once, often, perhaps never | loops, liveness |
| what is its type, from its operands' | the verifier |
| what is it, when its operands are constants | folding: its interpreter, run |

**No answer means the worst:** it writes everything, may raise and keeps what it is given. So a new operation is slow at first, and never wrong.

- The answers are functions beside the operation, tested against its interpreter: one that says "reads only" is run with writes watched.
- A pass that needs more than the questions belongs to the dialect. `list[int]`'s ranges are Python's affair.

## 5. The dialects

| | types and operations of its own | |
|---|---|---|
| the small language | one type of values, its operators | after [frontend.md](frontend.md)'s step 4 it exists as a tree of its own |
| `c`, and with a few more mini-C++ | pointers, layouts, `switch`, `goto`; destructors as what runs on the way out | static types; typed and checked before it comes here |
| `py` | dicts, generators, exceptions, classes | from `snakehead hir`'s JSON ([hir-json.md](hir-json.md)), so that the compiler of today need not change to try it |

A module names its dialects and their versions, as MIR's modules do. An operation the reader does not know is an error.

**`py` is there in the HIR and in MIR, and the two are not the same.** In the HIR it has `for x in xs` and `with`; in MIR `py::list::get` and `py::int::add`. An
operation without regions that means the same in both is written once, and used by both (H2).

**The parse, names and types stay each language's own.** Most of a C++ compiler is there, and nothing here helps with it. That is why mini-C++ is named
above and C++ is not.

## 6. Order of work

| | step | done when |
|---|---|---|
| 1 | the small language and C's small subset, each with a tree of its own ([frontend.md](frontend.md)) | both run |
| 2 | what the two wrote twice is listed, with its size | it is known whether section 2 has a case |
| 3 | the core from that list; both languages moved to it | the same MIR as before, with less code in both |
| 4 | one pass of section 2 on the core | it gains on both languages, and it knows no operation of either |
| 5 | `py` from the JSON, for a part of the HIR | the pass of 4 gives what the compiler's own does, on the test programs |
| 6 | whether Snakehead's HIR moves | decided on what 5 showed |

**The checker is another matter.** How a language could use Snakehead's type checker, and what can be had today without any of this, is in [untyped-hir.md](untyped-hir.md), section 8.

## Open

- **H1. How a dialect is written down:** ordinary classes, as the trees of [frontend.md](frontend.md) are, or one general node with a name and operands, as MLIR has. The first keeps `match` and its
  types; the second is what a pass of the core wants. Proposed: classes, with a common base that gives the core's view of them.
- **H2. One operation in HIR and MIR:** how it is written once.
- **H3. Generics:** made single before this HIR, as C++'s templates are, or part of it.
- **H4. Calls between languages:** who converts a value, and what happens to an exception that meets a language without them.
