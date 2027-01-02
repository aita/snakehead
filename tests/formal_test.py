# SPDX-License-Identifier: MIT
"""What is proved in Rocq (formal/), run on the compiler's HIR by snakehead-formal (compiler/ocaml/formal;
`dune build compiler/ocaml/formal/main.exe`, which needs zarith).

tests/formal/*.py against their *.txt, the expected `snakehead-formal check` output, and each of
them that `snakehead-formal interp` runs against CPython (stdout and exit status). With --corpus,
also every program of tests/cases, tests/expect, tests/ranges, tests/infer and tests/corpus (the last not run).
In none of them may

- the verified checker reject a function, or a generic function checked once for every type, but for the
  two things it cannot see (then the function is left out, and FIGURES names it);
- the inference proved sound type a function otherwise than the compiler (its unannotated locals,
  parameters and return types inferred again: snakehead-formal infer);
- a function's statements raise a class its raise set misses (its opaque parts and the functions it
  calls raising what the compiler says);
- a function's own statements let an object the compiler places in a frame escape, or read one after
  a loop reuses its storage;
- a function change an object, print or allocate where the compiler says it does not;
- a class leave a field unset that the compiler reads without a test;
- an integer be given back early, or a str grow in place, while something else holds it;
- an int local or expression have a value outside the range the compiler gives it, with big integers
  and with --int 64 and --int 32, where an int wraps (the raise sets and the ranges are those of a build, with what relations
  between values prove: where the verified walk proves it too, the verdict is verified, else given the compiler's);
- a place where the compiler leaves a check out by relations between values (docs/design/relations.md) be left
  unproven by the verified walk (snakehead-formal relations) that is not in tests/formal/relations_left.txt, which
  has what it cannot prove, program by program and without line numbers;
- the verified interpreter print what CPython does not, or end otherwise. A tests/expect program where
  Snakehead stops and CPython does not (SPEC.md 4.3's rows, 8.1's machine-dependent limits) is held
  to its `# expect:` line instead, as tests/expect_test.py holds the compiled program: the
  interpreter stops with that text (and not its `# expect-not:`), with the compiled program's
  output and exit status (built with `snakehead build`).

Each program the rewrites of the HIR change (compiler/ocaml/src/opt) is checked once more as a build compiles it
(snakehead-formal's --opt), and the interpreter must do with it what it does with the program as written. So is each with
ordinary classes that a build holds by value (docs/design/value-classes.md; --values, and with the rewrites too): the same
checks, and the interpreter. Their control: a class that must stay an object, held by value all the same (--hold), must be
refused or make the program print something else.

The int fields that a build holds as machine integers (docs/design/program-ranges.md): in each program every store into one must
stay in the range found, by the rules of the locals' ranges (snakehead-formal fields); and that range narrower by one is refused.

The gaps of the last two that are known are named here, with why (INTERP_GAPS, UNTYPED). A program that
snakehead-formal does not take must be one the compiler rejects too, and no program may get worse than
tests/formal/corpus.txt says it was (a function accepted there and left out now). A program that file does not
list is new: another gap of the last two in it is told and does not fail, all else does (FIGURES).

The checks' own controls: `snakehead-formal mutate` makes each claim of the compiler's about a function
of tests/formal wrong, one at a time (a class left out of its raise set, another type for its result or
for a parameter, a parameter said to be lent). How many of these check refuses is
tests/formal/mutations.txt, exactly.

tests/formal/relations.claims.txt is, for tests/formal/relations.py, each claim of the relations made narrower
by one that the walk still proves (the program says why it holds), and nothing else may be.

Then `snakehead-formal types` on each program of tests/infer, what it says against
tests/formal/verified_infer.txt; none may fail.

--hint-free runs the verified inference on the programs with their hints taken out, which is
where it has most to infer: no function may be typed otherwise than by the compiler.

--lists writes anew everything it compares with, README's figures too: the one command after a merge that brings
programs. It still fails where something is wrong that no list may have.

    python tests/formal_test.py [--lists] [--update] [--corpus] [--hint-free] [--reasons] [--jobs N] [--snakehead PATH]
                                [--formal PATH] [--python PATH]
"""
import argparse
import os
import re
import signal
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import shard

ROOT = Path(__file__).resolve().parent.parent


# What --corpus found, a line for each program (outcome, below), with the functions the checker rejects for what it
# cannot see. A program listed there may not get worse: a function accepted then and left out now fails. One not
# listed is new: it is checked the same, and a rejection, a claim that does not hold or a crash fails; what is only a
# gap of the interpreter's or of the verified inference's (INTERP_GAPS, UNTYPED, DISPLAYS, NARROWER) is told and
# does not. --corpus --update lists it, with the sums (its first lines, of no program and not compared).
FIGURES = ROOT / "tests" / "formal" / "corpus.txt"
RELATIONS = ROOT / "tests" / "formal" / "relations_left.txt"
README = ROOT / "formal" / "README.md"
MODES = {"": [], "--int 64": ["--int", "64"], "--int 32": ["--int", "32"]}
KINDS = {"indexes": "an index inside its container", "divisors": "a divisor not 0", "shift counts": "a shift's count not negative",
         "pop()s": "a `pop()` of a list not empty", "bounds": "an int between two bounds"}
PINNED = {"accepted": "functions accepted", "opaque": "of them with opaque parts",
          "outside": "outside the slice", "opaque_rejected": "of them rejected for what the checker cannot see",
          "verified": "raise sets verified", "trusted_r": "raise sets given the compiler's", "raises_not": "raise sets not verified",
          "frames": "frame placements verified", "trusted_f": "frame placements given the compiler's", "frames_not": "frame placements not verified",
          "reused": "reuses in a loop verified", "reused_not": "reuses in a loop not verified",
          "level": "side-effect levels verified", "level_given": "side-effect levels given the compiler's", "level_not": "side-effect levels not verified",
          "noalloc": "allocating nothing verified", "noalloc_given": "allocating nothing given the compiler's", "noalloc_not": "allocating nothing not verified",
          "classes": "classes whose fields are set before they are read", "owners": "functions giving integers back early",
          "once": "generic functions checked once", "per_instance": "generic functions checked per instance",
          "ranged": "functions with their int ranges verified", "ranged_given": "of them given bounds by relations between values that are not proven", "bounds_given": "such bounds", "ranged_not": "functions with an assignment expression, their int ranges not checked", "range_exprs": "int expressions with a range", "ranged_64": "functions with their int ranges verified, --int 64", "ranged_32": "functions with their int ranges verified, --int 32",
          "runs": "programs run by the interpreter", "by_expect": "of them held to their expect line",
          "same": "functions inferred the same", "holes": "of them with something to infer", "left": "definitions left to the compiler's inference",
          "cases": "programs of tests/cases", "cases_whole": "of them with every function in the slice and every claim verified",
          "cases_alone": "of these with none given the compiler's word", "cases_plain": "of these with no opaque part"}

# Of a program's line: what is verified, and beside it what is not or is given the compiler's word
PAIRS = (("raise sets", "verified", "trusted_r"), ("frames", "frames", "trusted_f"), ("levels", "level", "level_given"),
         ("no allocation", "noalloc", "noalloc_given"), ("ranges", "ranged", "ranged_not"), ("generics once", "once", "per_instance"))
CLAIMS_NOT = {"raises_not": "raise set", "frames_not": "frame placement", "reused_not": "reuse in a loop", "level_not": "side-effect level", "noalloc_not": "claim to allocate nothing"}


def outcome(n: Counter[str]) -> str:
    """What FIGURES says of a program."""
    if n["not_programs"]:
        return "no program by itself"
    return ", ".join([f"accepted {n['accepted']}", f"outside {n['outside']}", *[f"{what} {n[a]}/{n[b]}" for what, a, b in PAIRS if n[a] or n[b]], *["run" for _ in range(n["runs"])]])


def listed() -> dict[str, str]:
    """The programs of FIGURES, each with its line."""
    return dict(m.groups() for m in re.finditer(r"^(tests/\S+\.py): (.*)$", FIGURES.read_text(encoding="utf-8"), re.M))


def compared(was: str, now: str) -> tuple[str, str]:
    """What of a program is worse than FIGURES says, where that fails, and what is only told."""
    a, b = [{k: (int(x), int(y or 0)) for k, x, y in re.findall(r"([a-z ]+?) (\d+)(?:/(\d+))?(?:, |$)", t)} for t in (was, now)]
    if "accepted" in a and "accepted" not in b:
        return "the compiler no longer takes it", ""
    (was_in, _), (was_out, _), (is_in, _), (is_out, _) = [t.get(k, (0, 0)) for t in (a, b) for k in ("accepted", "outside")]
    if is_in < was_in and is_out > was_out:
        return f"functions accepted before are left out now: accepted {was_in}, outside {was_out} then; accepted {is_in}, outside {is_out} now", ""
    weaker = [f"{k} {'%d/%d' % a[k]} then, {'%d/%d' % b.get(k, (0, 0))} now" for k, _, _ in PAIRS if k in a and b.get(k, (0, 0))[0] < a[k][0] and b.get(k, (0, 0))[1] > a[k][1]]
    return "", "; ".join(weaker + (["no longer run by the interpreter"] if was.endswith("run") and not now.endswith("run") else []))


# Where the verified interpreter does not do what CPython does, and why. One that agrees again fails
# the test, as one that is not here does.
INTERP_GAPS = {
    "tests/cases/exception_branches.py": "an OSError made with an errno is no FileNotFoundError",
    "tests/cases/module_var_never_assigned.py": "the NameError of a module variable that the top left unassigned has no text",
    "tests/cases/walrus_global_read.py": "the NameError of a module variable that the top left unassigned has no text",
    "tests/cases/codec_name_surrogate.py": "a codec's name that holds a surrogate is a LookupError",
    "tests/cases/keyerror_enum_key.py": "a frozenset's repr inside a KeyError is a set's",
    "tests/cases/module_var_augmented_unassigned.py": "the NameError of `s += x` with s unassigned has no text",
    # a set iterates in insertion order in the interpreter; the runtime keeps CPython's table order
    "tests/cases/set_constant_long.py": "a set's order",
    "tests/cases/set_constants_shared.py": "a set's order",
    "tests/cases/set_order.py": "a set's order",
    "tests/cases/std_sets_of_lists.py": "a set's order",
    "tests/cases/display_tables.py": "a set's order",
    "tests/cases/set_constants_long.py": "a set's order",
    # the interpreter's text and containers, of a runtime that has since learned more of CPython's
    "tests/cases/bytearray_loop_changes.py": "a bytearray that grows while a loop goes over it: the loop ends at the old length",
    "tests/cases/bytearray_repr_quotes.py": "a bytearray's repr escapes a quote",
    "tests/cases/eq_changes_container.py": "an __eq__ that changes the list or dict being searched",
    "tests/cases/text_changes_container.py": "a __repr__ that changes the list or dict being shown",
    "tests/cases/format_fraction_separators.py": "a separator in the digits of a fraction (3.14)",
    "tests/cases/format_spec_checks.py": "the text of a format specifier's error",
    "tests/cases/format_spec_runtime.py": "the text of a format specifier's error, and a separator in the digits of a fraction (3.14)",
    "tests/cases/str_padding_huge.py": "a width past 64 bits",
    "tests/cases/slice_big.py": "the text of the error of an index past 64 bits",
    "tests/cases/places_in_lists.py": "the text of the error of an index past 64 bits",
    "tests/cases/shift_past_memory.py": "a shift by a count that no memory has room for: the interpreter's own big ints stop there",
    # not the interpreter's gap: what Snakehead does where CPython does otherwise (SPEC.md 4.3 row 8a)
    "tests/cases/std_itertools.py": "the floats of the proofs have one nan, without a sign: groupby()'s key nan ends no group of -nan",
    "tests/cases/nan_tuples_by_value.py": "two nans made apart are the same in containers, as in the compiled program",
    "tests/cases/lines_of_operations.py": "a traceback's line of an operation on a later line of its statement is the statement's",
    "tests/cases/opt_lines.py": "a traceback's line of an operation on a later line of its statement is the statement's",
    "tests/cases/int_text_pieces.py": "the text of an int past 4300 digits is no error in print(), a % or a format specifier, or inside a container",
    "tests/cases/default_text_raises.py": "the text of an int past 4300 digits is no error in print(), a % or a format specifier, or inside a container",
    "tests/cases/exception_text_raises.py": "the text of an int past 4300 digits is no error inside an exception's args, and an OSError the program makes shows them as a tuple",
    "tests/cases/element_errors.py": "an index past 64 bits is an index out of range, with that text",
    "tests/cases/int_text_limit.py": "the text of an int past 4300 digits is no error in print(), a % or a format specifier, or inside a container",
    "tests/cases/int_text_order.py": "the text of an int past 4300 digits is no error in print(), a % or a format specifier, or inside a container",
    "tests/cases/map_stop_iteration.py": "a StopIteration of map()'s function does not end the loop",
    "tests/cases/int_big_conversions.py": "the text of the error of an index past 64 bits, and a round() to such a number of places",
    "tests/cases/protocol_values_equal.py": "a value of a Protocol in a container is compared as a value of its own, not as the object it was made from",
    "tests/cases/min_max_key_changes_list.py": "max() and min() with a key walk the list as it was at the start, not what the key makes of it",
    "tests/cases/yield_from_iterators.py": "an iterator that a yield from walked is over once the generator is closed or thrown into",
    "tests/cases/local_classes.py": "the __name__ of a class defined in a function is its __qualname__",
    "tests/cases/repr_holds_itself.py": "a list, a dict or a tuple that holds itself is printed without an end, not as [...]",
}

