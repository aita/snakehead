# `list[T] | None` and `str | None` in one word

**Status: not decided**; a candidate for 0.5. Not for 0.4 (2026-12-26): what it gains on two programs does not pay for a change of every
optional while so much else moves. The figures were taken with the generated C++ changed by hand.

A `str`, `bytes`, `bytearray`, `list`, `tuple[T, ...]`, `dict` or `set` is one word, the address of its object. With `| None` it is a
`std::variant` with `std::monostate`: 16 bytes, of which the second word says one bit. An object's `C | None`, a function's and an `Any`'s
are one word already, None being null. So could these be.

## What it gains

Instructions of one iteration of are-we-fast-yet's programs, with `Vector._storage` as `list[...] | None`:

| Program | Today | In one word | |
|---|---|---|---|
| Havlak, without hints but this one | 7.34 G | 7.11 G | -3.4% |
| Havlak, typed | 4.13 G | 3.90 G | -5.5% |
| CD, typed | 36.9 M | 36.2 M | -1.8% |

And 8 bytes for each such field and each element of a `list[str | None]`. Two runs of one program differ by up to 0.4%. Json was not
measured: its `_storage` is inferred as another type. `int | None` and `float | None` have no value to spare and stay as they are.

## What it touches

`Optional<T>` is chosen in one place, `detail::or_none` (core.hpp), also for a type parameter's `T | None`, so the generated C++ reads the
same: `Optional<list<Any>>`, `x == none`, `*x`.

| Part | What changes |
|---|---|
| core.hpp | `or_none` for these types; `some`, `nothing`, `*x`, `== none`, `holds_member`, the `not_none` family, `unset`, `stored`, the trace |
| `if constexpr` on `is_variant_v` | generators (`next_or`, `as_element`, the slot of `send()`), jobs, logging, reflection: each asks whether a type is a variant, where it means "may be None" |
| Keys and elements | equality, hash, order and repr of such an optional in a list, a dict's key, a tuple |
| Dynamic code | the conversions to and from an `Any` (dynamic.hpp) |
| Runtime functions that give one | `os_error_strerror`, `exception_code` (a union of three: stays), `dlopen` |
| Threads | a load or a store is one word: no reader sees half of one |
| Register VM | nothing in its registers, where these are one word already; the conversion at its border (vm_host.hpp) |
| Golden files | the text hardly changes |

## A host sees no change

A host function's `X | None` is `std::optional<X>` in its signature and is converted at the call (`host_optional`, `host_unoptional`,
[hosts.md](../hosts.md)). That stays, and is the rule for the rest: where C++ of a host reads a script object's field of such a type, it goes
through a conversion that gives what it got before.

## Open: which word is None

1. **The empty str.** `str()` and `bytes()` are a null word, which every function of the runtime reads as empty. If null were None, a `""`
   made that way and kept in a `str | None` would be None: a silent wrong answer. Either the optional's constructor takes the object of the
   empty str for a null one (a test at each store, and the types' own null stays), or `str()` stops being null (its constructor reads a
   global; what relies on a zeroed str being valid has to be found), or None is another word than null (the address of one object: the
   collector's trace has to know it, and `== none` compares with a constant).
2. **A list, a dict and a set that is null** is one that has no value yet (`snakehead::unset<T>()`), in a local or a slot that no program
   reads. With null for None the two are the same word: harmless where nothing reads it, and to be shown for each place that asks.
3. **A field that may be unset** has a bit of its own (`field_is_set`), so it can be unset beside None as now.

A first step that avoids the first question: only `list`, `tuple[T, ...]`, `dict`, `set` and `bytearray`, which are what the figures above
measure. `str | None` is the most common of them all, and is worth the answer.

## What would show it right

The corpus and its stress run; the random test of `T | None` (tests/generic_optional_random_test.py) with T a list, a str (the empty one
among its values) and a dict; the hosts' tests unchanged; the race detector's run of the programs with threads.
