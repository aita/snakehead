# SPDX-License-Identifier: MIT
"""Modules loaded while a program runs (docs/design/loading.md, 3): importlib.import_module on the register VM.

    python tests/loading_test.py [--snakehead EXE] [--shvm EXE] [--sanitize address] [--gc checked] [--compiled] [--release]
        [--stress] [--fuzz N] [--seed S] [--corpus K]

- tests/loading/app.py imports the modules of tests/loading/plugins, under CPython from their .py files and on the VM from
  the images `snakehead build --lib --vm` makes: the output is the same.
- What is refused, and with what message: a module's image for another VM, of another module, cut or changed; a module of
  the program's that it does not export; what `build --lib --vm` does not compile; a program compiled to C++.
- The programs of tests/cases (one in K, by the name: --corpus) as modules: what compiles, the VM's check accepts, or it names what
  a loaded module may not use.
- Those of them that it accepts are imported by a program: they print what they do under CPython.
- The common loops of tests/vm_jit_test.py in modules: the JIT's compiled code is not left there either.
- With --compiled, the programs that load are compiled to C++ and hold the VM; the rest is the same.
- With --native, the modules are compiled to C++ too (`snakehead build --lib`), but for those of BYTECODE; and what is refused of such files. With --vm too the programs run on the VM.
- Whole images that lie (LIED): one function given code written here, honest and with one thing wrong. The honest one runs, the
  other is refused by name.
- --fuzz: N damaged images (default 3000), each loaded and its functions called in a process of its own. It is refused
  with an ImportError or it runs: it never ends the VM.

shvm is built first (runtime/vm/build.py --loading, into build/vm-loading) unless --shvm names one; with --sanitize address
under Clang's AddressSanitizer, with an arena of 1 MiB so that the collector runs often.
"""
from __future__ import annotations

import argparse
import collections
import os
import platform
import random
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import image_listing
import vm_jit_test
from oracle import require_oracle

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "runtime" / "vm"))

import system  # noqa: E402 (runtime/vm/system.py)

HERE = ROOT / "tests" / "loading"
# (what goes from one side to the other: across_app.py with each)
ACROSS = ("function", "keywords", "views", "kinds", "errors", "types", "deep", "operands", "iterators", "given")
STANDARD = ("shared", "many", "text", "data", "files", "tools", "calls", "raises", "held", "refused", "library")
DERIVE = ("shapes", "plugins", "errors", "more", "std", "star", "refused", "data", "data_refused", "level", "base", "line", "line_refused")
PLUGINS = ("hello.py", "maths.py", "pack", "fails.py", "needs.py", "shapes.py", "optionals.py", "one.py", "two.py", "both.py", "calls.py", "stepping.py", "held.py",
           "early.py", "early2.py", "early_late.py", "reads_early.py", "reads_import_plug.py", "reads_called_plug.py", "reads_inside_plug.py", "own_names_plugin.py", "sets.py", "keeps.py", "named.py", "named_late.py", "shares.py", "shares_derive.py", *(f"std_{n}.py" for n in STANDARD), *(f"across_{n}.py" for n in ACROSS), *(f"derive_{n}.py" for n in DERIVE), "given_iterables.py", "given_tables.py", "given_functions.py", "given_wrong.py", "open_bare.py", "open_hinted.py", "strict_plug.py")

# With --native: programs of tests/cases that are always in the sample of the corpus. What they use went wrong in compiled modules alone: a slot without
# a value, generators that the VM closes at the end, bytes.maketrans() of a type as a value, a Protocol
NATIVE_ALWAYS = {"dynamic_slots_followed", "suspended_at_end", "bytes_translate", "protocol_name_field"}
DERIVES = "derives from one of a module imported while the program runs, which a module compiled to C++ cannot do yet"
# With --native: the plugins that are loaded as bytecode all the same, and what the compiler says of them
BYTECODE = {**{f"derive_{n}.py": DERIVES for n in DERIVE}, "given_iterables.py": DERIVES, "shares_derive.py": DERIVES,
            "derive_base.py": "Mixin has no base class with a method area",
            # (super().area() of a class that another has beside the program's. These compile, but not all that they ask of the VM's library goes to compiled code: a dict of
            # lists of typed code's, an object of a compiled class for pickle, a generic method of a Random)
            "std_text.py": "", "std_data.py": "", "std_calls.py": ""}

# what tests/loading/plugins/derive_refused.py prints
# What given_wrong.py prints: a dict that typed code holds takes no key and no value of another type
GIVEN_WRONG = """\
none
module 'given_api' has no attribute 'unique' that a loaded module can use: it is generic and compares values of its T (Snakehead)
none
module 'given_api' has no attribute 'Box' that a loaded module can use: it is generic (Snakehead)
value TypeError expected int, got str
key TypeError expected str, got int
list TypeError expected dict[str, int], got list
none TypeError expected dict[str, int], got NoneType
stock TypeError a dict[str, int] takes no str at a key that is a str (typed code holds it, whose hint gives the types in it)
stock key TypeError a dict[str, int] takes no int at a key that is a int (typed code holds it, whose hint gives the types in it)
items TypeError a dict[str, Item] takes no int at a key that is a str (typed code holds it, whose hint gives the types in it)
tags TypeError a dict[str, list[str]] takes no list at a key that is a str (typed code holds it, whose hint gives the types in it)
update TypeError a dict[str, int] takes no str at a key that is a str (typed code holds it, whose hint gives the types in it)
setdefault TypeError a dict[str, int] takes no NoneType at a key that is a str (typed code holds it, whose hint gives the types in it)
{'tea': 3} {} None {}
append TypeError typed code made this list, list[str], of one of dynamic code, which a change would not reach (give the variable that hint, or give typed code list(...) of it)
changed inside TypeError typed code changes this list, which it takes as list[str]: it would change a copy (give the variable that hint, or give typed code list(...) of it)
kept TypeError a dict[str, int] takes no str at a key that is a str (typed code holds it, whose hint gives the types in it)
nested TypeError expected int, got str
nested put TypeError a dict[str, int] takes no str at a key that is a str (typed code holds it, whose hint gives the types in it)
nested read 1
{'tea': 3} {'a': ['b']} {'a': 1} {}
"""
DERIVE_REFUSED = """\
static: class C: 'unit' of the class 'Shape' cannot be overridden by a loaded module: it is a static or a class method there, and a method here
field: class C: 'name' of the class 'Shape' cannot be overridden by a loaded module: it is an attribute there, and a method or a property here
default: class C: 'label' of the class 'Shape' cannot be overridden by a loaded module: its parameter prefix has another default value there: write the same one
data_repr: class C: '__repr__' of the class 'Labelled' cannot be overridden by a loaded module: @dataclass wrote the class's
kind: class C: 'twice' of the class 'Shape' cannot be overridden by a loaded module: it is a property there, and a method here
closed: class C: a loaded module cannot derive from the class 'derive_api.Closed': it is final
value: class C: a loaded module cannot derive from the class 'derive_api.Point': it is a frozen dataclass, whose objects are values
function: class C: its base is a 'function', no class
library: class C: a loaded module cannot derive from the class 'decimal.Decimal': it is none of those
loaded: class C: a loaded module cannot derive from the class 'derive_more.Outer' of another one, or beside another base: it has something that is not supported there yet
none: the __init__ of the class 'Late' has not called super().__init__(): 'Shape' needs it
read: super().area before super().__init__() has run: 'Shape' has no value of its own then
give: expected Shape, got Late
init: expected str, got int
failed: the __init__ of the class 'Late' has not called super().__init__(): 'Shape' needs it
result: expected float, got str
attribute: expected str, got int
""".splitlines()

DATA_REFUSED = """\
after: class After: @dataclass is not supported yet on a class that derives from 'Counted': it has a __post_init__
var: class Var: @dataclass is not supported yet on a class that derives from 'Scaled': it has an InitVar
frozen: class Frozen: a loaded module cannot derive from the class 'derive_data_api.Fixed': it is a frozen dataclass, whose objects are values
order: non-default argument 'b' follows default argument 'tags'
missing: the __init__ of the class 'missing.<locals>.Missing' has not called super().__init__(): 'Named' needs it
""".splitlines()

LINE_REFUSED = """\
two: class C: two bases of the program's or the standard library's, 'Shape' and 'Unit', are not supported yet
before: class C: its base 'Shape' is not supported before 'Mixin', a loaded module's class, yet: write that one first
order: Cannot create a consistent method resolution order (MRO) for bases Outer, A
""".splitlines()

STRICT = """\
same type ok
names TypeError
table TypeError
hinted TypeError
items TypeError
['a', 'b'] {'a': 1} [1] [1]
"""

