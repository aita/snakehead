# Review of readable-cpp.md

**[M]** measured here, **[R]** read in the sources, **[S]** supposed. Work: `$S/rd3/`
(`new/` my text with `snk_read.hpp`; `base/` today's; `fin3/` the design's; `build.sh`, `cmpf.py`, `yard4.py`,
`afterbrace.py`, `slots.py`, `lay.py`, `view/`). clang 18 and GCC 13 only; no MSVC.

## Verdict: take with these changes
The direction is right and the main numbers hold. The text is not yet at the owner's bar: numbers in the program's
text, a blank-line rule that splits one Python statement, eleven words where five do, and forms that do not cover
what the compiler emits. Changes, ranked by gain for the reader:
1. **Slots by name**: `SNK_ROOTS(this, item, n, (str) text)`, `SNK_KEEP(text)`, `SNK_DROP(item, n)`. Same code **[M]**.
2. **Management never starts at a statement's indentation and never causes a blank line**: on the line if it fits,
   else on the next line indented 8 more. Blank lines only for meaning.
3. **Five words between statements**, the pairs named as pairs: `SNK_CHECK`, `SNK_GC`, `SNK_POLL`, `SNK_CHECK_GC`,
   `SNK_GC_POLL` (no `OK`, `STEP`, `LOOP`, `LOOP_WITH`, `KEEP_ALL`, `SLOTS`, `DEF_POLL`).
4. **Steps 1 to 3 in the printers only**, after `Shadow`; else step 3 is not "same code" (section 5).
5. **A `// L` comment on every fused or renamed operation**; words for construction (`py::new_<Item>(...)`).
6. **The printer's own long lines** (37,853 lines of today's golden text are over 100 columns **[M]**), and
   **a CI yardstick** (section 6), so the gain cannot erode.

## My best form (compiled, linked, prints what CPython prints **[M]**)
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
    items.append(item);
    py::item_or(count, item->name, 0) += n;  SNK_DROP(item, n); SNK_GC();
}

// L29: def main() -> None:
void main()
{
    SNK_DEF("main", 29, void);
    SNK_ROOTS((py::stack<Cart>) cart_storage, (Cart*) cart, (str) text, (str) name, (Int) n,
              (Int) total);

    py::stack<Cart> cart_storage;  SNK_KEEP(cart_storage);
    Cart* cart = py::new_kept_in(cart_storage);  SNK_KEEP(cart); SNK_CHECK_GC(30);
    cart->add(py::new_kept<Item>("pen", 120, list<str>{"blue", "paper"}), 3);  SNK_CHECK_GC(31);
    cart->add(py::new_kept<Item>("book", 900, list<str>{"paper"}), 1);  SNK_CHECK_GC(32);
    SNK_TRY {
        cart->add(py::new_kept<Item>("x", 1, list<str>()), 0);  SNK_CHECK_GC(34);
    } SNK_EXCEPT(ValueError, e) {
        // L36: print("error:", e)
        str text = py::exception_str(e);  SNK_KEEP(text); SNK_CHECK_GC(36);
        py::print("error:", text);  SNK_DROP(text); SNK_CHECK_GC(36);
    } SNK_END_TRY
    for (auto [name, n] : cart->count.items()) {  SNK_KEEP(name, n); SNK_GC_POLL(37);
        py::print(name, n);  SNK_CHECK(38);
    }

    // L39: print(cart.total(), cart.tagged("paper"))
    Int total = cart->total();  SNK_KEEP(total); SNK_CHECK(39);
    list<str> tagged = cart->tagged("paper");  SNK_CHECK(39);
    py::print(total, tagged);  SNK_CHECK_GC(39);
}

