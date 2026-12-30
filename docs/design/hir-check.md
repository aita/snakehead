# Checking types on the HIR

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: a trial, not built in** (2026-12-30). The question: can the checker of bodies read a HIR without types in place of the
syntax tree by a translation line by line? For the part tried, yes.

## The form

`compiler/ocaml/src/semantic/uhir.ml`. It is a tree beside `Hir`, not `Hir` with its types left open: `Hir`'s nodes are chosen by the
types of the operands (`Arith`, `Operator`, a call of the runtime's), so none stands for an operation whose types are not known. The checker
stays a translation from one tree into the other. Beside the syntax tree it says:

- what each name is, by the scopes alone: a local, an enclosing function's, the module's, a built-in's, or one the checker wrote itself;
- the four comprehensions as one node of a kind; no `global` and `nonlocal`;
- a hint stays the syntax tree's expression, which `Types` reads as before.

This is the least form. It is still near the syntax tree, and the numbers below hold for that: `with`, comprehensions, chained assignments and
the calls by which `Dynamic` marks its own operations are not taken apart. Each that is would be a change of the checker's design.

## What was tried

`hir_check.ml` has 84 functions of `check.ml` (3,161 lines of code of some 15,000): the operators, comparisons, conditions and narrowing, names, calls,
generic calls and the bodies checked again for them, assignments and loops. A script made the text; the rest was written by hand. `Crossing` hands it the
checker's questions, and what is not ported is asked of `Check`, by going back to the syntax tree. Nothing in the compiler uses it.

| | Lines | |
|---|---|---|
| the same text | 2,525 | 79.9% |
| a script's substitutions (`A.Call` to `U.Call`) | 585 | 18.5% |
| the trial's bridge to the syntax tree; a script's in a whole move | 35 | 1.1% |
| by hand, of the same meaning (a lambda's parameters that the checker writes) | 12 | 0.4% |
| waits for a decision: a type written where a value stands (`Box[int](x)`, `assert_type(x, T)`) | 4 | 0.1% |

`python tools/hir_trial_measure.py -v` counts them. Of the other 11,900 lines of `check.ml` the same script leaves 86% as they are and changes 12%; 2% (227) name a node
that the trial's form does not have (patterns, handlers, defs) or one of the kinds above. That is an estimate by text: those lines were not compiled.

**The HIR is the same.** `python tests/hir_trial_test.py`: 3,887 programs, 1,670 of them ones with an error, whose place and text are compared too; none differs.
An error planted in one operator's place was found in 33 of 38 programs. `match`, `try`, `with`, defs and classes ran in `Check` itself. The programs were loaded one by one, not at the
prompt, and what was compared is the HIR document, not the warnings. Of 78 of the functions that were
counted, 76 ran on a sixth of the programs.

**Time**: 1.3 to 1.5 times the user time (1.9 for `compiler/python/check_effects.py`), most of it presumably the bridge both ways. Not measured without it.

## What is hard

- **A type where a value stands.** `Box[int](x)`, `cast(T, x)`, `isinstance(x, T)`: the type is read from the tree. Either the node keeps the syntax tree's expression, as a hint does, or
  the lowering makes a node of its own, which needs to know that the name is a class.
- **The names are not used yet.** The ported code still looks a name up by its text, with 119 uses of `lookup_local`, 93 of `global_of` and 86 of `builtin_name`. What the scopes say agreed with what the checker
  found in 99.9% of 5.7 million reads (0.25 million more were of names that the checker had written). The others are the trial's scopes: an `except ... as e` at a module's top, `self` in a function inside a method, a module's name read before it is declared.
- **The checker writes code itself.** 479 lines make syntax and have it checked, depending on types (`x += v` as `x = x + v`, a loop over `enumerate`). They move as they are, but such names
  are resolved when they are read.
- **Records that hold the syntax tree.** `Hir.func.fast`, `meth.mast`, a field's `ffactory`, `fscope.body_ast`, `comp_state`: read by some 25 files besides `check.ml`, in the lowering, the VM and the formal tools too. The form has to live in
  the `hir` library for them.
- **Identity.** Nodes are compared with `==` (the statement being checked, a comprehension's marks). It holds as long as a body is lowered once per load.

## The other parts

An estimate, from the text alone: what "can stay" was not tried.

| Part | Lines | That name the tree | What it means |
|---|---|---|---|
| `narrow` | 795 | 14% | with `check`, by the same script; what a test tells is read from the typed HIR already |
| `ast_walk` | 1,120 | 44% | a twin for the new form while both are in use |
| `infer` | 1,170 | 19% | can stay: it writes hints into the tree by their places, before the lowering of each load |
| `flow` | 2,450 | 13% | can stay, for the same reason; it would gain from the resolved names, which it finds itself now |
| `anys` | 670 | 24% | can stay: its keys are places and names |
| `decl` | 2,580 | 18% | its hints stay; the defaults and bodies that it hands to the checker change |

`compiler/python`: `check_match.py` (1,283 lines) is the only ported part that is asked in the tree's form, and it changes as `check.ml` does. New there: `uhir.ml`'s lowering (some 200 lines) and the text form of the replay's
questions. The parts of the checker that are not ported yet should wait for this move, or they are written twice.

## A move in stages

1. **The form.** `Uhir` in the `hir` library, with `try`, `match` and defs, and types where values stand decided. Its text form for the replay.
2. **`check.ml` and `narrow.ml` in one go**, by the script, with a bridge at the edges (`decl`, `front`). In one go because the bodies' checker is one knot, and a half-moved one needs the bridge
   that this trial has. Held to today's HIR by `hir_trial_test.py`'s comparison, then the push set.
3. **The records**: `fast`, `mast`, `body_ast` hold the new form; the bridge goes. Measure the time here.
4. **Use the names**: a lookup by what the lowering said. This is where the move begins to pay, and each step can be left out.
5. **`compiler/python`**: the lowering, the replay, `check_match.py`; then the parts not ported yet, from the new form.
6. Optional, each on its own merits: taking apart sugar in the lowering, `flow` on the new form.