# (a module that does not compile, what the error says)
NOT_COMPILED = {
    "standard": ("import queue\n", "import of queue: a module that is loaded while the program runs cannot have it yet"),
    "named_twice": ("import api\n\n\ndef f():\n    e = 1\n    try:\n        api.fail(1)\n    except api.ApiError as e:\n        print(e)\n    return e\n",
                    "e is the exception of this except clause, and a variable of the same function too"),
    "base_data": ("import api\nfrom dataclasses import dataclass\n\n\n@dataclass(frozen=True)\nclass C(api.Base):\n    x: int = 0\n", "class C: @dataclass(frozen=True) is not supported yet"),
    "base_new": ("import api\n\n\nclass C(api.Base):\n    def __new__(cls):\n        return None\n", "class C: __new__ is not supported yet"),
    "base_super": ("import api\n\n\nclass C(api.Base):\n    def f(self):\n        return super()\n", "class C: super() without an attribute is not supported yet"),
}
# What a program compiled to C++ cannot be, that loads modules
NOT_BUILT = {
    "threads": ("import importlib\nimport threading\n\nlock = threading.Lock()\nimportlib.import_module('x')\n", [],
                "threads.py:1:1: error: a program that imports threading cannot load modules (importlib.import_module, sys.path) yet: the bytecode they are in runs on one thread"),
    "wraps": ("import sys\n\nsys.path.append('x')\n", ["--config=build.int=32"], "wraps.py:3:1: error: importlib.import_module and sys.path load bytecode, whose ints have 64 bits at least: not with int = 32 in [build] of the project file"),
    "mini": ("import importlib\n\nimportlib.import_module('x')\n", ['--config=build.gc="mini"'], "needs the incremental collector (not gc = \"mini\")"),
    "modules": ("import importlib\n\nimportlib.import_module('x')\n", ["--config=build.cxx-modules=true"], "is not built as C++ modules yet (cxx-modules = false)"),
}
# The programs of tests/cases whose code the check does not follow as modules, though nothing is wrong with it
NOT_FOLLOWED = {"std_itertools"}
# The program that imports one of them, and those whose output is another than CPython's
IMPORTS = """import importlib
import sys

sys.path.insert(0, sys.argv[1])
importlib.import_module(sys.argv[2])
"""
# What steps.py prints: typed code takes the values of an Iterator[T] as they are, so an iterator of others is refused
STEPS = """none -1
numbers 6
numbers, maybe 6
of a class below 4
own, as objects 0,1,2
own 3
own, maybe 3
floats TypeError expected int, got float
words TypeError expected int, got str
words, as objects a
a list 3
map ['<1>', '<2>']
filter [1]
"""
NOT_THE_SAME = {   # (dynamic code's limits, which `--mode=python` has too: X | Y and list[X] as values, throw() and close(), ...)
    "str_padding_huge", "alias_beside_module_var", "dataclass_key_object_field", "dict_get_union", "dyn_vars_order_by_path", "dynamic_bool_in_union", "dynamic_exit", "exit_object_parameters", "exit_star_args", "features_generics_unions",
    "functools_cache", "generator_made_for_loop", "generator_throw_context", "global_narrowed_again", "heapq_raising", "init_fields_in_branches", "int_big_containers", "int_huge_positions",
    "map_goes_on", "match_or_nested", "match_or_tested", "module_var_augmented_unassigned", "narrow_unions",
    "numeric_bound", "numeric_class", "order_reflected", "range_nested_big", "recursion_caught", "sorting_objects", "star_args_order",
    "std_chainmap", "std_ordered_dict", "taken_after_arguments", "taken_source_first", "type_name_union", "type_statement_dynamic", "union_classes",
    "union_many", "unpack_counted", "unpack_wide_loops", "value_optional_alias",
    "generator_closed_at_collect", "io_dynamic", "io_dynamic_stored", "io_unnamed", "print_file_order",   # (closed by the collector, later)
    "genexp_stop_consumer",
    "list_asks_length",   # (list() does not ask an object's __len__)
    "std_subprocess_types",   # (Popen[str](...))
    "struct_size_unset",   # (what a class above has, before super().__init__())
    "generic_generator_methods",   # (a generator that a loop left is closed by the collector, later)
    "hunt_accepts",   # (the default of a def in a loop that reads the loop's variable: docs/differences.md, and in a program in python mode too)
    "enum_isinstance_union",   # (a bool that isinstance(x, int) took: docs/differences.md, and in a program in python mode too)
    "dynamic_xml_children",   # (a slice of an object of the program's or the library's class: docs/usage.md)
}
# ... where an int has 64 bits (--int 64): ints past them, which print what the program compiled so prints (or a u64 past 2**63 - 1, an OverflowError)
WRAPS = {
    "aug_mult_wide", "bigint_exception_args", "bigint_ranges_of_values", "default_text_raises", "dict_pop_none", "dyn_dict_items", "dyn_int_of_bool",
    "dynamic_any_at_one_place", "dynamic_class_constants", "dynamic_class_numbers", "dynamic_copy_shapes", "dynamic_error_texts",
    "dynamic_expandtabs", "dynamic_from_number", "dynamic_frozenset_ints", "dynamic_hash_of_large", "dynamic_int_base", "dynamic_int_or_float",
    "dynamic_islice_tee", "dynamic_json_raw_index", "dynamic_len_large", "dynamic_list_items_stored", "dynamic_loops_within_bounds",
    "dynamic_math_floor", "dynamic_math_log", "dynamic_percent_plain", "dynamic_pickle_plain", "dynamic_pickle_plain_sizes", "dynamic_plain_keys",
    "dynamic_pprint_formats", "dynamic_range_index", "dynamic_sort_plain", "dynamic_text_in_order", "element_errors", "enumerate_big_start",
    "exception_text_raises", "field_counters", "field_counters_dynamic", "field_ranges_by_name", "field_ranges_computed_name", "fixed_abs_int",
    "fixed_u64_past_int64", "format_spec_runtime", "fstring_counter_and_call", "generator_range_edge", "generic_optional", "hash_of_large",
    "hash_secret", "hashes", "index_past_64_bits", "int_bit_count", "int_bits", "int_bytes_large", "int_constant_computed", "int_float_overflow",
    "int_from_bytes", "int_large_products", "int_machine_ops", "int_negate_constants", "int_range_edge", "int_text_limit", "int_text_order",
    "int_text_pieces", "int_wide", "list_joined_parts", "list_slice_parts", "loops_within_bounds", "machine_ints_large", "math_log_bigint",
    "neg_of_big_part", "new_types", "number_space", "raising_operand_order", "raising_operations", "range_counter_division", "range_reversed_big",
    "set_constants_shared", "set_text", "shift_past_memory", "std_datetime", "std_deepcopy_fields", "std_hashlib", "std_ipaddress", "std_math_prod",
    "std_random", "std_struct_dynamic", "std_struct_layouts", "std_struct_objects", "storage_given_back", "value_classes"
}
# ... in a program compiled to C++ alone: a tuple in an exception's args is a copy there, and its repr ends a cycle a turn later
NOT_THE_SAME_COMPILED = {"dynamic_repr_cycles",
                         "gc_freeze"}   # (gc.freeze() of a loaded module freezes nothing there)
