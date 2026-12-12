# SPDX-License-Identifier: MIT AND PSF-2.0
"""itertools: iterator building blocks, with CPython 3.14's results.

Each function takes what CPython's does as an iterable (a list, a tuple, a str or an iterator:
an Iterable[T] parameter of a standard module is the iterator of the argument, as CPython's C
code calls iter() on it) and gives an iterator. Arguments are checked where CPython checks them,
when the function is called.

Combinatoric functions give tuple[T, ...] (Snakehead cannot type a tuple whose length is an
argument). zip_longest() takes two iterables of one type, starmap() a function of two arguments,
groupby() a key giving the elements' type: narrower than CPython's. Not yet (COMPILER.md, Not
yet): chain.from_iterable, starmap and zip_longest of other numbers or types of iterables
(their types depend on the number of iterables), groupby with a key of another type (generic
overloads), product() of iterables of several types, filterfalse(None, ...), accumulate()
with a function of two types, count() of floats.

Adapted from CPython 3.14: islice() and groupby() follow Modules/itertoolsmodule.c (islice_next,
groupby_next, _grouper_next), and count(), cycle(), repeat(), accumulate(), dropwhile(),
pairwise(), product(), permutations(), combinations() and combinations_with_replacement(), among
others, the equivalents in Doc/library/itertools.rst. Copyright (c) 2001 Python Software
Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of
CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). The documentation's code
is also under the Zero-Clause BSD license. Changes: written in Python (the C functions) in the
Snakehead subset, with type annotations; groupby's state in a class whose lists stand for
CPython's NULL pointers; tuples built with a helper, and slice assignment and for-else as plain
loops.
"""

from collections.abc import Callable, Iterable, Iterator
from typing import Final

from snakehead import Ordered

__all__ = [
    "count", "cycle", "repeat", "chain", "islice", "accumulate", "pairwise", "batched",
    "takewhile", "dropwhile", "filterfalse", "compress", "tee", "product", "permutations",
    "combinations", "combinations_with_replacement", "zip_longest", "groupby", "starmap",
]

def _as_tuple[T](*items: T) -> tuple[T, ...]:
    return items


# -- infinite iterators -------------------------------------------------------------------


def count(start: int = 0, step: int = 1) -> Iterator[int]:
    """start, start + step, start + 2 * step, ..."""
    n = start
    while True:
        yield n
        n += step


def cycle[T](iterable: Iterable[T], /) -> Iterator[T]:
    """The elements of iterable, then the same again, endlessly (none if it is empty)."""
    saved: list[T] = []
    for element in iterable:
        yield element
        saved.append(element)
    while saved:
        for element in saved:
            yield element


def repeat[T](object: T, times: int | None = None) -> Iterator[T]:
    """object, times times (a negative count is none), or endlessly."""
    if times is None:
        while True:
            yield object
    else:
        for _ in range(times):
            yield object


# -- iterators ending on the shortest input -----------------------------------------------


def accumulate[T: (int, float, str)](iterable: Iterable[T], func: Callable[[T, T], T] | None = None, *,
                                     initial: T | None = None) -> Iterator[T]:
    """Running totals (with +, or func), starting from initial when it is given."""
    it = iter(iterable)
    if initial is not None:
        total = initial
    else:
        first = _take(it)
        if len(first) == 0:
            return
        total = first[0]
    yield total
    for element in it:
        total = total + element if func is None else func(total, element)
        yield total


def batched[T](iterable: Iterable[T], n: int, *, strict: bool = False) -> Iterator[tuple[T, ...]]:
    """The elements in tuples of n, the last one shorter (with strict, an error)."""
    if n < 1:
        raise ValueError("n must be at least one")
    return _batched(iter(iterable), n, strict)


def _batched[T](it: Iterator[T], n: int, strict: bool) -> Iterator[tuple[T, ...]]:
    batch: list[T] = []
    for element in it:
        batch.append(element)
        if len(batch) == n:
            yield _as_tuple(*batch)
            batch = []
    if batch:
        if strict:
            raise ValueError("batched(): incomplete batch")
        yield _as_tuple(*batch)


