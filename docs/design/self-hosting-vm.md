# Porting the VM's generator: modules, order, comparison

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (checked 2026-12-25). Not ported: the host glue (`host_glue.ml`) and `reflect.fields()`. The OCaml
is the one in use.

Why this pass: [self-hosting.md](self-hosting.md), "The next pass: the VM's generator".

`compiler/ocaml/src/vm/vmgen.ml` (4,792 lines) makes the image of a checked program (`runtime/vm`). The port reads the
HIR's JSON ([hir-json.md](hir-json.md)) and must write the same bytes. What only the REPL uses (`chunk.ml`,
`repl_chunk.ml`; in `vmgen.ml` `late_bind`, echo and the device's names are asked, and give a whole program nothing)
and the host glue (`host_glue.ml`) are left out: no document describes them.

## Where it stands

`compiler/python/vm/vmgen.py` made 871 of 913 documents' images when this was measured, each byte for byte the OCaml's, under
CPython and compiled (`tests/selfhost_vm_same.txt` lists 1,199 programs now). Of the other 42 it refused 35 for a host
(the glue of `host_glue.ml`; the OCaml refuses some of these too), 4 for `reflect.fields()`, whose record classes no
document describes, and 3 as the OCaml does.

**Hardly an image differed**: an arm not ported raises `NotPorted`, and the tables' indices
follow the OCaml's order of evaluation (the arguments of a constructor and the items of a list from right to left, `List.map` from
left to right), which had to be read out of each arm. That was the hard part; it is nowhere written in the OCaml.
One difference was a fault of the OCaml: a traceback in the VM took a function's name from another module's function
on the same line.

**Time**: 0.24 to 0.25 s for the 752 images (7.4 MB), 2.4 s under CPython; expected were 0.2 to 0.3 s. The OCaml
took 0.14 s for 629 images (5.5 MB), measured before; per byte the port takes about 1.3 times as long. No part leads: the
functions' code is 60%, their records 12%, the collector's work spread over both. 5% is `defassign.py`, which the OCaml counts to
the checker.

**What it met** in the language, each written another way: `match x.e:` does not narrow `x.e` itself in an arm (a capture by
`as` does); `type(x).__name__` of a union; `for a, _, _ in xs`; a local assigned again after `if x is not None: return x`, or in
`if x is None: x = ...`, stays `| None`; `[a] + [b for ...]` of a union's members;
an alias of a union with a class of another module (`P = D | other.C`); `d.get(k)` where the values are a union; and gap 10, a name with one type in a
function, by far the most often. Two are closed: `case Not(a) | Test("is_none", a)`, where the last alternative takes a part out and
tests another, and `is` between two lists.

## Modules (`compiler/python/`)

| Module | From `vmgen.ml` | Holds |
|---|---|---|
| `image.py`, `vm_ops.py` | "the image's tables", `write_image`, `u32`, `u16`, `str` | the constants, types, function, class, global and native tables, each giving a key the next index the first time; the writer; the opcodes, a copy the test compares with `opcodes.def` |
| `inline.py` | `inline.ml` | small functions in the place of their calls, over the whole program before it is written ([bytecode-opt.md](bytecode-opt.md), 7) |
| `vm_types.py` | `resolve`, `kind_of`, `list_kind`, `narrow_kind`, `type_index`, `any_of`, `py_name` | what a register, an element and a type's descriptor are |
| `vm_code.py` | `fc`, `word` to `reg_of`, `emit_func` | one function's code: registers, labels and jumps, lines, handlers, the record |
| `vm_expr.py`, `vm_stmt.py` | `expr`, `into`, `arith`, `compare`, `cond`, `index`; `stmt`, `loop_body`, `try_`, `with_` | the arms |
| `vm_builtin.py` | `builtin` | the calls, by far the most arms |
| `vm_iter.py` | `dict_walk_head`, `iter_generator`, `request_iter` | dicts walked by position; the generators of `iter()`, `map()`, `zip()` and their like |
| `vm_layout.py`, `qualname.py`, `texts.py` | `vtable_names`, `field_index`, the links; `Unset`; `closure_qualnames`; `exception_texts` | what the classes, closures and exceptions of a program are, asked by the arms |
| `vm_dyn.py`, `vm_natives.py` | the `Dyn` arms, `view_*`, `adict_view`, `bytes_native`, `type_ref`, `hash_of`, `flag_members`, the jobs, `Reflect`; the natives are in `vm_native_table.py`, which `tools/natives.py` writes from `compiler/ocaml/src/vm/natives.def` | what the VM does as dynamic code does: sets, dicts of other keys, views; and `bytes`, type objects, Flags, jobs, reflection |
| `defassign.py` | `semantic/defassign.ml` | dynamic code's locals that may be read before they are assigned (the checker's own run is not in the document) |
| `vm_class.py` | `emit_class`, `compile_dc_init`, `class_fields`, `tag_value` | the classes' records |
| `vmgen.py`, `run_vmgen.py` | `compile`, the instances' queue | the program; documents in, images out |

- **State** is one object (`Gen`) passed on, where the OCaml has references at the top level (`img`, `cur_self`,
  `pending_instances`): a program's run must not see another's, and a module cannot assign another's variable.
  `expr`, `stmt` and `builtin` call one another; the subset takes a cycle of modules. The one exception is `BOUND`
  (`vm_types.py`), the type arguments of the instance being compiled, which the questions about a type (`base_ty()`) read:
  passing them would add an argument to 150 calls. `compile_program()` clears it.