# ... in a module compiled to C++, whose standard modules are the VM's (docs/usage.md, "Compiled to C++"): json asks a __len__, a tuple is copied, a generic method of
# a library's object is not found; and what dynamic code in C++ has not
NOT_THE_SAME_NATIVE = {"dynamic_below_json", "dynamic_copy_shapes", "random_choice_sequences", "dynamic_random_choice", "mmap_two_maps", "struct_pack_into_mmap"}
# A module whose function victim(x) is given other code: whole images that lie
LIES = """import math

WORD = "abc"


class Thing:
    def __init__(self, n):
        self.n = n
        self.word = "w"

    def show(self):
        return self.n


def numbers():
    yield 1
    yield 2


def second(a, b):
    return b


def victim(x):
    global WORD
    t = Thing(x)
    for i in numbers():
        WORD = second(t.show(), math.sqrt(2.5))
    try:
        xs = [1, "a"]
        d = {"a": 1}
        d["n"] = xs
        print(x.name)
    except ValueError as e:
        print(e)
    return len(WORD)
"""
# Code of victim(x: Any) -> Any in tests/image_listing.py's notation, x in register 0: honest code that runs, and the same
# with a lie, `{honest;lie}` (or several lies, each an image), and what the refusal says of it. `try:`, `out:` and `caught:` are
# the range of a handler of any exception (register 9) and its target.
JOIN = "LOADB 1 1\nJF 1 >other\nLOADK 2 K=abc\nJMP 0 >meet\nother:\n"
LIED: list[tuple[str, str, list[str]]] = [
    ("a number used as a reference", "LOADK 1 K=abc\n{;LOADI 1 4096}\nSTRLEN 2 1\nBOX 3 2 | T=int\nRET 3", ["holds an int, not a str"]),
    ("a number returned as an Any", "LOADI 1 4096\nBOX 2 1 | T=int\nRET {2;1}", ["a result of another type"]),
    ("a float used as a list", "LOADK 1 K=abc\nBOX 2 1 | T=Any\nLOADI 3 5\nI2F 4 3\n{;LLEN 5 4}\nBOX 2 3 | T=int\nRET 2", ["the length of what is no list"]),
    ("a box of another type", "LOADI 1 4096\nBOX 2 1 | {T=int;T=list;T=exc;T=gen;T=bool}\nRET 2", ["holds an int, not a value of type list[Any]", "holds an int, not a value of type BaseException", "holds an int, not a value of type generator", "holds an int, not a value of type bool"]),
    ("two paths that meet", JOIN + "{LOADK 2 K=w;LOADI 2 77;NOP 0}\nmeet:\nSTRLEN 3 2\nBOX 4 3 | T=int\nRET 4", ["(STRLEN): register 2 holds nothing known, not a str", "(STRLEN): register 2 holds an object or None of type str, not a str"]),
    ("two bools and an int", "LOADB 1 1\nLOADB 2 0\n{;LOADI 2 77}\nBOR 3 1 2\nBOX 4 3 | T=bool\nRET 4", ["holds an int, not a value of type bool"]),
    ("an exception's edge", "LOADK 2 K=abc\ntry:\nDYN 3 0 1 | {len}\n{;LOADI 2 77}\nDYN 3 0 1 | {len}\nout:\nRET 0\ncaught:\nSTRLEN 3 2\nBOX 4 3 | T=int\nRET 4", ["(STRLEN): register 2 holds nothing known, not a str"]),
    ("a loop's jump back", "LOADK 1 K=abc\nLOADI 4 0\nLOADI 5 3\nLOADI 6 1\nagain:\nSTRLEN 2 1\nLOADK 1 K=w\n{;LOADI 1 77}\nFORLT 4 5 6 | >again\nBOX 3 2 | T=int\nRET 3", ["(STRLEN): register 1 holds"]),
    ("a field's offset", "NEW 7 C=lies.Thing\nMOV 8 7\nMOV 9 0\nCALL 8 2 | F=lies.Thing.__init__\nGETF 1 7 {0;2;3;200}\nNOTNONE 1 3 | 0\nRET 1", ["a field out of range"] * 3),
    ("a field set to another type", "NEW 7 C=lies.Thing\nLOADI 1 4096\nBOX 2 1 | T=int\nSETF 7 0 {2;1}\nRET 0", ["holds an int, not a value of type Any"]),
    ("a field of what is no object", "NEW 7 C=lies.Thing\nMOV 8 7\nMOV 9 0\nCALL 8 2 | F=lies.Thing.__init__\nGETF 1 {7;0} 0\nRET 0", ["holds an Any, not an object of a class of the module's"]),
    ("a field used as another type", "NEW 7 C=lies.Thing\nMOV 8 7\nMOV 9 0\nCALL 8 2 | F=lies.Thing.__init__\nGETF 1 7 1\n{;STRLEN 2 1}\nRET 0", ["holds an Any, not a str"]),
    ("a comparison of an int and a float", "LOADI 1 1\nI2F 2 1\nCMPIF 3 1 2 | {5;6;7}\nCMPIF 3 2 1 | 13\nRET 0", ["a comparison of an unknown kind"] * 2),
    ("a comparison that nothing reaches", "RET 0\nCMPIF 3 1 2 | {5;7;14}", ["a comparison of an unknown kind"] * 2),
    ("the constants' end", "LOADK 1 {K=abc;K=+;K=+9000}\nRET 0", ["a constant out of range", "a constant out of range"]),
    ("the variables' end", "GETG 1 {G=lies.WORD;G=+;G=+9000}\nSETG 0 G=lies.WORD\nRET 0", ["a variable out of range", "a variable out of range"]),
    ("the variables' end, set", "SETG 0 {G=lies.WORD;G=+;G=lies.$done}\nRET 0", ["a variable out of range", "holds an Any, not a value of type bool"]),
    ("the functions' end", "MOV 8 0\nMOV 9 0\nCALL 8 2 | {F=lies.second;F=+;F=+90000}\nRET 8", ["a function out of range", "a function out of range"]),
    ("the natives' end", "LOADK 8 K=abc\nLOADI 1 2\nI2F 8 1\nCALLN 8 1 | {N=math.sqrt;N=+;N=+90000}\nRET 0", ["a native out of range", "a native out of range"]),
    ("the classes' end", "NEW 7 {C=lies.Thing;C=+;C=+9000}\nRET 0", ["a class out of range", "a class out of range"]),
    ("the type of a class made for the module itself", "TOSTR 1 0 | {T=Any;T=lies._snk_own_Thing}\nRET 0", ["the type of a class that a loaded module made for itself"]),
    ("the types' end", "LOADI 1 1\nBOX 2 1 | {T=int;T=+;T=+90000}\nRET 2", ["a type out of range", "a type out of range"]),
    ("the methods' end", "NEW 7 C=lies.Thing\nMOV 8 7\nMOV 9 0\nCALL 8 2 | F=lies.Thing.__init__\nMOV 8 7\nCALLV 8 1 | {1;2;-1}\nRET 0", ["a method out of range", "a method out of range"]),
    ("the registers' end", "MOV {8;16;255} 0\nRET 0", ["a register out of range"] * 2),
    ("the code's end", "LOADB 1 1\nJF 1 {0;2;-3;9000}\nRET 0", ["a jump out of the function"] * 3),
    ("a jump into an instruction", "LOADB 1 1\nJF 1 {2;1}\nBOX 2 0 | T=Any\nRET 0", ["a jump to no instruction"]),
    ("no return", "MOV 1 0\n{RET 0;MOV 2 0}", ["its code runs past its end"]),
    # (nothing runs what follows the RET, but the JIT reads it)
    ("a jump that nothing reaches", "RET 0\nJF 0 {-2;-3;0;-32768;9000}", ["a jump out of the function"] * 4),
    ("a jump that nothing reaches, into an instruction", "RET 0\nBOX 2 0 | T=Any\nJFLTI 1 2 0 | {-4;-3}", ["a jump to no instruction"]),
    ("a constant that nothing reaches", "RET 0\nLOADK 1 {K=abc;K=+;K=+9000}", ["a constant out of range"] * 2),
    ("a variable that nothing reaches", "RET 0\n{GETG 1 G=lies.WORD;GETG 1 G=+9000;SETG 1 G=+}", ["a variable out of range"] * 2),
    ("a function that nothing reaches", "RET 0\nCALL 8 2 | {F=lies.second;F=+;F=+90000}", ["a function out of range"] * 2),
    ("a native that nothing reaches", "RET 0\nCALLN 8 1 | {N=math.sqrt;N=+;N=+90000}", ["a native out of range"] * 2),
    ("a class that nothing reaches", "RET 0\nNEW 7 {C=lies.Thing;C=+;C=+9000}", ["a class out of range"] * 2),
    ("a type that nothing reaches", "RET 0\nBOX 2 0 | {T=Any;T=+;T=+90000}", ["a type out of range"] * 2),
    ("too few arguments", "MOV 8 0\nMOV 9 0\nCALL 8 {2;1;0;3} | F=lies.second\nRET 8", ["another number of arguments"] * 3),
    ("arguments past the registers", "MOV 14 0\nMOV 15 0\nCALL {14;15} 2 | F=lies.second\nRET 0", ["arguments out of range"]),
    ("arguments of another type", "MOV 8 0\nMOV 9 0\n{;LOADI 9 4096}\nCALL 8 2 | F=lies.second\nRET 8", ["holds an int, not a value of type Any"]),
    ("a native's signature", "LOADI 1 2\nI2F 8 1\n{;LOADK 8 K=abc;MOV 8 1;MOV 8 0}\nCALLN 8 1 | N=math.sqrt\nRET 0", ["not what the native takes (f)"] * 3),
    ("a native's arguments", "LOADI 1 2\nI2F 8 1\nI2F 9 1\nCALLN 8 {1;0;2} | N=math.sqrt\nRET 0", ["a native with too few arguments", "a native with too many arguments"]),
    ("a native's result", "LOADI 1 2\nI2F 8 1\nCALLN 8 1 | N=math.sqrt\nBOX 2 8 | {T=float;T=Any}\nRET 2", ["holds a float"]),
    ("a generator that is none", "CALL 8 0 | F=lies.numbers\nLOADNIL 7 0\nRESUME 9 {8;0;7} 7 | 1\nRET 0", ["what is no generator"] * 2),
    ("a generator's own object", "NEW 7 C=lies.Thing\nCALL 8 0 | F=lies.numbers\nLOADNIL 6 0\nRESUME 9 {8;7} 6 | 1\nRET 0", ["what is no generator"]),
    ("a generator's value", "CALL 8 0 | F=lies.numbers\nLOADNIL 7 0\nRESUME 9 8 7 | 1\nJT 10 >end\n{;STRLEN 1 9}\nend:\nRET 0", ["not a str"]),
    ("a generator out of an Any", "DYNTO 8 0 | T=gen\nLOADNIL 7 0\nRESUME 9 8 7 | 1\n{;STRLEN 1 9}\nRET 0", ["holds a loop's value, not a str"]),
    ("a generator's frame", "{MOV 1 0;GEN 0;YIELD 0}\nRET 0", ["a generator that says not what it yields", "a yield outside a generator"]),
    ("a generator's frame, later", "MOV 1 0\n{;GEN 0}\nRET 0", ["a generator that begins elsewhere"]),
    ("a resumption's end", "CALL 8 0 | F=lies.numbers\nLOADNIL 7 0\nRESUME {14;15} 8 7 | 1\nRET 0", ["a resumption's result out of range"]),
    ("an operation's window", "MOV 14 0\nMOV 15 0\nDYN 1 {14;15} 2 | 0\nRET 0", ["operands out of range"]),
    ("a list's items", "LOADI 1 4096\nBOX 2 1 | T=int\nNEWLIST 3 {2;1} 1 | 0\nNOP 3 T=list\nBOX 4 3 1 | T=list\nRET 4", ["holds an int, not a value of type Any"]),
    ("an item of an Any", "LOADI 1 4096\nBOX 2 1 | T=int\nNEWLIST 3 2 1 | 0\nNOP 3 T=list\nBOX 4 3 1 | T=list\nLOADI 5 0\nLSETV {4;1;4;4;4;4} {5;5;4;5;5;5} {1;1;1;4;1;1} | {A=int;A=int;A=int;A=int;A=str;A=int}\nLGETV 6 {4;4;4;4;4;1} 5 | A=int\nBOX 7 6 | T=int\nRET 7",
     ["(LSETV): register 1 holds an int, not an Any", "(LSETV): register 4 holds an Any, not an int", "(LSETV): register 4 holds an Any, not a value of type int", "an item of another type than an int or a float", "(LGETV): register 1 holds an int, not an Any"]),
    ("a list's kind", "NEWLIST 3 0 1 | {0;1;4;900}\nNOP 3 T=list\nBOX 4 3 1 | T=list\nRET 4", ["a list of another kind than its type's"] * 3),
]
# (a module that is refused when it is loaded, what the ImportError says)
NOT_LOADED = {
    "aside": ("import other\n", "ImportError the program has the module 'other' but does not export it: name it in modules in [exports] of snakehead.toml"),
    "nameless": ("from api import nothing\n", "ImportError cannot import name 'nothing' from 'api' (unknown location)"),
}
# a program that loads a module and calls its functions with a few values
CALLER = '''import importlib
import sys
from typing import Any

import api
import other


class App:
    def add(self, name: str, f: Any) -> int:
        try:
            print(name, f(3))
        except Exception as e:
            print(type(e).__name__)
        return 1


def use(x: Any) -> None:
    str(x)
    repr(x)
    if hasattr(x, "greet"):
        x.greet()
    if hasattr(x, "__iter__"):
        for i, _ in enumerate(x):
            if i > 20:
                break


def main() -> None:
    api.note(other.WHAT)
    sys.path.append(sys.argv[1])
    sys.setrecursionlimit(200)
    try:
        m = importlib.import_module(sys.argv[2])
    except BaseException as e:   # (a module's own sys.exit() too)
        print(type(e).__name__, e)
        return
    arguments: list[Any] = [(), (App(),), (3,), ("a b",), (2, [1, "x"])]
    for name in sys.argv[3].split(","):
        f = getattr(m, name, None)
        for xs in arguments:
            if callable(f):
                try:
                    use(f(*xs))
                except BaseException as e:
                    str(e)
    print("called")


main()
'''