# The functions the verified inference finds no type for, and what it does not know.
UNTYPED = {
    # (programs of 0.5)
    ("tests/cases/dynamic_class_constants_computed.py", "Knobs.out"): "x, of a method that no call is seen of",
    ("tests/cases/dynamic_declined_by_name.py", "A.__add__"): "its operand, of a method that is called by a name given as text",
    **{("tests/cases/dynamic_held_items.py", f): "the items of a list of ints at first, of ints and floats later" for f in ("Holder.$ov200_row", "Holder.name", "Holder.row", "main")},
    # (a parameter that no call is seen of: a class of the library's or the program's that is made by a value, or not at all)
    **{("tests/cases/dynamic_below_namedtuple.py", f"{c}._make"): "iterable, of a method that no call is seen of" for c in ("Base_0", "Named_3", "Token_2")},
    **{("tests/cases/dynamic_class_called.py", f"{c}.__init__"): "x, of a class that is called as a value" for c in ("Below", "First")},
    ("tests/cases/dynamic_program_graph.py", "Graph.__init__"): "edges, whose tuples the one call gives with an int or a float in them",
    # (a list whose items come later, or are of another type later)
    **{("tests/cases/dynamic_call_for_none.py", f): "the items of self.served, ints at first and strs later" for f in ("Server.serve", "main")},
    **{("tests/cases/dynamic_hints_optional.py", f): "self.items, None or a list made by [None] * n, whose items come later" for f in ("Vector$901.__init__", "Vector$901.put", "Vector.at", "Vector.put")},
    ("tests/cases/dynamic_hints_optional.py", "Tree.rotate"): "x, what a field that starts as None holds later",
    # (the hints of a module in python mode are not read: what the hints told of these is for the later values, or the values' calls, to tell)
    ("tests/cases/dynamic_any_hints.py", "main"): "v.tag, a field that starts as None and is given a list of an int and a str",
    ("tests/cases/dynamic_hints_params.py", "Tree.put"): "the nodes of a tree, whose fields start as None",
    ("tests/cases/dynamic_lists_by_reference.py", "main"): "t.os, a list of None at first, which another function stores an object into",
    ("tests/cases/dynamic_none_kinds.py", "A.__init__"): "m, None in the first call: {} or what a later one gives",
    ("tests/cases/dynamic_none_kinds.py", "rec"): "acc, None in the first call, and a list that it makes itself",
    **{("tests/cases/dynamic_none_params.py", f): "self.s, a list made by [None] * n, whose items come later" for f in ("Vec$901.put", "Vec.put")},
    ("tests/cases/dynamic_none_params.py", "showp"): "x, of a function that is called as a value alone, with the items of a list of None at first",
    ("tests/cases/dynamic_none_places.py", "A.f"): "p, of an abstract method that no call is seen of",
    ("tests/cases/dynamic_none_places.py", "Held.put"): "p, which no call that is seen gives",
    ("tests/cases/dynamic_none_used.py", "until"): "p, an object at first and what its field holds, which may be None, later",
    ("tests/cases/dynamic_same_items.py", "Node.__init__"): "a list of None at first, whose items come later",
    ("tests/cases/dynamic_dict_changed_in_loop.py", "K.__eq__"): "its operand, which a dict gives",
    ("tests/cases/dynamic_hints_functions.py", "Table.remove"): "k, of a method that is called as a value alone",
    ("tests/cases/tables_on_freed_cells.py", "zero_lists"): "lists made by [None] * n and the like, whose items come later",
    **{("tests/cases/dynamic_quick_puts.py", f): "the items of self.items, a list of None at first" for f in ("Room.append", "Room.move", "Room.put", "Room.twice", "names")},
    **{("tests/cases/dynamic_type_copies.py", f): "what a copy that nothing calls any more is given" for f in ("$ov200_flat", "main")},
    **{("tests/cases/none_times_n.py", f): "a list made by [None] * n, whose items come later" for f in ("$init", "tree", "Slots[Node].__init__", "Slots[Node].add", "Slots[int | None].__init__", "Slots[int | None].add", "Slots[int].__init__", "Slots[int].add", "Slots[str].__init__", "Slots[str].add")},
    ("tests/cases/zeros_of_used_memory.py", "main"): "lists made by [None] * n, whose items come later",
    **{("tests/cases/dynamic_index_methods.py", f): "an item of a list of values of several types" for f in ("index_any", "store_any")},
    # (one copy for the types of each call: what the name of the function as written, or a copy that nothing calls any more, is given)
    ("tests/cases/dynamic_int_or_float_more.py", "$ov200_first_over"): "xs, lists of ints and floats",
    **{("tests/cases/dynamic_index_methods.py", f"$ov{n}_anything"): "an item of a list of values of several types" for n in (200, 250)},
    # (operators and iteration that only a library or the runtime calls: the flow of types knows them, no call is seen)
    ("tests/cases/dynamic_abstract_made.py", "Shape.describe"): "what a method and a property that are abstract give",
    ("tests/cases/dynamic_generator_held_sent.py", "shown"): "x, a generator from a list that holds an int too: what its send() gives",
    ("tests/cases/dynamic_number_unions_quick.py", "weights"): "u, a list of ints, then of ints and floats",
    **{("tests/cases/dynamic_number_unions_quick.py", u): "self.things, a list of tuples of objects of two classes" for u in ("Scene.__init__", "Scene.clear")},
    ("tests/cases/dynamic_replaced_methods_of_base.py", "Flat.copy_from"): "other, of a method that every class below replaces: no call gives it",
    ("tests/cases/dynamic_idle_methods.py", "Flat.copy_data_from"): "other, of a method that every class below replaces: no call gives it",
    ("tests/cases/dynamic_translate_once.py", "Counting.__getitem__"): "the character that str.translate() asks its table for",
    ("tests/cases/dynamic_quick_loops.py", "Grid.__setitem__"): "the items of data, a list of None at first",
    ("tests/cases/dynamic_flow_wider.py", "Told.__iadd__"): "its operand",
    ("tests/cases/dynamic_flow_wider.py", "Turns.__next__"): "what it goes over",
    ("tests/cases/flow_function_fields.py", "Task.run"): "what its function takes",
    ("tests/cases/dynamic_bool_in_union.py", "many"): "vs, a *vs that no call is seen to give",
    ("tests/cases/list_display_add.py", "$init"): "no local: a list display",
    ("tests/cases/std_sqlite3_many.py", "$init"): "tuples of narrower items than the type they go to",
    **{("tests/cases/infer_none_defaults.py", u): "a dict that begins as the None of a parameter's default" for u in ("fib", "Tree.__init__")},
    **{("tests/cases/infer_method_values.py", u): "the parameters of a method that is called as a value alone"
       for u in ("Scale.by", "Scale.even", "Scale.both", "Plain.go", "Log.write")},
    ("tests/cases/union_classes.py", "main"): "x, k, fs, err, t",
    ("tests/cases/union_containers_narrowed.py", "main"): "shared, a dict of a type a parameter gives, and print's parts",
    ("tests/cases/std_json.py", "main"): "no local",
    ("tests/cases/bool_values.py", "main"): "the parts of an `or` and an `and` whose value is kept",
    ("tests/cases/declared_types_kept.py", "Grid.reset"): "no local",
    ("tests/cases/std_re_threads.py", "main"): "a comprehension's list",
    ("tests/cases/dict_reversed.py", "$init"): "the iterators of reversed(d)",
    ("tests/cases/std_pprint.py", "main"): "a comprehension's list",
    ("tests/cases/declared_types_kept.py", "Grid.reset"): "a comprehension's list of empty ones, by the field it goes to",
    ("tests/cases/threads_faults.py", "main"): "a comprehension's list",
    ("tests/cases/threads_key_errors.py", "main"): "a comprehension's list",
    ("tests/cases/threads_pop_none.py", "main"): "a comprehension's list",
    ("tests/cases/threads_key_errors.py", "main"): "a comprehension's list",
    ("tests/cases/threads_racefree.py", "main"): "a comprehension's list",
    ("tests/cases/threads_recursion_limit.py", "in_threads"): "a comprehension's list",
    ("tests/cases/threads_recursion_limit.py", "endless_in_threads"): "a comprehension's list",
    ("tests/cases/threads_reads.py", "main"): "a comprehension's list",
    ("tests/cases/threads_reads_dicts.py", "main"): "a comprehension's list",
    ("tests/cases/threads_recursion_limit.py", "in_threads"): "a comprehension's list",
    ("tests/cases/threads_recursion_limit.py", "endless_in_threads"): "a comprehension's list",
    ("tests/cases/list_starred.py", "main"): "the parts of a display with stars",
    ("tests/cases/next_genexp_order.py", "defaults"): "the part of a next() of a generator expression",
    ("tests/cases/none_in_displays.py", "main"): "rows, shapes: None among the items of a display's tuples",
    ("tests/cases/comprehension_none.py", "make"): "a comprehension's list of None, by the type it goes to",
    ("tests/cases/comprehension_none.py", "main"): "a comprehension's list of None, by the type it goes to",
    ("tests/cases/union_fields.py", "deep"): "a local of the compiler's own for a union's part",
    ("tests/cases/sum_objects.py", "$init"): "locals of the compiler's own for a sum() of objects",
    ("tests/cases/threads_racefree_marks.py", "main"): "a comprehension's list",
    **{(f"tests/cases/{f}.py", "_argument"): "a comprehension's list, in subprocess"
       for f in ("os_putenv", "some_systems", "std_subprocess", "std_subprocess_failed", "std_subprocess_timeout", "std_subprocess_types", "threads_children")},
    ("tests/cases/dynamic_raise_value.py", "pick"): "a list display of values of several types, in dynamic code",
    ("tests/cases/dyn_fields_typed.py", "Base.loop"): "n, a parameter no call of the program gives",
    **{("tests/cases/dynamic_types_kept.py", f"smaller[{a}, {b}]"): "the parameters of an instance no call of the program makes"
       for a in ("bool", "float", "int", "str") for b in ("bool", "float", "int", "str")
       if (a, b) not in (("int", "bool"), ("int", "float"), ("str", "str"), ("bool", "int"), ("float", "int"))},
    ("tests/cases/union_methods.py", "kinds"): "k, the results of a union's members",
    ("tests/cases/union_methods.py", "both"): "locals of the compiler's own for a method called on a union",
    ("tests/cases/union_methods.py", "$init"): "locals of the compiler's own for a method called on a union",
    ("tests/cases/log_values.py", "objects"): "locals of the compiler's own for the parts of a call with more names than parameters",
    **{(f"tests/cases/{f}.py", f"RawConfigParser.{m}"): "no local: an empty dict, by the field it goes to"
       for f in ("std_configparser", "dynamic_paths_files") for m in ("add_section", "_read_inner")},
    **{("tests/cases/dynamic_zip_pairs.py", f"same[{a}, {b}]"): "the parameters of an instance no call of the program makes"
       for a, b in (("float", "bytes"), ("float", "int"), ("int", "Odd"), ("int", "bytes"), ("str", "Odd"), ("str", "int"))},
    ("tests/cases/dynamic_none.py", "Box.e2"): "no local: a field that is None to it (NARROWER)",
    **{("tests/cases/dynamic_none_lists.py", u): "a list that starts as [None] * n, which a later store says the rest of"
       for u in ("Cells.fill", "Late.go", "Piles.go", "Piles.pop", "Piles.push", "build", "early")},
    ("tests/cases/none_lists_hinted.py", "f"): "a list that starts as [None] * k, by its hint",
    ("tests/cases/dynamic_recursion_displays.py", "mixed"): "out, a list of ints, of strs and of None",
    ("tests/cases/dynamic_struct_formats.py", "join[tuple[int, int, int]]"): "the parameters of an instance no call of the program makes",
    ("tests/cases/dynamic_callee_keeps.py", "Node.defaulted"): "b, which no call gives: None alone",
    ("tests/cases/dynamic_class_called.py", "churn"): "a list of an int and a str",
    ("tests/cases/dynamic_override_defaults.py", "B.label"): "end, which no call of B's own gives",
    ("tests/cases/dynamic_repr_holds_itself.py", "main"): "lists of an int, then of the object that holds the list",
    **{("tests/cases/dynamic_slots.py", f"f[{c}, str]"): "o, a parameter given objects of five classes" for c in "DEOST"},
    ("tests/cases/flow_none_joins.py", "Node.last"): "node.next, a field that starts as None (NARROWER)",
    ("tests/cases/threads_dynamic_list_store.py", "main"): "a list that starts as [None] * n, which the threads say the rest of",
    ("tests/cases/tuple_wider_items.py", "$init"): "tuples of narrower items than the type they go to",
    **{("tests/expect/dynamic/vars_set_later.py", f"put[{t}]"): "xs, a list of objects of several classes" for t in ("int", "str")},
    ("tests/corpus/std_names_by_text.py", "store"): "o, a parameter given objects of several classes",
    **{("tests/cases/dynamic_index_methods.py", n): "an index's parameters, which what is indexed gives" for n in ('Asked.__getitem__', 'Hidden.__getitem__', 'Hidden.__setitem__', 'Seen.__getitem__', 'Seen.__setitem__', 'Unpacked.__getitem__')},
    ("tests/cases/dynamic_override_stars.py", "A.label"): "end, which no call of A's own gives",
    ("tests/cases/generic_none_is_none.py", "in_closure[C | None]"): "a parameter given None or an object",
    ("tests/cases/dynamic_sort_calls.py", "Rng.choice"): "xs, a parameter that only a call through a value gives",
    ("tests/cases/dynamic_class_unions.py", "colour"): "a tuple of ints and floats, by the hint that the flow of types gave",
    ("tests/cases/dynamic_int_or_float_more.py", "main"): "a local of the compiler's own for a union's part",
    ("tests/cases/dynamic_declined_by_name.py", "M.__lt__"): "its operand, which an order gives",
    ("tests/cases/dynamic_total_ordering.py", "W.__ge__"): "its operand, which an order gives",
    # (what it does not know: a container that a later statement fills, a method that the runtime alone calls)
    ("tests/cases/dynamic_infer_late_sets.py", "LateA.put"): "its parameters or its locals",
    ("tests/cases/dynamic_infer_late_sets.py", "late_d"): "its parameters or its locals",
    ("tests/cases/dynamic_infer_late_sets.py", "late_g"): "its parameters or its locals",
    ("tests/cases/dynamic_iterator_classes.py", "M.__exit__"): "its parameters or its locals",
    ("tests/cases/dynamic_iterator_classes.py", "Swallow.__exit__"): "its parameters or its locals",
    ("tests/cases/infer_below_one_base.py", "mixed"): "its parameters or its locals",
    ("tests/cases/infer_below_one_base.py", "opt"): "its parameters or its locals",
    ("tests/cases/infer_empty_for_optional.py", "main"): "its parameters or its locals",
    ("tests/cases/infer_nested_empties.py", "G.add"): "its parameters or its locals",
    ("tests/cases/infer_nested_empties.py", "adj"): "its parameters or its locals",
    ("tests/cases/infer_nested_empties.py", "buckets"): "its parameters or its locals",
    ("tests/cases/infer_nested_empties.py", "comp"): "its parameters or its locals",
    ("tests/cases/infer_nested_empties.py", "group"): "its parameters or its locals",
    ("tests/cases/infer_nested_empties.py", "h"): "its parameters or its locals",
    # (what it does not know: a container that a later statement fills, a method that the runtime alone calls)
    ("tests/cases/dynamic_abstract_family.py", "Shape.twice"): "its parameters or its locals",
    ("tests/cases/dynamic_method_family_results.py", "Node.put"): "its parameters or its locals",
    ("tests/cases/threads_dynamic_list_store.py", "work (value)"): "its parameters or its locals",
    ("tests/cases/with_no_hints.py", "M.__exit__"): "its parameters or its locals",
    ("tests/cases/with_no_hints.py", "Swallow.__exit__"): "its parameters or its locals",
}


