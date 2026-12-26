# Typed dicts and sets in dynamic code

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built** (2026-12-26), on the C++ path and on the register VM, each in its own way: the next four sections are the C++ path's, "On the VM" is the VM's.

A `dict[str, int]`, a `set[str]`, a `frozenset[int]` that a hint gives its type, in dynamic code: read and changed there as any other, and one of dynamic code
given to typed code. In both directions there is **one object**, as in CPython.

## Typed to dynamic: by reference

The `Any` holds a `TypedTable` (`runtime/include/snakehead/dynamic.hpp`): the typed dict or set, and the functions that read and change one of its types (`TableKind`): size, what is at a
place, find a key, put, take. It is what `FieldList` is for a list. A copy would not see what typed code changes later, and nothing would say so.

- **A key** is looked up as its equal of the table's type (`d[1.0]` in a `dict[int, str]`). One whose type does not tell (a `StrEnum`'s member) is looked for among the entries of its hash.
- **A key that is there stays** when it is set again as an equal one, as in CPython.
- **A value or a new key of another type** is a `TypeError`: typed code would read it as what the hint says. The rule of a list's items holds: a bool in a `dict[str, int]` is the int, an int in a `dict[str, float]` the float.
- **Only where a hint gives the type.** The type of a dict that inference found is a guess, which what dynamic code stores may prove wrong; that dict becomes one of `Any`s, as before.

## Dynamic to typed: the one becomes the other

Typed code that only reads the dict (`Semantic.Given`, which says it of lists) has a copy. Else the entries move into a typed one, and the old object names that one as its successor (`become`), as
`take_strs` did for `dict[str, Any]` already. Whoever holds the old one reads and changes the new one. So nothing is lent, and no later change is refused.

- A set's table goes over slot for slot, with the dummies, so its order stays.
- An iterator that is under way goes on at its place.
- Another thread may change the dict while its items are converted: the move compares each entry again under the dict's lock, and is done anew if one differs.
- **Refused**: a dict that one typed function holds as `dict[str, int]` and another takes as `dict[str, float]`; ints in a dict that is kept or changed as `dict[str, float]` (a function that may run code the compiler does not see counts as keeping it), as they would become floats for dynamic
  code too (one that is only read may have them); a list in the dict follows the rules of lists.

## No place forgotten

A dict of dynamic code has three forms now (its own table, a `dict[str, Any]`, a typed one), a set two. Its table is reached through `on_dict` and `on_set` alone, which take a function for each form: a
place that leaves one out does not compile. `own_dict` and `strs_of` give one form for a faster way, and nothing for the others.

## What it costs

Instructions of one operation on a dict or a set of dynamic code, before and after (release, x86-64, by callgrind; a loop around it included):

| | before | after |
|---|---:|---:|
| `d[k]`, `d[k] = v`, `k in d` | 185, 204, 180 | 185, 204, 180 |
| `d.get(k)` | 343 | 341 |
| `x in s` | 383 | 373 |
| `s.add(x)` | 225 | 227 |
| `len(d)` | 60 | 64 |
| `d is s` | 97 | 100 |
| a step of `for k in d`, of `for x in s` | 157, 163 | 150, 157 |
| `d[k] = v; d.pop(k)` | 1184 | 1160 |

A program without dynamic code has the C++ it had. One with it grows where a class or a function has such a type, and what was a refusal is now an entry.

## On the VM

A typed dict of the VM's holds its keys and values without tags, which dynamic code cannot read. So in a program that has dynamic code each typed dict is one of dynamic code from the
start, as every set is, and as a dict of tuples or floats as keys was before (`Vmgen.tagged`). Both sides have one object, and nothing is converted when it goes from one to the other. A
`dict[str, Any]` stays as it is, and a program without dynamic code has the code and the dicts it had.

- **The dict knows its type** once dynamic code has it, or once typed code keeps one of dynamic code's: its type for the collector (`DictType`, one for each `dict[K, V]` of an image) names K
  and V. A change by dynamic code is checked by that type (`fit_entry`), with the words of the C++ path. Until then only typed code has it, which is checked where it is compiled.
- **A list in a dict** is held by reference (`FieldListW`), so that dynamic code reads and changes the list of the typed code. A list of dynamic code that is put there follows the rules of lists.
- **Typed code that only reads a dict of dynamic code** has that dict, whose items are looked at first; the dict does not learn a type then.
- **Refused**, as on the C++ path: a dict that typed code holds as two types, ints in one kept as `dict[str, float]`.
- **A host's function** that takes or gives a typed dict has a copy in such a program, which is written back when the call returns, as it had for a dict of tuples: a change that the host makes later to one it
  keeps is not seen by the program ([microcontroller.md](microcontroller.md), 9.13).

It has forms that the C++ path has not yet: a list of typed dicts and a dict of functions, in both directions.

What it costs typed code of a program with dynamic code, for a million operations on the VM (x86-64, in ms): `d[k] = d.get(k, 0) + 1` 45 before and 47 after, `d[i]` and `d[i] = v` of ints 20 and 22, a step
of `for k, v in d.items()` 25 and 23, `k in d` 12 and 29.

Before, only a dict of ints, floats and bools was refused. One of strs or of objects (`dict[str, str]`) was given to dynamic code as it is, unchecked: an int that dynamic code stored there was read as a str by
typed code, which ended the process.

## Not yet

`pop()` of a typed set by dynamic code, whose order depends on the pops before; `intersection_update()`, `difference_update()` and `symmetric_difference_update()` of one with what is no set; `TypedDict`s; on the C++ path a list of typed dicts, and a dict of functions.
