# Large displays of literals as constant tables

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (checked 2026-12-25).

A `dict`, `set` or `list` display is otherwise a braced C++ initialiser: every item is a temporary in the frame of the
function around it, all at once. `html.entities` has two dicts of 252 and 2,231 entries, and its top function needed
a frame of 19.8 KB, more than the whole stack of a small machine, which no recursion guard can see coming. Clang
took 22 seconds for a dict of 5,000 entries.

**A display of eight literals or more is a constant table instead,** and the runtime makes the container from it in
a loop:

```cpp
names = [] {
    static constexpr std::pair<snakehead::TextRow, std::int32_t> snk_rows_[] = {
        {"x", 1},
        {"y", 2},
        ...
    };
    return snakehead::of_rows<snakehead::dict<snakehead::str, snakehead::Int>>(snk_rows_);
}();
```

## What is a table

- **The items:** `int` within 64 bits, `float` (`float("inf")` and `float("nan")` too), `bool`, `str` without a NUL, the fixed widths (`u8(3)`), and tuples of
  these, nested too. An int written as a sum or a shift of literals counts. (`Cpp_shape.is_table`)
- **Every item,** or it is an ordinary display: one with a call, a name, a `None`, a union's member, an int past 64 bits
  or a list inside.
- **Eight items,** eight pairs for a dict. Tables were smaller from four on, but short displays read better as they are.

Such items have no effect and cannot raise, so making them one at a time changes nothing a program sees. The
items go in in the display's order: of equal keys the first object and the last value stay, as in CPython. A set
that CPython makes from a constant (`set_constant`) keeps that order too (`constant_of_rows`).

## How it is lowered

- **The HIR is unchanged.** `Lexpr.table` gives one node of the C++ tree, `Cpp.Rows`: the runtime's function, the type of
  a row, the rows. To the passes over the tree it is a leaf that allocates. The printer writes one item a line.
- **A lambda called at once** holds the table, so a display needs no statement before its expression, and stands wherever one
  may: a member's initialiser, a default, a call's argument.
- **A row** is the item's own type with `snakehead::TextRow` for a `str` (the literal and its length), and 32 bits for an int where
  every row's fits, 64 otherwise. A pair is a `std::pair` and a longer tuple a `std::tuple`, as in the containers.
- **`snakehead::of_rows`** (`dict.hpp`) has one loop for each type of container and row, whatever the display's length.
  It keeps nothing in the shadow stack: a collection runs only at a safe point, and there is none in it. The
  mini collector may run at an allocation, and scans the stack.

## What it gains

Before and after, on this host (clang or the board's GCC 13; a console's run is in an emulator):

| | before | tables |
|---|---|---|
| `clang++ -O2`, a module's dict of 5,000 `str: int` | 21.6 s | 1.5 s |
| `clang++ -O2`, a list of 5,000 tuples of an int, a str and a tuple | 21.7 s | 3.3 s |
| `clang++ -O2`, `std_html` (with `html.entities`) | 9.2 s | 4.6 s |
| firmware of `std_html`, Game Boy Advance | 231 KB | 204 KB |
| firmware of `std_html`, PlayStation | 305 KB | 280 KB |
| stack `std_html` uses, PlayStation | 21.0 KB | 1.5 KB |
| its run time, PlayStation | 681 ms | 675 ms |

- **Only large tables gain compile time.** Of the corpus's ten slowest programs four have tables, and only `std_html`
  changes: the ten take 135.4 s before and 133.5 after, and single programs move by some 10% either way from one
  run to the next. 36 of the 852 programs have a table at all; the C++ of the others is the same, byte for byte.
- **`std_html` still does not fit the Game Boy Advance:** its dicts keep 278 KB alive and the arena has 198. It ends in the
  fatal error for memory, where it ran over its stack before.

The VM builds its containers from the image and does not use this.

**Not done:** a display with a few items that are not literals (tables for the runs between them), nested displays, and
one of many computed items, whose frame grows as before.
