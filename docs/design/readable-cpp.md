# Generated C++ that reads like the program

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built in part** (decided 2026-12-25): steps 1 to 4 of "The steps", not 5. For 0.4, and before the lowering is ported to Python.

SPEC.md 1 says that the output is readable C++. From the shadow stack (0.2) and the exceptions that are
tested after each call (0.3) until 0.4 it was not: the management of roots, safe points and exceptions hid the program.
Of the lines in the 1,138 golden `.impl.cpp` files that were not blank, a brace or a comment 52% were
management (the collector's 30.5%, exceptions 10.8%, the functions' heads 5.8%, the classes' tables 5.1%), and
20.5% of the characters were the prefix `snakehead::`.

## The aim

- **The C++ that is compiled is the readable one.** A second file for reading is not the answer.
- **Beside the `.py` one sees at a glance which few lines belong to which few lines.** Likeness line by line or
  word by word is not asked for: C++'s own statements (`for`, `if`, `while`, `return`) stay plain.
- **Nothing gets slower.** A form is taken if it gives the same machine code, or measures no more instructions.
- No `using namespace`.

## The form

```cpp
// L16: def add(self, item: Item, n: int = 1) -> None:
void Cart::add(Item* item, Int n)
{
    SNK_DEF("add", 16, void);  SNK_ROOTS(this, item, n, (str) text);

    if (n <= 0) {
        // L18: raise ValueError(f"bad count: {n}")
        str text = py::format("bad count: ", n);  SNK_KEEP(text); SNK_CHECK_GC(18);
        SNK_RAISE(py::exception<ValueError>(text), 18);
    }
    this->items.append(item);
    py::item_or(this->count, item->name, 0) += n;  SNK_DROP(item, n); SNK_GC();
}
```

- **Management has one place.** All that belongs to a statement is one group after it: stores, drops, test,
  safe point, in that order. It stands on the statement's line if the whole fits in 100 columns, else on the next line,
  indented by 8 more. It is never at a statement's own indentation, and never the cause of a blank line.
- **Few words.** `SNK_CHECK(line)` tests for an exception, `SNK_GC()` is a safe point, `SNK_POLL(line)` a loop's
  poll; `SNK_CHECK_GC` and `SNK_GC_POLL` are the pairs. Each is one statement, so that it may stand under an
  `if` without braces. `SNK_KEEP(x)` and `SNK_DROP(x)` write and empty a root.
- **Roots have names, not numbers.** `SNK_ROOTS(this, item, (str) text)`: a bare name is a parameter or a local
  declared above, stored at once; `(T) name` is a later local. The frame's type is today's. A root's name is unique
  in its function.
- **Blank lines** are the source's, and one after the function's head. A statement that became several lines stands
  under its `// L<n>` comment without a blank line inside.
- **Names.** `namespace py = snakehead;` and using-declarations of single runtime types (`str`, `Int`, `list`).
  Runtime functions stay qualified (`py::print`): an unqualified call would look into `std` and other modules by its
  arguments. A name that the module itself declares anywhere stays `snakehead::` in the whole file. A local has the
  program's name (`i`, not `snk_h_v_i_26_15`); a field is read through `this->`.
- **Expressions.** `x != none` for every type, `Optional<T>` (an alias of today's variant: hosts see no change), `*x` for a
  value known not to be None, `py::truthy(x)`. `none`, as X11's headers define `None`.
- **`try`** is `SNK_TRY { } SNK_EXCEPT(T, e) { } SNK_END_TRY`, with a word for each other form of today (`except` of
  several types, `else`, `finally`, `with`). A `return` inside is written as today, by a result that is read after it.
- **The classes' tables and the module's initialisation** stand at the file's end.
- The printer's own long lines are broken with an indentation of 8, not at the open bracket: 37,853 golden lines are
  over 100 columns today.

`Shadow` and `lexpr.ml` match the text of the tree (`std::get_if`, `.index()`, `nullptr`), so **new spellings are
written by the printer, after `Shadow`**. Spelled in `lexpr.ml`, `*x` would no longer be seen as a call, and roots
and safe points would go with it.

`py::new_kept<T>(a, b)` makes the object after its arguments, today's `init_rooted(make<T>(), a, b)` before: it is used only
where no argument can show the difference.

## Measured

Two programs (`shop.py`, `n.py`, 40 lines each) written by hand in this form, clang 18 and GCC 13, `-O3`:

| | today | the form |
|---|---|---|
| lines of a function's body that stand for the program | 39%, 46% | 82%, 79% |
| instructions, clang | 4,350, 2,445 | 4,297, 2,390 |
| instructions, GCC (hot part and `.cold`) | 4,950, 4,297 | 4,901, 4,258 |

- The compile time did not change. `SNK_ROOTS` and `SNK_KEEP` go over their arguments by a chain of one-line macros; the
  usual rescanning loop took 7 ms a use.
- The gain in instructions is from roots that are no longer written: 29% of the stores repeat a name that has not changed, as
  `Shadow.outs` takes every argument given by name as written.
- **Not measured:** generics, generators, closures, threads, the module form, MSVC (it needs `/Zc:preprocessor`), the
  stress mode, and the time of any larger program.

## As built

**Step 1.** The words are macros of `snakehead/check.hpp` and `snakehead/roots.hpp`; the printer (`cpp/emit.ml`) finds what they stand for in
the tree that leaves `Shadow`, so no pass knows of them. What the text above does not say:

- **More words.** `SNK_DEF_RECURSIVE`, `SNK_DEF_LEAF` (no depth is counted), `SNK_LIB_DEF` (`stdlib/`), `SNK_PART_OF` (a generator's
  machine). `SNK_GC_WITH(a, b)` is a safe point given the references that have no slot, `SNK_GC_BIG(n)` one after an int operator.
  `SNK_KEEP_AS(slot, value)` is a store whose value is not the local of the slot's name. In a generator's machine `SNK_LEAVE_CHECK(line)`,
  `SNK_LEAVE_REQUIRE(ok, line)`, `SNK_LEAVE_PASS()` and `SNK_LEAVE_POLL()` are the tests, which finish the generator.
- **`SNK_ROOTS_IN(context, ...)`** where the function counts no depth, and `SNK_ROOTS_GROUPS((a, b), (c))` for more than 64 roots: MSVC
  nests 256 macros at most, and a frame has had 379 slots. An `auto` local's slot keeps its type (`Erased`), so its name is not bare.
- **Guards.** `SNK_EXCEPT(T, e)`, `SNK_EXCEPT_OF(T, (A, B), e)`, `SNK_ELSE`, `SNK_FINALLY`; `SNK_END_TRY` passes a pending exception on,
  `SNK_END_GUARD` does not. `SNK_WITH(manager, line, T v) { } SNK_END_WITH`, and `SNK_WITH_ASKED(...) { } SNK_SUPPRESSED { }` where `__exit__` may
  suppress. No words stand on the line of a guard's head: that line is the function's own in a fatal error's report, the lambda's start under it.
- **Words after a closing brace** go on the next line.
- **The object code is the same.** Of the 19,733 functions of 64 golden programs (generics, generators, closures, threads, dynamic code) with
  clang 18 at `-O3`, 14 differ, by 8 instructions of 1,350,517 in all; with GCC 13, 78 of 21,656, by 31 fewer of 1,444,528. The module form
  (clang, 12 programs): 171,657 instructions before and after, none different but the numbers of initialisers. The cause of the largest
  difference (5 instructions): `x = e` and its store are two statements, where the store was given the assignment.
- **The front end** took 1.53 s for 1.46 s on a file with 664 lines of `SNK_KEEP` or `SNK_DROP`.
- **The yardstick:** windows of three statements in at most six lines 14.9% before, 35.4% after; lines over 100 columns 253,675 in all golden
  files before, 1,299 after (583 of them in one program of comprehensions nested twenty deep).

**Step 2.** The printer has no types, so the lowering says two things with marks (`Cpp.mark_none`, `mark_optional`), as it marks calls for
`Shadow`; the tree is otherwise what it was, and so are the roots and the safe points.

- `x == none` and `x != none` for a pointer, a field, a function value and any union with None (whose member's number is no longer
  read by eye), `*x`, and `truthy(x)` where the test of None and the truth of the value are of one place. `not x` of an object is `x == none`.
- `none` as a value where an object's pointer is meant. The runtime's own parameters take `nullptr`: a template would deduce `none_t`.
- `Optional<T>{some, x}` and `Optional<T>{nothing}` make one. The alias is written wherever the type `std::variant<T, std::monostate>` was.
- Since 0.4 the alias chooses by T, so that a type parameter's `T | None` is what `X | None` is for the instance's X: a pointer stays a
  pointer, a union gains None once, `Any` stays `Any`. Generic code, which cannot know which, writes `some_of<T>(x)`, `none_of<T>()`,
  `x == none` and `value_of<T>(x)`.
- `*x` of a number finds no operator by its argument: a module that reads one has `using snakehead::operator*;`, not exported.
- **The object code** against step 1: clang, two halves of 72 programs: 10 of 13,761 functions differ, by 0 instructions in all, and
  2 of 6,894, by 83 fewer (one function of `bytes_unions`); GCC, 24 programs: 2 of 2,931, by 2 fewer. The module form: none of 657.
- **The yardstick:** windows 35.7%; lines over 100 columns 1,406, more than after step 1: `snakehead::none` is longer than `nullptr` until step 3.

**Step 3.** `cpp/spelling.ml` finds a module's short names, and the printer writes each line of the module's namespace with them. The passes write
names in full, as before.

- **Each file declares what it uses itself.** The header has the alias and the using-declarations of the types in it, the source those that
  only its bodies use: an edit of a body changes no header. In the module form they are not exported, and the implementation unit has the alias and all
  that it uses itself: C++ lets it see the interface's, but MSVC finds neither an alias of a namespace nor a using-declaration there.
  For the same reason the default arguments of an interface's templates, and what the fields of its class templates start with, keep their full
  names (`Optional<T> v = snakehead::Optional<T>{snakehead::nothing}`): MSVC reads them anew in the unit that instantiates the template.
- **A type stands alone** (`str`, `Int`, `list`, the exceptions, `none`) unless the file has any name of its own spelled so, a local or a member too, or
  a class it derives from has: then it is `py::str` in the whole file. Where the module has a type or a submodule `py` there is no alias.
- **The module's own functions and variables** are `shop::total(...)`, not `::snk::shop::total(...)`. They are not bare for the reason that
  `py::print` is not: an unqualified call also looks for the function by its arguments. Another module's stay `::snk::shop::total`.
- **A local's name** loses the compiler's prefix and its place: `i`, `comp`, `print_text0`; a value the shadow stack holds is `held`. One that the
  function has already gets a number. A member of a generator's machine keeps its name, as the machine is a class.
- **`this->x`** is written for the fields of the method's class, its bases' too, not for a generator's locals.
- **The object code is the same**, against step 2: 6,678 of 6,678 functions with clang (528,415 instructions), 2,880 of 2,880 with GCC (224,265), 467
  of 467 in the module form.
- **The yardstick:** windows 43.2%, lines over 100 columns 925.

**Step 4.** `Shadow.written` says which locals a call writes: an element's or a division's result, a generator's `next(x)`, a `range()` loop's counter, what is
passed by its address, and `range_bounds`, `replace`, `ipow` and `delegate`. Every other argument is unchanged by the call and is not stored again after it.

- The table is no mark on the argument in the tree, as the decision had it: the callees are few, and a mark on an `Id` would hide it from the passes' patterns.
- **The proof is the C++ compiler's.** `SNAKEHEAD_SHADOW_STACK=check`, the stress mode's code, gives every argument that is said to be unchanged as
  `std::as_const(x)`: a call that writes it does not compile. Over the sources of the whole corpus it found `ipow` and `delegate`, which are in the
  table since.
- A store right before its slot is emptied is gone, and what an `if`'s condition wrote is stored after the `if` where its branch leaves, not in an `else`.
- **In the golden files** 39,395 locals are stored for 58,603, and 2 `else` hold only a store for 296.
- **Instructions**, the code of half of 62 programs with clang 526,626 to 525,380, of a third with GCC 222,102 to 220,907. Some functions are a few longer, as
  the compiler unrolls or inlines otherwise with less in them. Run under valgrind, 13 programs with clang and 7 with GCC: from 0.35% fewer (gc_threads) to
  0.10% more (bintrees, whose text only has fewer stores; the same object code of steps 0 and 3 differs by 0.07% there) with clang, and to 0.16% more
  (dynamic_genexp_reads) with GCC: 3,957 instructions, which are 118 fewer when both are linked by the system's linker and not lld. The 25 loads of
  `bench/host_frames` run the number they ran, churn's 0.4% being the directory it is built in: the compiler of step 4 gives the old number in another.
- **The yardstick:** windows 44.2%, lines over 100 columns 832.
- **`print` is one statement**, though code of the program's may make its arguments' texts, and may print or raise, so that each is written before the
  next is made, as in CPython. `py::print("caught", py::text_of_exception(e))`: `print()` asks such an argument (`py::text_of(o)`) for its text when it comes to it.
  `py::print_in_turn("a", x, y)` does so with every argument but a number and a str, with a safe point between two; `Shadow` keeps its arguments in slots
  during the call. Against statements of their own, a program that prints exceptions runs 2.6% fewer instructions with clang and 2.9% with GCC, one that prints
  values of dynamic code 6.5% and 9.7%.
- **Typed and dynamic code are measured apart**: 46.8% and 24.5% of the windows. An operation of dynamic code is a call with boxes around it.
- **The ratchet counts shares**, so that a new test program does not fail it: of 100,000 lines 21.5 are over 100 columns (35.0 before the next item).
- **Comments, after step 4.** A comprehension's element is quoted without what follows it on its line, and not at all under a comment that has its
  text. A loop over unpacked tuples whose values are held beside the names stands under its line's comment. Only comments change.

## The steps

Each is made in both printers at once (`cpp/emit.ml`, `compiler/python/cpp/emit.py`; `selfhost_test` compares them), and changes
the golden files.

1. Layout and words, roots by name, the tables at the end, `SNK_TRY`. The generated files' tokens mean what they meant: the
   object code is the same.
2. `none`, `Optional`, `*x`, `truthy`, in the printer.
3. Names: the alias, using-declarations, the module's own names, locals.
4. A mark on arguments that the callee writes; no store of an unchanged name, no store before its drop, no `else` that holds
   only a store. Needs `corpus_test.py --stress`, as a missing root is what can go wrong.
5. Later, each measured: tuples unpacked by declarations, `for (auto [k, v] : d.items())`. The second drops the root of the view, and
   is right only where the body cannot put another dict in its place.

**A test keeps it** (`tests/readability_test.py`, over the golden files): the share of windows of three statements that take at most six
lines has a floor (14.9% before step 1, 44.2% after step 4), no management stands at a statement's indentation outside a head, and the number of
lines over 100 columns only falls.

## Two levels, one language

Roots, safe points and tests could be put in by a stage of their own, from a tree that says only what the program does. As
levels of the tree inside the compiler that is right, and for the roots it is so today: the tree that enters `Shadow` has
none. MIR and other back ends branch off there. It is not a second language: mini-C++ ([mini-cpp.md](mini-cpp.md)) stays the
subset of C++ in which management is written out, as the runtime's core is written in it. The reader of the output gains nothing
by the stage itself.

## Rejected

- Locals that are their own roots (a declaration and no store): 4.6% more instructions in a loop, as each local is read again after every call.
- A wrapper type that stores on assignment: templates deduce the wrapper, and an out parameter writes past it.
- Management at a right margin: lines wrap. Management always on its own line: 21.5% on the yardstick, against 35.2%.
- A preprocessor of our own: the text it writes would be the one that is compiled.
- C++'s stack scanned for roots instead of the shadow stack: the only way for the roots to leave the text, and faster, but not on
  WebAssembly, and against SPEC.md 5.3 T5.
