# The HIR as JSON

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25). What is open is under "To decide".

The interchange format of the checked program: the typed HIR (`compiler/ocaml/src/hir/hir.ml`) as one JSON
document. Back ends, optimisation passes and checkers written in other languages read the
program from it, and a pass gives its result back to the compiler in it. This document specifies
**version 19**. The writer is `compiler/ocaml/src/hirjson/write.ml`, the reader `read.ml` beside it.

```
snakehead emit hir app.py -o app.hir.json            # the checked and analysed program
snakehead emit cpp -X from-hir app.hir.json -o out    # its C++, as snakehead emit cpp app.py -o out writes it
snakehead build --vm -X from-hir app.hir.json -o app.shbc
snakehead emit hir -X from-hir app.hir.json -X analyse # read, analysed again, written again
```

The document is of the program as written: the compiler's rewrites ([hir-opt.md](hir-opt.md)) run after
it, on what `-X from-hir` reads as on a program just checked. What is in it already is what the lists of dynamic code
need where they meet typed code (`compiler/ocaml/src/opt/lend.ml`): a call that gives one to typed code has what gives it back
(`dynamic_to`, below), a change of a typed list by dynamic code the test before it (`own_list`), and a list written where
it is given the marks around it (`dyn::hand`, `dyn::handed_over`).

Without `-o`, `snakehead emit hir` writes to the standard output. `-X from-hir` takes the project
(`snakehead.toml`) of the program's `source`, or `--manifest-path`. `snakehead build` and `run` do not take
`-X from-hir`; build the files `cpp` writes.

## What the format promises

- **Complete.** Every constructor and field of the HIR is in it, the nodes of dynamic code
  included, with the facts on the program the checker keeps beside the HIR. The compiler makes the
  same C++, source map and VM image from the document alone. What is left out is listed under
  "Not in the document".
- **Deterministic.** A program has one text: the same source, paths and options give the same bytes.
  A document read and written again is the same bytes.
- **Versioned.** `version` is one integer.
- **Strict.** Every key specified here is present, also when it is `null`, `false` or `[]`. The
  compiler's reader refuses a missing key, an unknown one, an unknown node and an index outside its
  table, and says where (`functions[12]: body: ...`). The order of an object's keys and the white
  space do not matter to a reader.

### Versions

Any change of what a document may hold is a new version: a node, a key, a name of an operation or
a new meaning of one, an addition too (a reader cannot compile a node it does not know). The
compiler reads its own version only. A reader must check `format` and `version` before
anything else.

A change of the HIR changes the format, and cannot be forgotten:

1. a new constructor or field fails the build of `write.ml` (warnings 8 and 9 are errors there);
2. `dune test` (`compiler/ocaml/tests/hirjson`) takes the constructors from `hir.ml` itself, and fails for
   one without a sample, or whose sample does not come back from JSON as it was;
3. `tests/hir_json_test.py` fails for a name the writer has and this document has not.

Whoever changes the format raises `Format.version` and describes the new version here.

- Version 1: the first.
- Version 2: the document has `type_arguments`.
- Version 3: a method has `traceback_name`, as a function.
- Version 4: `called_by_c`.
- Version 5: a function has `exceptions_pass`.
- Version 6: `typing.Self`, and what a class body binds. Of a class: `is_self`, `self_type`, `class_values`,
  `final_names`, `object_values`; the built-in `class_object`.
- Version 7: the parameter kind `var_keywords` (`**kwargs`, of dynamic code).
- Version 8: `arith` and `to_float` have `overflows`.
- Versions 9 and 10 were never written: their numbers were taken on branches that joined as version 11.
- Version 11: `unchecked` of a host container's `__getitem__`.
- Version 12: `ffi`; the type `array`.
- Version 13: `int` may be `"wrap32"`.
- Version 14: the type `maybe` (`T | Any`), and the uses `key` and `raises` of a failed test.
- Version 15: the document has `host_threads`.
- Version 16: `dynamic_to` and a parameter have `lent`.
- Version 17: a parameter's `lent` may be `bytes`.
- Version 18: a module has `mode`.
- Version 19: a class has `only_its_attributes` and `enum_members`, and a parameter's `lent` may be `loop`.

A number is taken when a change is made, on its branch, so one may be missing here.

## The document

One object. Its text has a line for each entry of a table, so that two documents compare line by
line; that layout is no part of the format.