# The functions the verified inference types otherwise than the compiler with their hints there: a display
# in `[x] * n` or inside another display, whose element type the compiler takes from where the list goes (Any
# in dynamic code, an *args of the base class's); and
# `[x]` after `x: int | None = 4`, where a declaration tells the compiler nothing of x; and
# a lambda given where dynamic code takes any, whose result the compiler has as Any, or where a Callable's result
# is a union, which the compiler takes for the lambda's own; and
# a function of dynamic code, one instance for each call's types, whose result the compiler has as Any; and
# one that gives what struct.unpack() does, a tuple of Any, which the compiler has as Any; and
# a field that starts as None (or a list of None), where the functions that store another value are left to the compiler.
DISPLAYS = {# (python mode, whose hints are not read: a field, a parameter or a list that is None at first, of which the compiler sees the later values too)
            ("dynamic_any_hints.py", "Vec.__init__"), *(("dynamic_hints_optional.py", f"{c}.__init__") for c in ("Link", "Tree", "Vector")), ("dynamic_hints_params.py", "Node.__init__"),
            ("dynamic_lists_by_reference.py", "T.__init__"), ("dyn_typed_none.py", "Zoo.__init__"), ("dynamic_none_classes.py", "Base.get"), ("dynamic_none_classes.py", "Below.get"),
            *(("dynamic_none_params.py", f) for f in ("Vec$901.__init__", "Vec$901.first", "Vec.__init__", "Vec.first", "anything", "anything (value)", "more", "more (value)", "show", "show (value)", "showp (value)")),
            ("dynamic_none_places.py", "A.g"), ("dynamic_none_written.py", "Node.__init__"), ("dynamic_none_written.py", "f"),
            # (a dict that is empty at first, whose keys are ints to the verified inference until it sees one: the strs come by another name of it)
            ("dynamic_any_items.py", "Bag.__init__"), ("dynamic_any_items.py", "Bag.names"),
            # (a list of ints that is given a str; a display that goes where the compiler has Anys; a function or None, called with either; a result
            # that is an Any to the compiler)
            ("dynamic_any_items.py", "mixed"), ("dynamic_none_kinds.py", "$init"), ("any_callable_args.py", "maybe"), ("any_callable_args.py", "maybe (value)"),
            ("dynamic_none_uses.py", "call"), ("dynamic_none_uses.py", "mk"), ("type_is_dynamic.py", "of_values[W]"),
            # (programs of 0.5, each of a kind below: a copy of a function for the types of a call, a list whose later items are of another type, a
            # field that starts as None, a tuple of Anys where the compiler has an Any)
            # (the compiler has an Any, or None and a class below too, for what a lambda, a method or a field gives)
            *((f"dynamic_{f}.py", n) for f in ("early_calls", "none_hints", "none_places", "none_returned", "none_uses", "none_written") for n in ("lambda", "lambda (value)")),
            ("dynamic_computed_reach.py", "lambda (value)"), ("dynamic_none_used.py", "lambda (value)"), ("dynamic_except_computed.py", "lambda"),
            ("dynamic_none_returned.py", "P.__init__"), *(("dynamic_narrower_override.py", u) for u in ("B.fn", "Task.__init__", "Task.fn")),
            # (list displays: one whose later items are of another type, lists in a tuple, those of argparse and difflib)
            ("dynamic_call_for_none.py", "Server.__init__"), ("dynamic_tuple_of_lists.py", "h"), ("dynamic_tuple_of_lists.py", "i"),
            *((f"dynamic_argparse_{f}.py", u) for f in ("changed", "given", "types") for u in ("HtmlDiff._convert_flags", "SequenceMatcher._SequenceMatcher__chain_b", "consume_optional (value)")),
            ("dynamic_computed_names_apart.py", "lambda (value)"), ("dynamic_constant_branches.py", "$ov200_read"), ("dynamic_constant_branches.py", "$ov250_read"),
            ("dynamic_held_items.py", "Holder.__init__"), ("dynamic_held_items.py", "Holder.fill"), ("dynamic_none.py", "Box.__init__"),
            ("dynamic_quick_puts.py", "Room.__init__"), ("dynamic_struct_known.py", "H.f"),
            *(("dynamic_argparse_classes.py", u) for u in ("HtmlDiff._convert_flags", "SequenceMatcher._SequenceMatcher__chain_b", "consume_optional (value)")),
            # (list displays: of values of several types, and of tuples of narrower items than the hint of the list they go to)
            ("dynamic_genexp_stop.py", "lambda"), *(("dynamic_tagged_records.py", f) for f in ("mixed", "one", "ops")),
            *(("std_wsgiref.py", f) for f in ("app", "handler", "lambda (value)")),
            # (copies for the types of each call; a list of None or of nothing, stored into later)
            ("dynamic_common_paths.py", "lambda (value)"), ("dynamic_pickle_objects.py", "lambda (value)"), ("dynamic_type_copies.py", "counted"),
            *((f"{f}.py", "SequenceMatcher._SequenceMatcher__chain_b") for f in ("dynamic_flow_namespace_by_name", "std_difflib", "std_difflib_bytes", "std_difflib_random")),
            ("exception_late_parts.py", "$init"), ("dynamic_next_genexp.py", "T.$ov200_find"), ("std_difflib_random.py", "HtmlDiff._convert_flags"), ("dynamic_bare_local.py", "lambda (value)"),
            ("dynamic_typed_list_changes.py", "$ov200_change"), ("dynamic_typed_list_changes.py", "$ov250_change"),
            ("dynamic_star_calls.py", "$init"), ("dynamic_tuples_put.py", "main"),
            # (the flow of types sees what the calls and the paths give; the verified inference the first of it, or nothing)
            # (sum() from a start of another type; what a base's method gives, which every class below replaces; lambdas whose holder gives an Any)
            ("dynamic_sum_start.py", "total[float]"), ("dynamic_replaced_methods_of_base.py", "Flat.__getitem__"),
            *((f"dynamic_{f}.py", n) for f in ("collections_int_float",) for n in ("lambda", "lambda (value)")),
            ("dynamic_enum_isinstance.py", "e"),   # (the base that the first two of its values have)
            ("dynamic_method_family_results.py", "Node.value"), ("dynamic_method_family_results.py", "Text.value"), ("recursion_defaults.py", "Walk.go"), ("threads_dynamic_list_store.py", "work"),
            # (the flow of types sees what the calls and the paths give; the verified inference the first of it, or nothing)
            ("dynamic_dict_other_keys.py", "lambda (value)"), ("dynamic_infer_late_sets.py", "LateA.__init__"), ("dynamic_optional_text_raises.py", "g"), ("dynamic_optional_text_raises.py", "g (value)"), ("dynamic_quick_functions.py", "lambda"), ("dynamic_quick_functions.py", "lambda (value)"), ("dynamic_struct_scopes.py", "n"), ("dynamic_struct_scopes.py", "o"), ("dynamic_struct_scopes.py", "p"), ("dynamic_tuple_identity.py", "same"), ("dynamic_unassigned_globals.py", "lambda (value)"),
            # (a lambda that a name or a parameter of the program's holds has its types; its result is an Any where the holder gives one)
            *((f"dynamic_{f}.py", "lambda") for f in ("bytes_errors", "early_reads", "exception_texts", "own_names", "replaced_methods", "slice_objects", "special_results")),
            ("dynamic_quick_functions.py", "lambda"), ("dynamic_quick_functions.py", "lambda (value)"),
            ("dynamic_unicode_errors.py", "lambda"), ("dynamic_unicode_errors.py", "lambda (value)"),
            # (called through a name that another function has too, which gives None)
            ("dynamic_optional_text_raises.py", "f"), ("dynamic_optional_text_raises.py", "f (value)"),
            ("dynamic_log_enums.py", "same[Any]"), ("dynamic_object_identity.py", "f"),
            ("dynamic_array_ops.py", "lambda (value)"), ("dynamic_decorated_attributes.py", "lambda (value)"), ("dynamic_unbound_called.py", "lambda (value)"),
            ("dynamic_ids.py", "objects"), ("dynamic_genexp_reads.py", "lambda (value)"), ("log_values.py", "cycles"), ("dyn_compressed_files.py", "lambda (value)"), ("dynamic_array_ops.py", "lambda (value)"), ("os_pread.py", "lambda (value)"), ("dynamic_list_of_tuples.py", "tup"),
            ("memoryview_bytes.py", "lambda (value)"), ("std_ssl.py", "lambda (value)"), ("memoryview_cast.py", "lambda (value)"), ("std_mmap.py", "lambda (value)"), ("mmap_unix.py", "lambda (value)"),
            ("struct_memoryview.py", "lambda (value)"), ("dynamic_types_kept.py", "smaller[str, str]"), ("dynamic_raise_value.py", "$init"),
            ("recursion_defaults.py", "through"), ("recursion_defaults.py", "Steps.by_name"),   # (None, the one value acc and o have; the compiler has Any)
            ("dynamic_deque_items.py", "Q.__init__"),
            ("dynamic_deque_values.py", "lambda (value)"), ("dynamic_re_values.py", "lambda (value)"), ("dynamic_paths_files.py", "lambda (value)"),
            ("star_args_derived.py", "main"), ("dynamic_bytes_errors.py", "lambda (value)"), ("std_difflib.py", "HtmlDiff._convert_flags"),
            ("std_difflib_bytes.py", "HtmlDiff._convert_flags"),
            ("narrowed_by_assignment_tests.py", "lam"),
            ("dynamic_bytes_errors.py", "lambda (value)"), ("star_args_derived.py", "main"),
            ("dynamic_equal_raises.py", "lambda (value)"), ("dynamic_genexp_stop.py", "lambda (value)"),
            ("dynamic_bytes_objects.py", "lambda (value)"), ("dynamic_math_log.py", "main"), ("dynamic_namedtuple.py", "lambda (value)"),
            ("dynamic_namedtuple_values.py", "lambda (value)"), ("dynamic_special_results.py", "lambda (value)"),
            *((f"{f}.py", "lambda (value)") for f in ("dynamic_below_builtin_names", "dynamic_below_list_dict", "dynamic_class_attributes_over", "dynamic_except_computed", "dynamic_functools_wraps", "dynamic_own_names", "dynamic_slice_objects", "dynamic_stdout_assigned", "dynamic_class_scope", "dynamic_replaced_methods", "dynamic_struct_formats", "dynamic_top_lambdas")),
            ("dynamic_top_lambdas.py", "lambda"), ("dynamic_namedtuple_asdict.py", "f"),
            ("dynamic_abstract_made.py", "Shape.area"), ("dynamic_abstract_made.py", "Shape.name"), *(("dynamic_copy_shapes.py", u) for u in ("circles", "others", "shared")), ("dynamic_quick_loops.py", "Grid.__init__"), ("dynamic_quick_loops.py", "Rows.__init__"), ("dynamic_shadowed_builtins.py", "Shape.area"), ("dynamic_struct_formats.py", "$init"), 
            *(("dynamic_struct_known.py", u) for u in ("H.g", "R.go", "again", "mixed")),
            *(("dynamic_struct_scopes.py", u) for u in ("C.r", "Q.go", "R.go", "g", "h", "inner (value)", "m", "rd")),
            *(("dynamic_struct_unset.py", u) for u in ("T.take", "U.go", "field", "field (value)", "g", "g1", "g2", "g3", "rd", "s", "use")),
            # (objects of several classes, or several types, whose union no hint of the program names)
            ("dyn_exception_attributes.py", "of_the_base"),
            # (a list of int | float, by the hint that the flow of types gave its name; a field of None alone, an Any there; what a field
            # that starts as None holds past an `xs +=`)
            ("dynamic_none_updates.py", "B3.go"),
            # (o, given a None that the flow of types saw and no call the verified inference sees)
            ("dynamic_class_answers.py", "lambda (value)"),
            ("dynamic_import_dataclasses.py", "S.f"),   # (an abstract method's `...`, None: the compiler has its override's int)
            ("dynamic_none.py", "Item.__init__"),
            *(("dynamic_none_lists.py", u) for u in ("Cells.__init__", "Late.__init__", "Piles.__init__", "leaf")),
            *((f"{f}.py", "lambda (value)") for f in ("dyn_typed_dict_reads", "dynamic_any_at_one_place", "dynamic_early_reads", "dynamic_exception_texts",
                                                     "dynamic_set_looked_for", "std_names_by_text")),
            # (a list display of ints, of strs or of objects that goes where the compiler has Anys)
            ("dynamic_list_items_stored.py", "main"), ("dynamic_list_items_stored.py", "tree"),
            ("dynamic_list_of_tuples.py", "nested"), ("dynamic_recursion_displays.py", "$init"),
            ("dynamic_pickle_plain.py", "$init"), ("dynamic_below_list_field.py", "lambda (value)"), ("dynamic_pickle_pickler.py", "lambda (value)"),
            *(("exception_own_attributes.py", u) for u in ("Early.__init__", "Field.__init__", "outside")),
            # (abstract methods and the defaults of a base, None: the compiler has what the overrides give)
            ("dynamic_abstract_family.py", "Shape.area"),
            ("dynamic_methods_give_family.py", "Value.as_object"),
            # (what a later store, or another call, makes wider)
            ("dynamic_callee_keeps.py", "Holder.__init__"), 
            ("dynamic_repr_holds_itself.py", "Nested.__init__"),
            ("flow_none_joins.py", "Node.__init__"),
            ("dynamic_flow_namespace_by_name.py", "HtmlDiff._convert_flags"), ("dynamic_flow_namespace_by_name.py", "consume_optional (value)")}


