# Typed dicts and sets in dynamic code

Part of the compiler's documentation: the index is [COMPILER.md](../../COMPILER.md).

**Status: built on the C++ path** (2026-12-26), so for `snakehead test --native` too. On the register VM a typed set is a set of dynamic code anyway, and so is a dict whose keys are no strs and no ints. The words of a
`dict[str, int]` have no tags there, so:

- **where an `Any` is made of one, or one of an `Any`** (a dict that a dynamic module's function gives typed code), each dict of that type is one of dynamic code in the whole image (`Vmgen.shared_types`); not at the prompt, where it is a `TypeError` that says so;
- **in a program that loads modules**, `snakehead test` among them, every dict but a `dict[str, Any]` is one (`Vmgen.shared_dicts`, 0.5): typed code boxes what it puts in and converts what it reads, and there is one object with nothing to
  translate. Once it has crossed, its type says which `dict[K, V]` it is (`HeldDict` in `runtime/vm/vm.cpp`), and an entry of another type is refused as below.

A `dict[str, C]` (references, which are Anys as they stand) is the same object on both sides. When dynamic code first
has it, it is given a type that says what its hint did (`NotedDictType` in `runtime/vm/vm.cpp`), and `value_for_dict` holds what dynamic code stores to that. The image has an `int | None` as an Any, so
the VM sees a wrong value in a `dict[str, int | None]` only when typed code reads it.

A `dict[str, int]`, a `set[str]`, a `frozenset[int]` that a hint gives its type, in dynamic code: read and changed there as any other, and one of dynamic code
given to typed code. In both directions there is **one object**, as in CPython.

A program on the VM that loads a module compiled to C++ gives it such a dict as a `TypedTable` over the VM's own (`held_kind`, `runtime/vm/border.inc`).

## Typed to dynamic: by reference

The `Any` holds a `TypedTable` (`runtime/include/snakehead/dynamic.hpp`): the typed dict or set, and the functions that read and change one of its types (`TableKind`): size, what is at a
place, find a key, put, take. It is what `FieldList` is for a list. A copy would not see what typed code changes later, and nothing would say so.

- **A key** is looked up as its equal of the table's type (`d[1.0]` in a `dict[int, str]`). One whose type does not tell (a `StrEnum`'s member) is looked for among the entries of its hash.
- **A key that is there stays** when it is set again as an equal one, as in CPython.
- **A value or a new key of another type** is a `TypeError`: typed code would read it as what the hint says. The rule of a list's items holds: a bool in a `dict[str, int]` is the int, an int in a `dict[str, float]` the float.
- **Only where a hint gives the type, or the flow of types proves it** (flow-types.md, 17). The type of another dict that inference found is a guess, which what dynamic code stores may prove wrong; that dict becomes one of `Any`s.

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

## Not yet

`TypedDict`s; the VM's typed dicts.