// L15: def last(w: Node | None, name: str | None, k: int | None) -> str:
str last(Node* w, Optional<str> name, Optional<Int> k)
{
    SNK_DEF_RECURSIVE("last", 15, str);
    SNK_ROOTS(w, name, k, (str) result_2, (str) a, (str) result_3, (str) text, (Int) b);

    if (w != none && w->next != none) {
        // L17: return last(w.next, name, k)
        SNK_REQUIRE(py::not_none_ok(w->next, "field 'next' of 'Node'", "Node"), 17);  SNK_GC();
        str result = last(py::not_none(w->next), name, k);  SNK_CHECK(17);
        return result;
    }
    if (name != none && k != none && (0 < *k && *k < 10)) {
        // L19: return name * k
        str result_2 = *name * *k;  SNK_KEEP(result_2); SNK_CHECK_GC(19);
        return result_2;
    }
            SNK_GC();
    if (!py::truthy(name)) {
        return "none";
    }
            SNK_GC();

    // L22: a, b = name, k or 1
    str a = *name;
    Int b = py::truthy(k) ? *k : Int(1);  SNK_KEEP(a, b); SNK_DROP(k, name); SNK_GC();

    // L23: return a if w is None else f"{a}{b}"
    str result_3;  SNK_KEEP(result_3);
    if (w == none) {
        result_3 = a;  SNK_KEEP(result_3);
    } else {
        str text = py::format(a, b);  SNK_KEEP(text); SNK_CHECK_GC(23);
        result_3 = text;  SNK_KEEP(result_3);
    }
    return result_3;
}
```
**Instructions, `-O3` [M]** (GCC: hot part plus `.cold`). "Mine" has the design's steps 4 and 5, as `fin3` has.

| | clang today | clang fin3 | clang mine | GCC today | GCC fin3 | GCC mine |
|---|---|---|---|---|---|---|
| `last` | 354 | 314 | 314, same sequence | 401 | 379 | 379, same sequence |
| `Cart::add` | 279 | 277 | 277, same sequence | 282 | 278 | 278, same sequence |
| `main` | 494 | 477 | 477, order differs | 363 | 349 | 349, same sequence |
| shop.cpp / n.cpp | 4,350 / 2,445 | 4,297 / 2,389 | 4,297 / 2,390 | 4,950 / 4,297 | 4,901 / 4,258 | 4,901 / 4,258 |

Against `fin3`, 81 of 82 and 42 of 43 functions are the same instruction for instruction with clang. The two that
differ use `py::new_<T>(args)`, which makes the object after the arguments (`init(make<T>(), args)`: before): +1
instruction in n's top with clang, 0 with GCC. For byte-equal code keep `py::init`. Front end time of shop.cpp:
1.56 to 1.75 s for both texts. `-O0`: 12,728 today, 12,550 fin3, 12,548 mine.

## 1. Slot numbers
- **Names cost nothing [M].** The frame stays `snakehead::shadow::Roots<T...>` (same type, same symbols). `SNK_ROOTS`
  adds a local `struct snk_k_ { enum { k_this, k_item, k_n, k_text }; }`; `SNK_KEEP(text)` is
  `root<snk_k_::k_text>(snk_roots_, text)`. Pasting `k_` makes `this` an ordinary name.
- **Stores joined into the head.** A bare name in `SNK_ROOTS` is a parameter or a local declared above: typed by
  `decltype`, stored at once. `(T) name` is a later local. No `SNK_KEEP_ALL`; fits a frame declared in mid-function.
- **`SNK_LOCAL(str, text) = ...` is possible but worse.** `root<k>` gives its value back, so
  `str text = SNK_KEEP_AS(text, py::format(...))` is the same code; it puts management before the expression.
- **The type list cannot go** (one frame object needs its slots' types where it is declared), and lists are long
  **[M]** (`slots.py`, 4,935 frames): median 3 slots; 90th percentile 20 slots, 265 characters; largest 379 slots.
  "A function's head is one line" holds for at most 62%. **The drop cannot go** at equal behaviour **[R]**.
- **Price:** slot names unique in a function (`result_2`). The preprocessor: a chain of 512 one-line macros
  (`snk_each.hpp`), since the usual rescanning loop took 7 ms a use **[M]**; with the chain 0.77 s to preprocess 1,000
  functions of 8 slots and 40 stores. MSVC needs `/Zc:preprocessor` **[S]**.
## 2. Words
- `SNK_OK` against `SNK_CHECK`: nothing says one has a safe point. `SNK_STEP`: of what? `SNK_LOOP(26)` after a `for`
  reads as a second loop. `SNK_DEF_POLL`: poll what? Two plain words everywhere (`SNK_CHECK(31); SNK_GC();`) cost 0.8
  points on the yardstick **[M]** and pushed one of `main`'s calls over 100 columns; the pair's name solves both.
- Each is **one statement** (`if (...) {...} else safe_point()`); the design's `SNK_OK` and `SNK_LOOP` are two, wrong
  under an `if` without braces. Same code **[M]**.
- **Keep them macros, all with `SNK_`**: lower-case functions for some would remove what the eye uses to skip
  management. Conversely `SNK_RAISE`, `SNK_REQUIRE(count.item(...))`, `SNK_TRY` are the program; they need a `// L`.
- **`}  SNK_STEP();`**: only 1,187 of 37,305 safe points follow a closing brace **[M]**. Both in `last` exist because
  `Shadow` reads `std::get_if<0>(&k)` as a call that may allocate anything (`reach_of`) **[R]**. I put the rare case on
  its own indented line; moving it to the next statement would change the code.
- **Needed safe points [R]** (`safe_points`): each loop head that calls, the first call on a path, each bulk
  allocation. A safe point before `return x`, and `result_3`'s three stores, are imprecision of the pass **[S]**.
## 3. The mixture of two places
- 60% of the functions with management mix both places (2,973 of 4,958) **[M]**: the mixture is the rule.
- The harm is the design's blank lines. In `main` two parallel calls look different because one is a character
  longer; in `last` a blank line stands inside one Python statement (`str a = *name;` / blank / `Int b = ...`).
- With the below-form indented and no blank line the left edge holds only the program; the yardstick is unchanged.
  On `ordered_sorting`, `narrow_unions`, `log_inject`, `generator_in_method` (`view/*.design.cpp` against
  `view/*.indent.cpp`): 412/394, 312/300, 383/362, 301/294 lines.