def formal(exe: Path, command: str, f: Path | str, cwd: Path | None = None, *options: str) -> subprocess.CompletedProcess:
    return subprocess.run([str(exe), command, str(f), *options], capture_output=True, text=True, cwd=cwd)


def check(exe: Path, f: Path) -> subprocess.CompletedProcess:
    return formal(exe, "check", f)


def infer_check(exe: Path, f: Path) -> subprocess.CompletedProcess:
    """Inference proved sound in Rocq against the compiler's types."""
    return formal(exe, "infer", f)


def died(r: subprocess.CompletedProcess) -> bool:
    """The run ended by a signal or an OCaml exception, and not with an answer (0 or 1)."""
    return r.returncode not in (0, 1) or "Fatal error: exception" in r.stderr


def inferred_counts(r: subprocess.CompletedProcess) -> tuple[int, int, int]:
    """(functions inferred the same, of them with holes to infer, of those with no part typed by
    the compiler) of a `snakehead-formal infer` run."""
    m = re.search(r"formal inference: (\d+) the same \((\d+) with holes inferred, (\d+) of them with no part typed by the compiler\)", r.stdout)
    return (int(m.group(1)), int(m.group(2)), int(m.group(3))) if m else (0, 0, 0)


def program_env(f: Path) -> dict[str, str]:
    """The environment variables a program's leading comment lines set, for both runs, as
    tests/corpus_test.py (`# env: NAME=VALUE ...`) and tests/expect_test.py (`# expect-env:
    NAME=VALUE`) run it: SNAKEHEAD_MAX_WORKERS=0 runs jobs at their submit."""
    out: dict[str, str] = {}
    for line in f.read_text(encoding="utf-8").splitlines():
        if not line.startswith("#"):
            break
        m = re.match(r"# (?:env|expect-env): (.+)$", line)
        if m:
            for item in m.group(1).split():
                name, _, value = item.partition("=")
                out[name] = value
    return out


def interp(exe: Path, f: Path, *options: str) -> subprocess.CompletedProcess:
    """snakehead-formal interp's run of f. A program the interpreter does not run alone that calls a
    host's C++ (a stub beside it) runs replaying the host: the compiled program, built by
    `snakehead-formal build`, writes what crosses the host boundary, and the interpreter takes the host's
    part from it (its run then carries the compiled program's output and exit status)."""
    r = subprocess.run([str(exe), "interp", str(f), *options], capture_output=True, text=True, timeout=120,
                       env={**os.environ, "SNAKEHEAD_HASH_SEED": "0", **program_env(f)}, encoding="utf-8", errors="replace")
    if r.returncode == 2 and not options and any(f.parent.glob("*.stubgen.py")):
        return replayed(exe, f) or r
    return r


def replayed(exe: Path, f: Path) -> subprocess.CompletedProcess | None:
    env = {**os.environ, "SNAKEHEAD_HASH_SEED": "0", **program_env(f)}
    with tempfile.TemporaryDirectory() as out:
        b = subprocess.run([str(exe), "build", str(f), "--modules", "-o", out],
                           capture_output=True, text=True, timeout=600, cwd=f.parent)
        if b.returncode != 0:
            return None
        program = b.stdout.strip().splitlines()[-1]
        trace = str(Path(out) / "host.trace")
        c = subprocess.run([program], capture_output=True, text=True, timeout=600, cwd=f.parent,
                           env={**env, "SNAKEHEAD_HOST_TRACE": trace}, encoding="utf-8", errors="replace")
        r = subprocess.run([str(exe), "interp", str(f)], capture_output=True, text=True, timeout=120,
                           env={**env, "SNAKEHEAD_INTERP_REPLAY": trace}, encoding="utf-8", errors="replace")
    r.compiled = (c.stdout.replace("\r\n", "\n"), c.returncode)  # type: ignore[attr-defined]
    return r


def expect_header(f: Path, key: str) -> str | None:
    """A tests/expect program's `# KEY: TEXT` header line (tests/expect_test.py's)."""
    for line in f.read_text(encoding="utf-8").splitlines():
        if not line.startswith("#"):
            break
        if line.startswith(f"# {key}: "):
            return line[len(key) + 4:]
    return None


def stops_as_expected(r: subprocess.CompletedProcess, f: Path, snakehead: Path) -> bool:
    """The interpreter's run r stops as f's `# expect:` line says the compiled program stops, and
    as the compiled program (`snakehead run`): its output and exit status."""
    if f.parent.parent != ROOT / "tests" / "expect":
        return False
    expected, expected_not = expect_header(f, "expect"), expect_header(f, "expect-not")
    if expected is None or r.returncode == 0 or expected not in r.stderr or (expected_not is not None and expected_not in r.stderr):
        return False
    if hasattr(r, "compiled"):   # replayed: the compiled program has run
        return r.compiled == (r.stdout, r.returncode)
    with tempfile.TemporaryDirectory() as out:
        b = subprocess.run([str(snakehead), "build", str(f), "--build-dir", out], capture_output=True, text=True, timeout=600)
        if b.returncode != 0:
            return False
        exe = b.stdout.strip().splitlines()[-1]
        c = subprocess.run([exe], capture_output=True, text=True, timeout=600, cwd=f.parent,
                           env={**os.environ, "SNAKEHEAD_HASH_SEED": "0", **program_env(f)}, encoding="utf-8", errors="replace")
    return (c.stdout.replace("\r\n", "\n"), c.returncode) == (r.stdout, r.returncode)


def oracle(r: subprocess.CompletedProcess, python: str, f: Path, snakehead: Path) -> tuple[str, str | None]:
    """("cpython" or "expect", None) when the verified interpreter (its run r) agrees with CPython
    on f, or stops as f's `# expect:` line says; else ("", how they differ)."""
    if r.returncode < 0 and r.returncode != -signal.SIGINT or "Fatal error: exception" in r.stderr:
        return ("", f"interp died (exit {r.returncode}):\n{r.stderr}")
    # CPython runs the program with the snakehead shim, as tests/corpus_test.py does
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat"), "PYTHONHASHSEED": "0", **program_env(f)}
    c = subprocess.run([python, str(f)], capture_output=True, text=True, timeout=120, cwd=f.parent, env=env,
                       encoding="utf-8", errors="replace")
    if (r.stdout, r.returncode) == (c.stdout, c.returncode):
        return ("cpython", None)
    if stops_as_expected(r, f, snakehead):
        return ("expect", None)
    return ("", f"interp (exit {r.returncode}):\n{r.stdout}{r.stderr}"
                f"CPython (exit {c.returncode}):\n{c.stdout}{c.stderr}")


def differs(r: subprocess.CompletedProcess, python: str, f: Path, snakehead: Path) -> str | None:
    """None when the verified interpreter (its run r) agrees with CPython on f, or with its
    `# expect:` line; else how they differ."""
    return oracle(r, python, f, snakehead)[1]


def relations(snakehead: Path, exe: Path, f: Path) -> tuple[Counter[tuple[str, str, str]], Counter[str], str]:
    """The places where the compiler leaves a check out by relations between values: how many of each kind are
    claimed and proven, with ints of each size; those not proven, without where they are in the file (of a fixed
    size, those there are more of than with ints of any size); and what to print, where it fails."""
    n: Counter[tuple[str, str, str]] = Counter()
    left: Counter[str] = Counter()
    for mode, options in MODES.items():
        r = formal(exe, "relations", f, None, *options)
        if died(r) or r.returncode not in (0, 1) or (r.returncode == 1 and ": error: " not in r.stderr):
            return n, left, f"FAIL {f.relative_to(ROOT)}: relations {mode} (exit {r.returncode})\n{r.stderr}{r.stdout}"
        if r.returncode == 1:   # (not a program: with ints of any size it must be one the compiler rejects too)
            if not mode and subprocess.run([str(snakehead), "check", "-X", "no-ast-compare", str(f)], capture_output=True, text=True).returncode != 1:
                return n, left, f"FAIL {f.relative_to(ROOT)}: relations stops on what the compiler takes\n{r.stderr}"
            continue
        for kind, proven, claimed in re.findall(r"^relations: (.*): (\d+) of (\d+) proven$", r.stdout, re.M):
            n[mode, kind, "proven"] += int(proven)
            n[mode, kind, "claimed"] += int(claimed)
        n[mode, "", "programs"] += 1
        here = Counter(re.sub(r":\d+:\d+: not proven: ", ": ", x) for x in re.findall(r"^.*:\d+:\d+: not proven: .*$", r.stdout, re.M))
        if "relations: a program with threads is not checked" in r.stdout:
            n[mode, "", "threads"] += 1
            here["a program with threads, not checked"] += 1
        if mode:
            here -= Counter({x: k for x, k in left.items() if not x.startswith("--int")})
        for x, k in here.items():
            left[f"{mode} {x}".strip()] += k
    return n, left, ""


