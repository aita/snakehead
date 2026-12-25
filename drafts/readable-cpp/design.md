# Readable C++ again: a design

A design, nothing built. Tree: `integ39` (branch 0.3). **[M]** = measured here, **[R]** = read in the
sources or notes, **[S]** = supposed. Experiment: `$S/rd2/`
(`e1/orig` today's text, `e1/fin3` the proposed text of shop.py and n.py with `snk_read.hpp`, the
sketch of what the runtime gains; `e3` the speed trial; `count.py`, `yard3.py`, `conv.py` the counts).
MSVC was not available: every "same code" below is clang 18 and GCC 13 only.

## The recommended form, in short

The compiled text itself becomes readable; no second file. Nothing is slower: steps 1 to 3 compile to
the same instructions, steps 4 and 5 to fewer.

- **One management group per statement, never between two statements.** Roots, the exception test
  and the safe point of a statement are joined in short words (`SNK_KEEP`, `SNK_DROP`, `SNK_OK`,
  `SNK_STEP`, `SNK_LOOP`). They stand at the end of the statement's line when the whole fits in
  100 columns (two spaces before, no padding to a margin); otherwise on one line of their own
  directly below, followed by a blank line. A function's head is one line (`SNK_DEF`), then a blank line.
- **Names of the program.** Runtime types by using-declarations of single names (`str`, `Int`,
  `list<str>`), the rest through a namespace alias (`py::print`); no `using namespace`. Locals keep the
  program's names (`i`, not `snk_h_v_i_26_15`).
- **None, optionals, truth** with one spelling: `x != none`, `Optional<str>`, `*name`, `py::truthy(name)`.
- **try/except as blocks** (`SNK_TRY { } SNK_EXCEPT(py::ValueError, e) { } SNK_END_TRY`); `for`, `if`,
  `while`, `return` stay plain C++.
- **A class's tables** (trace function, `gc_type`, `descriptor`) are two lines at the end of the file.

## (a) What makes it unreadable **[M]**

1,138 `tests/golden/*.impl.cpp`, 582,247 lines, 21.5 M characters. Of the 456,747 lines that are not
blank, brace or comment:

| Kind | Lines | Share | Characters |
|---|---|---|---|
| the program (statements, signatures) | 218,082 | 47.7% | 46.8% |
| root stores `shadow::root<k>(snk_roots_, x)` | 63,753 | 14.0% | 15.0% |
| `SNK_CHECK(line)` | 39,308 | 8.6% | 2.6% |
| safe points `shadow::safe_point()` | 37,952 | 8.3% | 5.7% |
| `unroot<k>` | 20,929 | 4.6% | 4.0% |
| `SNK_ROOTS(...)` with its continuation lines | 15,520 | 3.4% | 4.9% |
| `gc_type`, `descriptor` definitions | 15,388 | 3.4% | 3.7% |
| `fn_`, `SNK_FRAME`, `SNK_ENTER`: three lines a function | 26,430 | 5.8% | 4.2% |
| `trace_fields` | 7,914 | 1.7% | 1.1% |
| `SNK_SAFEPOINT`, `SNK_PASS`, `SNK_REQUIRE`, other | 11,471 | 2.5% | 1.7% |

So 52% of the lines are management (collector 30.5%, exceptions 10.8% of which `SNK_REQUIRE` also
holds an operation, frame 5.8%, class tables 5.1%). Further:

- `snakehead::` is 20.5% of all characters: 401,000 occurrences, of them 125,600 `snakehead::shadow`,
  133,000 the six types `Int str Any list bytes dict`. `::snk::<module>::` is written 36,400 times.
- 29% of the root stores (18,547 of 63,440) store a name again that no statement changed in between;
  3,503 are followed at once by the unroot of the same slot; 344 `else` branches hold one store and
  nothing else. All three come from `Shadow.outs` **[R]**: an argument passed by name counts as
  written by the callee, since the tree does not say which arguments are out parameters.
- 63,861 generated names (`snk_h_part`, `snk_h_v_…`, `snk_h_comp_…`): 1.16 M characters; 4,859 `snk_held_N`.
- Optionals: 8,363 `std::monostate`, 8,433 `std::in_place_index`, 1,214 `*std::get_if<N>(&x)`,
  991 `.index() != 1`, 540 `!= nullptr`, 331 `not_none`.
