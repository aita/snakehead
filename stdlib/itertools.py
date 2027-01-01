# SPDX-License-Identifier: MIT AND PSF-2.0
"""itertools: iterator building blocks, with CPython 3.14's results.

Each function takes what CPython's does as an iterable (a list, a tuple, a str or an iterator:
an Iterable[T] parameter of a standard module is the iterator of the argument, as CPython's C
code calls iter() on it) and gives an iterator. Arguments are checked where CPython checks them,
when the function is called.

Combinatoric functions give tuple[T, ...] (Snakehead cannot type a tuple whose length is an
argument); product() of two to four iterables of several types gives a tuple of theirs, zip_longest() of two too
(the _snk_NAME_mixed functions, which the checker takes where the types differ: Check.mixed_variant), and groupby()
takes a key that gives another type. zip_longest() takes two iterables, starmap() a function of two arguments:
narrower than CPython's. Not yet (COMPILER.md, Not yet): chain.from_iterable, starmap and zip_longest of
other numbers of iterables (their types depend on the number of iterables), chain() of several types,
filterfalse(None, ...), accumulate() with a function of two types, count() of floats.

Adapted from CPython 3.14: islice() and groupby() follow Modules/itertoolsmodule.c (islice_next,
groupby_next, _grouper_next), and count(), cycle(), repeat(), accumulate(), dropwhile(),
pairwise(), product(), permutations(), combinations() and combinations_with_replacement(), among
others, the equivalents in Doc/library/itertools.rst; the functions' docstrings are
Modules/itertoolsmodule.c's. Copyright (c) 2001 Python Software
Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of
CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). The documentation's code
is also under the Zero-Clause BSD license. Changes: written in Python (the C functions) in the
Snakehead subset, with type annotations; groupby's state in a class whose lists stand for
CPython's NULL pointers; tuples built with a helper, and slice assignment and for-else as plain
loops.
"""

import sys
from collections.abc import Callable, Iterable, Iterator
from typing import Final

from snakehead.types import Ordered

__all__ = [
    "count", "cycle", "repeat", "chain", "islice", "accumulate", "pairwise", "batched",
    "takewhile", "dropwhile", "filterfalse", "compress", "tee", "product", "permutations",
    "combinations", "combinations_with_replacement", "zip_longest", "groupby", "starmap",
    "_snk_product_mixed_2", "_snk_product_mixed_3", "_snk_product_mixed_4", "_snk_zip_longest_mixed", "_snk_groupby_mixed",
]

def _as_tuple[T](*items: T) -> tuple[T, ...]:
    return items


def _fits(n: int) -> bool:
    """Whether a C integer holds n (a Py_ssize_t)."""
    return -sys.maxsize - 1 <= n <= sys.maxsize


def _size(n: int) -> int:
    if not _fits(n):
        raise OverflowError("Python int too large to convert to C ssize_t")
    return n


# -- infinite iterators -------------------------------------------------------------------


def count(start: int = 0, step: int = 1) -> Iterator[int]:
    """Return a count object whose .__next__() method returns consecutive values.

    Equivalent to:
        def count(firstval=0, step=1):
            x = firstval
            while 1:
                yield x
                x += step
    """
    n = start
    while True:
        yield n
        n += step


def cycle[T](iterable: Iterable[T], /) -> Iterator[T]:
    """Return elements from the iterable until it is exhausted. Then repeat the sequence indefinitely."""
    saved: list[T] = []
    for element in iterable:
        yield element
        saved.append(element)
    while saved:
        for element in saved:
            yield element


def repeat[T](object: T, times: int | None = None) -> Iterator[T]:
    """repeat(object [,times]) -> create an iterator which returns the object
    for the specified number of times.  If not specified, returns the object
    endlessly.
    """
    if times is None:
        while True:
            yield object
    else:
        for _ in range(_size(times)):
            yield object


# -- iterators ending on the shortest input -----------------------------------------------


def accumulate[T: (int, float, str)](iterable: Iterable[T], func: Callable[[T, T], T] | None = None, *,
                                     initial: T | None = None) -> Iterator[T]:
    """Return series of accumulated sums (or other binary function results)."""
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
    """Batch data into tuples of length n. The last batch may be shorter than n.

    Loops over the input iterable and accumulates data into tuples
    up to size n.  The input is consumed lazily, just enough to
    fill a batch.  The result is yielded as soon as a batch is full
    or when the input iterable is exhausted.

        >>> for batch in batched('ABCDEFG', 3):
        ...     print(batch)
        ...
        ('A', 'B', 'C')
        ('D', 'E', 'F')
        ('G',)

    If "strict" is True, raises a ValueError if the final batch is shorter
    than n.
    """
    if _size(n) < 1:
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
    """Return a chain object whose .__next__() method returns elements from the
    first iterable until it is exhausted, then elements from the next
    iterable, until all of the iterables are exhausted.
    """
    for it in iterables:
        for element in it:
            yield element