| Key | Value |
|---|---|
| `format` | `"snakehead-hir"` |
| `version` | `19` |
| `name` | the program's name (the executable's) |
| `source` | the file the program was compiled from, as given on the command line |
| `int` | `"big"`: Python's int, of any size; `"wrap64"`, `"wrap32"`: 64 or 32 bits that wrap (`int`) |
| `host_threads` | whether threads of the host's run the program's code (`threads = true` in `[host]`; relations.md, section 3). |
| `root` | the index in `modules` of the first module, which runs as `__main__` |
| `modules` | the modules, each after the ones it imports (but in an import cycle), the first module last |
| `reflects` | whether the program reflects at all (then classes keep member tables) |
| `declared_classes` | every class the program's modules and host stubs declare, in order (closed world) |
| `protocol_params` | `{name, class}`: a type parameter the compiler made for a parameter of a Protocol type, and the Protocol |
| `called_by_c` | [function]?: the functions C calls (`@ffi.def_extern()` of `snakehead.ffi`), or `null` where no module the program imports declares any (`extern "Python"`): then no call of C runs the program's code |
| `ffi` | whether the project has modules of `snakehead.ffi`: `ffi.from_buffer` may lend a bytearray, whose resizing raises BufferError meanwhile |
| `default_ne` | `{class, method}`: a class with object's `__ne__` that a `__ne__` below it overrides, and the first such method |
| `tuple_orders` | `{module, class, method}`: the order methods (`"lt_"`...) of NamedTuples that are used |
| `type_arguments` | the classes the program gives as type arguments, the last met first: what a value of a type parameter may be, whose `__eq__` and `__repr__` generic code may run |
| `types`, `builtins` | the tables of values |
| `classes`, `enums`, `fields`, `functions`, `methods`, `variables`, `constants` | the tables of records |

### Tables and indexes

The HIR is a graph with cycles: a class has methods, a method its class. What another entry may
name is an entry of a table, and is named by its index there, an integer from 0. In this document
"class" as a value's type means an index into `classes`, "type" one into `types`, and so on.

- **Records have identity.** Two entries of `classes` are two classes, also when their names are
  equal (the instances of a generic class). `builtin` classes are each there once at most.
- **Types and built-ins are values.** Two equal types are one entry, so types are equal exactly when
  their indexes are. A type names only types before it.
- An index is the place of the entry's first mention, walking from `modules`. It means nothing
  across two documents. A pass may append entries and leave unused ones: the reader renumbers.
- What a record is made with may not contain the record itself (a parameter's default, a constant's
  value). The reader says `is part of its own definition`.

### Values

- **Node:** an object whose `k` names what it is. The other keys depend on `k`. A table below gives the
  nodes of a kind with their keys; "—" is none. The names of nodes are of their kind (the
  expression `list` and the type `list` are two things).
- **str:** a JSON string, or `{"hex": "eda080"}`, the bytes in hexadecimal, where they are not UTF-8
  (a Python str with a lone surrogate).
- **int64:** a string in decimal, since many readers keep 53 bits of a JSON number. Plain JSON integers
  are used for indexes, positions and counts.
- **bits:** a float64's bits, 16 hexadecimal digits: `"3ff0000000000000"` is 1.0. Beside it, `text` is
  the literal as written.