- 19,893 safe points directly follow a `SNK_CHECK`: one word can say both.

**The yardstick** (the owner's: a few Python lines must be seen as one block of about the same size).
By the `.snkmap` records of 6,080 functions, 45,187 Python statements:

| | today | management below | **on the line if it fits** | no management at all |
|---|---|---|---|---|
| statements of at most 2 C++ lines | 37.5% | 52.6% | **63.6%** | 68.1% |
| 3 statements in order, at most 6 lines, no generated name | 13.4% | 21.5% | **35.2%** | 40.9% |
| 5 statements, at most 10 lines | 8.3% | 13.6% | **25.7%** | 30.2% |
| C++ lines per Python statement (mean) | 6.85 | 4.80 | **3.73** | 3.24 |

69% of the management groups (48,287 of 70,353) fit on their statement's line at width 100. Always
below, a blank line after each, triples the lines of a sequence of calls; that is why the rule is "on
the line if it fits". The columns are before steps 4 and 5, which remove groups. The last column is the
ceiling of any layout: the rest is statements that really became several (a temporary per call that may
raise, comprehensions, f-strings, dynamic code). shop.cpp and n.cpp: lines that stand for something in
the .py are 39% and 46% of the body lines today, 82% and 79% in the text below; characters 7,312 to
3,580 and 6,475 to 3,206.

## (b) The text

Compiled as shown (`e1/fin3/shop.cpp`, `n.cpp`; clang and GCC, `-O3`, and the linked program prints the
same). shop.hpp's classes:

```cpp
namespace snk::shop {
namespace py = snakehead;
using py::Int, py::Object, py::dict, py::list, py::str;
inline constexpr const char* snk_file_ = "shop.py";

// L11: class Cart:
struct Cart : Object {
    list<Item*> items{};
    dict<str, Int> count{};

    SNK_SMALL void init_();                   // L12: def __init__(self) -> None:
    void add(Item* item, Int n = 1);          // L16: def add(self, item: Item, n: int = 1) -> None:
    Int total();                              // L22: def total(self) -> int:
    list<str> tagged(str tag);                // L25: def tagged(self, tag: str) -> list[str]:

    SNK_CLASS;
};
```

shop.cpp:

```cpp
// L16: def add(self, item: Item, n: int = 1) -> None:
void Cart::add(Item* item, Int n)
{
    SNK_DEF("add", 16, void);  SNK_SLOTS(Cart*, Item*, Int, str); SNK_KEEP_ALL(this, item, n);

    if (n <= 0) {
        // L18: raise ValueError(f"bad count: {n}")
        str text = py::format("bad count: ", n);  SNK_KEEP(3, text); SNK_OK(18);
        SNK_RAISE(py::exception_with<py::ValueError>(py::box(text)), 18);
    }
    items.append(item);
    count.add_or(item->name, 0, n);  SNK_DROP(1, 2); SNK_STEP();
}

// L22: def total(self) -> int:
Int Cart::total()
{
    SNK_DEF("total", 22, Int);

    // L23: return sum(i.price * self.count[i.name] for i in self.items)
    Int sum = 0;
    for (Item* i : items) {  SNK_LOOP_WITH(23, this, sum, i);
        Int price = i->price;
        Int n{};
        SNK_REQUIRE(count.item(i->name, n), 23);
        sum += price * n;
    }
    return sum;
}

// L25: def tagged(self, tag: str) -> list[str]:
list<str> Cart::tagged(str tag)
{
    SNK_DEF("tagged", 25, list<str>);

    // L26: return [i.name for i in self.items if tag in i.tags]
    list<str> names;  SNK_SLOTS(Cart*, str, list<str>, Item*); SNK_KEEP_ALL(this, tag, names);
    for (Item* i : items) {  SNK_KEEP(3, i); SNK_LOOP(26);
        if (i->tags.contains(tag)) {
            names.append(i->name);
        }
    }
    return names;
}

// L29: def main() -> None:
void main()
{
    SNK_DEF("main", 29, void);  SNK_SLOTS(py::stack<Cart>, Cart*, str, str, Int, Int);

    py::stack<Cart> cart_obj;  SNK_KEEP(0, cart_obj);
    Cart* cart = py::init_rooted(cart_obj.make());  SNK_KEEP(1, cart); SNK_OK(30);

    cart->add(py::init_rooted(py::make<Item>(), "pen", 120, list<str>{"blue", "paper"}), 3);
    SNK_OK(31);

    cart->add(py::init_rooted(py::make<Item>(), "book", 900, list<str>{"paper"}), 1);  SNK_OK(32);
    SNK_TRY {
        cart->add(py::init_rooted(py::make<Item>(), "x", 1, list<str>()), 0);  SNK_OK(34);
    } SNK_EXCEPT(py::ValueError, e) {
        // L36: print("error:", e)
        str text = py::exception_str(e);  SNK_KEEP(2, text); SNK_OK(36);
        py::print("error:", text);  SNK_DROP(2); SNK_OK(36);
    } SNK_END_TRY
    for (auto [name, n] : cart->count.items()) {  SNK_KEEP(3, name); SNK_KEEP(4, n); SNK_LOOP(37);
        py::print(name, n);  SNK_CHECK(38);
    }
    // L39: print(cart.total(), cart.tagged("paper"))
    Int total = cart->total();  SNK_KEEP(5, total); SNK_CHECK(39);
    list<str> tagged = cart->tagged("paper");  SNK_CHECK(39);
    py::print(total, tagged);  SNK_OK(39);
}

// ---- the classes' tables: for the collector and for reflection ----
void Cart::trace_fields(py::Tracer& t) const { py::trace_all(t, items, count); }
SNK_CLASS_TABLES(Cart, "Cart", "__main__");
```

n.cpp (`total` reads as `while (w != none) {  SNK_LOOP_WITH(9, w, n);`):

```cpp
// L15: def last(w: Node | None, name: str | None, k: int | None) -> str:
str last(Node* w, Optional<str> name, Optional<Int> k)
{
    SNK_DEF_POLL("last", 15, str);
    SNK_SLOTS(Node*, Optional<str>, Optional<Int>, str, str, str, str, Int);
    SNK_KEEP_ALL(w, name, k);

    if (w != none && w->next != none) {
        SNK_REQUIRE(py::not_none_ok(w->next, "field 'next' of 'Node'", "Node"), 17); SNK_STEP();
        str result = last(py::not_none(w->next), name, k);  SNK_CHECK(17);
        return result;
    }
    if (name != none && k != none && (0 < *k && *k < 10)) {
        // L19: return name * k
        str result = *name * *k;  SNK_KEEP(3, result); SNK_OK(19);
        return result;
    }  SNK_STEP();
    if (!py::truthy(name)) {
        return "none";
    }  SNK_STEP();
    str a = *name;

    Int b = py::truthy(k) ? *k : Int(1);
    SNK_KEEP(4, a); SNK_KEEP(7, b); SNK_DROP(2, 1); SNK_STEP();

    // L23: return a if w is None else f"{a}{b}"
    str result;  SNK_KEEP(5, result);
    if (w == none) {
        result = a;  SNK_KEEP(5, result);
    } else {
        str text = py::format(a, b);  SNK_KEEP(6, text); SNK_OK(23);
        result = text;  SNK_KEEP(5, result);
    }
    return result;
}

// L26: def find(d: dict[str, list[int]], key: str) -> int | None:
SNK_SMALL Optional<Int> find(dict<str, list<Int>> d, str key)
{
    SNK_DEF("find", 26, Optional<Int>);

    Optional<list<Int>> xs = d.get_or_none(key);
    if (xs == none || py::len(*xs) == 0) {
        return Optional<Int>{py::nothing};
    }
    return Optional<Int>{py::some, (*xs)[-1]};
}
```

**Why the code is the same.** Every word expands to the tokens written today: `SNK_KEEP(k, x)` is
`snakehead::shadow::root<k>(snk_roots_, x)`, `SNK_OK(n)` is `SNK_CHECK(n)` and `safe_point()`,
`SNK_DEF` is `fn_`, `SNK_FRAME`, `SNK_ENTER`, `SNK_TRY` opens the lambda of `snakehead::try_`.
`Optional<T>` is an alias of `std::variant<T, std::monostate>`: the same type, the same symbols, hosts
unchanged. `none`, `*x`, `truthy`, `trace_all`, `SNK_KEEP_ALL`, `SNK_DROP(1, 2)` are inline functions
over what is written today. **[M]**: with the layout, names, prefix, optionals, try blocks and tables
alone (`e1/new`), clang -O3 gives the same assembly function for function, 4,350 and 2,445 instructions
in both texts, the one difference the renamed `done`; GCC -O3 the same multiset of instructions.
At `-O0` shop.cpp has 12 instructions more in 12,728 (the tables' helper). Compile time of n.cpp: 1.99 s
and 2.01 s. The text above also has steps 4 and 5: 4,350 to 4,297 and 2,445 to 2,389 instructions
(GCC 4,989 to 4,940, 4,317 to 4,278). The stress mode was not run on the hand-edited text.

Two forms cost on GCC and are not in the text: `return none` for an optional result is one instruction
more in that return path (clang: none); a helper `some<T>(x)` six. The tags `Optional<T>{py::some, x}`
and `{py::nothing}` call today's constructors: same code. An own `Optional<T>` type would give
`return none` and `Optional<Int>(3)`, but changes every signature with an optional (hosts, `.snki`): open.

**Names, without `using namespace`.** In each module's namespace `namespace py = snakehead;` and
using-declarations of the runtime types the file uses (in the module form in a part of the namespace
that is not exported **[S]**). What collides, and the rule: the compiler collects the identifiers the
module declares anywhere (classes, fields, methods, parameters, locals, imported modules); a runtime
name in that set stays `snakehead::list` in the whole file, and gets no using-declaration (a class
`list` of the program beside `using py::list` would not compile). Runtime *functions* stay qualified
(`py::print`): an unqualified call would look by its arguments into `std` (a tuple argument finds
`std::format`, `std::print`, `std::min`) and into other modules' namespaces. `none` is an object, so it is
safe unqualified; `None` is not used, X11's headers define it. `*name` needs `using py::operator*`.
Macros expand to full `snakehead::` names, so a program's `str` cannot capture them; all carry `SNK_`.
`::snk::shop::main()` becomes `main()`, `::snk::os::PathLike` becomes `os::PathLike`, under the same rule.
Locals: the program's name when the function has no other of that name, else `i_2`; `text`, `result`,
`sum` for values the lowering names (today `value_1`, `snk_h_sum_of_comp_23_18`).

**Grouping.** The management of a statement is in one group, in the order stores, drops, test, safe
point. A loop's or branch's own group follows its `{`. A Python statement that became several C++
lines stands under its `// L<n>` comment with no blank line inside; a blank line follows a group that
has a line of its own, and the function's head. The .py's own blank lines are not in the tree today
(the lexer skips them **[R]**); it can record their line numbers and the printer put one where the
source had one: cheap, in step 1.

**Expressions** (occurrences in the golden files **[M]**; all forms tried in `e1`):

| Python | today | proposed | code |
|---|---|---|---|
| module-qualified name (36,410) | `::snk::n::last(...)` | `last(...)`, `os::PathLike` | same |
| optional made (8,433) | `std::variant<Int, std::monostate>{std::in_place_index<0>, 3}` | `Optional<Int>{py::some, 3}`, `Optional<Int>{py::nothing}` | same |
| optional type (2,942) | `std::variant<snakehead::str, std::monostate>` | `Optional<str>` | same |
| narrowed read (1,214) | `*std::get_if<0>(&name)` | `*name` | same |
| `x is None` (1,531) | `w != nullptr`, `name.index() != 1` | `w != none`, `name != none` | same |
| truth, `k or 1` (135+) | `!(name.index() != 1 && snakehead::len(*std::get_if<0>(&name)) != 0)` | `!py::truthy(name)`, `py::truthy(k) ? *k : Int(1)` | same |
| `a, b = x, y` (434) | a `std::pair` in `snk_held_1`, then `auto& [a, b]` | two declarations, when the right side reads no target | fewer |
| `for k, v in d.items()` | two `snk_held_N`, binding in the body | `for (auto [name, n] : ...)`, when the container is kept by a root | fewer |
| unions | `x.index() != 2`, `*std::get_if<1>(&x)` | `py::is<str>(x)`, `py::as<str>(x)` by type | same **[S]** |
| narrowed field passed on (331) | `SNK_REQUIRE(not_none_ok(...))` + `not_none(w->next)` | unchanged; dropped where the test stands right before **[S]** | fewer |
| comprehension | a loop over `snk_h_v_i_26_15` into `snk_h_comp_26_15` | the same loop over `i` into `names` | same |
| `d[k]`, chained comparison, conditional expression, slices, `in`, isinstance (155) | as in the texts above | unchanged: they read as they are | same |

A call that may raise inside an expression stays a statement of its own with a named temporary: no
portable form tests inside an expression (statement expressions are GCC's and clang's, not MSVC's).

## What can leave the function's body, and its price

| Kind | Leaves the body? | Price |
|---|---|---|
| head (3 lines) | to one line | none |
| class tables | to the end of the file | none (the definitions are constants) |
| repeated stores, a store before its unroot, `else` with one store | gone (step 4) | fewer instructions |
| root stores | only with another way to find roots | see the three rows below |
| locals that are their own root (the frame holds the local's address; a declaration and no store) | yes | **+4.6% instructions [M]** (`e3`: 1,053.1 M against 1,006.6 M; the optimiser must reload each local after every call, and `safe_point_with`, worth 13.6% on fannkuch **[R]**, is lost). Rejected. |
| a wrapper type `kept<T>` that stores in its `operator=` | no | not transparent: template arguments are deduced as the wrapper, a pointer cannot be derived from, an out parameter writes past the store, which is the kind of fault `--stress` exists to find. Rejected. |
| conservative scan of the C++ stack, no shadow stack | all 30% | faster, not slower (fannkuch 13.5% and bintrees 6.8% of the instructions are frames **[R]** performance-budget.md); but WebAssembly has no stack to read, a stale word keeps an object, `--stress` no longer proves the roots, and SPEC 5.3 T5 decides against it. With it the text differs by target. The owner's decision, not 0.4. |
| safe points after statements | no | in the allocator instead: every reference live across an allocation needs a slot, today only across a safe point; at a function's entry instead: a test in every call and the frame pushed on the leaf's path too. Not measured, so not proposed. |
| the test after a call | no | C++ exceptions would take away all of it (10.8% of the lines), the try lambdas and most named temporaries; their price is decided in exceptions.md **[R]**: 800 to 1,430 ns a raise on Windows, no `-fno-exceptions`. |
| unroot | joined into the group | none |

## (c) mini-C++ as a subset, or as a language between?

**Recommendation: (C) as two levels of the tree inside the compiler, not as a second text; and not in
0.4 before the port.** mini-C++ keeps its meaning (mini-cpp.md **[R]**): the plain subset of C++ in which
roots, safe points and tests are written out, as constructs. The level above it needs another name:
proposed **managed C++** (a tree only; never parsed).

- **(B) alone, and the owner's "mini-C++ without management, then with": no, as languages.** The runtime's
  core is written by hand in mini-C++ and compiled by clang and GCC today, so that language must stay
  C++ with its management explicit. The reader of the compiled text gains nothing from a stage by
  itself: the stage's output is the text of today.
- **What the two levels are for:** the later back ends. MIR, C and a JIT may keep roots by stack maps;
  they must branch off *before* the shadow stack is chosen. That point exists already: the tree that
  enters `Shadow` has no roots and no safe points, only marks on calls (`mark_pure`, `mark_quiet`,
  `mark_steps`) **[R]**. The tests after calls are common to every back end (pending values), so they
  need not move. Today's tree is thus (C) for the collector and explicit for exceptions.
- **How far, and the smallest step:** the tree is strings (`Id "snakehead::shadow::root<"`, types as
  text), and `Shadow` reads names to guess. The smallest step is one more mark, on an argument the
  callee writes (step 4); it removes the 29%. Moving the tests into the pass would mean moving the
  hoisting of calls out of `lexpr.ml` (2,525 lines), where it decides the order of evaluation: the most
  entangled part. Not proposed.
- **The port:** `lower/` (11,700 lines) is ported byte-equal in 0.4. Changes of the *output* must come
  before it; changes of *structure* are safest after it, when byte-equality of two compilers tests them.
  Restructuring first would be done twice.
- **Optimisations that need both levels** (redundant roots, `fuse`, `eager`, `without_frame`) already
  run in or before `Shadow`; they need a typed tree, not a second language.
- **The first stage printed as a file** (reverses my brief's rejection; weighed again): it falls out
  of the tree before `Shadow` at no cost and may be a `--view` for teaching. Not the answer: the compiled
  text is what a host's author steps through and what a user ships, so every step below is needed anyway.
  `#line` from the compiled text into it would show a compiler's message on a line that lacks the tokens
  it complains about, and doubles the golden files. Annotations are data on the tree, written by
  `tree_json`; the view need not be parsed back or be valid C++.
- **A preprocessing step of Snakehead's own** does not beat macros: what it could add (a test inside an
  expression, roots without a word) lands in a second text, which is then the compiled one. The C++
  preprocessor is the stage that turns the readable text into the managed one, in the user's own build too.

## (d) Rejected, a line each

- `using namespace snakehead`: the owner's rule; and a program's `list`, `print` would be ambiguous.
- The generated namespace inside the runtime's: module names then collide with runtime names (`re`, `os`), and every symbol changes.
- Unqualified runtime functions: argument-dependent lookup into `std` and other modules.
- Management padded to a right margin: lines of 118 to 223 columns; wraps (the owner's remark).
- Management always on a line of its own: 21.5% instead of 35.2% on the yardstick.
- A second, uncompiled reading view as the answer; `#line` into it: see (c).
- Macros for `for`, `if`, `return`: the owner's limit; plain C++ reads well enough.
- Locals as their own root (+4.6%), `kept<T>`, C++ exceptions, safe points moved, statement expressions: see the table.
- `return none`, `some<T>(x)` on `std::variant`: 1 and 6 instructions more with GCC.

## (e) Steps, in order

All before the port of `lower/`; none in 0.3.0. Each changes `tests/golden` (2,224 `.cpp`, 1,150 `.cppm`,
1,083 `.snkmap`) and must be made in both printers at once (`cpp/emit.ml`, 619 lines, and
`compiler/python/cpp/emit.py`), which `selfhost_test` keeps byte-equal.

| | Step | Gain | Where | Risk |
|---|---|---|---|---|
| 1 | Layout and words: `SNK_DEF`, the joined group, tables at the end, `SNK_TRY`, blank lines | management lines of their own 52% to about 10% **[S]**; yardstick 13.4% to 35.2% **[M]** | the two printers, `check.hpp`; `Shadow` unchanged (the printer recognises its calls) | low: same tokens. `.snkmap` and the `l` records follow the new lines; MSVC and the module form to try |
| 2 | Names: alias, using-declarations, own-module names, locals | 20.5% of the characters; with step 1, 21.5 M to 14.7 M characters (-32%) **[M]** `conv.py` | the printers (types are text), `cnames.ml` for locals | medium: a collision is a compile error, found by building the corpus on the three compilers |
| 3 | `Optional`, `none`, `*x`, `some`, `truthy` | about 13,000 expressions | a runtime header, `lexpr.ml`, `dyn_conv.ml` | low: an alias, same code |
| 4 | An out-argument mark; no store again, no store before its unroot, no `else` with one store | 22,000 management items; -0.5% instructions on `e3` **[M]** | `cpp.ml`, `shadow.ml`, the calls in `lexpr.ml` that pass an out parameter | medium: a missed out parameter is a missing root; `--stress` and `shadow_roots.py` must pass |
| 5 | Unpacking as declarations, `for` with a binding, no `not_none` after its test | 434 + 4,859 `snk_held` | `lstmt.ml`, `shadow.ml` (when a container is kept) | medium; each form measured before it is taken |
| 6 | After the port: the tree typed (types and parameter modes, no names read as text) | none for the reader; the back ends' branch point | `cpp.ml`, `shadow.ml`, both ports | no change of output, tested by byte-equality |

Steps 1 to 3 are the small budget: printers and one header, same machine code. 4 and 5 can follow in
0.4 or wait; they must also precede the port or be made twice.

**Open, for the owner.** (1) The alias's name (`py` here; a module `py` is then escaped). (2) "On the line
if it fits" against "always below": 35.2% against 21.5%. (3) An own `Optional<T>` type, for `return none`,
at the price of hosts' signatures. (4) Conservative roots on native targets: the only way the roots leave
the text, and faster, against SPEC 5.3 T5. (5) Whether `SNK_TRY` is wanted, or the lambdas are plain
enough. (6) MSVC: nothing here was compiled with it.