def chain[T](*iterables: Iterable[T]) -> Iterator[T]:
    """The elements of each iterable in turn."""
    for it in iterables:
        for element in it:
            yield element


def compress[T](data: Iterable[T], selectors: Iterable[bool]) -> Iterator[T]:
    """The elements of data whose selector is true, until either ends."""
    flags = iter(selectors)
    for d in data:
        s = next(flags, None)
        if s is None:
            return
        if s:
            yield d


def dropwhile[T](predicate: Callable[[T], bool], iterable: Iterable[T], /) -> Iterator[T]:
    """The elements from the first for which predicate is false."""
    it = iter(iterable)
    for x in it:
        if not predicate(x):
            yield x
            break
    for x in it:
        yield x


def filterfalse[T](predicate: Callable[[T], bool], iterable: Iterable[T], /) -> Iterator[T]:
    """The elements for which predicate is false."""
    for x in iterable:
        if not predicate(x):
            yield x


def groupby[T: Ordered](iterable: Iterable[T], key: Callable[[T], T] | None = None) -> Iterator[tuple[T, Iterator[T]]]:
    """(key, group) for each run of consecutive elements with equal keys (the elements
    themselves without key). A group is read from the shared iterator: advancing groupby()
    ends the group before it, as CPython's does."""
    return _GroupBy(iter(iterable), key).groups()


class _GroupBy[T: Ordered]:
    """CPython's groupby object: the current value (empty once a group handed it out, CPython's
    currvalue = NULL) and its key, the key of the group being read, and the current group's
    number (CPython's currgrouper), which a group checks so that an old group stops."""

    def __init__(self, it: Iterator[T], key: Callable[[T], T] | None) -> None:
        self.it = it
        self.key = key
        self.value: list[T] = []
        self.currkey: list[T] = []
        self.tgtkey: list[T] = []
        # tgtkey was taken from currkey and no element was read since: CPython's keys are then
        # the same object, which its comparison takes as equal before == (so a nan key ends)
        self.same = False
        self.id = 0

    def advance(self) -> bool:
        got = _take(self.it)
        if len(got) == 0:
            return False
        self.value = got
        k = self.key
        self.currkey = [got[0] if k is None else k(got[0])]
        self.same = False
        return True

    def same_key(self) -> bool:
        """CPython's PyObject_RichCompareBool(tgtkey, currkey, Py_EQ): identity, then ==."""
        return self.same or self.tgtkey[0] == self.currkey[0]

    def groups(self) -> Iterator[tuple[T, Iterator[T]]]:
        while True:
            self.id += 1
            # skip the rest of the group before (before the first element, there is no tgtkey)
            while len(self.currkey) == 0 or (len(self.tgtkey) == 1 and self.same_key()):
                if not self.advance():
                    return
            self.tgtkey = [self.currkey[0]]
            self.same = True
            yield (self.currkey[0], self.grouper(self.id))

    def grouper(self, id: int) -> Iterator[T]:
        """CPython's _grouper_next: an old group stops before it reads an element."""
        while self.id == id:
            if len(self.value) == 0 and not self.advance():
                return
            if not self.same_key():
                return
            v = self.value[0]
            self.value = []
            yield v


def zip_longest[T](a: Iterable[T], b: Iterable[T], /, *, fillvalue: T | None = None) -> Iterator[tuple[T | None, T | None]]:
    """Pairs of the elements of a and b, until both end; the one ended first gives fillvalue."""
    ia = iter(a)
    ib = iter(b)
    adone = False
    bdone = False
    while True:
        x = fillvalue
        y = fillvalue
        if not adone:
            got = _take(ia)
            if len(got) == 0:
                adone = True
            else:
                x = got[0]
        if not bdone:
            got = _take(ib)
            if len(got) == 0:
                bdone = True
            else:
                y = got[0]
        if adone and bdone:
            return
        yield (x, y)