def relations_listed() -> dict[str, Counter[str]]:
    """What RELATIONS has, by program."""
    out: dict[str, Counter[str]] = {}
    at: Counter[str] = Counter()
    for line in RELATIONS.read_text(encoding="utf-8").splitlines() if RELATIONS.exists() else []:
        if line.startswith("#"):
            continue
        if not line.startswith("  "):
            at = out[line.removesuffix(":")] = Counter()
        elif m := re.fullmatch(r"  (.*?)(?: \(x(\d+)\))?", line):
            at[m.group(1)] = int(m.group(2) or 1)
    return out


def relations_table(head: list[str]) -> str:
    """README's table of what RELATIONS says at its head."""
    rows = [re.fullmatch(r"# (.*?): (.*)", h) for h in head]
    return "".join(["| | proven, ints of any size | `--int 64` | `--int 32` |\n|---|---|---|---|\n",
                    *(f"| {KINDS.get(m.group(1), m.group(1))} | {' | '.join(m.group(2).split('; '))} |\n" for m in rows if m)])


def relations_head(n: Counter[tuple[str, str, str]]) -> list[str]:
    said = [f"# {kind}: " + "; ".join(f"{n[mode, kind, 'proven']} of {n[mode, kind, 'claimed']}" if n[mode, kind, "claimed"] else "none claimed" for mode in MODES) for kind in KINDS]
    return said + ["# programs with threads, not checked: " + "; ".join(f"{n[mode, '', 'threads']} of {n[mode, '', 'programs']}" for mode in MODES)]


def relations_readme(update: bool) -> int:
    """README's table is what RELATIONS says: the two files, no program."""
    table = relations_table([x for x in RELATIONS.read_text(encoding="utf-8").splitlines() if x.startswith("# ")])
    text = README.read_text(encoding="utf-8")
    now, found = re.subn(r"(<!-- relations: written by tests/formal_test\.py --corpus --update -->\n).*?(<!-- /relations -->)",
                         lambda m: m.group(1) + table + m.group(2), text, flags=re.S)
    if found != 1:
        print("FAIL formal/README.md has no table of the relations")
        return 1
    if update:
        README.write_text(now, encoding="utf-8", newline="\n")
    elif now != text:
        print(f"FAIL formal/README.md: its table of the relations is not what {RELATIONS.relative_to(ROOT).as_posix()} says (--corpus --update writes both)\n{table}")
        return 1
    return 0


def relations_corpus(snakehead: Path, exe: Path, corpus: list[Path], jobs: int, update: bool) -> int:
    failed = 0
    known = {} if update else relations_listed()
    n: Counter[tuple[str, str, str]] = Counter()
    lines: list[str] = []
    new = 0
    with ThreadPoolExecutor(jobs) as pool:
        for f, (c, left, out) in zip(corpus, pool.map(lambda f: relations(snakehead, exe, f), corpus)):
            at = f.relative_to(ROOT).as_posix()
            n += c
            if out:
                print(out, end="")
                failed += 1
                continue
            lines += [f"{at}:", *(f"  {x}" + (f" (x{k})" if k > 1 else "") for x, k in sorted(left.items()))]
            if update:
                continue
            if at not in known:
                new += 1
                print("".join(f"NEW  {at}: not proven: {x}\n" for x in sorted(left.elements())), end="")
                continue
            if lost := left - known[at]:
                print(f"FAIL {at}: relations not proven any more, or new and not proven (--corpus --update, where that is meant): " + ", ".join(sorted(lost.elements())))
                failed += 1
            if found := known[at] - left:
                print(f"NOTE {at}: relations no more unproven: " + ", ".join(sorted(found.elements())))
    head = relations_head(n)
    if update and not failed:
        RELATIONS.write_text("".join(f"{x}\n" for x in head + lines), encoding="utf-8", newline="\n")
    if new:
        print(f"{new} programs not in {RELATIONS.relative_to(ROOT).as_posix()} yet (--corpus --update lists them)")
    print(f"relations between values, proven of those the compiler leaves a check out by, with ints of any size; {'; '.join(list(MODES)[1:])}:\n" + "\n".join(x.replace("# ", "  ") for x in head))
    return failed + relations_readme(update)


def relations_control(exe: Path, update: bool) -> int:
    """Every claim of tests/formal/relations.py made narrower by one, at the low end and at the high one: those the walk
    proves all the same are the ones that hold so. With every function said to change no length, it proves nothing."""
    f = ROOT / "tests" / "formal" / "relations.py"
    got = ""
    for options in ([], ["--narrower", "low"], ["--narrower", "high"], ["--extras"], ["--keep-all"]):
        for mode in MODES.values():
            r = formal(exe, "relations", f, None, *options, *mode)
            if r.returncode != 0:
                print(f"FAIL {f.name}: relations {' '.join(options + mode)}\n{r.stderr}{r.stdout}")
                return 1
            got += f"== {' '.join(options + mode)}".rstrip() + "\n" + "".join(line + "\n" for line in r.stdout.splitlines())
    # check says verified only where the walk proves it
    claims = ROOT / "tests" / "cases" / "relations_claims.py"
    for options, said in ([], "raise sets: 5 verified, 6 given"), (["--keep-all"], "raise sets: 0 verified, 11 given"):
        r = formal(exe, "check", claims, None, *options)
        if r.returncode != 0 or said not in r.stdout:
            print(f"FAIL {claims.name}: check {' '.join(options)} does not say {said}\n{r.stderr}{r.stdout}")
            return 1
    expected = f.with_suffix(".claims.txt")
    if update:
        expected.write_text(got, encoding="utf-8", newline="\n")
    elif got != expected.read_text(encoding="utf-8"):
        print(f"FAIL the relations' claims made narrower by one: not as {expected.relative_to(ROOT).as_posix()}\n{got}")
        return 1
    return 0


def verified_infer(exe: Path, update: bool) -> int:
    """`snakehead-formal types` on the programs of tests/infer (written without hints): what it says
    against tests/formal/verified_infer.txt; none may stop."""
    got = ""
    for f in sorted((ROOT / "tests" / "infer").glob("*.py")):
        r = formal(exe, "types", f.relative_to(ROOT), ROOT)
        lines = r.stdout.splitlines() + [l for l in r.stderr.splitlines() if ": error: " in l]
        got += f"{f.name}: exit {r.returncode}\n" + "".join("  " + l.replace("\\", "/") + "\n" for l in lines)
    expected = ROOT / "tests" / "formal" / "verified_infer.txt"
    # every program of tests/infer is typed (even with --update, which must not take a stop in)
    if re.search(r": exit (?!0$)", got, re.M):
        print(f"FAIL snakehead-formal types stops on a program of tests/infer\n{got}")
        return 1
    if update:
        expected.write_text(got, encoding="utf-8", newline="\n")
        return 0
    if got != expected.read_text(encoding="utf-8"):
        print(f"FAIL snakehead-formal types on tests/infer\n{got}")
        return 1
    print("snakehead-formal types on tests/infer as expected")
    return 0


def mutations(exe: Path, update: bool) -> int:
    """`snakehead-formal mutate` on tests/formal: what check refuses of the compiler's claims made
    wrong, against tests/formal/mutations.txt."""
    programs = sorted((ROOT / "tests" / "formal").glob("*.py"))
    with ThreadPoolExecutor(os.cpu_count() or 1) as pool:
        runs = list(pool.map(lambda f: formal(exe, "mutate", f), programs))
    total: dict[str, list[int]] = {}
    silent = []
    for f, r in zip(programs, runs):
        if r.returncode != 0:
            print(f"FAIL {f.name}: mutate\n{r.stdout}{r.stderr}")
            return 1
        for kind, *counts in re.findall(r"^(.+): (\d+) refused, (\d+) silent, (\d+) of no effect$", r.stdout, re.M):
            total[kind] = [a + int(b) for a, b in zip(total.get(kind, [0, 0, 0]), counts)]
        silent += [f"{f.name}: {m}\n" for m in re.findall(r"^silent: (.*)$", r.stdout, re.M)]
    got = "".join(f"{k}: {a} refused, {b} silent, {c} of no effect\n" for k, (a, b, c) in total.items()) + "".join(silent)
    expected = ROOT / "tests" / "formal" / "mutations.txt"
    if update:
        expected.write_text(got, encoding="utf-8", newline="\n")
    elif got != expected.read_text(encoding="utf-8"):
        print(f"FAIL the compiler's claims made wrong, one at a time: not as tests/formal/mutations.txt\n{got}")
        return 1
    return 0


def forgotten(exe: Path, programs: list[Path]) -> int:
    """The control of the check of the type parameters' classes (formal/param_classes.ml): each class and each generated
    method that an instance of generic code needs, taken from what the compiler keeps, is refused; and there are some of each kind."""
    kinds: Counter[str] = Counter()
    failed = 0
    for f in programs:
        r = formal(exe, "forget", f)
        lines = re.findall(r"^(\w+) .*: (refused|PASSES)$", r.stdout, re.M)
        if died(r) or r.returncode != 0 or len(lines) != len(r.stdout.splitlines()) or any(how != "refused" for _, how in lines):
            print(f"FAIL {f.name}: forget (exit {r.returncode})\n{r.stderr}{r.stdout}")
            failed += 1
        kinds.update(kind for kind, _ in lines)
    if missing := {"known", "compared", "hashed", "printed", "ordered", "lt_"} - set(kinds):
        print(f"FAIL the classes of type parameters: nothing taken away of {', '.join(sorted(missing))}")
        failed += 1
    return failed


def controls(exe: Path, update: bool) -> int:
    """The checks refuse what is wrong: every range of the compiler's narrower by one at one end, with
    big integers and with ints of 64 and of 32 bits (but where its own is wider than the rules', as many as WIDER says); a
    raise set that leaves out a class the function itself raises, beside an opaque part; parameters
    said to be lent that a function keeps."""
    failed = 0
    programs = sorted((ROOT / "tests" / "formal").glob("*.py")) + sorted((ROOT / "tests" / "ranges").glob("*.py"))
    for mode in ([], ["--int", "64"], ["--int", "32"]):
        total: Counter[str] = Counter()
        for f in programs:
            r = formal(exe, "narrow", f, None, *mode)
            if mode and r.returncode == 1 and "integer literal beyond" in r.stderr:   # (no program of ints of that size)
                continue
            m = re.search(r"^ranges narrower by one: (\d+) of (\d+) ends of locals refused, (\d+) of (\d+) ends of expressions$", r.stdout, re.M)
            if died(r) or not m:
                print(f"FAIL {f.name}: narrow {' '.join(mode)}\n{r.stdout}{r.stderr}")
                failed += 1
                continue
            a, b, c, d = map(int, m.groups())
            total.update(locals=b, expressions=d)
            if b - a > WIDER.get((f.name, bool(mode)), 0) or d - c > WIDER_EXPRESSIONS.get(f.name, 0):
                print(f"FAIL {f.name} {' '.join(mode)}: a range narrower by one passes: {m.group(0)}")
                failed += 1
        if total["locals"] < 130 or total["expressions"] < 1500:
            print(f"FAIL ranges narrower by one: only {dict(total)} tried")
            failed += 1
    failed += mutations(exe, update) + relations_control(exe, update) + forgotten(exe, programs) + held_against(exe) + fields_narrower(exe)
    own = ROOT / "tests" / "formal" / "own_claims.py"
    generators = ROOT / "tests" / "formal" / "generic_generators.py"
    for program, options, line in ((own, ["--forget-raise", "ValueError"], "check: accepted with 1 opaque part, but RAISES ValueError beyond"),
                                   (own, ["--lend-all"], "stored: accepted with 1 opaque part, raise set verified given the compiler's for opaque parts, and a FRAME OBJECT MAY ESCAPE"),
                                   (own, ["--wrong-yield"], "halves: REJECTED"),
                                   (generators, ["--wrong-yield"], "evens: REJECTED")):
        r = formal(exe, "check", program, None, *options)
        if r.returncode != 1 or line not in r.stdout:
            print(f"FAIL {program.name}: check {' '.join(options)} passes (exit {r.returncode})\n{r.stdout}{r.stderr}")
            failed += 1
    if not failed:
        print("the controls are refused: ranges, of locals and of fields, and relations narrower by one, a raise left out, parameters said to be lent, a yield of another type, a class held by value that must be an object")
    return failed


# Of tests/cases/value_classes_kept.py: the classes of which a value shows nothing (one that is a value as it is, one kept without
# need, and those with a field that is no value), and those that are not of the shape, which --hold cannot force
NOTHING_SHOWN = {"Holds", "Typed", "Made", "Text"}
NOT_OF_THE_SHAPE = {"Named", "Below", "Self1"}
# Those whose own __eq__ may say that an object is not equal to itself: no class with such a one is ever a value (semantic/own_eq.ml)
NEVER_A_VALUE = {"NeverIn", "NeverIndex", "NeverCount", "NeverRemoved", "NeverKey", "NeverMember", "NeverList", "NeverTuple"}


