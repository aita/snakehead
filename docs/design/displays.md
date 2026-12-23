# Large displays of literals as tables (proposal)

A `dict`, `set` or `list` display becomes a braced C++ initialiser: every item is a temporary in the frame
of the function around it, all at once. `html.entities` has two such dicts, of 252 and 2,231 entries, and its
top function needs a frame of 19.8 KB. The Game Boy Advance's whole stack is 12 KB, so the program
ends in memory that is not its own, and no recursion guard can see it coming.

**The proposal:** where every item is a literal, the items are a constant table and a loop inserts them.

```cpp
static constexpr snakehead::Row<snakehead::Text, std::int32_t> snk_rows_1[] = {{{"AElig", 5}, 198}, ...};
name2codepoint = snakehead::dict_of_rows<snakehead::str, snakehead::Int>(snk_rows_1, 252);
```

## What it gains

Measured with hand-written tables in place of the compiler's output. Nothing of this is in the repository.

One display in a function, compiled for the GBA (`-Os`), now and as a table. Bytes; "code and constants" are
all of the object file's, with the headers' templates it needs:

| | 16 items: frame | code and constants | 256 items: frame | code and constants |
|---|---|---|---|---|
| `dict[str, int]` | 344 -> 8 | 1,983 -> 1,819 | 5,144 -> 8 | 9,771 -> 6,295 |
| `dict[int, int]` | 280 -> 8 | 2,007 -> 1,903 | 4,136 -> 8 | 9,779 -> 3,823 |
| `dict[str, str]` | 152 -> 8 | 1,935 -> 1,823 | 2,072 -> 8 | 9,479 -> 8,375 |
| `list[str]` | 72 -> 8 | 1,100 -> 941 | 1,032 -> 8 | 5,628 -> 4,457 |
| `list[int]` | 136 -> 8 | 974 -> 797 | 2,056 -> 8 | 2,910 -> 1,761 |
| `list[float]` | 136 -> 8 | 816 -> 663 | 2,056 -> 8 | 2,752 -> 2,587 |

The frame is what matters: it no longer grows with the display. (The loop's own frame is not in the table.)

`tests/cases/std_html.py`, which imports `html.entities`:

| | now | tables |
|---|---|---|
| firmware, GBA | 231 KB | 204 KB |
| firmware, PlayStation | 305 KB | 281 KB |
| stack used, PlayStation | 21.0 KB | 2.6 KB |
| run time, PlayStation emulator | 681 ms | 734 ms |
| `clang++ -O2` of `html.entities.cpp`, this host | 4.7 s | 1.3 s |

- **The output on the PlayStation is the same.** On the GBA the program still does not run: its dicts keep 278
  KB alive and the arena is 198 KB. It ends in the fatal error for memory instead of a crash.
- **The price is 8% of that program's time,** most of which is making the dicts.
- **Hosted builds gain the compile time.** Their object file is smaller too (155 to 111 KB), though 74 KB of it moves
  to data that is relocated at the start, as the rows hold addresses.

## Where it belongs

In the lowering, not in the HIR, which stays one node with its items:

- `lower/lexpr.ml`: `DictLit` and `SetLit` in `lcall`, `ListLit` in the expression's case, and `lvalue_init`, which writes a
  declaration's braces itself. One test before them: every item is a literal, and there are at least 8. Tables were
  smaller from 4 on, but short displays read better as they are.
- **The table is a `static constexpr` in the function,** a statement before the expression, as the functions' own constants
  are. It needs no new place in the file.
- **The runtime gets three functions,** `dict_of_rows`, `set_of_rows` and `list_of_rows`, which take a pointer and a count, so
  that one body serves every display of a type. They root the container while they fill it, since a `str` made for a
  row may start a collection.

**What counts as a literal:** `str`, `int` within 32 bits (64 in a second row type), `float`, `bool`, `None` where the type has one. Such
items have no effect and cannot raise, so making them one at a time changes nothing a program sees: the order of
insertion and the last value of a repeated key are the same.

**Later, if wanted:** tuples of literals, nested displays, and a display with a few items that are not literals (the table for
the runs between them). A display of many computed items keeps its frame. Without tables, chunks would bound it: `append` or
`set` item by item, more code but no large frame.

The VM builds its containers from the image and was not looked at.