def compress[T](data: Iterable[T], selectors: Iterable[bool]) -> Iterator[T]:
    """Return data elements corresponding to true selector elements.

    Forms a shorter iterator from selected data elements using the selectors to
    choose the data elements.
    """
    flags = iter(selectors)
    for d in data:
        s = next(flags, None)
        if s is None:
            return
        if s:
            yield d


def dropwhile[T](predicate: Callable[[T], bool], iterable: Iterable[T], /) -> Iterator[T]:
    """Drop items from the iterable while predicate(item) is true.

    Afterwards, return every element until the iterable is exhausted.
    """
    it = iter(iterable)
    for x in it:
        if not predicate(x):
            yield x
            break
    for x in it:
        yield x


def filterfalse[T](predicate: Callable[[T], bool], iterable: Iterable[T], /) -> Iterator[T]:
    """Return those items of iterable for which function(item) is false.

    If function is None, return the items that are false.

    Snakehead: function cannot be None yet (see the module docstring).
    """
    for x in iterable:
        if not predicate(x):
            yield x


def groupby[T: Ordered](iterable: Iterable[T], key: Callable[[T], T] | None = None) -> Iterator[tuple[T, Iterator[T]]]:
    """make an iterator that returns consecutive keys and groups from the iterable

    iterable
      Elements to divide into groups according to the key function.
    key
      A function for computing the group category for each element.
      If the key function is not specified or is None, the element itself
      is used for grouping.
    """
    # (key, group) for each run of consecutive elements with equal keys (the elements
    # themselves without key). A group is read from the shared iterator: advancing groupby()
    # ends the group before it, as CPython's does.
    return _GroupBy(iter(iterable), key).groups()


def _snk_groupby_mixed[T, K: Ordered](iterable: Iterable[T], key: Callable[[T], K]) -> Iterator[tuple[K, Iterator[T]]]:
    """groupby() with a key that gives another type than the elements'."""
    return _GroupByKey(iter(iterable), key).groups()


class _GroupBy[T: Ordered]:
    """CPython's groupby object: the current value (not fresh once a group handed it out, CPython's
    currvalue = NULL) and its key, the key of the group being read, and the current group's
    number (CPython's currgrouper), which a group checks so that an old group stops."""

    def __init__(self, it: Iterator[T], key: Callable[[T], T] | None) -> None:
        self.it = it
        self.key = key
        self.value: list[T] = []     # (of one item from the first element on, its place written again)
        self.fresh = False           # value holds an element that no group handed out
        self.currkey: list[T] = []
        self.tgtkey: list[T] = []
        # tgtkey was taken from currkey and no element was read since: CPython's keys are then
        # the same object, which its comparison takes as equal before == (so a nan key ends)
        self.same = False
        self.id = 0

    def advance(self) -> bool:
        for v in self.it:
            if self.value:
                self.value[0] = v
            else:
                self.value.append(v)
            self.fresh = True
            k = self.key
            now = v if k is None else k(v)
            if self.currkey:
                self.currkey[0] = now
            else:
                self.currkey.append(now)
            self.same = False
            return True
        return False

    def same_key(self) -> bool:
        """CPython's PyObject_RichCompareBool(tgtkey, currkey, Py_EQ): identity, then ==."""
        return self.same or self.tgtkey == self.currkey  # (of one item each: compared as a container does, a nan by its bits)

    def groups(self) -> Iterator[tuple[T, Iterator[T]]]:
        while True:
            self.id += 1
            # skip the rest of the group before (before the first element, there is no tgtkey)
            while len(self.currkey) == 0 or (len(self.tgtkey) == 1 and self.same_key()):
                if not self.advance():
                    return
            now = self.currkey[0]
            if self.tgtkey:
                self.tgtkey[0] = now
            else:
                self.tgtkey.append(now)
            self.same = True
            yield (now, self.grouper(self.id))

    def grouper(self, id: int) -> Iterator[T]:
        """CPython's _grouper_next: an old group stops before it reads an element."""
        while self.id == id:
            if not self.fresh and not self.advance():
                return
            if not self.same_key():
                return
            self.fresh = False
            yield self.value[0]