# The fields' and parameters' ends that pass narrower by one: the range found is wider than the rules need
WIDER_FIELDS = {
    "claims.py": ["Body.steps held high", "Body.steps settled high"],
}


def fields_narrower(exe: Path) -> int:
    """The control of the check of the int fields' ranges: each range narrower by one at an end is refused."""
    failed = ends = 0
    for f in sorted((ROOT / "tests" / "cases").glob("field_*.py")) + [ROOT / "tests" / "cases" / "claims.py"]:
        r = formal(exe, "narrow-fields", f)
        m = re.search(r"^field ranges narrower by one: (\d+) of (\d+) ends refused$", r.stdout, re.M)
        passes = re.findall(r"^passes: (.*)$", r.stdout, re.M)
        if died(r) or r.returncode != 0 or passes != WIDER_FIELDS.get(f.name, []):
            print(f"FAIL {f.name}: narrow-fields (exit {r.returncode})\n{r.stderr}{r.stdout}")
            failed += 1
        ends += int(m.group(2)) if m else 0
    if ends < 40:
        print(f"FAIL the fields' ranges narrower by one: only {ends} ends tried")
        failed += 1
    return failed


def fields_in_range(exe: Path, f: Path) -> tuple[Counter[str], str]:
    """The int fields that a build holds as machine integers: each store into one stays in its range."""
    n: Counter[str] = Counter()
    r = formal(exe, "fields", f, None, "--values")
    if m := re.search(r"^int fields: (\d+) with a range, (\d+) counters?; (\d+) functions? with (\d+) stores?$", r.stdout, re.M):
        n.update(field_programs=1, fields=int(m[1]), counters=int(m[2]), field_bodies=int(m[3]), field_stores=int(m[4]))
    if m := re.search(r"^int fields: (\d+) functions? that reads? one with an assignment", r.stdout, re.M):
        n["field_not"] = int(m[1])
    if died(r) or r.returncode != 0:
        n["failed"] = 1
        return n, f"FAIL {f.relative_to(ROOT).as_posix()}: the int fields (exit {r.returncode})\n{r.stderr}{r.stdout}"
    return n, ""


def held_against(exe: Path) -> int:
    """The control of the classes held by value: each class that must stay an object, held by value all the same, is refused by
    the second check or makes the interpreter print something else."""
    f = ROOT / "tests" / "cases" / "value_classes_kept.py"
    plain = interp(exe, f)
    nothing = set()
    failed = 0
    for c in re.findall(r"^class (\w+)", f.read_text(encoding="utf-8"), re.M):
        r = interp(exe, f, "--hold", c)
        if r.returncode not in (0, 1) or "Fatal error" in r.stderr:
            print(f"FAIL {f.name}: interp --hold {c} (exit {r.returncode})\n{r.stdout}{r.stderr}")
            failed += 1
        elif (r.stdout, r.returncode) == (plain.stdout, plain.returncode):
            nothing.add(c)
    if plain.returncode != 0 or nothing != NOTHING_SHOWN | NOT_OF_THE_SHAPE | NEVER_A_VALUE:
        print(f"FAIL {f.name}: held by value, these classes show nothing: {', '.join(sorted(nothing))} (NOTHING_SHOWN, NOT_OF_THE_SHAPE, NEVER_A_VALUE)")
        failed += 1
    return failed


# How many programs the interpreter runs as they are written and not rewritten (a form of src/opt's it does
# not know): each is a NOTE, more than this fails. Teach interp.ml the form, or say the number here.
REWRITTEN_NOT_RUN = 0

# What the check says of a claim that does not hold
BROKEN = (": REJECTED", "but RAISES", "FRAME OBJECT", "A FIELD MAY", "AN OBJECT MAY", "AN INT ", "beyond the compiler's word",
          "A CLASS OF A TYPE PARAMETER", "OF A TYPE PARAMETER'S CLASS")


# Generic functions that the verified checker refuses as they are written, once for every type, and takes in each of their instances.
ONCE_GAPS = {
    "tests/cases/value_classes_generic.py": {"Node.__init__", "Chain.put"},   # (made for a class at each of two type parameters, from another generic class)
}


def but_once_gaps(at: str, r: subprocess.CompletedProcess) -> subprocess.CompletedProcess:
    """A check's result without the refusals of ONCE_GAPS (by the name as written, of a copy for a class held by value too), which
    must be there."""
    known = ONCE_GAPS.get(at)
    if known is None or r.returncode != 1:
        return r
    refused = {re.sub(r"\$\d+", "", name) for name in re.findall(r"^generic (.*): REJECTED by the verified checker$", r.stdout, re.M)}
    rest = re.sub(r"^generic .*: REJECTED by the verified checker\n", "", r.stdout, flags=re.M)
    if refused != known or any(w in rest for w in BROKEN):
        return r
    return subprocess.CompletedProcess(r.args, 0, rest, r.stderr)


def told(stderr: str) -> str:
    """What a run says on stderr but the compiler's warnings."""
    return "\n".join(l for l in stderr.splitlines() if ": warning: " not in l and not l.startswith("  hint: "))


def rewritten(snakehead: Path, exe: Path, python: str, f: Path, plain: subprocess.CompletedProcess | None) -> tuple[Counter[str], str]:
    """The program with its HIR rewritten (compiler/ocaml/src/opt), and with its classes held by value where a build does so."""
    n, out = as_built(snakehead, exe, python, f, plain, "rewritten", "--opt")
    held, said = as_built(snakehead, exe, python, f, plain, "by_value", "--values")
    n, out = n + held, out + said
    if held["by_value"]:   # both, which is what a build compiles
        both, said = as_built(snakehead, exe, python, f, plain, "by_value_rewritten", "--values", "--opt")
        n, out = n + both, out + said
    return n, out


def as_built(snakehead: Path, exe: Path, python: str, f: Path, plain: subprocess.CompletedProcess | None, what: str, *options: str) -> tuple[Counter[str], str]:
    """The program as a build changes it ([options]; counted as [what]): the same checks hold of it, and
    the verified interpreter does with it what it does without ([plain], its run where it ran), or what CPython
    does where it did not."""
    at = f.relative_to(ROOT).as_posix()
    n: Counter[str] = Counter()
    r = but_once_gaps(at, formal(exe, "check", f, None, *options))
    if r.returncode == 0 and re.fullmatch(r"(?:held by value: .*\n)?rewritten: 0 places\n|held by value: 0 classes\n", r.stdout):
        return n, ""
    n[what] = 1
    if died(r) or r.returncode != 0 or any(w in r.stdout for w in BROKEN):
        n["failed"] += 1
        return n, f"FAIL {at} {' '.join(options)} (exit {r.returncode})\n{r.stderr}{r.stdout}"
    if plain is None:
        return n, ""
    i = interp(exe, f, *options)
    if "out of time" in i.stderr:
        return n, ""
    if i.returncode == 2 and "Fatal error: exception" not in i.stderr:
        n["rewritten_not_run"] = 1
        return n, f"NOTE {at}: {' '.join(options)}, no longer run by the interpreter: {told(i.stderr)}\n"
    n[what + "_runs"] = 1
    if (i.stdout, i.returncode, told(i.stderr)) != (plain.stdout, plain.returncode, told(plain.stderr)) and oracle(i, python, f, snakehead)[1] is not None:
        n["failed"] += 1
        return n, (f"FAIL {at}: {' '.join(options)} changes what the program does\nso changed (exit {i.returncode}):\n{i.stdout}{i.stderr}"
                   f"as written (exit {plain.returncode}):\n{plain.stdout}{plain.stderr}")
    return n, ""


# The locals' ends that pass narrower by one: the compiler's range is wider than the rules' there.
WIDER = {("examples.py", False): 1}
# and of expressions: after `if n == 0: return` the rules know that n is not 0, its range's end, and Semantic.Ranges does not
WIDER_EXPRESSIONS = {"user_exceptions.py": 1}


def corpus_program(snakehead: Path, exe: Path, python: str, f: Path, new: bool) -> tuple[Counter[str], Counter[str], str, list[str]]:
    """The gate on one program ([new]: not in FIGURES): its counts ("failed" among them), why its functions are
    outside the slice, what to print, and the functions FIGURES names."""

    def gap(what: str) -> str:
        """A difference of the interpreter's or the inference's, which the lists of gaps do not have."""
        n["new_gaps" if new else "failed"] += 1
        return f"{'NEW ' if new else 'FAIL'} {at}: {what}"

    names: list[str] = []
    n: Counter[str] = Counter()
    why: Counter[str] = Counter()
    out = ""
    at = f.relative_to(ROOT).as_posix()
    r = but_once_gaps(at, check(exe, f))
    if at in ONCE_GAPS and r.returncode == 0 and "REJECTED" not in check(exe, f).stdout:
        out += f"FAIL {at}: the verified checker takes its generic functions as they are written: no more of ONCE_GAPS\n"
        n["failed"] += 1
    # an opaque part's verdicts: verified alone, or given the compiler's summaries of it
    given = "verified given the compiler's"
    n["accepted"] = r.stdout.count(": accepted")
    n["opaque"] = len(re.findall(r": accepted with \d+ opaque part", r.stdout))
    n["rejected"] = r.stdout.count(": REJECTED")
    names += [what for what in re.findall(r"^(.*: outside the slice \(rejected by the verified checker: .*\))$", r.stdout, re.M)]
    for m in re.finditer(r": outside the slice \((.*)\)$", r.stdout, re.M):
        n["outside"] += 1
        # not a refusal: what the checker cannot type may be the opaque part's worst case
        n["opaque_rejected"] += m.group(1).startswith("rejected by the verified checker")
        why[m.group(1)] += 1
    n["trusted_r"] = r.stdout.count("raise set " + given)
    # the frame sites in loops whose storage each iteration reuses
    for m in re.finditer(r"storage reused in a loop (verified|not verified).*\((\d+) sites?\)", r.stdout):
        n["reused" if m.group(1) == "verified" else "reused_not"] += int(m.group(2))
    # the compiler's side-effect levels below Heap, and its word that a function allocates nothing
    for k, words in (("level", "(?:pure|changing no object)"), ("noalloc", "allocating nothing")):
        for m in re.finditer(rf", {words} (verified given|verified|not verified)", r.stdout):
            n[k + {"verified": "", "verified given": "_given", "not verified": "_not"}[m.group(1)]] += 1
    # the classes whose fields are all set before they are read, but those the compiler tests
    n["classes"] = len(re.findall(r"^class .*: every field set before it is read.*, verified$", r.stdout, re.M))
    n["owners"] = len(re.findall(r": (?:integers given back early|strs that grow in place) .*, verified$", r.stdout, re.M))
    # the generic functions checked once, their type parameters abstract; the others per instance
    for m in re.finditer(r"^generic .*: checked (once|per instance)", r.stdout, re.M):
        n["once" if m.group(1) == "once" else "per_instance"] += 1
    # the ranges the compiler gives the ints
    if m := re.search(r"^int ranges: (\d+) functions? verified \((\d+) locals? with a range, (\d+) expressions?\)$", r.stdout, re.M):
        n["ranged"], n["range_locals"], n["range_exprs"] = map(int, m.groups())
    if m := re.search(r"^int ranges: (\d+) of them given (\d+) bounds? by relations", r.stdout, re.M):
        n["ranged_given"], n["bounds_given"] = map(int, m.groups())
    if m := re.search(r"^int ranges: (\d+) functions? with an assignment expression not checked$", r.stdout, re.M):
        n["ranged_not"] = int(m.group(1))
    n["trusted_f"] = r.stdout.count("frame placement " + given)
    n["raises_not"] = r.stdout.count("raise set not verified")
    n["frames_not"] = r.stdout.count("frame placement not verified")
    # programs: whose every function is in the slice and holds; none given the compiler's word for an
    # opaque part; with no opaque part at all
    if f.parent == ROOT / "tests" / "cases" and r.returncode == 0:
        n["cases"] = 1
        if ": outside the slice (" not in r.stdout and "beyond the limits" not in r.stdout and " not verified" not in r.stdout:
            n["cases_whole"] = 1
            n["cases_alone"] = int(given not in r.stdout)
            n["cases_plain"] = int(" opaque part" not in re.sub(r"^(?:generic|formal:) .*$", "", r.stdout, flags=re.M))
    n["verified"] = r.stdout.count("raise set verified") - r.stdout.count("raise set " + given)
    n["frames"] = (r.stdout.count(": accepted") - r.stdout.count("FRAME OBJECT MAY ESCAPE")
                   - r.stdout.count("frame placement not verified") - r.stdout.count("frame placement " + given))
    unheld = [what for k, what in CLAIMS_NOT.items() if n[k]]
    if unheld or died(r) or any(w in r.stdout for w in BROKEN):
        n["failed"] += 1
        return n, why, f"FAIL {f.relative_to(ROOT)} (exit {r.returncode})\n{r.stderr}{r.stdout}", names
    if r.returncode != 0:  # a program the compiler rejects (run as a module of another)
        c = subprocess.run([str(snakehead), "check", "-X", "no-ast-compare", str(f)], capture_output=True, text=True)
        if c.returncode != 1 or ": error: " not in c.stderr:
            n["failed"] += 1
            return n, why, f"FAIL {f.relative_to(ROOT)}: snakehead-formal stops on what the compiler takes\n{r.stderr}{r.stdout}", names
        n["not_programs"] += 1
        return n, why, out, names
    # the ranges once more, of ints that wrap (a literal past their bits is an error there)
    for bits in "64", "32":
        w = but_once_gaps(at, formal(exe, "check", f, None, "--int", bits))
        if m := re.search(r"^int ranges: (\d+) functions? verified", w.stdout, re.M):
            n["ranged_" + bits] = int(m.group(1))
        if died(w) or "AN INT " in w.stdout or (w.returncode != 0 and ": error: " not in w.stderr):
            out += f"FAIL {f.relative_to(ROOT)}: a range with --int {bits}\n{w.stderr}{w.stdout}"
            n["failed"] += 1
    i = infer_check(exe, f)
    display = {(f.name, u) for u in re.findall(r"^(.*?): DIFFERENT: ", i.stdout, re.M)}
    if died(i):
        out += f"FAIL {at}: the verified inference died\n{i.stderr}{i.stdout}"
        n["failed"] += 1
    if display != {k for k in DISPLAYS if f.parent.name == "cases" and k[0] == f.name}:
        known = {u for f_, u in DISPLAYS if f_ == f.name}
        said = {u for _, u in display}
        if gone := known - said:   # (as with INTERP_GAPS: what holds again is named no more)
            out += f"FAIL {at}: the verified inference and the compiler agree again on {', '.join(sorted(gone))}: no more of DISPLAYS\n"
            n["failed"] += 1
        if fresh := said - known:
            out += gap(f"the verified inference and the compiler's types differ: {', '.join(sorted(fresh))}\n{i.stderr}{i.stdout}")
    # snakehead-formal types would stop where the verified inference finds no type (tests/infer's
    # are held to tests/formal/verified_infer.txt instead)
    untyped = {(at, u) for u in re.findall(r"^(.*?): not inferred", i.stdout, re.M)}
    if f.parent != ROOT / "tests" / "infer" and untyped != {k for k in UNTYPED if k[0] == at}:
        listed_, found = {u for a, u in UNTYPED if a == at}, {u for _, u in untyped}
        if gone := listed_ - found:
            out += f"FAIL {at}: the verified inference finds the types again of {', '.join(sorted(gone))}: no more of UNTYPED\n"
            n["failed"] += 1
        if fresh := found - listed_:
            out += gap(f"the verified inference finds no type (snakehead-formal types stops): {', '.join(sorted(fresh))}\n{i.stdout}")
    # what the compiler's (unverified) inference still fills, outside the verified slice
    n["left"] = len(re.findall(r"^left to the compiler's inference", i.stdout, re.M))
    n["same"], n["holes"], n["whole"] = inferred_counts(i)
    c, said = fields_in_range(exe, f)
    n += c
    out += said
    # not run: the demos, which are long, and the range rules' ints that wrap, which are not CPython's
    if f.parent in (ROOT / "tests" / "corpus", ROOT / "tests" / "ranges" / "no_bigint"):
        c, said = rewritten(snakehead, exe, python, f, None)
        n += c
        out += said
        return n, why, out, names
    i = interp(exe, f)
    c, said = rewritten(snakehead, exe, python, f, None if i.returncode == 2 or "out of time" in i.stderr else i)
    n += c
    out += said
    if "out of time" in i.stderr:   # (its 60 s, which a busy machine may take)
        n["runs"] += 1
        n["slow"] += 1
    elif i.returncode != 2 or "Fatal error: exception" in i.stderr:   # (2: it does not model something; an OCaml exception's exit code too)
        n["runs"] += 1
        how, d = oracle(i, python, f, snakehead)
        n["by_expect"] += how == "expect"
        if d is None and at in INTERP_GAPS:
            out += f"FAIL {at}: the verified interpreter agrees with CPython: no more of INTERP_GAPS\n"
            n["failed"] += 1
        if d is not None and at not in INTERP_GAPS:
            if d.startswith("interp died"):
                n["failed"] += 1
                out += f"FAIL {at}: {d}"
            else:
                out += gap(f"the verified interpreter and CPython differ\n{d}")
    return n, why, out, names


