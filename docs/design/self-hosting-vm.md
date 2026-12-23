# Porting the VM's generator: modules, order, comparison

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md). Why this pass:
[self-hosting.md](self-hosting.md), "The next pass". **Not started**: this note comes before the code.

`compiler/lib/vm/vmgen.ml` (4,355 lines) makes the image of a checked program (`runtime/vm`). The port reads the
HIR's JSON ([hir-json.md](hir-json.md)) and must write the same bytes. What only the REPL uses (`compile_chunk`,
`late_bind`, `line_base`, echo) and the host glue (`host_glue.ml`) are left out: no document describes them.

## Modules (`selfhost/`)

| Module | From `vmgen.ml` | Holds |
|---|---|---|
| `image.py` | "the image's tables", `write_image`, `u32`, `u16`, `str` | the constants, types, function, class, global and native tables, each giving a key the next index the first time; the writer; the opcodes, a copy the test compares with `opcodes.def` |
| `vm_types.py` | `resolve`, `kind_of`, `list_kind`, `narrow_kind`, `type_index`, `any_of`, `py_name` | what a register, an element and a type's descriptor are |
| `vm_code.py` | `fc`, `word` to `reg_of`, `emit_func` | one function's code: registers, labels and jumps, lines, handlers, the record |
| `vm_expr.py`, `vm_stmt.py` | `expr`, `into`, `arith`, `compare`, `cond`, `index`; `stmt`, `loop_body`, `try_`, `with_` | the arms |
| `vm_builtin.py` | `builtin`, `call`, `ctor` | the calls, by far the most arms |
| `vm_class.py` | `emit_class`, `compile_dc_init`, `class_fields`, `tag_value` | the classes' records |
| `vmgen.py` | `compile`, the instances' queue | the program, and `main()`: documents in, images out |

- **State** is one object (`Gen`) passed on, where the OCaml has references at the top level (`img`, `cur_self`,
  `pending_instances`): a program's run must not see another's, and a module cannot assign another's variable.
  `expr`, `stmt` and `builtin` call one another; the subset takes a cycle of modules.
- **The HIR of the port** (`hir.py`) says of some nodes only what the effects pass asked: a literal's length,
  whether a float is zero, the operands of a format without its text. Each arm of the port adds what it reads. The
  records are complete: `hir_json.py` reads every key a pass here may want, and `tests/selfhost_test.py` lists the
  ones left out (`UNREAD`) and fails for another.
- **The source's lines** are in an image (`src_lines`), so the program reads the `.py` files too, by `hostio`.
- **From the checker**: `Unset.chain`, `closed` and `vars_order`, `Defassign.maybe_unbound`, `Decl.dc_init_fields`,
  `Check.ctor_params`, `Builtin_facts.call`, and tables of `Reflect_types`, `Dynamic.ops` and `Exceptions`. `Unset` is
  the one of a size (430 lines); a table is copied, and the test compares it with the OCaml's text.

## The comparison

`tests/selfhost_test.py` has each program's document. `snakehead vm --from-hir X.json -o X.want` gives the image; the
port gives `X.got` or says what it does not take yet, `Unsupported` with a place, as the OCaml does. Three counts:

- **same**: byte for byte;
- **not yet**: refused by the port. The test holds the list of the programs that are the same, and fails when one is
  lost; the list only grows;
- **differs**: always a failure. The message is the first difference, in the image's terms (table and index;
  or function, instruction and source line), from a reader of the image in the test itself. An arm not ported must
  refuse, never guess, so that this count is zero from the first day.

Of the 537 documents of today (the corpus and `tests/ffi`), 530 have an image, 4.7 MB together; the 7 the
VM refuses, all of `snakehead.ffi`, must be refused by the port as well. Run under CPython and compiled, as the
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

## What it needed first

Done for it: `int.to_bytes`, `[a, *xs]`, `next(... for ...)`, the records' keys. `struct` is not needed: the document
gives a float's bits, and the image takes words. Still missing: writing bytes to a file (one function of `hostio`
until the language has it). Two things are written another way: a table keyed by an object is keyed by its index in the
document, and the type tables' keys are the types themselves, where the OCaml makes a str of each.