class Suite:
    def __init__(self, snakehead: Path, shvm: Path, out: Path) -> None:
        self.snakehead, self.shvm, self.out = snakehead, shvm, out
        # (AddressSanitizer's own limit on the memory a process holds: an address space's would not leave it room)
        self.env = {**os.environ, "SNAKEHEAD_SHVM": str(shvm), "SNAKEHEAD_HASH_SEED": "0", "ASAN_OPTIONS": "hard_rss_limit_mb=1500"}
        self.failures = 0
        self.wraps = False   # (--int 64)
        self.compiled: list[str] | None = None   # (the options of `snakehead build`, where the programs are compiled to C++)
        self.stress = False
        self.sanitized = False
        self.slow = False   # (a collection at every safe point)
        self.programs: dict[str, list[str]] = {}
        self.native = False   # (the modules are compiled to C++ too: --native)
        self.refuses = False   # (the programs are built with native = false in [load])

    def program(self, directory: Path, name: str, project: str = "") -> list[str]:
        """The command that runs the program `name` of a directory: on the VM, or compiled to C++."""
        if name not in self.programs:
            options = ["--manifest-path", project] if project else []
            if self.refuses:   # (the project's file with native = false in [load])
                own = directory / (project or "snakehead.toml")
                made = self.out / "projects" / name / own.name
                made.parent.mkdir(parents=True, exist_ok=True)
                text = own.read_text(encoding="utf-8")
                made.write_text(text.replace("[load]", "[load]\nnative = false") if "[load]" in text else text + "\n[load]\nnative = false\n", encoding="utf-8")
                options = ["--manifest-path", str(made)]
            if self.compiled is None:
                image = self.out / f"{name}.shbc"
                r = subprocess.run([str(self.snakehead), "build", "--vm", *options, f"{name}.py", "-o", str(image)], cwd=directory, capture_output=True, text=True,
                                   # (the first one with a new compiler makes the image of the standard library)
                                   timeout=120 if self.programs else 900)
                self.programs[name] = [str(self.shvm), str(image)]
            else:
                # (a build directory for all of them: it has the VM's objects)
                r = subprocess.run([str(self.snakehead), "build", *self.compiled, *options, f"{name}.py", "--build-dir", str(self.out / "build")], cwd=directory, env={**os.environ, "PYTHON": str(self.out / "no-python")},   # (a build runs no Python)
                                   capture_output=True, text=True, encoding="utf-8", timeout=1200)
                self.programs[name] = r.stdout.splitlines()[-1:]
            if r.returncode != 0:
                sys.exit(f"the program {name} does not compile:\n{r.stdout[-3000:]}{r.stderr[-6000:]}")
        return self.programs[name]

    def made_files(self) -> None:
        """What the compiler makes for the VM in a program: the same as runtime/vm's scripts make for shvm."""
        program = Path(self.program(HERE, "derive_app", "derive.toml")[0])
        scripts = self.out / "scripts"
        scripts.mkdir()
        for script in system.write(scripts):
            if script.read_bytes() != (program.parent / script.name).read_bytes():
                self.fail(f"{script.name}: compiler/ocaml/src/driver/vm_system.ml does not write what runtime/vm/system.py does")
        cache = Path(os.environ.get("SNAKEHEAD_CACHE_DIR") or Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "snakehead")
        made = sorted((cache / "stencils").glob("*/jit_stencils.h"), key=lambda f: f.stat().st_mtime)
        if made and shutil.which("clang++") is not None:
            r = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "jit" / "build_stencils.py"), "-o", str(scripts / "jit_stencils.h"), "--gc", "incremental", "--border",
                                "--machine", "aarch64" if platform.machine() in ("aarch64", "arm64") else "x86_64"],
                               capture_output=True, text=True, timeout=300)
            if r.returncode == 0 and (scripts / "jit_stencils.h").read_bytes() != made[-1].read_bytes():
                self.fail("jit_stencils.h: compiler/ocaml/src/driver/stencils.ml does not make what runtime/vm/jit/build_stencils.py does")

    def fail(self, what: str, detail: str = "") -> None:
        self.failures += 1
        print(f"FAIL {what}" + (f"\n{detail}" if detail else ""))

    def compiled_module(self, source: Path, image: Path) -> subprocess.CompletedProcess[str]:
        """`snakehead build --lib` of a copy of the source, as what it makes is beside that; the library in the image's place."""
        # (half of them of the other profile: a module goes with a program of either, and with the VM)
        options = [o for o in self.compiled or [] if o != "--release"] + (["--release"] if zlib.crc32(image.stem.encode()) % 2 else [])
        place = self.out / "sources" / f"{image.parent.name}-{image.stem}"
        shutil.rmtree(place, ignore_errors=True)
        place.mkdir(parents=True)
        copy = place / (source.name if source.is_dir() else f"{image.stem}.py")
        shutil.copytree(source, copy) if source.is_dir() else shutil.copy(source, copy)
        r = subprocess.run([str(self.snakehead), "build", "--lib", *options, str(copy), "-j", "1", "--build-dir", str(place / "build")], capture_output=True, text=True, encoding="utf-8", timeout=600)
        if r.returncode == 0:
            shutil.move(place / f"lib{image.stem}.so", image.parent / f"lib{image.stem}.so")
        return r

    def module(self, source: Path, image: Path) -> subprocess.CompletedProcess[str]:
        return subprocess.run([str(self.snakehead), "build", "--lib", "--vm", str(source), "-o", str(image)], capture_output=True, text=True, encoding="utf-8", timeout=120)

    def verify(self, name: str, image: Path) -> str:
        r = subprocess.run([str(self.shvm), "--verify", name, str(image)], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=120)
        return "" if r.returncode == 0 else (r.stdout + r.stderr).strip() or f"exit status {r.returncode}"

    # -- the same as CPython ----------------------------------------------------------------

    def compare(self) -> None:
        images = self.out / "images"
        images.mkdir()
        with ThreadPoolExecutor(os.cpu_count() or 2) as ex:
            made = list(ex.map(lambda p: (self.compiled_module if self.native and p not in BYTECODE else self.module)(HERE / "plugins" / p, images / (Path(p).stem + ".shbc")), PLUGINS))
        for p, r in zip(PLUGINS, made, strict=True):
            if r.returncode != 0:
                self.fail(f"plugins/{p}", r.stderr)
        if self.native:   # (and the list says no more than it has to)
            for p in BYTECODE:
                r = self.compiled_module(HERE / "plugins" / p, self.out / Path(p).with_suffix(".shbc"))
                self.expect(f"plugins/{p}, compiled", r.stderr, BYTECODE[p])
        want = subprocess.run([sys.executable, "-B", "app.py", "plugins"], cwd=HERE, capture_output=True, text=True, encoding="utf-8", timeout=60)
        got = subprocess.run([*self.program(HERE, "app"), str(images)], cwd=HERE, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=1800)
        if self.native:   # (a compiled module that is running has its functions from the start: docs/usage.md)
            want.stdout = want.stdout.replace("two sees False", "two sees True")
        if (want.returncode, want.stdout) != (got.returncode, got.stdout) or want.returncode != 0:
            self.fail("app.py", f"CPython ({want.returncode}):\n{want.stdout}{want.stderr}\nhere ({got.returncode}):\n{got.stdout}{got.stderr}")
        # calls and exceptions through both, with their tracebacks (without the files' directories, and the marks under a line)
        def plain(text: str) -> str:
            return re.sub(r"(?m)^ +[~^]+\n", "", re.sub(r'File "[^"]*?([^"/\\]+)"', r'File "\1"', text))
        through = self.program(HERE, "through", "sides.toml")
        # (not the depths where each level collects, or has a sanitizer's frames: the C stack is short for them)
        deep = [] if self.stress or self.sanitized else ["deep"] if self.native or self.compiled is not None else ["depths", "deep"]
        for what in (*deep, "through", "cause", "own"):
            w = subprocess.run([sys.executable, "-B", "through.py", "plugins", what], cwd=HERE, capture_output=True, text=True, encoding="utf-8", timeout=60)
            g = subprocess.run([*through, str(images), what], cwd=HERE, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=1800)
            if (w.returncode, w.stdout, plain(w.stderr)) != (g.returncode, g.stdout, plain(g.stderr)):
                self.fail(f"through.py {what}", f"CPython ({w.returncode}):\n{w.stdout}{plain(w.stderr)}\nhere ({g.returncode}):\n{g.stdout}{g.stderr}")
        # functions of a module that typed code of the program calls
        # and containers that go to the program while an operation on them is under way
        for name, project in (("callbacks", "typed.toml"), ("holding", "sides.toml")):
            w = subprocess.run([sys.executable, "-B", f"{name}.py", "plugins"], cwd=HERE, capture_output=True, text=True, encoding="utf-8", timeout=60)
            g = subprocess.run([*self.program(HERE, name, project), str(images)], cwd=HERE, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=1800)
            if (w.returncode, w.stdout) != (g.returncode, g.stdout):
                self.fail(f"{name}.py", f"CPython ({w.returncode}):\n{w.stdout}{w.stderr}\nhere ({g.returncode}):\n{g.stdout}{g.stderr}")
        # what each side takes for granted of the other; and modules that are loaded, or that import one of the program's, before
        # the program has run that itself
        for name, project, args in [("early_app", "early.toml", []), ("reads_app", "reads.toml", []), *((f"reads_{n}_app", f"reads_{n}.toml", []) for n in ("import", "called", "inside")), ("own_names_app", "own_names.toml", []), ("sets_app", "sets.toml", []), ("keeps_app", "keeps.toml", []), ("named_app", "named.toml", []), ("shares_app", "shares.toml", []), ("std_app", "std.toml", []), ("derive_app", "derive.toml", []), *(("across_app", "across.toml", [n]) for n in ACROSS), *(("given_app", "given.toml", [n]) for n in ("iterables", "tables", "functions")),
                                    ("open_all_app", "open_all.toml", ["open_bare", "open_hinted"])]:
            if self.wraps and name == "std_app":   # (it imports decimal, which needs ints of any size)
                continue
            w = subprocess.run([sys.executable, "-B", f"{name}.py", "plugins", *args], cwd=HERE, capture_output=True, text=True, encoding="utf-8", timeout=60)
            g = subprocess.run([*self.program(HERE, name, project), str(images), *args], cwd=HERE, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=1800)
            if (w.returncode, w.stdout) != (g.returncode, g.stdout) or w.returncode != 0:
                self.fail(" ".join([f"{name}.py", *args]), f"CPython ({w.returncode}):\n{w.stdout}{w.stderr}\nhere ({g.returncode}):\n{g.stdout}{g.stderr}")
        if self.compiled is None:   # (dynamic code in C++ has no form for an iterator of typed code's)
            g = subprocess.run([*self.program(HERE, "steps", "steps.toml"), str(images)], cwd=HERE, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=1800)
            if (g.returncode, g.stdout) != (0, STEPS):
                self.fail("steps.py", f"wanted:\n{STEPS}\nhere ({g.returncode}):\n{g.stdout}{g.stderr}")
        g = subprocess.run([*self.program(HERE, "given_app", "given.toml"), str(images), "wrong"], cwd=HERE, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=1800)
        if (g.returncode, g.stdout) != (0, GIVEN_WRONG):
            self.fail("given_app.py wrong", f"wanted:\n{GIVEN_WRONG}\nhere ({g.returncode}):\n{g.stdout}{g.stderr}")
        # the program's containers keep their types, a hint or none
        g = subprocess.run([*self.program(HERE, "strict_app", "strict.toml"), str(images)], cwd=HERE, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=600)
        if (g.returncode, g.stdout) != (0, STRICT):
            self.fail("strict_app.py", f"wanted:\n{STRICT}\nhere ({g.returncode}):\n{g.stdout}{g.stderr}")
        # a class of a module that derives from the program's: what it cannot have
        for name, refused in (*(() if self.wraps else (("derive_refused", DERIVE_REFUSED),)), ("derive_data_refused", DATA_REFUSED), ("derive_line_refused", LINE_REFUSED)):
            g = subprocess.run([*self.program(HERE, "derive_app", "derive.toml"), str(images), name], cwd=HERE, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=600)
            for says in refused:
                self.expect(name, g.stdout + g.stderr, says)
        # an import of every name that would give a built-in another value
        (self.out / "star_taken.py").write_text("from os import *\n\n\ndef main():\n    print(open)\n", encoding="utf-8")
        self.module(self.out / "star_taken.py", images / "star_taken.shbc")
        g = subprocess.run([*self.program(HERE, "derive_app", "derive.toml"), str(images), "star_taken"], cwd=HERE, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=600)
        self.expect("star_taken", g.stdout + g.stderr, "ImportError: from os import *: it gives 'open' another value, a built-in or a name that this module has bound before")
        # the standard modules that the program refuses (std.toml), and those that it would have to import itself
        for name, says in [("std_refused", "ImportError the program does not let the modules that it loads import 'xml' (refuse in [load] of its snakehead.toml)"),
                           ("std_library", "ModuleNotFoundError No module named 'bz2' (it needs a C library: a program that imports it itself gives it to the modules that it loads)")]:
            if self.wraps:
                break
            g = subprocess.run([*self.program(HERE, "std_app", "std.toml"), str(images), name], cwd=HERE, env=self.env, capture_output=True, text=True, encoding="utf-8", timeout=600)
            self.expect(name, g.stdout, says)
        # what CPython has no word for: a source without its image, and what the file's name is
        shutil.copy(HERE / "plugins" / "maths.py", images / "only_source.py")
        for name, says in [("only_source", f"ModuleNotFoundError No module named 'only_source' ({images}/only_source.py is there, but a program loads bytecode: "
                            f"make it with `snakehead build --lib --vm {images}/only_source.py`)")]:
            self.expect(name, self.call(images, name, "register"), says)

    def expect(self, what: str, got: str, says: str) -> None:
        if says.replace("\\", "/") not in got.replace("\\", "/"):
            self.fail(what, f"  wanted: {says}\n  got:    {got.strip()}")

    # -- what is refused ----------------------------------------------------------------------

    def caller(self) -> None:
        d = self.out / "caller"
        d.mkdir()
        shutil.copy(HERE / "api.py", d)
        shutil.copy(HERE / "snakehead.toml", d)
        (d / "other.py").write_text('WHAT = "x"\n', encoding="utf-8")
        (d / "caller.py").write_text(CALLER, encoding="utf-8")
        self.program(d, "caller")
        for what, (source, options, says) in NOT_BUILT.items():
            (d / f"{what}.py").write_text(source, encoding="utf-8")
            (d / f"{what}.toml").write_text("", encoding="utf-8")
            r = subprocess.run([str(self.snakehead), "build", "--manifest-path", f"{what}.toml", *options, f"{what}.py", "--build-dir", str(d / "none")], cwd=d, capture_output=True, text=True, timeout=120)
            self.expect(what, r.stderr, says)

    def run(self, directory: Path, name: str, functions: str, timeout: float = 60, limit: int = 0) -> subprocess.CompletedProcess[bytes]:
        def bounded() -> None:
            import resource
            resource.setrlimit(resource.RLIMIT_AS, (limit, limit))
        return subprocess.run([*self.program(self.out / "caller", "caller"), str(directory), name, functions], capture_output=True, stdin=subprocess.DEVNULL, env=self.env,
                              timeout=timeout, preexec_fn=bounded if limit and os.name != "nt" else None)

    def call(self, directory: Path, name: str, functions: str) -> str:
        r = self.run(directory, name, functions)
        return (r.stdout + r.stderr).decode("utf-8", "replace")

    def refusals(self) -> None:
        d = self.out / "refused"
        d.mkdir()
        (d / "says_typed.py").write_text("# snakehead: mode=snakehead\ndef f(n: int) -> int:\n    return n\n", encoding="utf-8")
        r = self.module(d / "says_typed.py", d / "says_typed.shbc")
        self.expect("says_typed.py", f"exit status {r.returncode}\n{r.stderr}", "exit status 0\n")
        self.expect("says_typed.py", r.stderr, "says_typed.py:1:14: warning: mode=snakehead says nothing yet in a module that a program loads while it runs")
        for name, (source, says) in NOT_COMPILED.items():
            (d / f"{name}.py").write_text(source, encoding="utf-8")
            r = self.module(d / f"{name}.py", d / f"{name}.shbc")
            if r.returncode == 0:
                self.fail(name, "it compiles")
            self.expect(name, r.stderr, says)
        for name, (source, says) in NOT_LOADED.items():
            (d / f"{name}.py").write_text(source, encoding="utf-8")
            r = self.module(d / f"{name}.py", d / f"{name}.shbc")
            if r.returncode != 0:
                self.fail(name, r.stderr)
            self.expect(name, self.call(d, name, "f"), says)
        good = (self.out / "images" / "hello.shbc").read_bytes()
        subprocess.run([str(self.snakehead), "build", "--vm", "caller.py", "-o", "caller.shbc"], cwd=self.out / "caller", capture_output=True, timeout=120)
        image = image_listing.read_image(good)
        end = image.parts[-1][2]
        first = next(f for f in image.funcs if f.name == "hello.cube")
        code = bytearray(good)
        struct.pack_into("<I", code, first.code_at, image_listing.OPS.index("ADDF") | 0 << 8)
        damaged = {
            "version": (good[:4] + b"\x07\0" + good[6:], "it is an image of version 7, where this program runs version "),
            "instructions": (good[:end] + b"\0\0\0\0" + good[end + 4:], "it is made for another set of instructions"),
            "program": ((self.out / "caller" / "caller.shbc").read_bytes(), "it is a program, not a module"),
            "text": (b"print('hello')\n", "it is no image (it has no SHBC header)"),
            "short": (good[: end + 8], "the image is truncated"),
            "types": (bytes(code), "hello.cube, instruction 0 (ADDF): register 0 holds an Any, not a float"),
        }
        for what, (data, says) in damaged.items():
            place = self.out / "refused" / what
            place.mkdir()
            (place / "hello.shbc").write_bytes(data)
            self.expect(what, self.call(place, "hello", "cube"), f"ImportError cannot load {place}/hello.shbc: ")
            self.expect(what, self.call(place, "hello", "cube"), says)
        (d / "renamed.shbc").write_bytes(good)
        self.expect("renamed", self.call(d, "renamed", "cube"), "renamed.shbc: it defines hello.")

    def native_refusals(self) -> None:
        """Compiled modules that are refused before anything of them runs, or for what the system says."""
        options = self.compiled or []
        d = self.out / "native"
        d.mkdir()
        (d / "loud.py").write_text("print('it ran')\n\n\ndef f():\n    return 1\n", encoding="utf-8")
        r = self.compiled_module(d / "loud.py", d / "loud.shbc")
        if r.returncode != 0:
            return self.fail("loud", r.stderr)
        good = (d / "libloud.so").read_bytes()
        key = b"\nsnakehead-module-key\n"
        at = good.index(key) + len(key)
        lines = good[at:good.index(b"\0", at)].decode().splitlines()

        def other(what: str) -> bytes:
            """The library with the last letter of one of its key's lines changed"""
            line = next(x for x in lines if x.startswith(what + " ")).encode()
            return good.replace(line + b"\n", line[:-1] + (b"0" if line[-1:] != b"0" else b"1") + b"\n", 1)
        def with_line(what: str, value: str) -> bytes:
            """... with another value in the line (what follows the key in the file is written over: it is refused before it is opened)"""
            text = "\n".join(f"{what} {value}" if x.split(" ")[0] == what else x for x in lines) + "\n\0"
            return good[:at] + text.encode() + good[at + len(text.encode()):]
        machine = bytearray(good)
        struct.pack_into("<H", machine, 18, 183 if platform.machine() == "x86_64" else 62)   # (e_machine)
        fixed = any("build.int=" in x for x in options)
        cases = {
            **{what: (other(what), f"it does not go with this program: {what} ") for what in ("snakehead", "compiler", "runtime")},
            "int": (with_line("int", "64"), "int 64, where the program has big" if not fixed else "int 64"),
            "collector": (with_line("collector", "mini"), "collector mini, where the program has incremental"),
            "threads": (with_line("threads", "several"), "threads several, where the program has one at a time"),
            "flags": (with_line("flags", "-DX"), "flags -DX, where the program has "),
            "cpu": (with_line("cpu", "amx"), "its code is for a processor with amx (cpu in [profile.NAME]), which this one has not"),
            "two": (with_line("threads", "several").replace(b"collector incremental", b"collector incrementaL", 1), "; threads several, where"),
            "machine": (bytes(machine), "it is for another kind of processor"),
            "key": (good.replace(key, b"\nsnakehead-module-kex\n"), "it is no compiled module of Snakehead's"), "text": (b"print('hello')\n", "it is no compiled module of Snakehead's"),
            "cut": (good[: at + 2000], "the file is cut"),
        }
        if fixed:
            del cases["int"]
        checked = self.compiled is not None and "--release" not in options
        if not checked:   # (a module with the runtime's checks in a program without them)
            r = subprocess.run([str(self.snakehead), "build", "--lib", *options, f"--config=profile.{'release' if '--release' in options else 'dev'}.debug-checks=true", str(d / "loud.py"), "--build-dir", str(d / "build")], capture_output=True, text=True, timeout=600)
            cases["checks"] = ((d / "libloud.so").read_bytes() if r.returncode == 0 else b"", "checks on, where the program has off")
            (d / "libloud.so").write_bytes(good)
        for what, (data, says) in cases.items():
            place = d / what
            place.mkdir()
            (place / "libloud.so").write_bytes(data)
            got = self.call(place, "loud", "f")
            self.expect(what, got, f"ImportError cannot load {place}/libloud.so: ")
            self.expect(what, got, says)
            if "it ran" in got:
                self.fail(what, got)
        self.expect("loud", self.call(d, "loud", "f"), "it ran\ncalled")
        (d / "relative").mkdir()
        (d / "relative" / "libloud.so").write_bytes(good)
        # another file's name, and the first of two in one directory
        (d / "librenamed.so").write_bytes(good)
        self.expect("renamed", self.call(d, "renamed", "f"), "librenamed.so: it is the module loud")
        (d / "loud.shbc").write_bytes(b"no image")
        self.expect("both", self.call(d, "loud", "f"), "it ran\ncalled")
        # one that does not go with the program: the bytecode beside it, which the log says; not where the library is broken, or one of the two is old
        r = self.module(d / "loud.py", d / "bytecode.shbc")
        if r.returncode != 0:
            self.fail("bytecode.shbc", r.stderr)
        shutil.copy(d / "bytecode.shbc", d / "loud.shbc")
        self.expect("both, whole", self.call(d, "loud", "f"), "it ran\ncalled")
        for what in ("runtime", "text", "two"):
            shutil.copy(d / "bytecode.shbc", d / what / "loud.shbc")
            self.expect(f"{what}, with bytecode", self.call(d / what, "loud", "f"), "it ran\ncalled")
        logged = subprocess.run([*self.program(self.out / "caller", "caller"), str(d / "runtime"), "loud", "f"], capture_output=True, text=True, env={**self.env, "SNAKEHEAD_LOAD_LOG": "1"}, timeout=60)
        self.expect("log", logged.stderr, f"snakehead: {d}/runtime/libloud.so is not used: it does not go with this program: runtime ")
        self.expect("log", logged.stderr, f"snakehead: the module loud is {d}/runtime/loud.shbc\n")
        shutil.copy(d / "bytecode.shbc", d / "cut" / "loud.shbc")
        self.expect("cut, with bytecode", self.call(d / "cut", "loud", "f"), "the file is cut")
        (d / "later").mkdir()
        (d / "later" / "loud.py").write_text("print('it ran again')\n\n\ndef f():\n    return 2\n", encoding="utf-8")
        for place in ("runtime", "."):
            self.module(d / "later" / "loud.py", d / place / "loud.shbc")
            self.expect("another source", self.call(d / place, "loud", "f"), "were made of different sources, so that it matters which of them is used: build both again, or remove one")
        shutil.copy(d / "bytecode.shbc", d / "loud.shbc")
        # other options than the program's; and a program that refuses such modules
        for own in (['--config=profile.dev.debug="none"'], ["--release", '--config=profile.release.debug="none"']):   # (these change nothing that the two must agree on)
            r = subprocess.run([str(self.snakehead), "build", "--lib", *[o for o in options if o != "--release"], *own, str(d / "loud.py"), "--build-dir", str(d / "build")], capture_output=True, text=True, timeout=600)
            if r.stdout.strip() != f"{d}/libloud.so":
                self.fail(" ".join(own), r.stdout + r.stderr)
            self.expect(" ".join(own), self.call(d, "loud", "f"), "it ran\ncalled")
        (d / "loud.shbc").unlink()
        if self.compiled is not None:
            self.refuses = True
            self.programs.pop("caller")
            self.expect("native = false in [load]", self.call(d, "loud", "f"), f"ModuleNotFoundError No module named 'loud' ({d}/libloud.so is there, but this program loads no modules compiled to C++: native = false in [load] of its snakehead.toml, or a build that has none, as a release's own VM: native = true there builds one that has; bytecode is made with `snakehead build --lib --vm`")
            self.refuses = False
            self.programs.pop("caller")
        for wrong, says in ((["--config=build.static-cxx=true"], "need the C++ standard library that the program shares with them: not with static-cxx = true in [build]"), (["--config=build.cxx-modules=true"], "are not built as C++ modules")):
            r = subprocess.run([str(self.snakehead), "build", "--lib", *wrong, str(d / "loud.py"), "--build-dir", str(d / "build")], capture_output=True, text=True, timeout=120)
            self.expect(" ".join(wrong), r.stderr, says)
        # what else has the library's name: CPython's module libloud, and a library that is not Snakehead's
        for f, says in (("libloud.py", "cannot be beside"), ("libloud.so", "is no library of Snakehead's: it is not written over")):
            place = d / f"beside-{f}"
            place.mkdir()
            shutil.copy(d / "loud.py", place)
            (place / f).write_bytes(b"x = 1\n")
            r = subprocess.run([str(self.snakehead), "build", "--lib", *options, str(place / "loud.py"), "--build-dir", str(d / "build")], capture_output=True, text=True, timeout=120)
            self.expect(f, r.stderr, says)
            if (place / f).read_bytes() != b"x = 1\n":
                self.fail(f, "it was written over")
        # a relative directory on sys.path
        got = subprocess.run([*self.program(self.out / "caller", "caller"), ".", "loud", "f"], cwd=d / "relative", capture_output=True, text=True, env=self.env, timeout=60)
        self.expect("relative", got.stdout + got.stderr, "it ran\ncalled")
        (d / "plain.py").write_text("print(1)\n", encoding="utf-8")
        (d / "plain.toml").write_text('[load]\nnative = true\n', encoding="utf-8")
        r = subprocess.run([str(self.snakehead), "build", "--manifest-path", "plain.toml", "plain.py", "--build-dir", "build"], cwd=d, capture_output=True, text=True, timeout=120)
        self.expect("plain", r.stderr, "native = true in [load] of snakehead.toml is of a program that loads modules")

    # -- the corpus ------------------------------------------------------------------------------

    def corpus(self, every: int) -> list[Path]:
        d = self.out / "corpus"
        d.mkdir()
        # (one in every: by its name, so that a new case moves no other one in or out of the sample)
        files = [f for f in sorted((ROOT / "tests" / "cases").glob("*.py")) if zlib.crc32(f.stem.encode()) % every == 0 or (self.native and f.stem in NATIVE_ALWAYS)]

        def one(f: Path) -> tuple[Path | None, str]:
            image = d / f"{f.stem}.shbc"
            if self.native:
                r = self.compiled_module(f, image)
                shutil.rmtree(self.out / "sources" / f"{d.name}-{f.stem}")
                if r.returncode != 0 and "error: " in r.stderr and not re.search(r"\.(cpp|hpp):\d+:\d+: error|ld\.lld: error", r.stderr):
                    return None, "does not compile"
                return image, "" if r.returncode == 0 else r.stderr[-3000:]
            if self.module(f, image).returncode != 0:
                return None, "does not compile"
            return image, self.verify(f.stem, image)
        counts: collections.Counter[str] = collections.Counter()
        accepted = []
        with ThreadPoolExecutor(max(1, (os.cpu_count() or 2) - 1)) as ex:
            for f, (image, why) in zip(files, ex.map(one, files)):
                if image is None:
                    counts["not compiled"] += 1
                elif not why:
                    counts["accepted"] += 1
                    accepted.append(image)
                elif f.stem in NOT_FOLLOWED or re.search(r"which a loaded module may not|that a loaded module may not", why):
                    counts["refused by name"] += 1
                else:
                    self.fail(f"tests/cases/{f.name} as a module", why)
        print("the corpus as modules:", ", ".join(f"{n} {k}" for k, n in counts.items()))
        return accepted

    def run_corpus(self, images: list[Path]) -> None:
        """The accepted ones imported by a program: what they print is what CPython prints that imports them."""
        d = self.out / "imports"
        d.mkdir()
        (d / "imports.py").write_text(IMPORTS, encoding="utf-8")
        run = self.program(d, "imports")

        if self.wraps:
            images = [i for i in images if i.stem not in WRAPS]

        def one(image: Path) -> str:
            f = ROOT / "tests" / "cases" / f"{image.stem}.py"
            want = subprocess.run([sys.executable, "-B", str(d / "imports.py"), str(f.parent), f.stem], capture_output=True, text=True, encoding="utf-8", stdin=subprocess.DEVNULL,
                                  env={**os.environ, "PYTHONHASHSEED": "0", "PYTHONPATH": str(ROOT / "cpython-compat")}, timeout=120)
            try:
                got = subprocess.run([*run, str(image.parent), f.stem], capture_output=True, text=True, encoding="utf-8", errors="replace", stdin=subprocess.DEVNULL, env=self.env,
                                     timeout=120)
            except subprocess.TimeoutExpired:
                return "slow" if self.slow else "  it does not end"
            if want.returncode == got.returncode and want.stdout == got.stdout:
                return ""
            if "(it needs a C library: " in got.stderr:
                return "library"
            w, g = want.stdout.splitlines(), got.stdout.splitlines()
            at = next((i for i, (a, b) in enumerate(zip(w, g)) if a != b), min(len(w), len(g)))
            return f"  line {at + 1}\n  CPython ({want.returncode}): {''.join(w[at:at + 1])}\n  here ({got.returncode}):    {''.join(g[at:at + 1])}\n{got.stderr[-600:]}"
        same = slow = library = 0
        with ThreadPoolExecutor(max(1, (os.cpu_count() or 2) - 1)) as ex:
            for image, why in zip(images, ex.map(one, images)):
                if not why:
                    same += 1
                elif why == "slow":
                    slow += 1
                elif why == "library":
                    library += 1
                elif image.stem not in NOT_THE_SAME and not (self.compiled is not None and image.stem in NOT_THE_SAME_COMPILED) and not (self.native and image.stem in NOT_THE_SAME_NATIVE | NOT_THE_SAME_COMPILED):
                    self.fail(f"tests/cases/{image.stem}.py, imported", why)
        print(f"imported, as CPython: {same} of {len(images)}" + (f", {library} that need a C library" if library else "") + (f", {slow} not done in two minutes" if slow else ""))

    # -- the JIT ----------------------------------------------------------------------------------

    def loops(self) -> None:
        """The common loops, in modules, stay in compiled code."""
        d = self.out / "loops"
        d.mkdir()
        (d / "calls_loop.py").write_text("import importlib\nimport sys\n\nsys.path.insert(0, sys.argv[1])\nf = getattr(importlib.import_module(sys.argv[2]), sys.argv[3])\n"
                                         "print(f(20))\nprint(f(6000))\n", encoding="utf-8")
        run = self.program(d, "calls_loop")
        texts = {vm_jit_test.LOOPS: "loose_loops", vm_jit_test.TYPED_LOOPS: "typed_loops"}
        for text, name in texts.items():
            (d / f"{name}.py").write_text(("# snakehead: mode=python\n" if name == "loose_loops" else "") + text, encoding="utf-8")
            r = self.module(d / f"{name}.py", d / f"{name}.shbc")
            if r.returncode != 0:
                return self.fail(name, r.stderr)

        def one(which: tuple[str, str]) -> str:
            arguments = [str(d), texts[which[0]], which[1]]
            got = subprocess.run([*run, *arguments], capture_output=True, text=True, encoding="utf-8", env={**self.env, "SNAKEHEAD_VM_JIT": "stats,100"}, timeout=300)
            want = subprocess.run([sys.executable, "-B", str(d / "calls_loop.py"), *arguments], capture_output=True, text=True, encoding="utf-8", timeout=300)
            if got.stdout != want.stdout or got.returncode != 0:
                return f"exit {got.returncode} {got.stderr[-300:]}, prints {got.stdout!r}, CPython {want.stdout!r}"
            return vm_jit_test.left(got.stderr, 6000)
        jobs = vm_jit_test.common_loops()
        before = self.failures
        with ThreadPoolExecutor(os.cpu_count()) as ex:
            for which, why in zip(jobs, ex.map(one, jobs)):
                if why:
                    self.fail(f"the loop {which[1]} of {texts[which[0]]}", why)
        if self.failures == before:
            print(f"{len(jobs)} loops of modules stay in compiled code")

    # -- lies -------------------------------------------------------------------------------------

    def lies(self) -> None:
        """Whole images whose code is wrong: each is refused, and the same code without the lie is loaded and runs."""
        d = self.out / "lies"
        d.mkdir()
        (d / "lies.py").write_text(LIES, encoding="utf-8")
        r = self.module(d / "lies.py", d / "lies.shbc")
        if r.returncode != 0:
            return self.fail("lies", r.stderr)
        data = (d / "lies.shbc").read_bytes()
        image = image_listing.read_image(data)
        length = str(image_listing.dyn_names().index("Len"))
        jobs = []
        for what, code, says in LIED:
            code = code.replace("{len}", length)
            count = max(len(m.split(";")) for m in re.findall(r"\{(.*?)\}", code))
            assert count == len(says) + 1, what
            for i in range(count):
                text = re.sub(r"\{(.*?)\}", lambda m, i=i: m[1].split(";")[i], code)
                handlers = [("try", "out", "caught", -1, 9)] if "try:" in code else []
                jobs.append((what if i == 0 else f"{what}, {i}", image_listing.with_code(data, image, "lies.victim", text, handlers, []), says[i - 1] if i else None))

        def one(job: tuple[int, tuple[str, bytes, str | None]]) -> str:
            i, (_, changed, _) = job
            place = d / str(i)
            place.mkdir()
            (place / "lies.shbc").write_bytes(changed)
            r = self.run(place, "lies", "victim")
            return (f"exit status {r.returncode}: " if r.returncode != 0 else "") + (r.stdout + r.stderr).decode("utf-8", "replace")
        with ThreadPoolExecutor(os.cpu_count() or 2) as ex:
            results = list(ex.map(one, enumerate(jobs)))
        for (what, _, says), got in zip(jobs, results, strict=True):
            if says is None:
                if got.strip().splitlines()[-1:] != ["called"]:
                    self.fail(f"lies: {what}: the honest code", got)
            elif not got.startswith(f"ImportError cannot load {d}") or not says or says not in got:
                self.fail(f"lies: {what}", f"{got}\nnot: {says}")
        print("images that lie:", sum(1 for _, _, says in jobs if says is not None), "and", len(LIED), "without the lie")

    # -- damage ------------------------------------------------------------------------------------

    def fuzz(self, images: list[Path], count: int, seed: int, sanitized: bool) -> None:
        rnd = random.Random(seed)
        read = []
        for p in images:
            data = p.read_bytes()
            image = image_listing.read_image(data)
            names = {f.name[len(p.stem) + 1:].split(".")[0].split("@")[0] for f in image.funcs if f.name.startswith(p.stem + ".") and "$" not in f.name}
            read.append((p.stem, data, image, ",".join(sorted(names)) or "-"))
        d = self.out / "fuzz"
        d.mkdir()

        def one(job: tuple[int, str, bytes, str]) -> str:
            i, name, data, functions = job
            place = d / str(i)
            place.mkdir()
            (place / f"{name}.shbc").write_bytes(data)
            try:
                r = self.run(place, name, functions, timeout=60 if sanitized else 10, limit=0 if sanitized else 1500 << 20)
            except subprocess.TimeoutExpired:   # (a loop that the damage made: the program's own)
                shutil.rmtree(place)
                return "ran on"
            out = r.stdout + r.stderr
            exhausted = b"memory exhaustion" in out or b"hard rss limit exhausted" in out
            # (a str as long as a damaged number says: the program's own, where the check itself accepts the image)
            if exhausted or b"std::bad_alloc" in out and self.verify(name, place / f"{name}.shbc") == "":
                shutil.rmtree(place)
                return "ran out of memory"
            if r.returncode in (0, 1) and b"Sanitizer" not in out and b"Fatal error" not in out:
                shutil.rmtree(place)
                return "refused" if b"ImportError cannot load" in out else "ran"
            kept = ROOT / "build" / "loading-fuzz" / f"{seed}-{i}"
            shutil.rmtree(kept, ignore_errors=True)
            shutil.copytree(place, kept)
            return f"exit status {r.returncode} for {kept.relative_to(ROOT)}/{name}.shbc {functions}\n" + out.decode("utf-8", "replace")[-1500:]
        jobs = []
        for i in range(count):
            name, data, image, functions = rnd.choice(read)
            jobs.append((i, name, damage(rnd, data, image), functions))
        counts: collections.Counter[str] = collections.Counter()
        with ThreadPoolExecutor(os.cpu_count() or 2) as ex:
            for result in ex.map(one, jobs):
                if result.startswith("exit status"):
                    self.fail("a damaged image", result)
                    counts["ended the VM"] += 1
                else:
                    counts[result] += 1
        print(f"damaged images (seed {seed}):", ", ".join(f"{n} {k}" for k, n in counts.items()))