# What the verified inference types otherwise than the compiler on a program without its hints:
# typing.cast, which the HIR does not keep (the value is one already), so that the verified
# inference finds the value's own, narrower type; a method of each class of a hierarchy, whose own is
# the narrower one; a __repr__ or a __hash__ that only raises or exits, which the compiler takes to give a str, an int.
NARROWER = {("any_callable_args.py", "maybe"), ("any_callable_args.py", "maybe (value)"),   # (a function or None, called with either)
            # a field, a local or a parameter that starts as None or empty, whose later values the verified inference does not see
            ("value_classes_apart.py", "Node.__init__"),
            ("enum_isinstance_union.py", "g"),   # (the first call's enum; another gives an int)
            ("dynamic_any_hints.py", "Vec.__init__"), ("generator_kinds.py", "main"), ("heapq_objects_expression.py", "H.__init__"), ("recursion_defaults.py", "Walk.go"), ("threads_dynamic_list_store.py", "work"), ("threads_opt.py", "Counter.__init__"), ("threads_unshared.py", "Later.__init__"),
            ("dynamic_bare_hints.py", "pick"), ("typing_cast.py", "pick"), ("typing_cast.py", "maybe"), ("typing_cast.py", "widen"), ("typing_cast.py", "describe"),
            ("class_level_final.py", "Shape.another"), ("override_wider.py", "Square.__add__"), ("eq_declined_super.py", "Named.__eq__"),
            ("eq_declined_dropped.py", "Dropped.__eq__"), ("eq_declined_dropped.py", "Asking.__eq__"), ("eq_declined_dropped.py", "Asking.ask"),
            ("eq_declined_dropped.py", "Chosen.__eq__"), ("eq_declined_dropped.py", "Last.__eq__"), ("exception_in_args_text.py", "Bad.__repr__"),
            ("hashable_bound.py", "Strict.__hash__"), ("log_limits.py", "Leaves.__repr__"), ("log_values.py", "Broken.__repr__"), ("log_values.py", "Quiet.__repr__"), ("text_dunders_raise_caught.py", "Bad.__repr__"),
            # dynamic code: a method's result as its family's, a list of Anys, a field that starts as None
            ("dynamic_method_family_results.py", "Node.value"), ("dynamic_method_family_results.py", "Text.value"), ("dynamic_any_items.py", "mixed"),
            ("dynamic_dict_other_keys.py", "lambda (value)"), ("dynamic_infer_late_sets.py", "LateA.__init__"),
            ("dynamic_optional_text_raises.py", "g"), ("dynamic_optional_text_raises.py", "g (value)"),
            # dynamic code: what a name, a method's family or a field holds is None in one place and a value in another
            ("dynamic_hints_optional.py", "Link[Any, Any].__init__"), ("dynamic_none_classes.py", "Base.get"), ("dynamic_none_classes.py", "Below.get"),
            ("dynamic_none_hints.py", "Shape.find"), ("dynamic_none_kinds.py", "$init"), ("dynamic_none_places.py", "A.g"), ("dynamic_none_used.py", "lambda (value)"),
            ("dynamic_none_uses.py", "call"), ("dynamic_none_uses.py", "mk"), ("dynamic_none_written.py", "f"), ("dynamic_none_written.py", "Node.__init__"),
            # the instances of a function without hints, one for each call's types
            ("int_text_pieces.py", "loc[str]"), ("int_text_pieces.py", "loc[int]"), ("int_text_pieces.py", "h[D]"), ("int_text_pieces.py", "h[str]"),
            ("ordered_listed.py", "of_bound[W]"), ("dyn_compressed_files.py", "lambda (value)"), ("os_pread.py", "lambda (value)"),
            *((f"{f}.py", "lambda (value)") for f in ("dynamic_below_builtin_names", "dynamic_below_list_dict", "dynamic_class_attributes_over", "dynamic_except_computed", "dynamic_functools_wraps", "dynamic_own_names", "dynamic_slice_objects", "dynamic_stdout_assigned")), ("dynamic_namedtuple_asdict.py", "f"),
            ("dynamic_abstract_made.py", "Shape.area"), ("dynamic_abstract_made.py", "Shape.name"), *(("dynamic_copy_shapes.py", u) for u in ("circles", "others", "shared")), ("dynamic_quick_loops.py", "Grid.__init__"), ("dynamic_quick_loops.py", "Rows.__init__"), ("dynamic_shadowed_builtins.py", "Shape.area"), ("dynamic_slices_unreached.py", "H.__init__"),
            # a field only a function outside the slice fills: any element type fits what is left
            ("decided.py", "Box.__init__"), ("dict_key_changes_table.py", "Clear.__init__"), ("field_count_test.py", "Timer.__init__"),
            ("threads_republish.py", "Data.__init__"), ("threads_reads.py", "Lists.__init__"), ("threads_reads_dicts.py", "Dicts.__init__"), ("threads_sort.py", "Shelf.__init__"), ("threads_twice.py", "Box.__init__"),
            # called with objects of five classes, whose union only its hint names
            ("super_init_skipped_word_edges.py", "count"),
            # a condition's call of it is the test itself (Check_operators.told): the one call left gives a V
            ("type_is_dynamic.py", "is_v"),
            # an instance for each call's types, whose result the compiler has as Any
            ("type_is_dynamic.py", "of_values[W]"),
            # a field given itself `or` a list later, whose first operand the verified inference takes for one that may be None
            ("or_and_values.py", "C.__init__"),
            # an if whose branches cover every value: nothing is given past it; and a union's one base
            ("if_covers_every_value.py", "optional"), ("if_covers_every_value.py", "objs"), ("exception_own_attributes.py", "main"),
            # (instances of a function without hints, each called with an object or with None)
            ("union_containers_equal.py", "partial[B]"), ("union_containers_equal.py", "differ[A]"), ("union_containers_equal.py", "differ[B]"),
            # a list of an object, of a str and of others; a method that gives None on a path that only the split of an index takes
            ("dynamic_ids.py", "objects"), ("dynamic_index_apart_places.py", "matched"),
            # an empty list whose elements only the flow of types finds
            ("dynamic_flow_namespace_by_name.py", "HtmlDiff._convert_flags"), ("dynamic_flow_namespace_by_name.py", "consume_optional (value)")}


def hint_free(snakehead: Path, exe: Path, jobs: int, reasons: bool) -> int:
    """`snakehead-formal infer` on the test programs with their hints taken out (as tests/infer_roundtrip_test.py
    takes them, as many as the compiler still infers): how much of what a program leaves to
    inference the verified one types, the same as the compiler's."""
    import infer_roundtrip_test as roundtrip

    n: Counter[str] = Counter()
    why: Counter[str] = Counter()
    failed = 0
    known = listed()
    with tempfile.TemporaryDirectory() as tmp:
        def one(f: Path) -> tuple[Path, str]:
            out = Path(tmp) / f.parent.name / f.name
            out.parent.mkdir(exist_ok=True)
            st = roundtrip.Stripper(f.read_text(encoding="utf-8"))

            def checks(units: list[roundtrip.Unit]) -> bool:
                out.write_text(st.stripped(units), encoding="utf-8", newline="\n")
                return subprocess.run([str(snakehead), "check", "-X", "no-ast-compare", out.name], capture_output=True, cwd=out.parent).returncode == 0

            def most(kept: list[roundtrip.Unit], units: list[roundtrip.Unit]) -> list[roundtrip.Unit]:
                if not units or checks(kept + units):
                    return kept + units
                half = len(units) // 2
                return kept if half == 0 else most(most(kept, units[:half]), units[half:])

            if not checks([]) or not checks(most([], st.units)):
                return f, ""
            r = formal(exe, "infer", out.name, out.parent)
            return f, f"{f.name}: DIFFERENT: died (exit {r.returncode}) {r.stderr}" if died(r) else r.stdout

        programs = [f for d in ("cases", "infer", "corpus") for f in sorted((ROOT / "tests" / d).glob("*.py"))]
        with ThreadPoolExecutor(jobs) as pool:
            for f, out in pool.map(one, programs):
                a, b, c = inferred_counts(subprocess.CompletedProcess([], 0, out, ""))
                n["same"] += a
                n["holes"] += b
                n["whole"] += c
                verdicts = dict(re.findall(r"^(.+?): ((?:outside the slice|not inferred).*)$", out, re.M))
                n["not inferred"] += sum(v.startswith("not inferred") for v in verdicts.values())
                for name, k in re.findall(r"^left to the compiler's inference: (.+) \((\d+) types?\)$", out, re.M):
                    n["left"] += 1
                    n["types"] += int(k)
                    why[verdicts.get(name, "no function of the slice")] += int(k)
                for name, what in re.findall(r"^(.+?): DIFFERENT: (.*)$", out, re.M):
                    if (f.name, name) not in NARROWER | DISPLAYS:
                        new = f.relative_to(ROOT).as_posix() not in known and not what.startswith("died")
                        print(f"{'NEW ' if new else 'FAIL'} {f.relative_to(ROOT).as_posix()} without its hints: {name}: {what}")
                        failed += not new
    print(f"without hints: {len(programs)} programs, {n['same']} functions typed the same by the verified inference "
          f"({n['holes']} with something to infer, {n['whole']} of them with no part typed by the compiler), {n['not inferred']} not inferred, "
          f"{n['left']} definitions ({n['types']} types) left to the compiler's inference")
    if reasons:
        for w, k in why.most_common():
            print(f"{k:5} {w}")
    return failed