class _GroupByKey[T, K: Ordered]:
    """_GroupBy with keys of a type of their own."""

    def __init__(self, it: Iterator[T], key: Callable[[T], K]) -> None:
        self.it = it
        self.key = key
        self.value: list[T] = []
        self.currkey: list[K] = []
        self.tgtkey: list[K] = []
        # tgtkey was taken from currkey and no element was read since: CPython's keys are then
        # the same object, which its comparison takes as equal before == (so a nan key ends)
        self.same = False
        self.id = 0

    def advance(self) -> bool:
        got = _take(self.it)
        if len(got) == 0:
            return False
        self.value = got
        self.currkey = [self.key(got[0])]
        self.same = False
        return True

    def same_key(self) -> bool:
        """CPython's PyObject_RichCompareBool(tgtkey, currkey, Py_EQ): identity, then ==."""
        return self.same or self.tgtkey == self.currkey  # (of one item each: compared as a container does, a nan by its bits)

    def groups(self) -> Iterator[tuple[K, Iterator[T]]]:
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
    """Return a zip_longest object whose .__next__() method returns a tuple where
    the i-th element comes from the i-th iterable argument.  The .__next__()
    method continues until the longest iterable in the argument sequence
    is exhausted and then it raises StopIteration.  When the shorter iterables
    are exhausted, the fillvalue is substituted in their place.  The fillvalue
    defaults to None or can be specified by a keyword argument.

    Snakehead: two iterables of one type (see the module docstring).
    """
    ia = iter(a)
    ib = iter(b)
    adone = False
    bdone = False
    while True:
        x = fillvalue
        y = fillvalue
        if not adone:
            adone = True
            for v in ia:
                adone = False
                x = v
                break
        if not bdone:
            bdone = True
            for v in ib:
                bdone = False
                y = v
                break
        if adone and bdone:
            return
        yield (x, y)