def islice[T](iterable: Iterable[T], /, *args: int | None) -> Iterator[T]:
    """islice(iterable, stop) or islice(iterable, start, stop[, step]): the elements at those
    positions, as a slice takes them (none of them negative)."""
    # the arity is counted, not carried by a value the argument type can hold: every
    # 64-bit int is a real stop, including -2**63
    count = len(args)
    if count < 1:
        raise TypeError(f"islice expected at least 2 arguments, got {count + 1}")
    if count > 3:
        raise TypeError(f"islice expected at most 4 arguments, got {count + 1}")
    start: int | None = None if count == 1 else args[0]
    stop: int | None = args[0] if count == 1 else args[1]
    step: int | None = None if count < 3 else args[2]
    if stop is not None and stop < 0:
        # CPython 3.14's messages: -1 (its internal "not given") says Stop, the rest say Indices
        if stop == -1:
            raise ValueError("Stop argument for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
        raise ValueError("Indices for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
    first = 0 if start is None else start
    by = 1 if step is None else step
    if first < 0:
        raise ValueError("Indices for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
    if by < 1:
        raise ValueError("Step for islice() must be a positive integer or None.")
    return _islice(iter(iterable), first, -1 if stop is None else stop, by)


def _islice[T](it: Iterator[T], start: int, stop: int, step: int) -> Iterator[T]:
    # CPython's islice_next: skip to the next position, stop at stop (-1: none)
    taken = 0
    at = start
    while True:
        while taken < at:
            skipped = _advance(it)
            if not skipped:
                return
            taken += 1
        if stop != -1 and taken >= stop:
            return
        found = _take(it)
        if len(found) == 0:
            return
        taken += 1
        old = at
        at += step
        if at < old or (stop != -1 and at > stop):
            at = stop
        yield found[0]


def _advance[T](it: Iterator[T]) -> bool:
    for _ in it:
        return True
    return False


def _take[T](it: Iterator[T]) -> list[T]:
    for x in it:
        return [x]
    return []


def pairwise[T](iterable: Iterable[T], /) -> Iterator[tuple[T, T]]:
    """Successive overlapping pairs: (s0, s1), (s1, s2), ..."""
    it = iter(iterable)
    first = _take(it)
    if len(first) == 0:
        return
    a = first[0]
    for b in it:
        yield (a, b)
        a = b


def takewhile[T](predicate: Callable[[T], bool], iterable: Iterable[T], /) -> Iterator[T]:
    """The elements as long as predicate is true for them."""
    for x in iterable:
        if predicate(x):
            yield x
        else:
            break


def tee[T](iterable: Iterable[T], n: int = 2, /) -> tuple[Iterator[T], ...]:
    """n independent iterators over the elements of iterable."""
    if n < 0:
        raise ValueError("n must be >= 0")
    shared = _TeeData(iter(iterable))
    its: list[Iterator[T]] = []
    for _ in range(n):
        its.append(shared.reader())
    return _as_tuple(*its)


class _TeeData[T]:
    """The elements tee()'s iterators have read, each kept until every iterator has it (here:
    kept; CPython frees them in links of 57)."""

    def __init__(self, it: Iterator[T]) -> None:
        self.it = it
        self.values: list[T] = []
        self.done = False

    def fill(self, i: int) -> bool:
        while len(self.values) <= i and not self.done:
            got = _take(self.it)
            if len(got) == 0:
                self.done = True
            else:
                self.values.append(got[0])
        return i < len(self.values)

    def reader(self) -> Iterator[T]:
        i = 0
        while self.fill(i):
            yield self.values[i]
            i += 1


# -- combinatoric iterators ---------------------------------------------------------------


def product[T](*iterables: Iterable[T], repeat: int = 1) -> Iterator[tuple[T, ...]]:
    """The cartesian product of the iterables (each repeated repeat times), as tuples."""
    if repeat < 0:
        raise ValueError("repeat argument cannot be negative")
    pools: list[list[T]] = []
    for it in iterables:
        pools.append([x for x in it])
    return _product(pools, repeat)


def _product[T](given: list[list[T]], repeat: int) -> Iterator[tuple[T, ...]]:
    pools: list[list[T]] = []
    for _ in range(repeat):
        for p in given:
            pools.append(p)
    result: list[list[T]] = [[]]
    for pool in pools:
        grown: list[list[T]] = []
        for x in result:
            for y in pool:
                grown.append(x + [y])
        result = grown
    for prod in result:
        yield _as_tuple(*prod)


def permutations[T](iterable: Iterable[T], r: int | None = None) -> Iterator[tuple[T, ...]]:
    """The r-length orderings of the elements (all of them when r is None), as tuples."""
    pool = [x for x in iterable]
    n = len(pool)
    k = n if r is None else r
    if k < 0:
        raise ValueError("r must be non-negative")
    return _permutations(pool, k)


def _permutations[T](pool: list[T], r: int) -> Iterator[tuple[T, ...]]:
    # CPython's algorithm (the itertools documentation's equivalent)
    n = len(pool)
    if r > n:
        return
    indices = [i for i in range(n)]
    cycles = [n - i for i in range(r)]
    yield _as_tuple(*[pool[indices[k]] for k in range(r)])
    while n:
        found = False
        for i in reversed(range(r)):
            cycles[i] -= 1
            if cycles[i] == 0:
                moved = indices[i]
                for k in range(i, n - 1):
                    indices[k] = indices[k + 1]
                indices[n - 1] = moved
                cycles[i] = n - i
            else:
                j = cycles[i]
                swapped = indices[i]
                indices[i] = indices[n - j]
                indices[n - j] = swapped
                yield _as_tuple(*[pool[indices[k]] for k in range(r)])
                found = True
                break
        if not found:
            return


def combinations[T](iterable: Iterable[T], r: int) -> Iterator[tuple[T, ...]]:
    """The r-length subsequences of the elements, in their order, as tuples."""
    if r < 0:
        raise ValueError("r must be non-negative")
    return _combinations([x for x in iterable], r)


def _combinations[T](pool: list[T], r: int) -> Iterator[tuple[T, ...]]:
    n = len(pool)
    if r > n:
        return
    indices = [i for i in range(r)]
    yield _as_tuple(*[pool[i] for i in indices])
    while True:
        found = -1
        for i in reversed(range(r)):
            if indices[i] != i + n - r:
                found = i
                break
        if found < 0:
            return
        indices[found] += 1
        for j in range(found + 1, r):
            indices[j] = indices[j - 1] + 1
        yield _as_tuple(*[pool[i] for i in indices])


def combinations_with_replacement[T](iterable: Iterable[T], r: int) -> Iterator[tuple[T, ...]]:
    """The r-length subsequences of the elements, each element repeatable, as tuples."""
    if r < 0:
        raise ValueError("r must be non-negative")
    return _combinations_with_replacement([x for x in iterable], r)


def _combinations_with_replacement[T](pool: list[T], r: int) -> Iterator[tuple[T, ...]]:
    n = len(pool)
    if n == 0 and r > 0:
        return
    indices = [0 for _ in range(r)]
    yield _as_tuple(*[pool[i] for i in indices])
    while True:
        found = -1
        for i in reversed(range(r)):
            if indices[i] != n - 1:
                found = i
                break
        if found < 0:
            return
        v = indices[found] + 1
        for j in range(found, r):
            indices[j] = v
        yield _as_tuple(*[pool[i] for i in indices])


def starmap[A, B, R](function: Callable[[A, B], R], iterable: Iterable[tuple[A, B]], /) -> Iterator[R]:
    """function(*args) for each pair args of iterable."""
    for a, b in iterable:
        yield function(a, b)