def readme_figures(log: str) -> None:
    """README's figures in the text, from FIGURES and what the run says ([log])."""
    f = {k: int(v) for k, v in re.findall(r"^# (.*): (\d+)$", FIGURES.read_text(encoding="utf-8"), re.M)}
    text = README.read_text(encoding="utf-8")

    def found(pattern: str) -> tuple[int, ...]:
        m = re.search(pattern, log, re.M | re.S)
        if m is None:
            raise SystemExit(f"FAIL no {pattern!r} in what the test says")
        return tuple(map(int, m.groups()))

    def put(sentence: str, *values: int) -> None:
        """The numbers of [sentence], a # each."""
        nonlocal text
        pattern = r"\s+".join(re.escape(w).replace(r"\#", "#").replace("#", r"(\d+)") for w in sentence.split())
        ms = list(re.finditer(pattern, text))
        if len(ms) != 1 or len(ms[0].groups()) != len(values):
            raise SystemExit(f"FAIL formal/README.md has {len(ms)} times: {sentence}")
        m = ms[0]
        for i in range(len(values), 0, -1):
            text = text[:m.start(i)] + str(values[i - 1]) + text[m.end(i):]

    (slow,), (n,), (alone,) = found(r"(\d+) out of time"), found(r"^corpus: (\d+) programs"), found(r"(\d+) files the compiler rejects alone")
    hints = found(r"without hints: (\d+) programs, (\d+) functions[^\n]*?\((\d+) with something to infer, (\d+) of[^\n]*?\), (\d+) not inferred, (\d+) definitions \((\d+) types\)")
    runs, expect, gaps = f["programs run by the interpreter"], f["of them held to their expect line"], len(INTERP_GAPS)
    once, each = f["generic functions checked once"], f["generic functions checked per instance"]
    whole, own = f["of them with every function in the slice and every claim verified"], f["of these with none given the compiler's word"]
    put("Over # programs, # functions are typed the same, # of them", *hints[:3])
    put("# of those with no part typed by the compiler; # are not inferred; # definitions (# types)", *hints[3:])
    put("test programs' # generic functions", once + each)
    put("of this kind, # are checked once", once)
    put("(# functions, # expressions; # functions with ints of 64 bits, # of 32", f["functions with their int ranges verified"],
        f["int expressions with a range"], f["functions with their int ranges verified, --int 64"], f["functions with their int ranges verified, --int 32"])
    put("is not checked (# functions)", f["functions with an assignment expression, their int ranges not checked"])
    put("not proven`: # in # functions", f["such bounds"], f["of them given bounds by relations between values that are not proven"])
    put("The corpus (# programs) gives: # identical to CPython, # stopping", n, runs - expect - gaps - slow, expect)
    put("compiled program do (some of them replaying a host), # rejected", alone)
    put("refuses, exit 1), # different", gaps)
    put("being searched), # that take more than its 60 s, and # not run", slow, n - runs - alone)
    put("Of the # programs of `tests/cases`, # have every function in the slice and every raise set and frame placement verified, # of them given the "
        "compiler's word for some opaque part and # without it", f["programs of tests/cases"], whole, whole - own, own)
    put("Over all # test programs, # functions are accepted, # of them with opaque parts, and # are outside the slice; # raise sets are verified and # given "
        "the compiler's; # frame placements are verified and # given", n, f["functions accepted"], f["of them with opaque parts"], f["outside the slice"],
        f["raise sets verified"], f["raise sets given the compiler's"], f["frame placements verified"], f["frame placements given the compiler's"])
    README.write_text(text, encoding="utf-8", newline="\n")


def lists(argv: list[str]) -> int:
    """--lists: everything the test compares with written anew, README's figures among it."""
    log = []
    with subprocess.Popen([sys.executable, __file__, "--update", "--corpus", "--hint-free", *(a for a in argv if a != "--lists")],
                          stdout=subprocess.PIPE, text=True, encoding="utf-8") as run:
        assert run.stdout is not None
        for line in run.stdout:
            print(line, end="", flush=True)
            log.append(line)
    if run.returncode == 0:
        readme_figures("".join(log))
        print("formal/README.md: the figures written")
    else:
        print("FAIL what is above is no matter of the lists: README's figures are as they were")
    return run.returncode


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--formal", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "formal" / "main.exe")
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--update", action="store_true")
    ap.add_argument("--corpus", action="store_true")
    ap.add_argument("--hint-free", action="store_true", help="the verified inference on the test programs without their hints")
    ap.add_argument("--reasons", action="store_true", help="with --corpus or --hint-free, why functions are outside the slice")
    ap.add_argument("--shard", type=shard.parse, default=shard.Shard(), metavar="K/N", help="with --corpus, only the K-th of N parts of its programs (tests/shard.py)")
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 1, help="programs of the corpus checked at a time")
    ap.add_argument("--lists", action="store_true", help="write anew all the test compares with: --update --corpus --hint-free, and README's figures")
    args = ap.parse_args()
    if args.lists:
        return lists(sys.argv[1:])
    args.snakehead, args.formal = args.snakehead.resolve(), args.formal.resolve()
    if args.update and args.shard.n > 1:
        ap.error("--update writes the lists of the whole corpus: not with --shard")
    if not args.formal.is_file():
        ap.error(f"{args.formal}: not built: dune build compiler/ocaml/formal/main.exe")
    failed = 0
    files = sorted((ROOT / "tests" / "formal").glob("*.py")) if args.shard.k == 1 else []
    for f in files:
        r = check(args.formal, f)
        got = "".join(line + "\n" for line in r.stdout.splitlines())
        expected = f.with_suffix(".txt")
        if args.update:
            expected.write_text(got, encoding="utf-8", newline="\n")
        elif died(r) or got != expected.read_text(encoding="utf-8"):
            print(f"FAIL {f.name}\n{r.stderr}{got}")
            failed += 1
        n = infer_check(args.formal, f)
        if died(n) or "DIFFERENT" in n.stdout:
            print(f"FAIL {f.name}: the verified inference and the compiler's types differ\n{n.stderr}{n.stdout}")
            failed += 1
        i = interp(args.formal, f)
        d = differs(i, args.python, f, args.snakehead) if i.returncode != 2 else None
        if d is not None:
            print(f"FAIL {f.name}: the verified interpreter and CPython differ\n{d}")
            failed += 1
    print(f"{len(files) - failed} of {len(files)} formal tests pass")
    if args.shard.k == 1:
        failed += verified_infer(args.formal, args.update)
        failed += controls(args.formal, args.update)
    if args.corpus:
        corpus = sorted((ROOT / "tests" / "cases").glob("*.py")) + sorted(p for p in (ROOT / "tests" / "expect").glob("*/*.py") if not p.name.endswith(".stubgen.py"))
        corpus += sorted((ROOT / "tests" / "ranges").rglob("*.py")) + sorted((ROOT / "tests" / "infer").glob("*.py")) + sorted((ROOT / "tests" / "corpus").glob("*.py"))
        corpus = args.shard.of(corpus)
        n: Counter[str] = Counter()
        reasons: Counter[str] = Counter()
        lines: list[str] = []
        known = {} if args.update else listed()
        new: list[str] = []
        with ThreadPoolExecutor(args.jobs) as pool:
            for f, (c, why, out, names) in zip(corpus, pool.map(lambda f: corpus_program(args.snakehead, args.formal, args.python, f, not args.update and f.relative_to(ROOT).as_posix() not in known), corpus)):
                n += c
                reasons += why
                print(out, end="")
                at = f.relative_to(ROOT).as_posix()
                lines += [f"{at}: {outcome(c)}", *[f"  {name}" for name in names]]
                if at not in known:
                    new.append(at)
                    if not args.update:
                        print("".join(f"NEW  {at}: {name}\n" for name in names), end="")
                    continue
                worse, weaker = compared(known[at], outcome(c))
                if worse:
                    print(f"FAIL {at}: {worse} (--corpus --update, where that is meant)")
                    failed += 1
                if weaker:
                    print(f"NOTE {at}: {weaker}")
        failed += n["failed"]
        if args.update:
            FIGURES.write_text("".join(f"# {what}: {n[k]}\n" for k, what in PINNED.items()) + "".join(f"{l}\n" for l in lines), encoding="utf-8", newline="\n")
        elif new:
            print(f"{len(new)} new programs, not in {FIGURES.relative_to(ROOT).as_posix()} yet (--corpus --update lists them), {n['new_gaps']} gaps in them: {', '.join(new)}")
        print(f"corpus: {len(corpus)} programs, {n['accepted']} functions accepted by the verified checker "
              f"({n['opaque']} of them with opaque parts), {n['rejected']} rejected, {n['outside']} outside the slice "
              f"({n['opaque_rejected']} of them rejected for what the checker cannot see), {n['not_programs']} files the compiler rejects alone, "
              f"{n['verified']} raise sets verified ({n['trusted_r']} given the compiler's for opaque parts, {n['raises_not']} not), "
              f"{n['frames']} frame placements verified ({n['trusted_f']} given the compiler's, {n['frames_not']} not), "
              f"{n['reused']} reuses of a frame object's storage in a loop verified ({n['reused_not']} not), "
              f"{n['level']} side-effect levels verified (and {n['level_given']} given the compiler's, {n['level_not']} not), "
              f"{n['noalloc']} functions verified to allocate nothing (and {n['noalloc_given']} given the compiler's, {n['noalloc_not']} not), {n['classes']} classes with no field read before it is set but those the compiler tests, "
              f"{n['owners']} functions that give integers back early or grow strs in place verified, "
              f"{n['once']} generic functions checked once for every type ({n['per_instance']} per instance), "
              f"the int ranges of {n['ranged']} functions verified ({n['range_locals']} locals with a range, {n['range_exprs']} expressions; {n['ranged_given']} given {n['bounds_given']} bounds by relations that are not proven; {n['ranged_64']} functions with --int 64, {n['ranged_32']} with --int 32), {n['runs']} programs run by the verified interpreter "
              f"({n['by_expect']} of them held to their `# expect:` line, {n['slow']} out of time), {n['same']} functions typed the same by the verified "
              f"inference ({n['holes']} with something to infer, {n['whole']} of them with no part typed by the compiler), {n['left']} definitions with types left to the compiler's inference")
        failed += relations_corpus(args.snakehead, args.formal, corpus, args.jobs, args.update)
        if n["rewritten_not_run"] > REWRITTEN_NOT_RUN:
            print(f"FAIL {n['rewritten_not_run']} programs are no longer run by the verified interpreter once rewritten, {REWRITTEN_NOT_RUN} are expected (REWRITTEN_NOT_RUN)")
            failed += 1
        print(f"rewritten (src/opt): {n['rewritten']} programs checked again; {n['rewritten_runs']} run by the verified interpreter and held to their run "
              f"without the rewrites, {n['rewritten_not_run']} no longer run by it ({REWRITTEN_NOT_RUN} expected)")
        print(f"held by value: {n['by_value']} programs with ordinary classes that a build holds so checked again, {n['by_value_runs']} run by the "
              f"interpreter; {n['by_value_rewritten']} of them with the rewrites too, {n['by_value_rewritten_runs']} run")
        print(f"int fields: {n['fields']} with a range and {n['counters']} counters in {n['field_programs']} programs, {n['field_stores']} stores in "
              f"{n['field_bodies']} functions checked, {n['field_not']} functions not")
        if n["by_value"] < 50 and args.shard.n == 1:
            print("FAIL fewer than 50 programs have classes held by value")
            failed += 1
        print(f"tests/cases: {n['cases']} programs, {n['cases_whole']} with every function in the slice and every claim verified, "
              f"{n['cases_alone']} of them with none given the compiler's word for an opaque part, {n['cases_plain']} with no opaque part")
        if args.reasons:
            for why, k in reasons.most_common():
                print(f"{k:5} {why}")
    if args.hint_free:
        failed += hint_free(args.snakehead, args.formal, args.jobs, args.reasons)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