- **place** (the key `loc` and others): `[line, column, end line, end column]`, lines from 1, columns in
  bytes of UTF-8 from 0, as CPython's `ast` has them. `[0,0,0,0]` is no place. In code the compiler
  copies (a decorator's wrapper, in each function it is on) the k-th copy's columns have k * 100000 more.
- **`X?`** is X or `null`; **`[X]`** a list of X.

## Modules

| Key | Value | |
|---|---|---|
| `name` | str | the module's name in C++ (dotted, each part an identifier); other entries name a module so |
| `python_name` | str? | its Python name, which exceptions' type names show; `null` for the first module (`__main__`) |
| `file` | str | the file as tracebacks name it |
| `path` | str? | the file as errors name it, to open it |
| `mode` | str | what it is written in: `snakehead`, or `python` for dynamic code |
| `dynamic` | bool | a module of dynamic code whose unannotated names are Any; false of one whose types are all known |
| `doc` | str? | the docstring |
| `imports` | [str] | the program's modules it imports, by `name` |
| `host_imports` | [node] | `header` (`path`: a C++ header) or `module` (`name`: a C++ module) of a host API |
| `private_names` | [str] | names not exported |
| `items` | [node] | the definitions reached, in source order: `class` (`class`), `function` (`function`), `const` (`const`), `enum` (`enum`), each with the index of the entry |
| `main` | function? | the function the main guard calls (`if __name__ == "__main__": main()`) |
| `init` | function? | its initialisation (`$init`), which runs its top-level code; also among `items` |
| `closures` | `{function, outer}` | nested functions and lambdas, inner ones first; `outer`: the module function each is in |
| `method_closures` | `{function, class}` | those in methods, with the class |
| `source` | str | the text of the file (the C++ has its lines as comments) |

A module's variables are declared nowhere: they are the entries of `variables` whose `global` is the
module, assigned by its `init`.

## Types

| Node | Keys | Python |
|---|---|---|
| `int`, `float`, `bool`, `str`, `bytes`, `bytearray`, `none`, `any` | — | the type of that name (`any`: an explicit Any, or a value of dynamic code) |
| `array` | `item`: int or float | `array.array[T]` |
| `list`, `set`, `frozenset`, `optional`, `iterator` | `item`: type | `list[T]`, `set[T]`, `frozenset[T]`, `T \| None` of an object type, `Iterator[T]` |
| `tuple` | `items`: [type] | `tuple[A, B]` |
| `tuple_of` | `item`: type | `tuple[T, ...]` |
| `dict` | `key`, `value`: type | `dict[K, V]` |
| `dict_view` | `view`: `"keys"`, `"values"` or `"items"`; `key`, `value`: type | a live view of a dict |
| `class` | `class`: class | a class, or an instance of a generic one |
| `enum` | `enum`: enum | |
| `union` | `members`: [type] | a union other than `optional`, in the canonical order (by name, `none` last) |
| `literal` | `base`: type; `values`: [node] | `Literal[...]`: `int` (`value`: int64), `str` (`value`: str), `bool` (`value`: bool), `enum` (`member`: position) |
| `maybe` | `item`: type | `T \| Any`: a T or None, held as a `T \| None` |
| `fixed` | `fixed`: `i8` `i16` `i32` `i64` `u8` `u16` `u32` `u64` `f32` `f64` | a fixed-width type |
| `function` | `params`: [type]; `result`: type | `Callable[[A], R]` |
| `generator` | `yields`, `sends`, `returns`: type | `Generator[Y, S, R]` |
| `coroutine` | `result`: type | what calling an `async def` gives |
| `job` | `result`: type | `concurrent.futures.Future[T]` |
| `executor` | — | `InterpreterPoolExecutor` |
| `type_var` | `name`: str | a type parameter; one the compiler made is in `protocol_params` |
| `type` | `of`: type | a type object of this type |
| `exception_type`, `traceback` | — | `type[BaseException]`, `TracebackType` (in `__exit__`) |

## Declarations

### `classes`

| Key | Value | |
|---|---|---|
| `name`, `module` | str | `module` is `""` for built-in and host classes |
| `loc`, `doc`, `decorator_locs` | place, str?, [place] | |
| `kind` | node | `plain`; `named_tuple`; `typed_dict` (`not_required`: [str], keys that may be missing); `protocol`; `erased` (`protocol`: class): the wrapper of any value conforming to the Protocol |
| `builtin` | bool | a built-in exception |
| `host` | `{cpp, module}`? | a host class: its C++ name, and its stub's Python module (str?) |
| `base` | class? | |
| `subclasses` | [class] | the program's classes deriving from it directly |
| `type_params` | [type parameter] | a generic class's |
| `origin`, `type_args` | class?, [type] | an instance `Box[int]`: the generic class, which holds the fields and methods (the instance's lists are empty), and the arguments |
| `value` | bool | a frozen dataclass held by value |
| `fields` | [field] | its own, without its base's |
| `methods` | [method] | its own |
| `class_vars` | [constant] | |
| `dataclass`, `frozen`, `slots`, `eq`, `order`, `hash`, `repr`, `no_init` | bool | what `@dataclass` generates or not |
| `dataclass_fields` | [field] | all fields in CPython's order, bases' first, `init_var` ones among them |
| `dataclass_init` | method? | the `__init__` generated, which `base_init` may call |
| `default_str`, `default_format` | method? | object's `__str__` and `__format__`, where this class is the first a call reaches them through |
| `default_str_used`, `default_format_used` | bool | whether something calls them |
| `fields_done` | bool | the checker's: it has found the class's fields |
| `printed`, `compared`, `ordered`, `hashed` | bool | whether the program needs the generated repr, `==`, order or hash |
| `host_export` | bool | a host may see it |
| `two_phase` | bool | allocated whole, then its `__init__` runs |
| `init_skipped`, `skips_base_init` | bool | a subclass's `__init__` may skip this class's; this class's may skip its base's |
| `maybe_unset` | [str] | its fields a read may find not set (AttributeError) |
| `is_self` | bool | this is `typing.Self` in the class `origin`: the class itself in C++ and in the VM |
| `self_type` | class? | the class's Self (an entry whose `is_self` is true), where the program names it |
| `class_values` | [{`name`, `variable`}] | what its body binds to more than a number: the module's variable or constant that holds it, by name |
| `final_names` | [str] | the names of its body that are `Final` |
| `object_values` | [str] | its fields that its body binds too: an object that has none reads the class's |
| `only_its_attributes` | bool | of a class of dynamic code: no object of it gets an attribute that the class does not have, so it needs no place for others |
| `enum_members` | [{`name`, `member`}] | of an Enum of dynamic code: its members' names, each with the one it is an alias of (or its own) |

### `fields`

`name`: str. `type`: type. `loc`: place. `default`: expression?. `factory_syntax`: syntax?, the
`default_factory` as written, and `factory`: expression?, checked, for a field that is not in
`__init__`, or where the program has dynamic code. `init`, `repr`, `compare`: bool, and `hash`: bool? (`null` follows `compare`): the options of
`dataclasses.field`. `keyword_only`, `init_var`: bool. `tags_syntax`: [syntax] and `tags`: [constant
node], the extras of `Annotated[T, ...]` as written and as constants. `metadata_syntax`: `{name, value:
syntax}` and `metadata`: `{name, value: constant node}`, of `field(metadata={...})`.

A constant node is `int` (`value`: int64), `float` (`bits`, `text`), `bool` (`value`), `str` (`value`), `none`, `enum`
(`enum`, `member`) or `value` (`class`, `fields`: [constant node]), a value struct.

### `enums`

`name`, `module`: str. `loc`: place. `doc`: str?. `kind`: `"enum"` `"int_enum"` `"str_enum"` `"flag"` `"int_flag"` (`enum`,
`int_enum`, `str_enum`, `flag`, `int_flag`). `members`: `{name, value}`, the value a node `int` or `str`; a member is
named elsewhere by its position here. `aliases`: `{name, member}`. `methods`: `{name, function}`, functions
taking the member first. `statics`, `properties`: [str], which of the methods take no member, and which are
read as attributes. `str`, `repr`: function?, its own `__str__` and `__repr__`.

### `functions` and `methods`

In both:

| Key | Value | |
|---|---|---|
| `name`, `loc`, `doc` | str, place, str? | a name beginning with `$` is the compiler's own |
| `params` | [parameter] | `{name, type, kind, default, var, lent}`: `kind` is `positional`, `positional_only`, `keyword_only`, `var_args` or `var_keywords` (dynamic code only); `default`: expression?; `var`: the variable it is in the body; `lent`: what becomes of a list that dynamic code passes for a typed one, as `dynamic_to`'s, `keep` where that is not asked, or `bytes`: a standard function's `data`, of the type bytes, takes the bytes of whatever holds bytes, as they are at the call, or `loop`: the copy of a loop that is written for a list of such items reads and changes it, and no code of the program's runs meanwhile. A method's `self` is not among them |
| `result` | type | |
| `async` | bool | |
| `type_params` | [type parameter] | `{name, bound, loc}`; `bound`: syntax?, as written |
| `decorators` | [syntax] | as written (`property` is known by its name) |
| `instances` | list | with constrained type parameters: `{type_args, function}` (in a method `{type_args, method}`), the body checked for each combination |
| `noalloc`, `noraise` | place? | where it is claimed |
| `raises` | [class] | what it may raise, itself or by what it calls |
| `fails` | bool | whether a call of it must be tested for an error |
| `allocation` | object? | why it may allocate: `at`: place, `path`: [str] the functions called from there, `root_at`: place, `root`: str. `null`: it does not |
| `body` | [statement] | empty for a host's |

`raises`, `fails` and `allocation` are what the compiler's analyses found. A pass need not keep them
up: the compiler finds them again when it compiles a document (and with `-X analyse`).

A function also has `module`: str (`""` for a host's); `cpp_name`: str?, its C++ name where that is not made from
`name`; `yields`: type?, a generator's element type; `traceback_name`: str?, the name tracebacks show in
place of its own; `exceptions_pass`: bool, a `@contextmanager` function none of whose handlers around its
`yield` stops an exception, so that a `with` of a call of it swallows nothing; `host`: `{cpp, reenters, allocates}`?, a host function: its C++ name, whether it may call back
into the program (`reenters`), and whether it `allocates` on the program's heap; `captures`: [variable], a closure's outer variables;
`captures_self`: class?, the class whose `self` it reads.

A method also has `traceback_name`, as a function; `class`: class; `virtual`: bool; `overridden_by`: [method], in direct subclasses or below;
`host`: as a function's with `property`: bool (read as an attribute), `setter`: method?, called when
the attribute is stored, and `unchecked`: method?, of a host container's `__getitem__`: the C++ method itself,
which a loop calls with an index it knows to be in range (`__getitem__` tests the index first). A host class's
special method (`__len__`) has the name of its C++ method in `cpp`.

### `variables`

Parameters, locals (the compiler's own too) and module variables.

| Key | Value | |
|---|---|---|
| `name`, `type` | str, type | |
| `id` | integer | unique in the program |
| `cpp_name` | str | |
| `global` | str? | a module variable: its module |
| `rebound` | bool | a module variable some function assigns (`global x`), so a call may change it |
| `maybe_unbound` | bool | a module variable a function may read before it is assigned (NameError) |
| `flag` | variable? | the bool that says whether it is assigned, set by assignments of its own in the bodies |
| `forward_flag` | str? | a local a closure may read before it is assigned: the name of its flag |
| `boxed` | bool | shared with a closure and changed: it lives in a cell on the heap |
| `raw` | bool | a plain 64-bit integer |

### `constants`

`name`, `module`: str. `type`: type. `value`: expression. `int`: int64?, the value where it is one of 64 bits.
`class`: class?, whose ClassVar it is. `runtime`: node?, a constant the runtime or the host defines: `sys_argv`, or
`host_value` (`cpp`: its C++ name).

## Statements

Every statement has `k`, `id` and `loc`. An `id` is a statement's name in the source map: unique, but in a
generic function and its `instances`, which may share them. In a block (a list of statements) a new
statement's id should be more than those before it and less than those after it: a variable first used
in several statements of a block is declared before the one with the least id. A pass may give all
statements new ids.

| Node | Keys |
|---|---|
| `assign` | `target`: variable; `value`: expression |
| `unpack` | `targets`: [variable]; `value` |
| `set_field` | `object`: expression; `class`; `field`; `value` |
| `set_index` | `object`, `index`, `value`: expression |
| `aug_local` | `target`: variable; `op`; `value` |
| `aug_field` | `object`, `class`, `field`, `op`, `value` |
| `aug_index` | `object`, `index`, `op`, `value` |
| `expr` | `value` |
| `if` | `test`: expression; `then`, `else`: block |
| `while` | `test`, `body` |
| `for_range` | `target`: variable; `start`, `stop`: expression; `step`: int64; `body` |
| `for_list` | `target`; `iterable`: expression; `body` |
| `for_iter` | the same over a generator or iterator |
| `return` | `value`: expression? |
| `break`, `continue`, `pass` | — |
| `raise` | `exception`: expression?; `caught`: variable?, the handler's, raised again |
| `try` | `body`; `handlers`; `else`; `finally`. A handler: `class` (of its variable), `classes`: [class] it matches, `var`: variable?, `unbind`: variable? deleted at its end, `loc`, `body` |
| `with` | `manager`: expression; `target`: variable?; `enter`, `exit`: method; `body` |
| `yield`, `yield_from`, `await` | `value`; `target`: variable?, which takes what was sent, returned or awaited |
| `super_init` | —: `super().__init__()` of a built-in or host base, nothing to do |
| `base_init` | `method`; `args`; `order`: the base's `__init__` on `self` |

`op` is a binary operator: `add` `sub` `mult` `matmult` `div` `mod` `pow` `lshift` `rshift` `bitor` `bitxor` `bitand`
`floordiv`.

## Expressions

Every expression has `k`, `type` and `loc`. Conversions are nodes of their own: an operand has the type its
place needs.

| Node | Keys | |
|---|---|---|
| `int` | `value`: int64 | an int of 64 bits |
| `big_int` | `value`: decimal str | an int beyond 64 bits |
| `float` | `bits`, `text` | |
| `bool`, `str` | `value` | |
| `bytes` | `hex` | |
| `none`, `self` | — | |
| `local` | `var`: variable | module variables too |
| `const` | `const`: constant | |
| `enum_member` | `enum`, `member` | |
| `field` | `object`, `class`, `field` | the class the field was found through |
| `index` | `object`, `index` | |
| `call` | `callee`; `args`; `order` | the arguments by parameter, defaults filled in, a method's receiver first |
| `call_value` | `function`: expression; `args`; `order` | a function value, evaluated first |
| `operator` | `name`: str (`__add__`); `class`; `method`; `left`; `right` | an operator of a value struct |
| `arith` | `op`, `left`, `right`, `overflows` | two ints, two floats, or two of one fixed-width type; `overflows`: `/` of two ints whose left one may be past a float's range, by the ranges of the function's ints (OverflowError) |
| `neg`, `not`, `truth` | `value` | `truth`: the truth of a value that is no bool |
| `compare` | `op`, `left`, `right` | |
| `chain` | `operands`; `ops` | `a < b < c` |
| `and`, `or` | `operands` | |
| `if_exp` | `test`, `then`, `else` | |
| `list`, `tuple` | `items` | |
| `pack` | `items`: `{value, spread}` | the value of a `*args` parameter; `spread`: a `*xs` |
| `format` | `parts`: `text` (`value`: str), `value` (`value`: expression), `fixed` (`value`; `digits`: `:.2f`) | an f-string |
| `to_float` | `value`, `overflows` | an int as a float; `overflows`: as `arith`'s, of the int |
| `widen` | `value` | a fixed-width or Literal value as its plain type, a `maybe` as a union with None (or such a union as one) |
| `to_union` | `member`: position; `value` | a value as a union's member |
| `widen_union`, `union_cast` | `value` | a union as a wider one; as a narrower one |
| `union_get`, `is_instance` | `value`, `member` | the member a union is known to hold; whether it holds it |
| `instance_of` | `value`, `class` | false for None |
| `narrowed_as` | `value`; `class`; `attribute`: str?; `use` | a field narrowed to a subclass, read again: tested |
| `not_none` | `value`; `use` | a field narrowed from None, read again: tested |
| `is_none` | `value`; `is`: bool | `is None`, or with `false` `is not None` |
| `has_field` | `object`; `field`; `optional`: bool, the object may be None | whether a field is set |
| `type_of` | `value` | `type(x)` |
| `type_ref` | `of`: type | a class as a value |
| `closure`, `func_ref` | `function` | a nested function or lambda; a module's function as a value |
| `generic_ref` | `function`; `type_args` | |
| `bound_method` | `object`; `method` | |
| `comp` | `body`: block; `result`: variable | a comprehension or an assignment expression (`x := e`): statements, then the variable's value |

- `order` lists positions in `args`: the first is evaluated first (Python's order in the source).
- `use` says which error a failed test is: `passed` (TypeError), `attr` or `attr_store` (`name`: str;
  AttributeError of a read or a store), `key` (KeyError, a dict's key), `raises` (`text`: str; a
  TypeError with that text).
- A comparison's `op`: `eq` `ne` `lt` `le` `gt` `ge` `is` `is_not` `in` `not_in`.

### Callees

`function` (`function`); `generic` (`function`, `type_args`); `method` (`method`): a virtual call where the method is
`virtual`; `generic_method` (`method`, `type_args`); `super` (`method`): never virtual; `constructor` (`class`;
`site`: an integer unique to the call, naming it as an allocation site; `exception_args`: node?, for an exception
class of the program: `boxed`, its arguments are its `args`, or `leading` (`count`), the first ones are); `builtin`
(`builtin`: an index into `builtins`).

### `builtins`

| Key | Value | |
|---|---|---|
| `op` | node | what it is, below |
| `cpp` | node | how the C++ calls it: `function` (`name`), `method` (`name`) of the first argument, or `form`, which the lowering writes itself |
| `fails` | bool | it can fail |
| `allocates` | str? | what it allocates, in words |
| `effect` | str | `pure`, `ordered` (among themselves: output, the random stream) or `heap` (writes state other code sees, or runs such code) |
| `waits` | bool | it may wait while other threads run: its callers keep what they hold in a frame |
| `writes_receiver` | bool | it changes its first argument |
| `args` | node | what becomes of the arguments: `read`, `stored` (`why`: str) in the first, or `passed` to unknown code |

The operations, with their arguments in order where they are not Python's:

| `op` | Keys | |
|---|---|---|
| `runtime` | — | any function of the runtime's not below: only its `cpp` name says which |
| `print` | `stderr`, `sep_end`: bool | with `sep_end`, sep and end come first |
| `len`, `abs`, `ord`, `chr`, `str`, `repr`, `sorted`, `round`, `frozenset` | — | the function of that name |
| `parse_int`, `parse_int_base`, `parse_float`, `float_to_int` | — | `int(s)`, `int(s, base)`, `float(s)`, `int(f)` |
| `round_digits`, `divmod`, `hash` | `of`: type | |
| `pow_mod` | — | `pow(b, e, m)` |
| `append`, `dict`, `dict_merge`, `set`, `dict_set`, `del_item` | — | `dict`: k1, v1, k2, v2...; `dict_merge`: into, other; `dict_set`: d, k, v (v evaluated first) |
| `dict_view` | `name`: `keys`, `values`, `items` | |
| `contains` | `negated`: bool | container, then the value |
| `str_slice` | — | s, start, stop |
| `enum_name`, `enum_value` | — | |
| `enum_of`, `enum_named`, `enum_all` | `enum` | `E(v)`, `E[name]`, the members |
| `assert_fail` | — | the message, if any |
| `store_fixed`, `wrap_fixed` | `fixed` | a value as an `f32` or `f64`; an int modulo the width |
| `generator_op` | `name`: `next`, `next_or`, `send`, `throw`, `close` | the generator first |
| `iterator_op` | `name`: `iter`, `reversed`, `map`, `filter`, `filter_true`, `zip`, `enumerate`, `borrow` | |
| `range_last` | — | start, stop, step: the first value of `reversed(range(...))` |
| `random_random`, `random_seed`, `third_party_notices` | — | |
| `any_box` | — | a value as an Any |
| `any_is`, `any_get`, `narrow` | `of`: type | isinstance of an Any; an Any narrowed, tested again; `snakehead.types.narrow` |
| `dynamic` | `name`: str | an operation of dynamic code on Anys: `add`, `lt`, `truth`, `call`, `getitem`..., or with the attribute after a colon, `getattr:NAME`, `callmethod:NAME` |
| `dynamic_to` | `of`: type; `lent`: str | an Any of dynamic code where this type is expected, or TypeError. A list becomes a new one; `lent` says what becomes of the old one, by what the code does with the new: `keep` (dynamic code may not change it from then on), `read` (nothing), `hold` (as `keep`, until the `give_back` after the call), `back` (as `hold`, and `give_back` puts the new one's items into it), `refuse` (a TypeError) |
| `class_object` | `class`: class | the class as the receiver of its static and class methods (`C.m()`): an object no `__init__` ran on |
| `executor_new`, `job_submit` | — | the executor, the function (`func_ref`), its arguments |
| `job_op` | `name`: `result`, `done`, `shutdown` | |
| `reflect` | `name`: str; `of`: type? | `snakehead::reflect::NAME` |

## Syntax

A few places hold an expression as it was written, unresolved: decorators, bounds, factories,
annotation extras. The nodes are CPython's `ast`, each with `loc`:

`bool_op` (`op`: `and` `or`; `operands`), `named_expr` (`target`, `value`), `bin_op` (`op`, `left`, `right`), `unary_op` (`op`: `invert`
`not` `uadd` `usub`; `operand`), `lambda` (`args`, `body`), `if_exp` (`test`, `then`, `else`), `dict` (`keys`: [syntax?], `null` for `**`;
`values`), `set` / `list` / `tuple` (`items`), `list_comp` / `set_comp` / `generator_exp` (`item`, `generators`), `dict_comp` (`key`,
`value`, `generators`), `yield` (`value`: syntax?), `yield_from`, `await`, `starred` (`value`), `compare` (`left`, `ops`, `operands`), `call`
(`function`, `args`, `keywords`: `{name: str?, value, loc}`), `formatted_value` (`value`; `conversion`: integer, -1 for none; `spec`: syntax?),
`joined_str` (`parts`), `constant` (`value`), `attribute` (`value`, `name`), `subscript` (`value`, `index`), `name` (`name`), `slice` (`start`,
`stop`, `step`: syntax?).

A generator is `{target, iter, ifs}` (`iter`: syntax, `ifs`: [syntax]). A lambda's `args` are `positional_only`, `args`,
`keyword_only`: [argument], `var_args`, `var_keywords`: argument?, `keyword_defaults`: [syntax?], `defaults`: [syntax]; an
argument is `{name, annotation, loc}` (`annotation`: syntax?). A constant is `int` (`text`), `float` (`bits`, `text`), `imag` (`bits`), `str`
(`value`), `bytes` (`hex`), `bool` (`value`), `none` or `ellipsis`.

## Not in the document

- **A definition's own syntax**, but its decorators and type parameters: the parameters and the body
  are there checked, and nothing after the checker reads them as written.
- **What only the checker needs**: the stubs' `@not_overridable`, overloads (a call names the function
  it chose), the record of inferred hints, the warnings (they were given when the program was checked).
- **The analyses' results outside the HIR**: which objects live in their function's frame, the
  side-effect levels, the ranges of ints. The compiler computes them again from the document.
- **The project**: the entry point, host sources and libraries, C code generated for cffi build files
  and their cdefs: a program that uses `snakehead.ffi` is written and analysed, but the C++ made
  from its document lacks the C functions' declarations. (Not so for the functions of the system that
  `stdlib/` calls: their build file is the compiler's.)

## Size and time

`tools/buildbench.py --generate`'s wide program of 400 modules (402 files, 29,250 lines, 0.76 MB of
Python: 2,001 functions, 2,409 methods), and the one of 100 modules (7,350 lines), on a 4-core cloud
machine (Xeon at 2.1 GHz), medians of five runs in one process:

| | 100 modules | 400 modules |
|---|---|---|
| the document | 2.8 MB (0.14 MB with gzip) | 11.3 MB (0.53 MB with gzip) |
| write | 0.05 s | 0.28 s |
| read, all | 0.11 s | 0.62 s |
| of which parsing the JSON | 0.07 s | 0.35 s |
| for comparison: check and analyse the source | 0.22 s | 1.7 s |
| analyse again | 0.09 s | 0.63 s |

As commands, for 400 modules (one run each): `snakehead emit hir` 2.0 s, `snakehead emit cpp` 2.9 s,
`snakehead emit cpp -X from-hir` 2.6 s, with peaks of 139, 184 and 215 MB. CPython's `json.load` reads the
document in 0.14 s. The document is about 15 times the Python; bodies are two thirds of it.

## To decide

Where the HIR says less, or something else, than a reader that is not the C++ lowering wants. The
format writes these as they are; each is a change of `hir.ml` or of the checker, and then a new
version.

1. **Most built-ins have no name but a C++ one.** `runtime` stands for every function of the runtime's
   without a `bkind`: the tests' programs use 272 of them, told apart by `cpp` only (`snakehead::list_min_by`,
   `setdefault`), some with template arguments in the name (`std::get<1>`, `snakehead::overload_member<0>`,
   `snakehead::exception_with<...>`). The compiler's own passes and the VM match on these strings as well. To
   decide: a stable name and typed arguments for each in the HIR, the C++ in a table of the lowering's;
   or a table of the names in this document.
2. **Built-ins that have a node carry `cpp` too**, which only the C++ lowering needs, and `allocates` is an
   English sentence where a kind would do.
3. **Operations named by strings**: `dynamic` (with an attribute's name inside it, `getattr:NAME`), `generator_op`,
   `iterator_op`, `job_op`, `dict_view`, `reflect`. The compiler does not check that every pass knows every one, as it
   does for constructors.
4. **C++ names in declarations**: a module's `name`, a variable's `cpp_name`, a function's `cpp_name`, and those
   of host classes, functions and constants (`cpp`), which are the host's own and have to be somewhere.
5. **No declaration of a module variable.** It exists where `init` assigns it and by `global` in `variables`; there is
   no item, place or order of its own. A function does not list its locals either.
6. **No declaration of a host class or function.** They are in the tables, reached by use or
   `declared_classes`, not under the module that imports them, and which stub they are from is known for classes only.
7. **Names beginning with `$` have a meaning**: `$init`, `$start` and the trampolines `$dflt_NAME` are recognised by name.
   A kind of function would say it.
8. **Syntax left in the checked program**: bounds of type parameters, decorators (a script's property is a
   decorator named `property`), `factory_syntax`, `tags_syntax`, `metadata_syntax`. Checked forms would let a reader
   ignore the section "Syntax".
9. **Facts beside the HIR.** The checker keeps in tables what the document has as `python_name`, `path`, `dynamic`,
   `init`, `rebound`, `flag`, `traceback_name`, `exceptions_pass`, `property`, `setter`, `exception_args`, a host class's `module`, `reflects`,
   `only_its_attributes`, `enum_members`, `declared_classes`, `protocol_params`, `called_by_c`, `default_ne`, `tuple_orders`, `type_arguments`. Fields of the HIR would make a new one of them fail
   the build as a constructor does; now `tests/hir_json_test.py` finds one missing only where a program's C++ or image
   changes by it.
10. **The lowering reads the source text**: for comments, and `Decls.guard_call_line` parses it again for the
    line of `if __name__ == "__main__": main()`. A field for that line would make `source` optional.
11. **Decisions for C++ among the facts**: `two_phase`, `raw`, `default_str_used`, `default_format_used`. Another back
    end may ignore them.
12. **Statement ids are places as well as names** (see "Statements").
13. **Whether the analyses' results belong here** (the escapes above all), for back ends that do not
    want to compute them.