def islice[T](iterable: Iterable[T], /, *args: int | None) -> Iterator[T]:
    """islice(iterable, stop) --> islice object
    islice(iterable, start, stop[, step]) --> islice object

    Return an iterator whose next() method returns selected values from an
    iterable.  If start is specified, will skip all preceding elements;
    otherwise, start defaults to zero.  Step defaults to one.  If
    specified as another value, step determines how many values are
    skipped between successive calls.  Works like a slice() on a list
    but returns an iterator.
    """
    # islice(iterable, stop) or islice(iterable, start, stop[, step]): the elements at those
    # positions, as a slice takes them (none of them negative).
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
    if stop is not None and (stop < 0 or not _fits(stop)):
        # CPython 3.14's messages: -1 (its internal "not given") says Stop, the rest say Indices
        if stop == -1 or not _fits(stop):
            raise ValueError("Stop argument for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
        raise ValueError("Indices for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
    first = 0 if start is None else start
    by = 1 if step is None else step
    if first < 0 or not _fits(first):
        raise ValueError("Indices for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
    if by < 1 or not _fits(by):
        raise ValueError("Step for islice() must be a positive integer or None.")
    return _islice(iter(iterable), first, -1 if stop is None else stop, by)


def _islice[T](it: Iterator[T], start: int, stop: int, step: int) -> Iterator[T]:
    # CPython's islice_next: skip to the next position, stop at stop (-1: none)
    taken = 0
    while taken < start:
        if not _advance(it):
            return
        taken += 1
    if step == 1:
        if stop == -1:
            for x in it:
                yield x
        elif taken < stop:
            for x in it:
                taken += 1
                yield x
                if taken >= stop:
                    return
        return
    at = start
    while stop == -1 or taken < stop:
        more = False
        for x in it:
            taken += 1
            old = at
            at += step
            if at < old or (stop != -1 and at > stop):
                at = stop
            yield x
            more = True
            break
        if not more:
            return
        while taken < at:
            if not _advance(it):
                return
            taken += 1


def _advance[T](it: Iterator[T]) -> bool:
    for _ in it:
        return True
    return False


def _take[T](it: Iterator[T]) -> list[T]:
    for x in it:
        return [x]
    return []


def _snk_zip_longest_mixed[A, B](a: Iterable[A], b: Iterable[B], /) -> Iterator[tuple[A | None, B | None]]:
    """zip_longest() of iterables of two types."""
    ia = iter(a)
    ib = iter(b)
    adone = False
    bdone = False
    while True:
        x: A | None = None
        y: B | None = None
        if not adone:
            ga = _take(ia)
            if len(ga) == 0:
                adone = True
            else:
                x = ga[0]
        if not bdone:
            gb = _take(ib)
            if len(gb) == 0:
                bdone = True
            else:
                y = gb[0]
        if adone and bdone:
            return
        yield (x, y)


def pairwise[T](iterable: Iterable[T], /) -> Iterator[tuple[T, T]]:
    """Return an iterator of overlapping pairs taken from the input iterator.

    s -> (s0,s1), (s1,s2), (s2, s3), ...
    """
    it = iter(iterable)
    first = _take(it)
    if len(first) == 0:
        return
    a = first[0]
    for b in it:
        yield (a, b)
        a = b


def takewhile[T](predicate: Callable[[T], bool], iterable: Iterable[T], /) -> Iterator[T]:
    """Return successive entries from an iterable as long as the predicate evaluates to true for each entry."""
    for x in iterable:
        if predicate(x):
            yield x
        else:
            break


def tee[T](iterable: Iterable[T], n: int = 2, /) -> tuple[Iterator[T], ...]:
    """Returns a tuple of n independent iterators."""
    if n < 0:
        raise ValueError("n must be >= 0")
    its: list[Iterator[T]] = []
    if n > 0:
        it = iter(iterable)
        reader = _TeeData(it).reader()
        # one that tee() gave: copies of it, which leave it where it is
        copy = _copied(it, reader)
        its.append(reader if copy is None else copy)
        for _ in range(n - 1):
            more = _copied(its[0], reader)
            if more is not None:
                its.append(more)
    return _as_tuple(*its)


def _copied[T](it: Iterator[T], like: Iterator[T]) -> Iterator[T] | None:
    """A copy of the generator `it`, or None if another function made it than `like` (the
    compiler calls the runtime's in its place)."""
    return None


class _TeeData[T]:
    """The elements tee()'s iterators have read, each kept until every iterator has it (here:
    kept; CPython frees them in links of 57)."""

    def __init__(self, it: Iterator[T]) -> None:
        self.it = it
        self.values: list[T] = []
        self.done = False
        self.running = False

    def fill(self, i: int) -> bool:
        while len(self.values) <= i and not self.done:
            if self.running:
                raise RuntimeError("cannot re-enter the tee iterator")
            self.running = True
            try:
                got = _take(self.it)
            finally:
                self.running = False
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
    """Cartesian product of input iterables.  Equivalent to nested for-loops.

    For example, product(A, B) returns the same as:  ((x,y) for x in A for y in B).
    The leftmost iterators are in the outermost for-loop, so the output tuples
    cycle in a manner similar to an odometer (with the rightmost element changing
    on every iteration).

    To compute the product of an iterable with itself, specify the number
    of repetitions with the optional repeat keyword argument. For example,
    product(A, repeat=4) means the same as product(A, A, A, A).

    product('ab', range(3)) --> ('a',0) ('a',1) ('a',2) ('b',0) ('b',1) ('b',2)
    product((0,1), (0,1), (0,1)) --> (0,0,0) (0,0,1) (0,1,0) (0,1,1) (1,0,0) ...
    """
    if _size(repeat) < 0:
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
    for p in pools:
        if not p:
            return
    n = len(pools)
    if n == 2:
        last = pools[1]
        for x in pools[0]:
            for y in last:
                yield _as_tuple(x, y)
        return
    # an odometer, the last place the fastest
    at = [0 for _ in range(n)]
    result = [p[0] for p in pools]
    while True:
        yield _as_tuple(*result)
        i = n - 1
        while i >= 0:
            pool = pools[i]
            at[i] += 1
            if at[i] < len(pool):
                result[i] = pool[at[i]]
                break
            at[i] = 0
            result[i] = pool[0]
            i -= 1
        if i < 0:
            return


def _snk_product_mixed_2[A, B](a: Iterable[A], b: Iterable[B], /) -> Iterator[tuple[A, B]]:
    """product() of iterables of several types: of two, three or four."""
    return _product_2([x for x in a], [y for y in b])


def _product_2[A, B](a: list[A], b: list[B]) -> Iterator[tuple[A, B]]:
    for x in a:
        for y in b:
            yield (x, y)


def _snk_product_mixed_3[A, B, C](a: Iterable[A], b: Iterable[B], c: Iterable[C], /) -> Iterator[tuple[A, B, C]]:
    return _product_3([x for x in a], [y for y in b], [z for z in c])


def _product_3[A, B, C](a: list[A], b: list[B], c: list[C]) -> Iterator[tuple[A, B, C]]:
    for x in a:
        for y in b:
            for z in c:
                yield (x, y, z)


def _snk_product_mixed_4[A, B, C, D](a: Iterable[A], b: Iterable[B], c: Iterable[C], d: Iterable[D], /) -> Iterator[tuple[A, B, C, D]]:
    return _product_4([x for x in a], [y for y in b], [z for z in c], [w for w in d])


def _product_4[A, B, C, D](a: list[A], b: list[B], c: list[C], d: list[D]) -> Iterator[tuple[A, B, C, D]]:
    for x in a:
        for y in b:
            for z in c:
                for w in d:
                    yield (x, y, z, w)


def permutations[T](iterable: Iterable[T], r: int | None = None) -> Iterator[tuple[T, ...]]:
    """Return successive r-length permutations of elements in the iterable.

    permutations(range(3), 2) --> (0,1), (0,2), (1,0), (1,2), (2,0), (2,1)
    """
    if r is not None:
        _size(r)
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
    result = [pool[k] for k in range(r)]
    yield _as_tuple(*result)
    if n == 0:
        return
    count = len(result)   # (r, as a length)
    last = count - 1 if count < n else n - 2   # (the last of all n places has nothing after it to change with)
    i = last
    while i >= 0:
        j = cycles[i] - 1
        if j == 0:
            moved = indices[i]
            for k in range(i, n - 1):
                indices[k] = indices[k + 1]
            indices[n - 1] = moved
            cycles[i] = n - i
            # (result's places from i on are written below, once a place is found)
            i -= 1
        else:
            cycles[i] = j
            swapped = indices[i]
            indices[i] = indices[n - j]
            indices[n - j] = swapped
            for k in range(i, count):
                result[k] = pool[indices[k]]
            yield _as_tuple(*result)
            i = last


def combinations[T](iterable: Iterable[T], r: int) -> Iterator[tuple[T, ...]]:
    """Return successive r-length combinations of elements in the iterable.

    combinations(range(4), 3) --> (0,1,2), (0,1,3), (0,2,3), (1,2,3)
    """
    if _size(r) < 0:
        raise ValueError("r must be non-negative")
    return _combinations([x for x in iterable], r)


def _combinations[T](pool: list[T], r: int) -> Iterator[tuple[T, ...]]:
    n = len(pool)
    if r > n:
        return
    indices = [i for i in range(r)]
    result = [pool[i] for i in indices]
    yield _as_tuple(*result)
    count = len(indices)   # (r, as a length)
    while True:
        found = -1
        for back in range(count):
            i = count - 1 - back
            if indices[i] != n - 1 - back:
                found = i
                break
        if found < 0:
            return
        v = indices[found] + 1
        for j in range(found, count):
            indices[j] = v
            result[j] = pool[v]
            v += 1
        yield _as_tuple(*result)


def combinations_with_replacement[T](iterable: Iterable[T], r: int) -> Iterator[tuple[T, ...]]:
    """Return successive r-length combinations of elements in the iterable allowing individual elements to have successive repeats.

    combinations_with_replacement('ABC', 2) --> ('A','A'), ('A','B'), ('A','C'), ('B','B'), ('B','C'), ('C','C')
    """
    if _size(r) < 0:
        raise ValueError("r must be non-negative")
    return _combinations_with_replacement([x for x in iterable], r)


def _combinations_with_replacement[T](pool: list[T], r: int) -> Iterator[tuple[T, ...]]:
    n = len(pool)
    if n == 0 and r > 0:
        return
    indices = [0 for _ in range(r)]
    result = [pool[0] for _ in range(r)]
    yield _as_tuple(*result)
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
            result[j] = pool[v]
        yield _as_tuple(*result)


def starmap[A, B, R](function: Callable[[A, B], R], iterable: Iterable[tuple[A, B]], /) -> Iterator[R]:
    """Return an iterator whose values are returned from the function evaluated with an argument tuple taken from the given sequence.

    Snakehead: a function of two arguments (see the module docstring).
    """
    for a, b in iterable:
        try:
            made = function(a, b)
        except StopIteration:   # (it ends the iterator, as CPython's, which is no generator)
            return
        yield made
