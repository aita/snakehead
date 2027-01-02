# The compiler's source

Part of the compiler's documentation: the index is [COMPILER.md](../COMPILER.md).

## Layout

| Path | What |
|---|---|
| `compiler/ocaml/src/syntax/` | hand-written lexer (indentation, f-strings), the parser polypact makes from `compiler/polypact/python.polypact` (`pygram.ml`, not to be edited), syntax tree, normalised dump; `ast_walk.ml`: the children of every node and the walkers on them (names a body assigns, what a definition refers to, the main guard, `__all__`, docstrings); `bigint.ml`: exact integers of any size, Python's rules (design note "Integers", task I3); `threads.ml`: the mode of a program that imports `threading`, and its `Thread(...)` calls made typed |
| the other files of `compiler/ocaml/src/syntax/` | mostly rewrites of the tree right after the parse, one a file, explained at its top (`suspend.ml`, `ctxmgr.ml`, `iterclass.ml`, `nested.ml`, `local_classes.ml`, `class_scopes.ml`, `function_attrs.ml`, `dialect.ml` (what a module is written in: the one table of the names), `type_comments.ml`, `plain_hints.ml` (a program of dynamic code alone without its hints), `type_aliases.ml` (aliases of typing's forms in dynamic code), `decided_ifs.ml` (imports in an if), `std_names.ml` (`builtins` and `importlib.metadata`), `warn_places.ml` (the place of a `warnings.warn()`), `globals_read.ml`, `dyn_protocols.ml`, `coroutines.ml`, `module_stores.ml`, `mangle.ml`, `new_types.ml`, `old_generics.ml`, `overloads.ml`, `typing_forms.ml`, `exit_args.ml`, `implicit_import.ml`, `place.ml`); `cpython_warnings.ml`: what CPython reports as a SyntaxWarning, rejected; `ignores.ml`: the comments `# snakehead: ignore[TAG]`; `options.ml`: the table of the compiler's options, and the comment `# snakehead: OPTION, ...`; `int_mode.ml`: the size of `int`; `diag.ml`: errors with their places; `timing.ml`: the clock of `--timings` |
| `compiler/ocaml/src/syntax/walrus.ml` | where an assignment expression may stand: CPython's errors of its scopes, and the places not supported yet |
| `compiler/ocaml/src/syntax/read_params.ml` | parameters of `Iterable`, `Sequence` and `Mapping`: the function written once for each type they may be |
| `compiler/ocaml/src/syntax/decorate.ml` | the program's own decorators, rewritten on the tree: as values, or written into the functions they decorate (types.md, "Decorators") |
| `compiler/ocaml/src/semantic/effects.ml`, `dynamic.ml` | effects (raises, faults, allocation), and the rewrites of dynamic code: each includes its parts, `effects_*.ml` and `dynamic_*.ml`, and its first comment says what it is |
| `compiler/ocaml/src/semantic/eq_object.ml` | the `__eq__` of a class for an `other` of any type, which `v == 1` asks |
| `compiler/ocaml/src/semantic/total_ordering.ml` | `functools.total_ordering`: the orders a class lacks, written from one it has as methods of its body |
| `compiler/ocaml/src/syntax/made.ml` | the names of what the compiler puts beside a definition (a default, a decorator's argument, a class's attribute, a cache), made and taken apart: the REPL tells the definitions of one name apart by them |
| `compiler/ocaml/src/syntax/memo.ml` | `functools.cache` and `lru_cache`: the lookup written into the module (types.md, "Decorators") |
| `compiler/ocaml/src/semantic/` | the loader (`front.ml`: the loads of a program; `front_find.ml`, `front_scopes.ml`, `front_units.ml`, `front_load.ml`, `front_reach.ml`, `front_cycles.ml`: modules' files, scopes, what is kept between loads, imports, reachability, import cycles), the checker, definite assignment, effects (raises, faults, allocation), escapes, side-effect levels (`levels.ml`), `snakehead.toml` (`project.ml`) |
| `compiler/ocaml/src/semantic/host_spans.ml` | the arguments of a host function's `*args` and `T \| list[T]` parameters, as they are evaluated and as the VM gives them (hosts.md) |
| `compiler/ocaml/src/semantic/hold.ml` | once after the checker, in a program with `:=`: an operand that a later operand's `:=` would change is taken into a temporary, so that no analysis or lowering needs to know of the order |
| `compiler/ocaml/src/semantic/passes.ml` | the passes after the checker, over the whole program in a stated order (`Passes.analyse`): generic functions whose instances have no end (`instances.ml`), definite assignment, the fields that may be read before they are set (`unset.ml`), raises and faults, escapes, the claims and the effect rules, side-effect levels, then the restrictions that depend on how the lowering writes C++ |
| `compiler/ocaml/src/semantic/untyped.ml` | the warnings of the tag `untyped`: the names of dynamic code that inference leaves open, by their causes (`Anys.causes`), read after the checks and only when asked for |
| `compiler/ocaml/src/semantic/hint_conflicts.ml` | dynamic code's values that cannot fit the hint they go to, by the flow of types: errors ([design/trust-hints.md](design/trust-hints.md), 1) |
| `compiler/ocaml/src/semantic/unchecked.ml`, `tested.ml` | the warnings of the tag `unchecked-any`: the operations on an `Any` in the checked program, and where a tree has tested a name's type |
| `compiler/ocaml/src/semantic/entry_facts.ml` | how long the lists are at least that a function is called with, for the indexes that `relations.ml` proves with it (`docs/design/program-ranges.md`) |
| `compiler/ocaml/src/semantic/field_ranges.ml` | the int fields, parameters and results whose every value is a small int (62 bits), over the whole program (`docs/design/program-ranges.md`) |
| `compiler/ocaml/src/semantic/small.ml` | which functions are small enough that the C++ compiler is told to inline them (`SNK_SMALL`) |
| `compiler/ocaml/src/semantic/restrictions.ml` | everything not supported yet, decided on the checked HIR before the lowering (below), so the lowering never rejects what the checker accepted and `snakehead check` need not lower |
| `compiler/ocaml/src/semantic/cpp_shape.ml` | how the lowering writes C++, where a restriction depends on it, decided on the HIR and read by both the restrictions and the lowering: stable expressions, whether an expression needs statements before it (`needs_pre`), where locals are declared, a generator's regions and the generator a call makes, the order of a module's definitions and their C++ names, another module's private names |
| `compiler/ocaml/src/h1/` | H1, the HIR before its types, which the checker of bodies reads: the form (`tree.ml`), its making from the syntax tree (`lower.ml`), the questions about it (`walk.ml`, written by `tools/hir_move/move.py`; `bodies.ml`, those that the inference asks) ([design/hir-check.md](design/hir-check.md)) |
| `compiler/ocaml/src/semantic/check.ml` | the checker's module driver (`check_module`): the order of a module's definitions, its initialisation, the modules of an import cycle |
| `compiler/ocaml/src/semantic/check_base.ml`, `check_tools.ml` | the checker of bodies: the state its parts share, and the two functions by which a part asks for the expressions and statements inside its own (`check_expr`, `check_stmt`); what several parts use |
| `compiler/ocaml/src/semantic/check_expr.ml`, `check_stmt.ml` | which part checks an expression and a statement, and what becomes of it |
| the other `compiler/ocaml/src/semantic/check_*.ml` | the parts, one a subject, which its name and its first comment say (`check_base.ml` lists them in their order: each uses only those before it). `tools/ocaml_split/` made the files |
| `compiler/ocaml/src/semantic/struct_expand.ml` | `struct` calls with a constant format, written out as typed reads and writes |
| `compiler/ocaml/src/semantic/context.ml` | what the checker knows while it checks: a module's names, a function's scope, the checker's state (the body, the module and the program being checked), the names of the locals it makes |
| `compiler/ocaml/src/semantic/quiet.ml` | which failures go to an `except` clause of their own function as a jump, with no exception made ([design/exceptions.md](design/exceptions.md)); both back ends ask |
| `compiler/ocaml/src/semantic/ranges.ml` | the range rules of SPEC.md 3.3 as `docs/design/integers.md` section 2 makes them an algorithm: each int expression's range or why it has none (`of_expr`), each int local's, whether a value is held in 64 bits, 128 bits or tagged (`held`), the conversions to a plain int that may allocate (`conversions`); the `@noalloc` rule (`effects.ml`) and the lowering's decisions (`cpp_shape.ml`) read them, and `snakehead check --report=ranges` prints them (`report`) |
| `compiler/ocaml/src/semantic/types.ml` | annotations, unions, type parameters and bounds, generic class instances, hashability, `assignable`, `expect_ty`, the unifier, constant folding; its parts, in their order, are the `types_*.ml` that it includes (type parameters, keys, hints, Protocols, dynamic code, the value where a type is expected) |
| `compiler/ocaml/src/semantic/closed_world.ml` | the checks that depend on the classes below a class, run at the use and again once every module is checked |
| `compiler/ocaml/src/semantic/dunders.ml` | the special methods the language's operations call on objects (`o[k]`, `len(o)`, `in`, loops, truth, order, operators): which, and what their signatures must be |
| `compiler/ocaml/src/semantic/type_args.ml` | the classes the program gives as type arguments, and which generic code compares or shows values of its type parameters |
| `compiler/ocaml/src/semantic/narrow.ml` | narrowing: what a test tells of a local or a field, how a narrowed value is read, what an assignment undoes |
| `compiler/ocaml/src/semantic/builtins.ml` | the builtins: container methods, math, operators, printing, `==`, `str()`/`repr()`, casts, Flag operators; it includes `builtin_facts.ml` and `exceptions.ml` |
| `compiler/ocaml/src/semantic/builtin_facts.ml` | each built-in's facts (`Builtins.info_of`, a `Hir.builtin_info`): how C++ calls it (a function, a method of the first argument, a form of the lowering's), whether it faults, what it allocates, its effect level, whether it writes its receiver, what it does with its arguments; the checker attaches them to every call and every later pass reads them there |
| `compiler/ocaml/src/semantic/exceptions.ml` | the built-in exception classes (one record each for the program) |
| `compiler/ocaml/src/semantic/format_parse.ml` | the `%`, `str.format()` and format-spec parsers |
| `compiler/ocaml/src/semantic/linear.ml`, `touches.ml`, `relations.ml`, `certificates.ml` | relations between values ([design/relations.md](design/relations.md)): the prover (linear inequalities, certificates), what a call may change, and the walk that collects facts and answers for indexes, divisors, counts, `pop()` and int ranges |
| `compiler/ocaml/src/semantic/class_consts.ml` | the constants of class bodies, rewritten as a module is loaded: a number stays in the class, another value, or one the program assigns, becomes a hidden variable of the module |
| `compiler/ocaml/src/semantic/decl.ml` | declarations: signatures, Enums, classes (members, overrides, value structs), constants, `module_shape`, `init_shape`; its parts are the `decl_*.ml` that it includes |
| `compiler/ocaml/src/semantic/stubs.ml` | reading host API stubs (`.pyi`) |
| `compiler/ocaml/src/semantic/log_calls.ml` | snakehead.log's calls with `**values`: which they are, the keys and values they refuse, a call's place (its logger's name, file, line and function); `Check_library.log_call` writes them out (stdlib.md, "The log library") |
| `compiler/ocaml/src/semantic/place_of_compiler.ml` | where `runtime/` and `stdlib/` are: upward from the executable; and whether that is an unpacked release ([releases.md](releases.md#the-files)) |
| `compiler/ocaml/src/semantic/stdmods.ml` | the standard modules (`stdlib/`): their directory, what a standard module may write, the built-in exceptions `raise` gives as faults, abc's abstract methods, the unsupported modules' errors |
| `compiler/ocaml/src/semantic/infer.ml`, `implicit.ml` | type inference (types.md, "Inference") |
| `compiler/ocaml/src/semantic/unchanged.ml` | the bodies that a run of the inference need not check again (types.md, "Bodies left out of a run") |
| `compiler/ocaml/src/semantic/dropped_hints.ml` | the hints of dynamic code that count as none, as their types cannot be made ([no-hints.md](no-hints.md)) |
| `compiler/ocaml/src/semantic/module_values.ml` | a module as a value of dynamic code (`stdlib/_dyn_modules.py`) |
| `compiler/ocaml/src/semantic/given_std.ml` | the standard library for the modules that a program loads while it runs: which there are, and the text that gives them (design/loading.md, 9; `stdlib/_given_*.py`) |
| `compiler/ocaml/src/semantic/flow.ml` | the flow of types over the whole program ([design/flow-types.md](design/flow-types.md)): the set of what each parameter, local, result, field and module variable can hold, found before the checker runs and without regard to the order of the definitions; the objects of a class used as a container kept apart by the place that makes them, in a second solving; what the object of an attribute or a call can be (`Flow.receiver`); the types it gives the names that the inference leaves `Any`, tried in loads of their own (`Front.load_program`) |
| `compiler/ocaml/src/semantic/flow_*.ml` | the parts of the flow of types, each using only those before it: what places hold (`flow_base.ml`, `flow_places.ml`), names, the standard library's answers, attributes, expressions, statements, the fixed point (`flow_solve.ml`). `flow.ml` has the hints and the answers for other passes |
| `compiler/ocaml/src/semantic/dynamic.ml`, `anys.ml`, `anys_report.ml`, `whose.ml`, `unreached.ml`, `early_reads.ml`, `const_params.ml`, `type_copies.ml`, `class_copies.ml`, `extras.ml`, `direct_fns.ml`, `given.ml`, `enum_twins.ml`, `std_uses.ml`, `typed_loops.ml`, `real_loops.ml` | dynamic code: the rewrite of its modules, inner loops written twice, functions written twice for powers that are floats, which names are `Any`s and how many, the functions that nothing can call, the copies of a function for what its calls pass, those of a container's class for what its objects hold, the classes whose objects get no attribute of their own, the function parameters that are only called, the variables read while a module's top runs, what typed code does with a list it is given, a typed module's Enums there, where a standard module is dynamic code's |
| `compiler/ocaml/src/semantic/callgraph.ml`, `runtime_calls.ml`, `settled.ml`, `facts.ml` | the call graph with its components and worklist; which methods the runtime calls on a value; answers about an expression remembered while the lowering runs; the facts a lowering reads ([build.md](build.md), "Timings") |
| `compiler/ocaml/src/semantic/jobs_check.ml`, `pools.ml`, `thread_types.ml`, `thread_vars.ml` | what a job may reach; which kind of executor a program has; the classes and the module variables that no other thread reaches |
| `compiler/ocaml/src/semantic/value_classes.ml` | which ordinary classes `build` holds by value, as the frozen dataclasses they could have been written as (docs/design/value-classes.md) |
| `compiler/ocaml/src/semantic/split_objects.ml` | the objects that are only read where they are made or given back, which `build` takes apart into locals and tuples (the same page) |
| `compiler/ocaml/src/lower/by_type.ml` | the parameters that take a function value by its C++ type, in optimised builds (docs/design/hir-opt.md) |
| `compiler/ocaml/src/semantic/ffi.ml`, `cdef.ml`, `cdata_check.ml`, `cdata_views.ml` | snakehead.ffi: the build files, C's declarations, the operations on cdata, structs of C's memory bound to a name |
| `compiler/ocaml/src/semantic/guards.ml`, `def_defaults.ml`, `ordered_args.ml`, `numeric_args.ml` | the checks of reads of a module still initialising; the defaults computed where a def runs; the classes given for `Ordered` and the types for `Numeric` |
| `compiler/ocaml/src/semantic/array_check.ml`, `bytes_check.ml`, `re_groups.ml`, `reflect_types.ml` | `array.array`; bytes and bytearray; the groups of a pattern; the types of `snakehead.reflect` |
| `compiler/ocaml/src/semantic/names.ml`, `c_macros.ml` | Python names spelled in C++ ([modules.md](modules.md)); the macros of the C headers, which no name may be |
| `compiler/ocaml/src/semantic/crossing.ml` | where one part of the checker of bodies asks another, for the tests of its port ([design/checker-replay.md](design/checker-replay.md)) |
| `compiler/ocaml/src/hir/` | the checked program (`Hir.program`: its modules, the first last): resolved calls, explicit conversions, statement ids, allocation sites' ids (the escape analysis's keys), the built-ins with their facts, the runtime's constants (`sys.argv`) as `runtime_const`; `Hir.children` and the statement walkers every HIR pass is written over (special cases, then the default over the children) |
| `compiler/ocaml/src/hirjson/` | the checked program as JSON and back (`snakehead emit hir`, `-X from-hir`): `write.ml`, `read.ml` (strict; it restores the checker's tables the analyses and the lowering read), `format.ml` (the version). [design/hir-json.md](design/hir-json.md) specifies the format; a constructor or a field added to `Hir` fails the build of `write.ml` until the format has it |
| `compiler/ocaml/src/opt/` | the rewrites of the HIR between the analyses and the two back ends ([design/hir-opt.md](design/hir-opt.md)): `opt.ml` runs them in their order over every body, then the analyses again where one changed (`Passes.analyse_again`); `rewrite.ml`: what a rewrite is written with (maps, a local's mentions, the report, fresh statement ids); `inline.ml`, `simplify.ml`, `literals.ml`, `spread.ml`, `fuse.ml`, `concat.ml`, `probe.ml`, `bounds.ml`: the rewrites, each with its lemma; `lend.ml` is none of them: what becomes of a list that dynamic code gives to typed code, decided when the program is loaded |
| `compiler/ocaml/src/lower/` | HIR to the C++ tree, one module per concern (below) |
| `compiler/ocaml/src/lower/analysis.ml` | the side-effect levels (`Semantic.Levels`, computed by `Passes.analyse`), stable expressions and where locals are declared (`Semantic.Cpp_shape`), the report of the list indexes that keep their check (`--report=bounds`) |
| `compiler/ocaml/src/lower/cnames.ml` | C++ names of types, classes, functions and other modules' names; literals; the headers a module needs |
| `compiler/ocaml/src/lower/comments.ml` | the Python source as comments: statements' lines, definitions' headers, docstrings |
| `compiler/ocaml/src/lower/lctx.ml` | the lowering's contexts (the function, the place in it), fresh names, leaving a function or a loop |
| `compiler/ocaml/src/lower/temps.ml` | temporaries: fresh ones, renumbered in order of appearance |
| `compiler/ocaml/src/lower/lexpr.ml` | expressions and calls: operands in Python's order, host calls, the built-ins in C++, the check after a call that can raise; its parts: `lexpr_values.ml`, `lexpr_calls.ml` |
| `compiler/ocaml/src/lower/genregions.ml` | generators: what their lowering depends on, regions (try, with, for) as state machines of their own |
| `compiler/ocaml/src/lower/lstmt.ml` | statements: assignments, loops, returns, guards for try and with, suspending a generator |
| `compiler/ocaml/src/lower/quick.ml` | the copy of an innermost `range()` loop that does its rounds while every int is small and every index in range ([design/quick-loops.md](design/quick-loops.md)) |
| `compiler/ocaml/src/lower/twin.ml` | the quick way through a small function, an expression or a loop of dynamic code, before the general one ([design/quick-functions.md](design/quick-functions.md)) |
| `compiler/ocaml/src/lower/enum_cpp.ml` | Enums and Flags as C++ text |
| `compiler/ocaml/src/lower/shadow.ml`, `fuse.ml` | the shadow stack's frames and the safe points (with its parts `shadow_calls.ml`, `shadow_live.ml` and `shadow_points.ml`) ([memory.md](memory.md)); a field counted and then tested, made one operation after them |
| `compiler/ocaml/src/lower/eager.ml`, `keep.ml` | which big integers are given back at once; the fields of numbers not read twice in a program with threads |
| `compiler/ocaml/src/lower/dyn_conv.ml`, `dyn_tables.ml`, `known_classes.ml`, `reflect_tables.ml` | dynamic code's conversions and class tables, the classes a place asks for by name; reflection's tables |
| `compiler/ocaml/src/lower/protocol_cpp.ml`, `structural.ml`, `ffi_cpp.ml` | Protocols; what NamedTuples, TypedDicts and Protocols add to a class; snakehead.ffi's wrappers |
| `compiler/ocaml/src/lower/module_order.ml` | the order of a module's definitions in C++, prototypes, forward declarations |
| `compiler/ocaml/src/lower/register_cpp.ml` | a program's functions and classes by name for a host (`modules` in `[exports]`): each module's record and `<program>_register.cpp`, which gathers them, as `snakehead/program.hpp` declares them; the classes' tables are `dyn_tables.ml`'s, those of dynamic code |
| `compiler/ocaml/src/lower/decls.ml` | functions, closures, generators' structs, classes, constants, the module and its entry point; its parts: `decls_setup.ml`, `decls_functions.ml`, `decls_classes.ml` |
| `compiler/ocaml/src/vm/` | the register VM's back end ([design/microcontroller.md](design/microcontroller.md)): the HIR as an image (`vmgen.ml`), small functions in the place of their calls (`inline.ml`), the table of places and the profile made with it (`places.ml`, `seen.ml`: [design/bytecode-aot.md](design/bytecode-aot.md), 5.2), the VM's natives (`natives.def`, `natives.ml`), the glue of host calls (`host_glue.ml`), the REPL's chunks (`chunk.ml`, `repl_chunk.ml`) |
| `compiler/ocaml/src/formal/`, `compiler/ocaml/formal/`, `formal/` | the checks extracted from the proofs, the program that runs them (`snakehead-formal`), and the proofs (formal/README.md) |
| `compiler/ocaml/src/cpp/` | the C++ tree, its emitter, line records for the source map; `split.ml`: a module's tree as a header and a source (the header form); `spelling.ml`: the short names a file writes (`py::print`, `str`, a local's own name) |
| `compiler/ocaml/src/driver/` | clang, MSVC, GCC (the header form) and Emscripten, the runtime (module or sources) built once per toolchain, the build (`build.ml`, `toolchain.ml`, `jobs.ml`), running a wasm build (`wasm.ml`); `bundle.ml`, `pack.ml`: `--vm --standalone` and `--pack`; `summary.ml`: the interface summaries; `timings.ml`: `--timings`; `stubgen.ml`, `annotate.ml`: those commands; `astcheck.ml`: `check`'s comparison with CPython's `ast` |
| `compiler/ocaml/src/driver/native.ml` | the C libraries of standard modules (zlib, SQLite, HACL\*, libbzip2, liblzma, libzstd): the one table, the search for the system's, the sources fetched, checked and compiled (docs/design/native-libs.md) |
| `compiler/ocaml/src/driver/loadable.ml` | a module compiled to C++ for a program to load (`build --lib`): what its units are compiled with, the key that it shares with the program, its entry; `runtime/vm/native.cpp` opens it (design/loading.md, 4) |
| `compiler/ocaml/src/driver/std_library.ml`, `compiler/ocaml/src/vm/std_so.ml` | the standard modules that the register VM has compiled to C++ (docs/design/stdlib-so.md): which, their entries, their library, and what of it an image calls |
| `compiler/ocaml/src/driver/standard.ml` | the image of those standard modules that the program does not import itself, compiled once and kept in the cache |
| `compiler/ocaml/src/cli/repl.ml`, `compiler/ocaml/src/term/` | the REPL's host side ([design/repl.md](design/repl.md)): what was typed as cells, compiled again when a name in them is bound anew; the line editor, its keys, its history file, the columns of characters (`width_data.ml`, written by `tools/unicode_tables.py`) |
| `compiler/ocaml/src/fmt/` | `snakehead fmt`: the layout IR and printer (`doc.ml`), what the formatter reads of the source besides the tree (`src.ml`), literals (`strings.ml`), the AST printer (`pyfmt.ml`), `--diff` (`udiff.ml`) |
| `compiler/ocaml/src/cli/` | the `snakehead` command: `main.ml`; `commands.ml`: what each command does and takes, and `--help`; `kinds.ml`: the forms of a build, `--pack` and `-o`; `vm_cmd.ml`: the VM, `build --lib --vm` and `repl`; `test_cmd.ml`: `test` (`driver/tests.ml` reads the test files and writes the runner); `complete.ml`, `help.ml`, `interface.ml`: the REPL's completion, its `help()`, and a module as it checks one whose code the device has |
| `compiler/python/` | parts of the compiler ported to Snakehead, which the compiler does not use: the C++ printer (its input is what `snakehead emit cpp -X dump-cpp-tree=FILE` writes, `compiler/ocaml/src/driver/tree_dump.ml`), the lexer and passes over the tree, parts of the checker, analyses over the HIR, the VM's generator; its directories: [README](https://github.com/aita/snakehead/blob/main/compiler/python/README.md) ([design/self-hosting.md](design/self-hosting.md), [design/self-hosting-checker.md](design/self-hosting-checker.md), [design/self-hosting-vm.md](design/self-hosting-vm.md)) |
| `runtime/` | the runtime: headers (`include/snakehead/`), sources (`src/`, with the generated Unicode tables), the C++ module (`modules/`) |
| `runtime/native/` | the bindings of the standard modules over C libraries, each compiled only for a program that imports its module; `NAME_vm.cpp` its natives for the VM, `NAME_notice.inc` the library's licence |
| `runtime/vm/`, `runtime/mcu/` | the register VM and `shvm` with its build; the boards: their builds and their checks |
| `runtime/debug/`, `runtime/pack/` | the debuggers' views of an `int`; the notices of an AppImage's own runtime |
| `tools/unicode_tables.py` | writes the Unicode tables of str's case and class methods from CPython 3.14 |
| `tools/unicodedata_tables.py` | writes the tables of `stdlib/unicodedata.py`, the names of the characters too |
| `tools/number_tables.py` | writes the powers of ten the float conversions use |
| `tools/module_names.py` | writes the names of the standard modules (`semantic/module_names.ml`), for `hasattr()` of a module, from CPython 3.14 on Linux; on Windows, those of the modules that differ there (`module_names_windows.ml`) |
| `tools/private_names.py` | writes which private methods and fields of `stdlib/`'s classes CPython 3.14's classes have not (`semantic/private_names.ml`, and its port): a program's member of such a name is one of its own (`syntax/own_member.ml`); refuses one in a dynamic module that is not spelled `_snk_x` |
| `tools/buildbench.py` | build speed: generates the chain and wide programs and their Rust twin, times clean builds and edits ("Build speed") |
| `cpython-compat/snakehead/` | the support package user code and stubs import: `types.py` (the fixed-width types, `Ordered`, `narrow`), `pragma.py` (`noalloc`, `noraise`, `cpp`, `reenters`, `virtual`...), `runtime.py` (`third_party_notices`), `reflect.py`, `futures.py`; the package itself keeps 0.2's names |
| `stdlib/` | the standard modules Snakehead ships, in Snakehead (Standard modules); `_dyn_NAME.py`: NAME's generic functions and classes as dynamic code gets them (`compiler/ocaml/src/syntax/twins.ml`), `_enum.py` its Enum, `_dyn_builtins.py` the built-in functions as values |
| `compiler/ocaml/tests/` | what `dune test` runs, and the programs that print the compiler's answers for the tests of `compiler/python/` |
| `bench/`, `demos/`, `backend/` | the benchmarks (bench/README.md); demos; an experiment with a back end (backend/README.md) |
| `tests/` | parser differential test, corpus and feature cases (`tests/cases`) against CPython, rejects, golden C++ of the cases, host API tests, mypy, the support package |

## Restrictions

What the subset does not support yet is rejected before the lowering, on the checked HIR
(`compiler/ocaml/src/semantic/restrictions.ml`), with the message and place a user error has; `snakehead check`
runs every restriction and does not lower. The lowering only asserts them: one it meets anyway
is the compiler's bug, `snakehead: error: internal error: ...`.

- `Restrictions.check`, at the end of each module's check: constants of a type C++ cannot make
  constexpr, value classes that contain each other.
- `Restrictions.program`, the last pass of `Passes.analyse` (it reads what the analyses
  found): generators that make each other, two definitions with one C++ name, another module's
  private names, a re-entering host call or a call that can raise and returns nothing inside an
  expression, statements before a comparison chain's later operand or a constant, `yield from`
  or `await` in a finally clause a generator runs without suspending, a with target used after
  the block, a closure in a generic method, a generator local named as a member of its struct,
  an `__exit__` that does not take `(exc_type, exc, tb)`, a `super().__exit__()` given an object
  its C++ has no pointer for.
- `Restrictions.entry_point`, by the driver before it lowers a program with a generated main:
  the entry point (`snakehead check` accepts a module without one).

Where a restriction depends on how the lowering writes C++, both read the decision from
`compiler/ocaml/src/semantic/cpp_shape.ml`, so they cannot disagree: the order of a module's definitions and
their C++ names, where each local is declared (whether a with target can be the guard's
parameter), which try, with and for statements of a generator are regions, and whether an expression's C++ needs statements before it
(`Cpp_shape.needs_pre`: temporaries for Python's order, a call that can raise checked in a
temporary, `Color(v)` or `i32(x)` checked where they are, a comprehension's loops). The
lowering checks that last one against what it writes for every expression (`Lexpr.lexpr_k`),
so a disagreement is an internal error on the first program that shows it. The statement
contexts the restrictions walk (in a generator's state machine, in a finally run without
suspending, inside a guard's lambda; which outermost call is a statement of its own) mirror
`Lstmt` and `Genregions`. `tests/rejects_test.py` runs every reject through both `snakehead check`
and `snakehead emit cpp`.

## Hooks for stdlib/

A few names in a module of `stdlib/` tell the checker what the language does not have yet. They mean nothing in a
program's own modules, and each is meant to go when the language has the feature.

| name | what it is |
|---|---|
| `_snk_method_NAME(self, ...)` | a module's function, overloaded, that is the method `NAME` of its first parameter's class |
| `_snk_narrow_NAME` | a property: the narrower type a subclass gives the property `NAME` |
| `_snk_sort_key` | what `sorted()` and `sort()` compare of a class |
| `_snk_then_close_NAME` | the method `NAME` of a file nothing names (`open(p).read()`): it closes the file afterwards (`Types.unnamed_file`) |
| `_snk_new_NAME` | an overloaded function: what a call of the generic class `NAME` means (`Types.maker`) |
| `_snk_on_this_system()` | raises ImportError on a system that the module does not support yet; an import of the module calls it (`Implicit_import.some_systems`) |
| `_snk_class_NAME_str`, `_snk_class_NAME_bytes` | the classes that `NAME[str]` and `NAME[bytes]` name (`Types.given_class`); `Hir.given_name` prints them as they are written |

A class with `_snk_new_NAME` cannot be a base class of a program's (`class P(Popen[str])`), a value (`make = Popen`),
or have other type arguments than those two: each is a compile error that says so (`tests/rejects/std_popen_*.py`).

## Global state

Every user error prints as `WHERE: error: MESSAGE`: `file:line:col` for a place in a program,
the file alone for an error of a whole file without a place, `snakehead` for an error of no file
(a missing toolchain or file, a bad option).

The passes keep these tables outside the HIR; each lives as long as said here (a process
compiles one program, or `snakehead build` one program per run):

| Global | What | Lifetime |
|---|---|---|
| `Hir.cur_mod`, `Syntax.Diag.file` | the module being checked, analysed or lowered, and its file (errors) | until the next `Hir.enter_mod` |
| `Syntax.Diag.command`, `Syntax.Diag.project` | the modes of the warnings' tags, as the options and the project file give them | the process |
| `Syntax.Diag.ignores` | each module's `# snakehead: ignore[TAG]` comments, by its file | a module's: until it is parsed again |
| `Hir.mod_files`, `mod_private`, `mod_pynames` | each module's file, private names, Python name | one program: reset by `Front.load_program` |
| `Hir.next_id`, `Hir.next_site` | statement ids (the source map) and allocation site ids | the process: unique across programs |
| `Context.fctx`, `mctx`, `pctx` | the checker's body, module and program state | as `context.ml` says: a body, a module (`reset_module`), the program |
| `Context.cffi_funcs` | the C functions of the generated modules each module imports (snakehead.ffi) | a module's: until its next check starts (`Check.module_phases`) |
| `Narrow.path_ids`, `path_info` | field narrowings' ids | the program, as variable ids |
| `Stubs.cache`, `Stubs.unusable` | stubs read, definitions left out | one program: `Front.load_program` resets the cache |
| `Ffi.modules`, `Ffi.imports`, `Ffi.library_of`, `Ffi.web` | the modules the project's cffi build files generate, which of them each module imports, the library keys for the build's target (snakehead.ffi) | one program: `Front.load_program` sets them (`Ffi.web`: `Build.build`, before it) |
| `Ffi.defined` | the program's functions under `@ffi.def_extern()`, which C calls | one program: `Ffi.reset`; `Cdata_check.callbacks` fills it as each module is loaded |
| `Ffi.types_made`, `Cdata_check.classes` | the C types whose cdata each module makes (Ffi_cpp writes a `snakehead::ffi::CType` for each), and the class record of each C type, and of each module's library of `ffi.dlopen` | one program: `Ffi.reset` |
| `Log_calls.places`, `scopes` | each module's Python name and file, and the functions of a file by their source ranges, for the place of a log call | one program: `Front.load_program_once` resets both |
| `Library_apart.building`, `used` | whether the program is the standard library itself, its users unseen; whether it may take the C++ made so (`Build.generate_shared`) | the process; one build |
| `Library_apart.whole`, `excluded` | what `snakehead prebuild NAME` checks whole, and the functions it found not to compile | the process |
| `Syntax.Seen.answers` | what a check asked of the file system (`Driver.Check_cache`): the front end asks through `Syntax.Seen` alone | the process, once `on` |
| `Library_store.known`, `Front_units.version_at`, `stamp_of` | the standard modules' files read, and the numbers that stand for what they were made of | the process |
| `Library_store.current` | the options that these files go by; None: none are taken | one program: `Front.load_program` sets it |
| `Opt.off` | the rewrites of the HIR left out (`-X no-opt`) | the process: the command sets it |
| `Facts.carried` | the facts a rewrite read, by the body it decided on | one program: `Opt.run` resets it |
| `Effects.recursive`, `any_generator_raises`, `fn_raises` | the recursive functions, what generators and function values raise | one program: set by `Effects.raises_and_fails` |
| `Escape.summaries`, `frame_sites`, `heap_reasons`, `reports` | parameter summaries, where each allocation site's object lives | one program: set by `Escape.run` |
| `Touches.table` | what each function and method may change: lengths, elements, fields by name, rebound module variables | one program: set by `Touches.compute` (from `Relations.program`) |
| `Relations.indexes`, `nonzeros`, `counts`, `filled`, `expr_bounds`, `aug_bounds` | what relations prove of each index, divisor, shift count, `pop()` and int operation, by the expression (the node) or the statement's id | one program: set by `Relations.program`, before the raise sets |
| `Relations.walked` | the bodies that were walked, with what `Touches` answered and what they cost: one that is as it was keeps its answers where the analyses run again (`SNAKEHEAD_RELATIONS_AGAIN=1`: none does; `=verify` compares) | one program: `Relations.program` resets it, but for `~again` |
| `Levels.func_levels` | side-effect levels of functions and methods | one program: set by `Levels.compute` |
| `Cnames.includes`, `used_modules`, `fixed_helper`, `union_helper` | what the module being lowered needs | one module: reset by `Decls.lower_module` |
| `Lctx.var_table` | the function being lowered | one function |
| `Lctx.lblock_ref` | the statements' lowering, for an expression holding statements (a comprehension) | set once by `Lstmt` (the lowering of statements and expressions call each other across modules) |

## Tests

```
dune test                                           # compiler/ocaml/tests; hir: Hir.children reaches every HIR constructor;
                                                    # type_equality: no = or List.mem of the compiler on HIR types (the .cmt files);
                                                    # wasm: a wasm fault report rewritten with the source map;
                                                    # cdef: snakehead.ffi's cdef grammar and build files;
                                                    # bigint: Syntax.Bigint against CPython's results
                                                    # (cases.txt; python3 gen_cases.py there writes it);
                                                    # hirjson: each HIR constructor (taken from hir.ml) written as JSON and read back;
                                                    # ranges: Semantic.Ranges' operations against every pair of
                                                    # values of small ranges (exact, or sound where the rule is a formula);
                                                    # linear: Semantic.Linear against brute force on small domains, its
                                                    # certificates (altered ones too) and its limits;
                                                    # callgraph, jobs, history: the call graph, a build's jobs, the REPL's history
python tests/parser/diff_test.py                    # every corpus file: same tree as CPython's ast; ast_dump.py --batch
                                                    # (snakehead check's one CPython for all of a program's files) as the single dumps
python tests/parser/diff_test.py --allow-reject DIR # any directory: rejected, or the same tree
python tests/parser/diff_test.py --stdlib          # the running CPython's standard library (its test suite included, no
                                                    # site-packages): rejected, or the same tree (about 2 minutes)
python tests/runtime_test.py [--sanitize]           # the runtime's own C++ tests (tests/runtime); int_big.cpp: snakehead::bigint
                                                    # against CPython's results (int_big_cases.txt; int_big_cases.py writes it)
python tests/runtime_test.py --gc-mini[=BYTES]      # the same tests on the mini collector of the microcontrollers (a 4 MiB arena; with
                                                    # SNAKEHEAD_GC_MINI_STRESS=N and SNAKEHEAD_GC_MINI_MOVE=1, collecting and compacting
                                                    # often); a test marked `runtime_test: not gc-mini` is of the precise collector's contract
python tests/corpus_test.py --threads [--sanitize thread|address] [--stress]
                                                    # the programs that import threading (tests/cases/threads_*.py); --stress: a cycle
                                                    # of the shared heap under way at every safe point, each compared with the full stop's
                                                    # mark; SNAKEHEAD_CLANG_FLAGS=-DSNAKEHEAD_GC_FULL_STOP: the full stop itself
python runtime/tests/gc/build.py [--tsan]           # the collector alone; test_gc_concurrent.cpp: the marking beside the threads, in
                                                    # random interleavings, and that each barrier left out is found
python tests/int_size_test.py                       # int of 64 and of 32 bits (--int): each operation around the edges against CPython's
                                                    # result modulo 2**N; corpus_test.py --int 32: the corpus so (int32_not_run.txt: not these)
python tests/mcu_build_test.py                      # a program built for the GBA, PS1 and qemu-mps2 boards, one run in the GBA emulator (the test's text
                                                    # says which packages; a board without its toolchain is skipped)
python tests/spdx_test.py [--fix]                   # each source file of Snakehead's own starts with its SPDX licence line
                                                    # (MIT; MIT AND PSF-2.0 for what THIRD-PARTY-NOTICES lists as from CPython)
python tests/no_stdio_test.py                       # the runtime and the generated C++ use neither <cstdio> nor <iostream>
python tests/parser/reject_test.py [--count N] [--seed S]  # mutants of the test inputs (tokens and lines deleted, doubled,
                                                    # swapped, replaced): what CPython's parser rejects is rejected, and
                                                    # what both accept gives the same tree; also a list of known invalid cases
python tests/corpus_test.py                         # corpus, tests/cases and tests/modules, each toolchain, against CPython
                                                    # (a file whose first line is `# python: >= 3.14` is skipped under an older CPython)
python tests/corpus_test.py --modules               # the same with C++20 modules (without it, the header form, where
                                                    # hosts given as C++ modules must be rejected)
python tests/corpus_test.py --release [--debug-checks]  # the optimised build; with the runtime's debug checks, which it leaves out
python tests/corpus_test.py --assert-ranges         # the same with every range the compiler proved checked where it runs
                                                    # (snakehead build -X assert-ranges): the range rules' soundness test; --assert-wrapping:
                                                    # so with ints that wrap (--int=native), and no output is compared
python tests/corpus_test.py --no-opt                # the same without the rewrites of the HIR (docs/design/hir-opt.md)
python tests/corpus_test.py --hash-seed N           # both sides with another seed of the hashes of strs than 0
python tests/corpus_test.py -j N                    # in N parts at once on this machine (default: the processors)
python tests/corpus_test.py --shard K/N             # one of N parts of the list alone, for several machines
                                                    # (expect_test and infer_roundtrip_test take it too: tests/shard.py)
python tests/corpus_test.py --poison-freed          # the same with every freed cell filled with a pattern (eager
                                                    # freeing's test: a value read after it was given back shows): of use with
                                                    # --release, as the dev profile's debug checks fill them anyway
python tests/planted_test.py                        # --store-entry and --assert-ranges in one build: each finds a fault planted for it
python tests/cpython_survey.py [--engine vm,cpp] [--only test_int]  # CPython 3.14's own test methods, one by one: a measure,
                                                    # not a pass or fail (docs/cpython-survey.md)
python tests/typing_suite.py [--update]             # the conformance tests of python/typing through check, held against
                                                    # tests/typing_suite.status (docs/typing-conformance.md)
python tests/pypy_apptests.py [--update]           # PyPy's app-level tests, one a program, as dynamic code, held against
                                                    # tests/pypy_apptests_vm.status, --engine cpp against _cpp.status (docs/pypy-apptests.md)
python tests/debug_test.py                          # runtime/debug: gdb's and lldb's views of snakehead::Int on tests/debug/ints.py
python3 tests/corpus_test.py --cc gcc [--cc gcc=PATH]  # GCC (Linux; the header form)
python tests/corpus_test.py --store-entry           # with T7's store entry on (SNAKEHEAD_GC_STORE_ENTRY): a store that passes it
                                                    # by is the fatal error at the program's end (docs/memory.md)
python tests/corpus_test.py --stress                # the shadow stack on (SNAKEHEAD_SHADOW_STACK=check) and a whole collection at
                                                    # every safe point (SNAKEHEAD_GC_STRESS), freed cells poisoned (docs/memory.md)
python tests/corpus_test.py --stress --stress-steps # a few steps of a mark at every safe point instead, and each mark checked by a whole one: the write
                                                    # barrier's test, as a whole collection never sees a store (SNAKEHEAD_GC_STRESS_STEPS)
python3 tests/corpus_test.py --cc wasm              # the same under node (where emsdk is: WSL here)
python tests/runtime_test.py [--sanitize | --tsan] [--store-entry]  # the runtime's C++ tests (tests/runtime); --store-entry
                                                    # also runs store_entry.cpp's containers and its raw-store control
python tests/int_fuzz_test.py [--release] [--count N] [--seed S]  # int arithmetic of random programs against CPython (docs/design/integers.md section 9)
python tests/spread_fuzz_test.py [--count N] [--seed S]  # loops over itertools written out, against CPython (docs/design/hir-opt.md)
python tests/int_word_fuzz_test.py [--int big|64|32] [--count N] [--seed S]  # the same at the edges of a machine integer, with conversions (docs/design/int-size.md)
python tests/memory_test.py                         # the peak memory of loops that make and drop 1 MB a step, each way a value is made
python tests/memory_rounds_test.py                  # the peak memory of programs that make one large object after another
python bench/log/cost.py [--update]                 # instructions of a log call of each kind, against stored figures; the CI's job "speed" too
python bench/host_frames/speed.py [--update]        # instructions a frame of loads a host drives, against stored figures and the
                                                    # release's (bench/README.md); the CI's job "speed"
python tests/rejects_test.py                        # tests/rejects: the expected error at the expected place, by check and by cpp
python tests/ffi_test.py [--cc msvc] [--cc wasm] [--modules]  # snakehead.ffi: tests/ffi against CPython's cffi (or tests/ffi/expected.json), with a library built from tests/ffi/tiny.c
python tests/loading_test.py [--sanitize address] [--gc checked] [--compiled] [--native] [--fuzz N] [--seed S]  # importlib.import_module on the VM: tests/loading as CPython, what is
                                                    # refused, tests/cases as modules, whole images that lie, and damaged ones, which never end the VM
python tests/pickle_test.py [--sanitize address] [--compiled] [--fuzz N] [--seed S] [--update]  # pickle's streams, damaged ones among them: loads() gives what
                                                    # CPython's C unpickler gives, or the same exception
python tests/io_test.py [--cc msvc] [--no-vm]        # tests/io: input(), a Ctrl+C while a read waits, few descriptors: as CPython
python tests/expect_test.py [--cc msvc] [--modules] [--python EXE] [--stress]  # tests/expect: runtime checks that stop a program, at their line; CPython stops alike where marked
                                                    # (`# python: >= 3.14` among the header lines: an older CPython skips that check)
python tests/escapes_test.py [--update]             # tests/escapes: where each object lives (--report=escapes)
python tests/escape_forms_test.py [--update] [--build] [--programs]  # an object handed on in every way there is: what is said to live in a frame
                                                    # is held by nothing after its function, as CPython says (tests/escape_oracle.py)
python tests/checks_test.py [--update]              # tests/checks: the list indexes that keep their bounds check, and why (--report=bounds)
python tests/types_lost.py [--suites]                # the programs without hints that lose every type for one error, and the error; checks_test holds the list
python tests/check_counts_test.py [--update]        # how often a check loads a program and checks its statements again (SNAKEHEAD_CHECK_STATS=1): eleven programs, each with a bound
python tests/opts_test.py [--update]                # tests/opts: each rewrite of the HIR, and each candidate left and why (--report=rewrites);
                                                    # -X no-opt and its other forms; no verdict depends on them
python tests/ranges_test.py [--update]              # tests/ranges: each int local's and expression's range, or why it has none (--report=ranges)
python tests/marker_test.py [NAME ...]              # `# snakehead: mode=python` changes nothing in a program that compiles without it
python tests/flow_test.py [--awfy] [NAME ...]       # the flow of types: no type that a name holds under CPython is outside the solver's set for it;
                                                    # the definitions shuffled give the same sets; the sets a program of tests/flow says it has
                                                    # (design/flow-types.md)
python tests/anys_count.py [--groups G ...] [--examples N] [--list] [--json F] [--compare F]  # how many names of the programs without hints are an `Any`, and why
                                                    # (design/flow-types.md, 19); a count, not a test
python tests/index_apart_random_test.py [--seeds A:B] [--cpp]  # random classes whose index or field is of two kinds (Apart) against CPython
python tests/table_calls_test.py                               # functions called by name or out of a table, in each form: their loops have quick copies
python tests/quick_loops_random_test.py [--seeds A:B] [--release]  # random loops over arrays of floats, compiled (design/quick-loops.md), against CPython
python tests/quick_random_test.py [--seeds A:B] [--release]        # random small functions and classes of dynamic code (design/quick-functions.md), the same
python tests/flow_random_test.py [--count N --seed S] [--cc] [--off]  # random built-in calls and operators whose values go through a field of several
                                                    # types to names of one, against CPython: what the flow of types proves of them
python tests/hints_out_test.py [--native N --seed S] [NAME ...]  # the tests' programs with their hints taken out, as dynamic code against
                                                    # CPython: on the VM, and N of them compiled; what differs or is refused is listed, and the lists only shrink
python tests/dynamic_random_test.py [--seeds A:B] [--cpp]  # random programs without hints that mix types, against CPython
python tests/typed_loops_random_test.py [--seeds A:B] [--cpp]  # random loops that the compiler writes twice, against CPython
python tests/stored_methods_random_test.py [--seeds A:B] [--cpp]  # random classes whose methods the program stores over, against CPython
python tests/argparse_types_random_test.py [--seeds A:B] [--cpp]  # random parsers of argparse, whose results' types the compiler tells, against CPython
python tests/argparse_fills_random_test.py [--seeds A:B] [--cpp]  # random objects of a program's own that parse_args() fills, and actions of its own, the same
python tests/open_forms_random_test.py [--seeds A:B] [--cpp]      # setattr() of a class, o.__setattr__(), getattr(*a), locals() and libraries that get an object, the same
python tests/computed_reach_random_test.py [--seeds A:B] [--cc]  # random programs that read and store attributes of several classes by names that they compute, against CPython
python tests/computed_names_random_test.py [--seeds A:B] [--cpp]  # random classes whose attributes are named as the program runs (setattr(o, n, v), vars(o)), against CPython
python tests/whose_random_test.py [--seeds A:B] [--cpp]  # random classes whose attributes are used through values of no known class, against CPython
python tests/class_proof_random_test.py [--seeds A:B] [--cpp]  # random programs that try to make a proof of an object's class wrong, against CPython
python tests/generic_optional_random_test.py [--seeds A:B] [--vm]  # random generic functions over T | None, for a T that holds None and one that does not, against CPython
python tests/relations_test.py [--update] [--fuzz N] [--seed S]  # tests/relations: the proofs about indexes (--report=bounds, --report=relations); then
                                                    # every answer (indexes, divisors, counts, pop(), ranges) tested as CPython
                                                    # runs random programs with it, half as many with 64-bit ints that wrap
                                                    # (--int=native), and every certificate checked
python tests/certificates.py --programs            # every check relations removed and every range they cut, in every corpus program, has its
                                                    # certificate; FILE: a checker of what `snakehead check -X certificates=FILE` wrote (docs/design/relations.md, section 8)
python tests/hir_json_test.py [NAME ...]            # the HIR as JSON: every corpus program written, read back in another process and written
                                                    # again (the same bytes), and its C++ (both forms) and VM image the same from
                                                    # the JSON as from the source; the names in docs/design/hir-json.md
python tests/golden_test.py [--update]              # tests/golden: generated C++ of tests/cases, tests/modules and the host tests (headers/: the header form)
python tests/readability_test.py                    # the golden C++ stays readable: three statements seen at a glance, no management between them, long lines
python tests/fmt_test.py                            # snakehead fmt writes what ruff format writes (cases, corpus, tests/fmt); idempotent
python tests/infer_test.py [--update]               # tests/infer (no hints): --report=types, mypy over the hints, the same C++, the record, D7
python tests/infer_roundtrip_test.py                # the hints of typed programs taken out: what inference puts back
python tests/annotate_test.py                       # snakehead annotate on tests/infer: mypy, the same C++, idempotent, only hint lines; --check, --diff, the record
python tests/model_test.py [NAME ...] [--seed S] [--count N] [--steps K] [--release] [--sanitize] [--stress] [--vm]
                                                    # tests/model: random operations on strs, ints, floats, bytes, containers and object graphs,
                                                    # by CPython and by a build of the same program; a difference is reduced to the steps it needs
python tests/ranges_random_test.py [--seed S] [--count N]  # random functions on ints against CPython, with every proven range checked
python tests/entry_facts_random_test.py [--seed S] [--count N]  # random classes that index, shorten, replace and share lists, against CPython
python tests/field_ranges_random_test.py [--seed S] [--count N] [--stores N]  # the same of classes with int fields, and int parameters; --stores: programs that are not built, whose stores CPython records
python tests/check_again_test.py [--verify] [--shard K/N] [NAME ...]  # the bodies that inference's runs leave out, and the trees kept from load to load, change nothing: every program of the tests, as it is, without
                                                    # hints and as dynamic code, gives the same HIR and messages with every body checked in every run (8 minutes on 4 cores)
python tests/given_out_test.py                      # APP.exports: what a program gives the modules that it loads, and `build --lib --vm --against` it; the image is the same with it
python tests/std_so_test.py                       # the standard modules that the register VM has compiled to C++, against their bytecode and CPython (SNAKEHEAD_VM_STD=image: other tests on them)
python tests/check_cache_test.py [--shard K/N] [NAME ...]  # `check` says the same without the cache, with an empty one and from it, for every program of the tests; and after each of a row
                                                    # of edits, one for each kind of question that a check puts to the file system
python tests/shared_library_test.py [--shard K/N] [--fraction N] [NAME ...]  # a development build's standard modules have the C++ that all programs share, or one of the program's own with a reason;
                                                    # the shared texts come out the same each time, wherever they are made
python tests/library_store_test.py [--parts state,files,programs] [--shard K/N] [NAME ...]  # the files of the standard modules (Library_store): all that the compiler holds after a load is
                                                    # the same with them for each module of stdlib/, whichever table it is in; cut, damaged, moved and old files; the tests' programs (an hour on 4 cores)
python tests/relations_again_test.py [--shard K/N] [NAME ...]  # the proofs that a function keeps where the analyses run again after the rewrites: the same C++ as with every function
                                                    # walked again (20 minutes on 4 cores)
python tests/reuse_test.py                          # inference reusing instances across runs gives what whole-program restarts give
python tests/infer_random_test.py [-n N --seed S]  # random programs without hints: inference ends, and gives what starting over at each record gives
python tests/cli_test.py                            # errors of no place (a missing file, an unknown toolchain, no entry point) in the one format
python tests/stubgen_test.py [--cc clang=PATH]      # what [[clang::annotate("snakehead::...")]] says reaches the stub, with every clang found; the shapes of operators and spans
python tests/argv_test.py [--cc clang]                # sys.argv of a built program is CPython's, whatever characters the arguments hold
python tests/build_kinds_test.py [--kind bundle] [--kind wasm] [--vm-cases] [--pack]  # the forms of snakehead build: the same programs in each form against CPython; what a form refuses; then some of the VM's cases, pack_test
python tests/pack_test.py                           # snakehead build --pack: an .AppImage of each kind, moved and run; what is in it; an .app's files (no Mac runs it); the errors
python tests/hash_seed_test.py [--cc gcc] [--no-vm]  # the secret of the hashes: SNAKEHEAD_HASH_SEED against PYTHONHASHSEED, a bad value, children, threads, --hash-seed
python tests/log_env_test.py [--cc gcc] [--no-vm]    # snakehead.log under SNAKEHEAD_LOG, NO_COLOR and a terminal: a built program and the VM against CPython
python tests/notices_test.py [--cc clang] [--cc wasm]  # THIRD-PARTY-NOTICES.txt beside a built program: the runtime's, then notices in [host] files
python tests/native_test.py [--fetch]                # the C libraries of zlib and sqlite3: each --c-libs mode, none there, a wrong archive, the notices, the VM
python tests/cache_test.py [--cc msvc] [--modules]  # the build cache recompiles exactly what each edit concerns
python tests/lexer_test.py [--compiled] [--stdlib]  # compiler/python/syntax/lexer.py: its tokens and errors against lexer.ml's
python tests/parser_port_test.py [--compiled] [--stdlib]  # compiler/python/syntax/parse.py: its trees and errors against parse.ml's
python compiler/polypact/generate.py --check       # the parsers made by polypact are of their spec as it is
python tests/syntax_passes_test.py [--compiled]     # compiler/python/: the passes over the syntax tree right after the parse, against the OCaml ones
python tests/checker_parts_test.py [--compiled]     # compiler/python/: constant folding and the ranges' operations against the checker's
python tests/hir_same_test.py --base TREE            # two compilers give the same HIR, errors and warnings: this tree's, and the one of another checkout
python tests/checker_replay_test.py [--compiled]    # compiler/python/: parts of the checker of bodies, each with the others' answers from the compiler
python tests/analyses_test.py [--compiled]          # compiler/python/: the analyses over the HIR after the checker, against the compiler's
python tests/selfhost_test.py [--compiled]          # compiler/python/: the ports (the C++ printer, the effects pass, a part of the VM's
                                                    # generator) give what the OCaml ones give, byte for byte
python tests/vm_test.py [--corpus] [--repl]         # the register VM against CPython; the REPL's sessions (--repl: those alone)
python tests/test_command_test.py [--native | --vm] [--dev]  # snakehead test: each test's verdict as CPython's, or refused by name
python tests/pytested_test.py [--native | --vm] [--dev]  # its pytest core: the same names, order and outcomes as the real pytest's
python tests/border_test.py [--release] [--stress]  # a program compiled to C++ with the VM in it: values passed both ways
python tests/repl_tty_test.py [NAME ...] [--show]   # the REPL in a pseudo-terminal: keys typed, the screen compared (not on Windows)
python tests/fuzz/fuzz.py --seeds 0:100 --out DIR [--target vm] [--target dev] [--target release] [--jobs N]
                                                    # random well-typed programs (tests/fuzz/gen.py) on CPython and on each target: a
                                                    # program that behaves otherwise is written to DIR; tests/fuzz/reduce.py makes it small,
                                                    # tests/fuzz/coverage.py lists the HIR kinds the programs reach. --kind tables: operations of
                                                    # dicts and sets whose keys' __hash__ and __eq__ log their calls and change the tables
                                                    # (tests/fuzz/tables.py). --kind loops: loops that change the dict or the
                                                    # set they walk (tests/fuzz/loops.py). Not in the CI
python tests/dynamic_tables_test.py [--shard K/N]   # every program with classes, a dynamic module's import added: its C++ (the class tables) compiles
python tests/dynamic_signatures_test.py [--shvm EXE] [--shard K/N] [--sample]   # every kind of signature of a typed module called from dynamic code: runs as in CPython or is refused with a message
python tests/re_test.py [--vm] [--random N]         # stdlib/re against CPython's re: the code of the patterns CPython's test_re
                                                    # compiles (tests/re/patterns.jsonl), and of N made from them at random; the same
                                                    # of where they match (tests/re/texts.jsonl)
python tests/mypy_test.py                           # mypy --strict: support package, stdlib/, corpus, cases, modules, expect, host tests
python tests/demos_test.py                          # demos/: snakehead check and mypy --strict (nothing is run)
python tests/cycles_test.py                         # tests/cycles: import cycles, by check, by cpp and by CPython
python tests/warnings_test.py                       # tests/warnings: exactly the warnings expected
python tests/toml_test.py [--random N]              # the compiler's reader of TOML against CPython's tomllib
python tests/project_file_test.py                 # snakehead.toml and [tool.snakehead]: what each table says, which file is read, the errors
python tests/source_options_test.py [--no-build]    # an option in the comment at a file's top is what it is on the command line; its errors, and what an imported module demands
python tests/pedantic_test.py [--update]            # tests/pedantic: what --pedantic and the options of the tags give, and that the C++ does not depend on them
python tests/output_test.py                         # what print() of a built program writes, byte for byte, and when
python tests/header_depth_test.py [--layout gcc]    # the header form's includes do not nest; its layout (build.md)
python tests/docs_test.py                           # the documentation: every page reached, every link and anchor
python tests/docs_examples_test.py [--build]        # the programs of docs/examples/ on CPython and the VM (--build: compiled
                                                    # too), and the pages' blocks against their files
python tests/formal_test.py                         # snakehead-formal's checks on the test programs
python tests/cpython_lib_test.py [MODULE...] [--listed]  # CPython's own tests of the modules in stdlib/ (--listed: those said not to pass too)
python tests/gc_mini_test.py                        # the mini collector's own tests (runtime/tests/gc_mini)
python tests/system_profile_test.py                 # the runtime's core stays in mini-C++'s system profile (docs/design/mini-cpp.md)
python tests/stop_model_test.py                     # the stop of all threads, as a model
python tests/lend_model_test.py                     # an object's lock lent to a thread and taken back, as a model
python tests/open_model_test.py                     # an open list, and how it is closed, as a model
python tests/threads_alone_test.py                  # which programs that import threading are built for one thread
python tests/branch_random_test.py [--seeds A:B]      # random functions that fail in a try of their own, on the VM (interpreted, by its JIT) and compiled to C++
python tests/str_grow_random_test.py [--seeds A:B]    # random functions whose strs grow in loops, on the VM (interpreted, by its JIT) and compiled to C++
python tests/inline_test.py --seeds 12              # small functions in the place of their calls in C++ (docs/design/hir-opt.md): random programs against CPython, and the depth
python tests/vm_inline_test.py --seeds 200          # small functions in the place of their calls (docs/design/bytecode-opt.md, 7): random programs with and without
python tests/vm_jit_test.py [--shvm SHVM]           # the VM's JIT at the edges of its stencils (docs/design/jit.md); SNAKEHEAD_VM_JIT=1 runs vm_test with every function compiled
python tests/vm_record_test.py [--shvm SHVM]        # what types came, recorded by the VM (docs/design/bytecode-aot.md, 5.2); --corpus: every program recorded twice
python tests/vm_fixed_test.py [--shvm SHVM]         # ... on fixed widths and strs compared, random programs against CPython
python -m unittest discover -s tests/cpython-compat         # the support package
python tools/unicode_tables.py --check              # the Unicode tables are what CPython 3.14 gives
python tools/unicodedata_tables.py --check          # ... and unicodedata's
python tools/module_names.py --check                # the modules' names are what CPython 3.14 on Linux (or Windows, for its own) gives
python tools/private_names.py --check               # the private names that only our standard library has are listed
```

## Which tests to run when

All of the above takes hours on one machine, and most of it cannot see most changes. So the tests run in three
stages:

1. **Before a change is handed on**: the tests it can concern, `python tests/affected.py --run`.
2. **At each merge**: a short check of the result: `dune build`, `golden_test`, `vm_test`, `rejects_test`,
   `fmt_test`, `spdx_test` and `mypy_test`.
3. **After that the CI** (below): a part on each push, the rest by night, and all of it before a release. It alone covers the other
   toolchains, the module form, the release profile, the sanitizers and the stress modes.

```
python tests/affected.py                            # the plan: each suite with its reason and time, and what is left to the CI
python tests/affected.py --list                     # and every program it chose, with why
python tests/affected.py --run [--minutes N] [-j N] # runs it: 30 minutes at most (0: no limit), on N processors (all)
python tests/affected.py --base REF                 # against REF, not where the branch left the nearest of origin/0.N, origin/*-next, origin/main
```

It compares the working tree with the base. A suite is chosen by the files it reads (`SUITES` in
`tests/affected.py`: a new suite is one more entry); a changed file that no rule names is printed as not covered.
The programs of `corpus_test` and `vm_test` are chosen one by one:

- **A program's own files changed** (its source, the modules it imports, its host, what CPython reads): it is run.
- **The compiler or `stdlib/` changed**: the compiler of the base and this tree's each generate every program, its C++
  with the source map and its VM image. A program whose files are the same bytes is the same program for the C++
  compiler or the VM, and is not run. This is exact for the header form in the dev profile; a change of how the driver
  calls the C++ compiler does not show in the files, and is left to `cache_test`, `expect_test` and the others chosen
  for `compiler/ocaml/src/driver`.
- **The runtime changed**: nearly every program includes every header, so the files do not tell. `tests/affected_names.py`
  cuts the runtime into declarations and follows the names from what changed to what mentions it. The programs run
  in the order of how near the change they are, with a fixed sample of all of them, as many as fit the time.
  This is a heuristic, and the output counts the programs it leaves out.

What the time does not allow is printed under "Left to the CI", never dropped in silence. The digests of the
generated files and the base's compiler are kept in `~/.cache/snakehead/affected`
(`SNAKEHEAD_AFFECTED_CACHE` names another directory), by the contents of `compiler/` and `stdlib/`: the first run on a
new base builds its compiler and generates every program, some minutes, and the next ones only what changed.

`corpus_test`, `vm_test` and `golden_test` take `--programs FILE`, the programs to run by name, one a line;
`mypy_test` and `certificates.py --programs` take files.

## The CI

`.github/workflows/ci.yml` (GitHub Actions) builds the compiler once per system with OCaml 5.3, runs
`dune test`, and gives the executable to the jobs that run the tests above: on Linux with clang 18
(the header form and the module form) and GCC (the header form), on Windows with MSVC (both forms),
and as WebAssembly under node; by night on arm64 Linux (`arm64`, `corpus-arm64`). `macos` is in no set, as GitHub does not always give a Mac: on Sundays
`night.sh` starts it in a run of its own. What each job runs is `JOBS` in `.github/ci/ci.py`, the one list: a
new suite, toolchain or option is one more entry there. The same script runs a job on this machine:

```
python .github/ci/ci.py list                        # every job, its set, its commands
python .github/ci/ci.py run corpus-gcc --shard 1/3  # what the CI's job "corpus-gcc 1/3" runs
python .github/ci/ci.py run runtime-clang --repeat 20
```

- **When it runs** (docs/design/ci.md). `push`, on every push to `0.3` or `0.4` without `[skip ci]`: the front end, the formal checks,
  the runtime's tests, the corpus and the expected stops with clang in the header form, the VM, the build cache and
  `snakehead.ffi`; and in the jobs `sample-*`, for MSVC, WebAssembly, GCC, the module form and the debug checks, the programs whose own files
  changed since the last green push, with a seventh of all, another one each push. `night-1`, `night-2`, `night-3`, by turns each night on which the branch moved: what often fails or takes little, and a third
  of the long jobs (`TURN`). Three variants of the corpus, the boards and a release's files (`WEEK`) are in the full set alone. `release`, for a commit to be tagged: the push set, and when that is green all the others. `full`: every job
  at once. A push to another branch runs nothing unless its last commit asks.
- **The night** is started by `.github/workflows/night.yml` on `main` (GitHub schedules only the default branch's workflows), which has `.github/ci/night.sh`
  start `ci.yml` on the newest branch `0.N`: the turn after the last night's, and on Sundays `full`. By hand:
  `bash .github/ci/night.sh` (`--dry-run` says what it would start).
- **Choosing the jobs, and repeating them.** A line of the pushed commit's message, `CI-Jobs: push`, or names of jobs and patterns:
  `CI-Jobs: runtime-* corpus-clang-stress x20`; on `0.3` and `0.4` only a set. A run by hand takes the same words. A repeated job
  fails if one run fails, and its summary says how many did.
- **The results.** `CI result` is the run's: its summary lists each thing that failed once, with the jobs it failed in. `Release result` is there
  only in a run that has every job, and is what `tag.sh` asks for. `tests/ci_test.py` tests these rules.
- **Results that carry over** (ci.py, "results that carry over"). On a push, at night and for a release a job's part does not run where one with the same key passed
  in the last 14 days. The key is a digest of the commit's files but those that `UNSEEN` says the job cannot see (a new file is in every key), its commands and
  the runner's image. In the corpus jobs that do run, a program is left out whose own key has passed: its files, the C++ this compiler generates for it
  (`corpus_test.py --record`, `--passed`), and all that `UNSEEN_BY_PROGRAMS` does not name. A key that has failed too is carried only after a run of
  the job with `x20` that passed. `full`, on Sundays, carries nothing, and names what failed though its key had passed: either it is flaky, or the key misses an
  input. `python .github/ci/ci.py verify "ubuntu24 VERSION" "win22 VERSION"` says for the commit at hand where each job has passed.
- **The forms to distribute.** `ship-linux`, of the night's set, runs `build_kinds_test` and `pack_test` with one
  shvm. On Windows `build_kinds_test` runs `bytecode` and `bundle` with some of the VM's cases (`--vm-cases`), and of `vm_test` the REPL alone (`--repl`).
- **Outside suites.** `typing_suite` runs on each push (in `programs-clang`), and with `pypy_apptests` in the night's `suites`; `pypy_apptests --engine cpp` in every third (`suites-cpp`). Their
  files are fetched at a commit the tools name and kept in the CI's cache. Where that fetch fails a push skips the suite, with a warning
  on the run (`--skip-unfetched`); the night's job, which a release has too, fails.
- **A release's files.** `dist-linux`, `dist-arm64` and `dist-windows`, of the week's set and so of a release, run `tests/dist_test.py` and leave the files that it
  tried, never carried from another run; `dist-macos` runs by hand ([releases.md](releases.md#the-files)).
- **The translation**: the job `translated`, on each push, has the compiler translated to Python and checked by Snakehead (`tools/self_host.py --check`).
- **The compiler of a release** is the self-hosted one ([design/self-hosting-front.md](design/self-hosting-front.md)). ci.yml's job `self-host` builds it once for each system, an hour or more, where a run
  has the jobs `dist-*` or `self-host` (`tests/self_host_test.py`, which compares it with the OCaml one). `CI-Jobs: release` and `full` have every test
  run by it too, and a tag asks for that (`RELEASE_BY_SELF_HOST` in ci.py); `by-self-host` beside other words (`CI-Jobs: push by-self-host`) does the same. Results are carried between runs of one
  compiler alone.
- **The boards.** The job `boards` (`tests/mcu_build_test.py`: programs built for the microcontroller boards, none
  run, and the size of the smallest) is of the week's set, which a release has too.
- **Parts.** A slow test takes `--shard K/N` (`tests/shard.py`): a job divides it among several
  machines, and each machine among its processors. The other commands of a job of several machines are dealt to them in
  turn. A push has more jobs than GitHub runs at once, so the long ones (`LONG`) are started first, the short (`SHORT`) last.
  `setup-ocaml`, which has hung, is stopped after a time limit and tried once more.
- **The proofs** (`formal/README.md`): each push runs the checks extracted from them on every test
  program (`formal-corpus`, `formal-hint-free`, which need no Rocq), and each night builds the proofs with Rocq (`proofs`:
  `tests/formal_proofs_test.py`; the exact version is in `ci.yml`). The checks are an executable of
  their own, `snakehead-formal`: the compiler's job builds and tests the compiler with its own
  dependencies first, then installs zarith and builds this one.
- **What is cached**: the opam switch (`compiler`'s, with and without zarith), the switch with Rocq and Emscripten's SDK, each keyed on its version. Snakehead's
  own build cache is not kept from one job to another: a stale entry would hide a fault.
- **The oracle** on Linux is a pinned CPython 3.14 with `math` built in (`CPYTHON_VERSION`):
  `tests/modules/shadow_math` fails under one that has it as an extension module.

## The formatter

`snakehead fmt FILE...` (`compiler/ocaml/src/fmt/`) formats each file in place as `ruff format` does:
black's style, line length 88, double quotes, magic trailing commas, two blank lines around
top-level definitions and one around nested ones. `--check` lists the files that would change
and exits 1; `--diff` prints the change as a unified diff (and exits 1 when there is one);
neither writes. A file that does not parse is reported as any user error is and left as it is,
and the command exits 1. It only formats: `snakehead annotate` writes the
hints.

How it works:

- The lexer keeps the comments as trivia (`Lexer.tokenize_with_trivia`,
  `Parse.module_with_trivia`); the parser never sees them, so what it accepts and every
  compiler output stay as they were.
- `Src` holds what the tree drops: the text (blank lines, literals as written), the tokens (the
  parentheses written around an expression, trailing commas, the second colon of `a[::]`) and
  the comments, each marked when printed. An f-string's fields are lexed again when printed,
  for the parentheses inside them.
- `Doc` is the layout IR and printer of ruff's formatter (itself Prettier's): text, soft and hard
  line breaks, groups printed flat when they fit on the rest of the line (measured up to the next
  possible break after them), `if_breaks` on a group's mode, line suffixes for trailing comments
  (their width counted), best-fitting variants, and `fits_expanded` (brackets measured broken
  while the optional parentheses around them stay flat).
- `Pyfmt` prints the tree: `Pyfmt.format_module ?source m` takes the tree (an API on the tree,
  not text, so a pass can fill in annotations first). A node with no location, as a pass makes
  them, is printed from the tree alone; the source only adds comments, blank lines and the
  literals' spelling. It follows ruff's rules: optional parentheses at a statement (added only
  when the expression breaks, omitted when it can split at its own last or first brackets,
  best-fitting for names and strings), binary chains split at the lowest precedence first, call
  arguments in a group of their own inside the brackets (`f(\n    a, b\n)`) but collections
  one item per line, fluent call chains, docstrings (quotes, first line stripped, re-indented),
  implicit concatenations joined when they fit, quotes chosen by the number of escapes, numbers
  normalised, comments kept as leading, trailing or dangling ones by ruff's placement (own line
  or end of line, indentation after a block, before `else`/`except`/`case`).
- A comment the printer finds no place for is an error: the file is left as it is rather than
  written without it.

`tests/fmt_test.py` compares `snakehead fmt` with `ruff format` on every test case, every
corpus program and the formatter's own inputs (`tests/fmt/`: spacing, long calls, comments in
odd places, nested brackets, decorators, strings and f-strings, match statements, PEP 695 type
parameters), checks that formatting the output again changes nothing, and checks the command's
`--check`, `--diff` and parse-error behaviour. Known differences from ruff (v1):

- A split PEP 695 type parameter list gets no trailing comma: the subset's grammar has none
  there, and the output must parse again (`tests/fmt/generics.py`, the test's one known gap).
- A long `for` target with a long iterable: ruff splits the target
  (`for (\n    a,\n    b,\n) in f(x):`), snakehead fmt the iterable.
- A comment inside an expression outside brackets, a parenthesized operand or a parenthesized
  expression's first line (`(a +  # c` inside a subscript, say) moves to the end of its
  statement.