- **The HIR of the port** (`hir.py`) says of some nodes only what the effects pass asked: a literal's length,
  whether a float is zero, the operands of a format without its text. Each arm of the port adds what it reads. The
  records are complete: `hir_json.py` reads every key a pass here may want, and `tests/selfhost_test.py` lists the
  ones left out (`UNREAD`) and fails for another.
- **The source's lines** are in an image (`src_lines`); the document has each module's source.
- **From the checker**: `Unset.chain`, `closed` and `vars_order`, `Defassign.maybe_unbound`, `Decl.dc_init_fields`,
  `Check.ctor_params`, `Builtin_facts.call`, and tables of `Reflect_types`, `Dynamic.ops` and `Exceptions`. `Unset` and
  `Defassign` are the ones of a size; a table is copied, and the test compares it with the OCaml's text.

## The comparison

`tests/selfhost_test.py` has each program's document. `snakehead build --vm -X no-opt -X from-hir X.json -o X.want` gives the image; the
port gives its own (as hex digits, below) or says what it does not take yet, or that the VM refuses it, as the OCaml does. Three counts:

- **same**: byte for byte;
- **not yet**: refused by the port. `tests/selfhost_vm_same.txt` lists the programs that are the same; the test
  fails when one is lost, and `--update-same` writes the list, which only grows. It also writes
  `tests/selfhost_vmgen_blob.txt`, the `vmgen.ml` the port follows: when images differ later, the test prints the
  `git diff` of what the port lacks;
- **behind**: another image than the compiler's, for a program of `tests/selfhost_vm_behind.txt`: the port is not changed with
  `vmgen.ml` any more, and what it lacks is that diff. `--update-same` writes this list too, and a program on it whose image is the same again fails;
- **differs**, for any other program: always a failure. The message is the first difference, in the image's terms (table and index;
  or function, instruction and source line), from a reader of the image (`tests/vm_image.py`). An arm not ported must
  refuse, never guess, so that this count is zero from the first day.

When this was planned, 611 of the 618 documents (the corpus and `tests/ffi`) had an image, 5.4 MB together; the 7 the
VM refused, all of `snakehead.ffi`, must be refused by the port as well. Run under CPython and compiled, as the
other ports are. A function's bytes depend on the tables' order, and so on every function before it: a program is the
same as a whole or not at all, and small programs come first.

## Order

1. `image.py`, `vm_types.py`, `vm_code.py`; then programs of a few functions: ints, strs, `print`, calls, `if`, loops.
2. The plain arms of expressions and statements: arithmetic, comparisons, conditions, indexing, assignment,
   `for`, `while`, `return`.
3. Classes, dataclasses, generic instances, closures; exceptions, `with`, generators.
4. The built-ins, by the number of programs each one opens (the count of "not yet" by reason gives the order).
5. Dynamic code, reflection, hosts.

1 and 2 are the parts of `vmgen.ml` that change least. It gains an arm with nearly every feature, so the rest
is ported from a version that has settled; the comparison finds each arm added after.

## What it will cost

The estimate made before the port; "Where it stands" has the time measured since. Measured with the two parts ported
then (December 2026, clang 18, release, one machine; the documents of `tests/selfhost_test.py`, the fastest of three
passes for each program):

| | OCaml | Snakehead | CPython |
|---|---|---|---|
| the printer, 613 trees: decode | 0.38 s | 0.37 s | 1.62 s |
| print | 1.21 s | 1.50 s | 6.67 s |
| digests | 0.24 s | 0.48 s | 7.94 s |
| the effects pass, 637 documents: read the JSON (once) | 1.07 s | 0.94 s | 4.01 s |
| the pass | 0.16 s | 0.51 s | 3.15 s |
| `vmgen.ml`, the 629 images | 0.14 s | | |

One document is 0.13 s of the pass's 0.51 (below). At the pass's ratios, 2.3 without it and 1.3 since, the
port of the generator would take 0.2 to 0.3 s, less than a third of what reading the documents takes.

Compile time: `snakehead check` 0.3 s (printer) and 0.8 s (pass); a clean release build, runtime included, 11.5 s
and 21.1 s (4 cores), a dev one 5.0 s and 11.6 s.

**The three costs that led** in the pass, by `perf` (without that document), and what became of them. Each was
a place where the port did not do what the OCaml does, or made a list for each step of a walk:

1. **The collector and allocation, 51%**, for lists that live for one call. 14% was under `union` alone, which
   copied its first list each time, where the OCaml gives that list back when there is nothing to add. Now
   the port does too: 0.49 s to 0.42 s.
2. **The walkers, 23%** with their share of the first: `children`, `stmt_exprs`, `sub_blocks` and `comp_blocks` gave
   each node's parts as a list. The blocks of comprehensions now go into one list the caller passes, and a
   node without parts gives one empty list: 0.42 s to 0.37 s. A generator has an arm for each node and needs them less.
3. **Constant folding**: 5%, but nearly all of `int_eager.py`, 0.13 s against 0.006 s in OCaml. The OCaml remembers
   nothing here: it tries 64 bits first, looks at the right operand first (in a chain the short one, which
   ends the walk where it is no constant) and squares for a power. The port did none of the three: 0.37 s to 0.21 s.

So the pass now takes 1.3 times the OCaml's time, 0.21 s against 0.16 s; the table is from before.

In reading, half of the reader's own part is the lookup of keys in the JSON's dicts.

## What it needed first

Done for it: `int.to_bytes`, `[a, *xs]`, `next(... for ...)`, the records' keys. `struct` is not needed: the document
gives a float's bits, and the image takes words. The language can write bytes to a file since (`open()`), but the port
still writes an image as hex digits through `hostio`. Two things are written another way: a table keyed by an object is
keyed by its index in the document, and the type tables' keys are the types themselves, where the OCaml makes a str of
each.