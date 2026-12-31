# Checking types on the HIR

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: stages 1 to 3 are done, for 0.5** (2026-12-30): the checker, its declarations (`check.ml`, `narrow.ml`, `decl.ml` and what they ask) and the records
of the HIR (`fast`, `mast`, `ffactory`) have H1, the HIR without types, and give the HIR they gave from the syntax tree. 0.4 is not touched.

## The form

`compiler/ocaml/src/h1/`: `tree.ml` is the form, `lower.ml` makes it from the syntax tree, `walk.ml` asks of it what `Ast_walk` asks of the syntax tree. It is a tree beside `Hir`, not `Hir` with its types left open: `Hir`'s nodes are chosen by the
types of the operands (`Arith`, `Operator`, a call of the runtime's), so none stands for an operation whose types are not known. The checker
stays a translation from one tree into the other. Beside the syntax tree it says:

- what each name is, by the scopes alone: a local, an enclosing function's, the module's, a built-in's, or one the checker wrote itself;
- the four comprehensions as one node of a kind;
- what `global` and `nonlocal` do, by the names (the statements stay for the errors of a misplaced one);
- a hint, and a class's base, stays the syntax tree's expression, which `Types` reads as before.

`try`, `match` with its patterns, defs and classes are nodes of H1 too. Three things were decided with them:

- **A type where a value stands** (`Box[int](x)`, `cast(T, x)`, `isinstance(x, T)`, `except E`, a pattern's class) is an expression as any other. The lowering cannot know that it is a type,
  and a front end need not say so. The checker finds it from what the names stand for, and reads it by `Tree.as_hint`, which makes the hint from the expression alone: no node of its own, no kept syntax tree.
- **Nothing is meant by identity, a table or a name's spelling** that was not before. The trial's number in each node is gone, and so are its tables from each expression to the other tree. The checker still tells the statement
  that it is checking, and a comprehension's marks, by the node. That is of one body while it is checked.
- **The names of the syntax tree's module stay.** `Tree` gives the constants, operators, places and parameters again, so a file that reads H1 says `module A = H1.Tree`, and only what differs changes in its text: a name
  (`A.Name (n, _)`) and a comprehension (`A.Comp (kind, elements, generators)`). So a fix on 0.4 merges, also after the move.

This is the least form. It is still near the syntax tree, and the numbers below hold for that: `with`, comprehensions, chained assignments and
the calls by which `Dynamic` marks its own operations are not taken apart. Each that is would be a change of the checker's design.

## The move (stages 2 and 3)

`python tools/hir_move/move.py` writes the files from 0.4's: substitutions by a script, then a list of edits, each an error where its text is no longer there ([README](../../tools/hir_move/README.md)).

| | |
|---|---|
| `check.ml` | 571 of 18,788 lines differ: names and comprehensions by the script, 36 edits by hand |
| `decl.ml` | 172 of 3,200, 16 edits; 18 spans that read hints and bases |
| `narrow`, `bytes_check`, `cdata_check`, `dunders`, `re_groups`, `own_eq` | the script alone |
| `array_check`, `eq_object`, `total_ordering`, `context`, `crossing` | the script, and 12 edits |
| `h1/walk.ml` | made by the script from `ast_walk.ml` and four more, 15 edits |

A module's tree is made H1 once for a load, whole, before the inference (`Front.load_program`; until 2026-12-31 where its check began), and nothing after that finds one tree by the other: no table, no identity across them. What reads the records outside the checker (`lower`, `vm`,
`hirjson`, `formal`, some thirty files) asks for type parameters, decorators and `async` for the most part, and changed in a dozen lines. The document of [hir-json.md](hir-json.md) is as it was.

**The same HIR.** `python tests/hir_same_test.py --base TREE` compares with a compiler built from 0.4: 5,046 programs, 2,041 of them ones with an error (its place and text compared), and the warnings of every kind. None differs. An error
planted in the lowering, the place of an operator's right side, was found in 69 of 77 programs. **Time**: some 6% more user time than 0.4 to load a program (2% more instructions; the rest is the collector, for the second tree of each module).

**Conversions that are left**, each of a small tree and by its form alone (`Tree.to_syntax`, `Lower.of_...`, `Lower.back_...`): a hint read from an expression; a text that the checker parses (a stub, C's signatures);
and rewrites of the syntax tree that are asked for while checking (`Mangle` for a nested generator, `Overloads` and `Read_params` for `$eq_object`, `Decorate.gives_back`). The names in what they give are `Made`.
All that runs as a module is loaded reads the syntax tree.

## The inference

The owner decided (2026-12-31) that the inference of types moves to H1 too. In stages, each held to the HIR, errors, warnings, `--show-inferred` and `--emit-annotated` of before:

1. **`infer.ml` reads H1** (done), with `unchanged`, `value_classes` and `early_reads`, which look at the tree that the checker is given. The hints are written into H1 (`Infer.apply`), no longer into the
   syntax tree: `unit_.ast` stays as the module was loaded, `unit_.h1` is what was checked. The hints of the record (`Record.strip`) are taken out of the syntax tree before. What needs a syntax tree with the hints
   is one thing, `Const_params` after the last load, and has it back from H1 (`Lower.back_module`).
2. **The hints in a table** (decided 2026-12-31: as it is). What the inference finds is a table from the places of H1's nodes to hints (`Infer.result`); `Infer.apply` makes of it and of the module's H1, before
   the check, the tree that the checker reads. The checker does not ask the table at each hint: some 150 places of `check`, `decl` and `walk` would change for the same output, and the records of `Hir` (`fast`, `mast`),
   which the lowering, the VM and the formal tools read, need the hints in the tree all the same.
3. **What the inference asks of others**: `anys`, `bare_hints`, `late_attributes`. `anys` shares its trees and names with `flow`, so it goes with stage 4.
4. **`flow.ml`**, once the branches that change it are in. Until then it is given the syntax trees.

## What was tried

(The trial's code is on the branch `claude/05-hir-check-trial`: `Uhir`, `hir_check.ml`, `tests/hir_trial_test.py`.)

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

As the trial found it; the types where values stand are decided above.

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
| `infer` | 1,170 | 19% | moved since ("The inference", above) |
| `flow` | 2,450 | 13% | to be moved ("The inference", above); it would gain from the resolved names, which it finds itself now |
| `anys` | 670 | 24% | can stay: its keys are places and names |
| `decl` | 2,580 | 18% | its hints stay; the defaults and bodies that it hands to the checker change |

`compiler/python` stays as it is: frozen (stage 5 below).

## What the design has to allow

The HIR is to serve translation from other languages, and rewriting into faster code that can be read as Python again. Nothing of this section is built or tried; it says
what the form in stage 1 must not shut out. **The HIR is H1 and H2** (the owner, 2026-12-30: 「HIR は H1 と H2 にする」):

| Layer | Now | Who may make it | Goes to |
|---|---|---|---|
| **H1**, names resolved, types not known but for hints | `H1.Tree` | a front end, of Python or another language | the checker |
| **H2**, typed, in the language's terms | the greater part of `Hir` | the checker; a tool; a rewrite | Python text, the VM, the lowering to C++ |

What is for C++ alone, and is mixed into `Hir` now, is no layer of the HIR. It is **CppIR**, data of the way out to C++, between H2 and the C++ tree: the compiler alone makes it, and nothing else reads it.
Whether it is a tree or tables is that part's own choice. The layers of the whole compiler are in [ir-layers.md](ir-layers.md).

**1. It can be made from outside.** `-X from-hir` reads `Hir` as JSON already ([hir-json.md](hir-json.md)), but the reader checks the form alone: keys, nodes, indexes. That the types fit is not
looked at. So:

- The assumptions are written down, each with a name, as part of the format: a node's operand types and result; a local assigned before it is read, or marked; what `order` may hold; which narrowings need a test before
  them; that a name resolves to a declaration in the document.
- A **verifier** tests them on H2, apart from the checker, and names the assumption and the node. It runs on what `-X from-hir` reads, and in the tests after the checker and after each rewrite of `opt/`, which
  makes it earn its keep before anyone else writes a HIR.
- What it cannot test is not trusted: it is computed again (the effects, ranges and escapes, as `-X analyse` does) or refused. No fact that lets the C++ leave out a test comes from outside unseen.
- An outside front end has the choice of H1, where the checker finds the types and gives the errors, or H2, where it must know them. H1 so needs a JSON form too, and places that may be of a file that is not Python.
- No meaning by identity of nodes, by a table beside the tree, or by a name's spelling (`$init`, `Dynamic`'s made names): a document holds none of the first two. hir-json.md's "To decide", 7, 8 and 9, are the list for H2.

**2. What can be written as Python is a layer of its own.** Of H2 each node has a Python text of the same meaning, perhaps with a function of the `snakehead` module (`i32(x)`). What has none belongs to CppIR:

- C++ names and forms (`bcpp`, `cname_`, `cpp`), `two_phase`, `raw`, site numbers; "To decide", 1, 2, 4 and 11;
- the checker's own expansions for the sake of C++: the hidden locals of `Comp`, a comprehension as loops. H2 keeps the construct, or marks the hidden local, so that the text can be a comprehension again;
- a rewrite says what it gives. One from H2 to H2 can be shown as Python; `fuse`'s runtime calls, say, are CppIR's.

This is the largest change to `Hir` here, and it costs the trial's best result: where the checker now makes CppIR's nodes directly, that part moves behind it, into the way out to C++. So it is **not** in the same step as the move
of `check.ml`, whose test is that the HIR stays the same.

**3. The source language's meaning is in the nodes, not in the option or the reader's head.** Python's meaning stays the default, and what the checker makes from Python says it by the same nodes:

| | Now | To be able to say |
|---|---|---|
| Width of ints | `int` as the program's `--int` has it; `i8` to `u64`, which wrap | per operation or type: exact, wraps, or fails on overflow, whatever the program's `--int`; division and remainder toward zero as well as down; a shift by more than the width |
| Exceptions | a call's `raises` are found by analysis; a failing operation raises Python's class and text | which operations fail, and with what: an exception, a stop of the program, or a promise that it cannot happen (which the verifier tests or a check in the code keeps) |
| Order of evaluation | `order` for calls; other nodes have Python's order or their own (`dict_set`: the value first) | for each node with operands one stated order; another order is written by putting operands into locals first. A language that leaves it open says so, and the compiler may choose |

A language's rule that no node says is spelled out by its front end in nodes there are (a truncating division from a floor division and a test), and gets a node only where that costs speed or the Python text gets unreadable.

**Decided** (2026-12-30): the first version takes H1 alone from outside. The checker finds its types and gives its errors, so nothing in it has to be trusted. `-X from-hir` stays what it is, for the
compiler's own documents; the verifier of H2 is then a test of the compiler's own passes, and H2 from outside waits.

**To decide by the owner:** whether "same meaning" of the Python text is CPython's, or Snakehead's where they differ (SPEC.md 8.1);
which source language comes first, as its rules say which of table 3's rows are needed.

## A move in stages

1. **The form.** (Done.) H1 in a library of its own, below `hir`, with `try`, `match` and defs, and types where values stand decided. No meaning by identity or by a made name's spelling, as the section above asks. Its text form for the replay, which can be the JSON of H1.
2. **`check.ml` and `narrow.ml` in one go** (done), by the script, with a bridge at the edges (`decl`, `front`). In one go because the bodies' checker is one knot, and a half-moved one needs the bridge
   that this trial has. Held to 0.4's HIR by `hir_same_test.py`, then the push set.
3. **The records** (done): `fast`, `mast`, `body_ast` hold H1, and `decl.ml` reads it; the bridge is gone.
4. **Use the names**: a lookup by what the lowering said. This is where the move begins to pay, and each step can be left out.
5. **`compiler/python`** is not changed by hand: the port written by hand is frozen, and the translator of the OCaml (python_of_ocaml) takes its place. H1 keeps to what it translates: `Hashtbl.Make`, an `include` with functions
   defined again, types given again with their constructors. Until then the replay gives the port the syntax tree's text, written back from H1.
6. **H1 from outside**: its JSON form, read by the compiler and checked as a Python program is. After stage 2.
7. **The verifier** on today's `Hir`, with its assumptions written down, for the compiler's own passes. It waits for nothing.
8. **CppIR out of `Hir`**, which is H2 alone then: one kind of node after the other, each with its C++ unchanged; then the nodes for other languages' meaning, when one is chosen.
9. Optional, each on its own merits: taking apart sugar in the lowering, `flow` on the new form.