- "Always below" 21.5%; "one short word on the line only" 27.3%; width 80: 30.9%, 120: 37.2% **[M]**.
- What still wraps there is not management: `log_inject` keeps 65 lines over 100 columns, continuations hanging
  at column 170. The printer aligns to the open bracket; it should indent 8.
## 4. Forms left as they were
| today / design | proposed | code | count [M] |
|---|---|---|---|
| `py::init(py::make<Item>(), a, b)`, `init_rooted` | `py::new_<Item>(a, b)`, `py::new_kept<Item>(a, b)` | same count, order differs | 5,531 |
| `py::stack<Cart> cart_obj;` + `py::init_rooted(cart_obj.make())` | `cart_storage`; `py::new_kept_in(cart_storage)` | same | 3,402 |
| `n = py::own::add<1>(n, w->v)` | `py::owned(n) += w->v` | same count | 1,208 |
| `py::stored<Int>(this, v)` | `py::stored(this, v)` where the types agree (deduced **[R]**) | same **[S]** | 2,432 |
| `SNK_RAISE(py::exception_with<py::ValueError>(py::box(text)), 18)` | `SNK_RAISE(py::exception<ValueError>(text), 18)` | same | 819 |
| `count.add_or(item->name, 0, n)` | a `// L20:` comment (or `py::item_or(count, key, 0) += n`) | same | 20 |
| `Optional<Int>{py::some, x}`; `SNK_REQUIRE(py::not_none_ok(...))`; the module's initialisation | keep; the last to the file's end | | |
## 5. Risks in the forms
- **Not covered by the design's words [R]:** 449 of 4,935 frames use `snakehead::ctx()`, not `depth_.context()`.
  `SNK_END_TRY` holds `SNK_PASS`, not always there (`catch_builtin`). `try_` also has `except_as<A, B>`, `otherwise`,
  `finally`; `with_` has two forms. `SNK_CLASS_TABLES` has no base or finalizer; a generic class has commas.
- **`return` in `SNK_TRY { }`** returns from a lambda. The lowering already writes `result = ...` **[R]**: safe, but
  the block looks like one where `return` and `break` work.
- **`none`** through a forwarding template (`py::print(none)`, a tuple) is deduced as `none_t`; `x == none` on an
  `Any` must not compile. **`*x`** on an optional of `double`, `bool` or a 64-bit int finds nothing by its arguments:
  every module needs the using-declaration of `operator*`, in the module form outside the export.
- **Step 3 in `lexpr.ml` is not "same code".** `Shadow` matches text (`std::get_if`, `.index()`, `nullptr`). With `*k`
  it sees no call: safe points and stores go. Better code, but a change of roots. Rewrite in the printer.
- **Step 5's `for (auto [name, n] : cart->count.items())`** drops the root of the view. `cart` being rooted does not
  keep the dict if the body can assign `cart.count`; the effect analysis must exclude that. The riskiest item.
- **Step 4:** the 29% is a textual count. The order in a group (store, then test) must stay: a handler reads the
  slot. A proof beyond `--stress` **[S]**: there `SNK_KEEP` records the local's address and each safe point compares.
- Structured bindings captured by `[&]` need clang 16 **[S]**. `std` or `py` as a module's name.
## 6. Steps, cost, and a test
- Step 1 is already the cheap step with most of the gain (13.4% to 35.2%): the short words are what makes groups
  fit. Named slots belong in it. Then 3 in the printer, 2 (collisions), 4, and 5 last.
- **CI yardstick** (`tests/readability_test.py`, 6 s over the golden files **[M]**), a ratchet: (a) share of
  3-statement windows in at most 6 lines, a floor; (b) management at a statement's indentation outside a head: 0;
  (c) lines over 100 columns, a ceiling that only falls; (d) a `// L` comment on each statement of over 2 C++ lines.
## Claims the design's measurements do not support
- Rechecked and right **[M]**: 4,350/2,445 to 4,297/2,389 (clang); 4,989 to 4,940 (GCC, its counting); the yardstick's
  63.6%, 35.2%, 25.7%, 69%; management 52% of lines (30.5 + 10.8 + 5.8 + 5.1).
- "Nothing is slower" rests on two programs of 40 lines: no generics, generators, closures, threads, module form,
  MSVC. GCC is "same multiset", not same sequence. +4.6% and -0.5% (`e3`), 39%/46% to 82%/79%: not rechecked.
- "Management lines 52% to about 10%" is **[S]**; its own counts give about 13% before step 4. "-32% characters" is
  a text conversion with every group below, never compiled; it drops the frame's context argument unnoticed.
- The yardstick's "today" column forbids generated names, the proposed columns do not test for them (size only,
  today is 15.5%). It measures size, not correspondence: 22% of functions have statements out of source order.
## Only the owner can decide
1. Slot lists inline, or long ones moved before the function or into the header.
2. `self->items` instead of bare `items` (one `auto* const self = this;` in the head).
3. Byte-equal code (`py::init(py::make<T>(), ...)`) or `py::new_<T>(...)` with a changed order of evaluation.
4. Whether `SNK_DROP` may go, at the price of objects living to the function's end.
5. As in the design: width 100, the alias `py`, an own `Optional<T>`, `SNK_TRY`, conservative roots.