def damage(rnd: random.Random, data: bytes, image: image_listing.Image) -> bytes:
    """The image with one to three changes: most in its code (an operand, an opcode, a whole word, another
    instruction's), others in a word of its tables, a bit anywhere, or its end cut off."""
    out = bytearray(data)
    for _ in range(rnd.choice([1, 1, 1, 2, 3])):
        kind = rnd.random()
        if kind < 0.72:
            f = rnd.choice([f for f in image.funcs if f.code])
            at = f.code_at + 4 * rnd.randrange(len(f.code))
            how = rnd.random()
            if how < 0.35:
                out[at + rnd.randrange(1, 4)] = rnd.choice([0, 1, 2, 3, 4, 5, rnd.randrange(16), rnd.randrange(256)])
            elif how < 0.6:
                out[at] = rnd.randrange(len(image_listing.OPS))
            elif how < 0.8:
                struct.pack_into("<I", out, at, rnd.choice([0, 1, 2, 3, rnd.randrange(40), rnd.randrange(1 << 32)]))
            else:
                other = f.code_at + 4 * rnd.randrange(len(f.code))
                out[at:at + 4] = out[other:other + 4]
        elif kind < 0.9:
            at = rnd.randrange(8, len(out) - 4)
            v = struct.unpack_from("<I", out, at)[0]
            struct.pack_into("<I", out, at, rnd.choice([v + 1, v - 1, 0, 1, 2, 5, 0xFFFFFFFF, 0x7FFFFFFF, rnd.randrange(64)]) & 0xFFFFFFFF)
        elif kind < 0.98:
            out[rnd.randrange(len(out))] ^= 1 << rnd.randrange(8)
        else:
            return bytes(out[: rnd.randrange(len(out))])
    return bytes(out)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--snakehead", type=Path, default=ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe")
    ap.add_argument("--shvm", type=Path)
    ap.add_argument("--sanitize", choices=["address"])
    ap.add_argument("--fuzz", type=int, default=3000)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--corpus", type=int, default=6)
    ap.add_argument("--compiled", action="store_true", help="the programs that load are compiled to C++ (docs/design/vm-in-programs.md)")
    ap.add_argument("--int", choices=["64"], help="with --compiled: an int of so many bits, which wraps; what prints another value is listed (WRAPS)")
    ap.add_argument("--release", action="store_true", help="with --compiled: in the release profile")
    ap.add_argument("--stress", action="store_true", help="with --compiled: a whole collection at every safe point, and freed cells poisoned")
    ap.add_argument("--gc", choices=["mini", "checked"], help="the collector (default: the one that shvm has by itself); checked: the incremental collector, at work at every safe point, each mark "
                    "checked by a second one (runtime/vm/build.py --gc-stress)")
    ap.add_argument("--native", action="store_true", help="the modules are compiled to C++ too (Linux); implies --compiled")
    ap.add_argument("--vm", action="store_true", help="with --native: the programs run on the register VM")
    a = ap.parse_args()
    a.compiled = a.compiled or a.native and not a.vm
    if a.sanitize and a.gc == "checked":
        ap.error("--sanitize is with the mini collector")
    require_oracle("loading_test")
    shvm = a.snakehead if a.native and not a.vm else a.shvm   # (nothing runs on shvm there)
    if a.native and a.vm and shvm is None:   # (the one that the compiler has built, which has the key of its modules)
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "loads.py").write_text("import importlib\n\nprint(importlib.import_module('math').sqrt(4))\n", encoding="utf-8")
            # (a compiler that has a VM in itself builds this one where the project asks for it)
            (Path(tmp) / "snakehead.toml").write_text("[load]\nnative = true\n", encoding="utf-8")
            r = subprocess.run([str(a.snakehead.resolve()), "run", "loads.py"], cwd=tmp, stdout=subprocess.PIPE, text=True)
        if r.returncode != 0 or r.stdout != "2.0\n":
            return 1
        shvm = ROOT / "build" / "vm-native-hashlib-loading" / "shvm"
    if shvm is None:
        out = ROOT / "build" / ("vm-loading-asan" if a.sanitize else f"vm-loading-{a.gc}" if a.gc else "vm-loading")
        options = ["--sanitize", a.sanitize, "--arena", str(1 << 20)] if a.sanitize else ["--gc", "incremental", "--gc-stress"] if a.gc == "checked" else ["--gc", a.gc] if a.gc else []
        r = subprocess.run([sys.executable, str(ROOT / "runtime" / "vm" / "build.py"), "-o", str(out), "--loading", *options], stdout=subprocess.PIPE, text=True)
        if r.returncode != 0:
            return 1
        shvm = Path(r.stdout.strip().splitlines()[-1])
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        s = Suite(a.snakehead.resolve(), shvm.resolve(), Path(tmp).resolve())
        s.sanitized = a.sanitize is not None
        s.slow = a.stress or a.gc == "checked"
        s.native = a.native
        if a.compiled:
            s.compiled = (["--release"] if a.release else []) + ([f"--config=build.int={a.int}"] if a.int else [])
            s.wraps = a.int is not None
            s.stress = a.stress
            if a.stress:
                os.environ["SNAKEHEAD_CLANG_FLAGS"] = os.environ.get("SNAKEHEAD_CLANG_FLAGS", "") + " -DSNAKEHEAD_GC_STRESS=1 -DSNAKEHEAD_GC_POISON=1"
        s.caller()
        s.compare()
        if a.native:
            s.native_refusals()
        elif a.compiled:
            s.made_files()
        if not a.native and not s.slow and a.int is None and sys.platform == "linux" and platform.machine() in ("x86_64", "aarch64") and not (shvm.parent / "shvm.nojit").exists():   # (runtime/vm/build.py, jit_stencils)
            s.loops()
        if not a.native:
            s.refusals()
            s.lies()
        accepted = s.corpus(a.corpus)
        s.run_corpus(accepted)
        if a.fuzz and not a.native:
            # (not those that end the program themselves, or take long)
            calm = [p for p in accepted if not re.match(r"int_|system_exit|keyboard_|time_|heap_|threads", p.stem)]
            own = [s.out / "images" / f"{n}.shbc" for n in ("hello", "maths", "pack", "shapes")]
            s.fuzz(own * 8 + calm, a.fuzz, a.seed, a.sanitize is not None)
    print("ok" if s.failures == 0 else f"{s.failures} failed")
    return 1 if s.failures else 0


if __name__ == "__main__":
    sys.exit(main())
