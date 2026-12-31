# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""itertools for dynamic code: accumulate, chain, compress, count, cycle, dropwhile, filterfalse, groupby, islice,
pairwise, product, repeat, starmap, takewhile, tee and zip_longest over values of any types (compiler/ocaml/src/syntax/twins.ml); the others are
the typed module's, which take Anys as they are.

The docstrings and the shape of the loops are from CPython 3.14's Doc/library/itertools.rst and
Modules/itertoolsmodule.c. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""

import sys
from typing import Any

from snakehead.pragma import cpp

_missing = object()


# The runtime's own iterators; None on the register VM, where the generators below do it
@cpp("snakehead::dyn::starmap_of", allocates="allocates")
def _starmap(function: Any, iterable: Any, /) -> Any: ...


@cpp("snakehead::dyn::chain_of", allocates="allocates")
def _chain(iterables: Any, /) -> Any: ...


@cpp("snakehead::dyn::zip_longest_of", allocates="allocates")
def _zip_longest(iterables: Any, fillvalue: Any, /) -> Any: ...


def _size(x) -> int:
    """x as a position from 0 to sys.maxsize; -1 for what is none"""
    if not isinstance(x, int):
        if not hasattr(x, "__index__"):
            return -1
        try:
            x = x.__index__()
        except Exception:
            return -1
    n: int = x
    return n if -sys.maxsize <= n <= sys.maxsize else -1


def accumulate(iterable, func=None, *, initial=None):
    """Return series of accumulated sums (or other binary function results)."""
    it = iter(iterable)
    total = initial
    if initial is None:
        total = next(it, _missing)
        if total is _missing:
            return
    yield total
    for element in it:
        total = total + element if func is None else func(total, element)
        yield total


class chain:
    """Return a chain object whose .__next__() method returns elements from the
    first iterable until it is exhausted, then elements from the next
    iterable, until all of the iterables are exhausted.
    """

    def __init__(self, *iterables):
        self._snk_items = _chain(iterables) or _chained(iterables)

    @staticmethod
    def from_iterable(iterable):
        """Alternative chain() constructor taking a single iterable argument that evaluates lazily."""
        c = chain()
        c._snk_items = _chain(iterable) or _chained(iterable)
        return c

    def __iter__(self):
        return self

    def __next__(self):
        return next(self._snk_items)


def _chained(iterables):
    for it in iterables:
        for element in it:
            yield element


def count(start=0, step=1):
    """Return a count object whose .__next__() method returns consecutive values."""
    n = start
    while True:
        yield n
        n += step


def compress(data, selectors):
    """Return data elements corresponding to true selector elements."""
    for element, selected in zip(data, selectors):
        if selected:
            yield element


def takewhile(predicate, iterable, /):
    """Return successive entries from an iterable as long as the predicate evaluates to true for each entry."""
    for element in iterable:
        if not predicate(element):
            break
        yield element


def dropwhile(predicate, iterable, /):
    """Drop items from the iterable while predicate(item) is true, afterwards return every element until the iterable
    is exhausted."""
    it = iter(iterable)
    for element in it:
        if not predicate(element):
            yield element
            break
    for element in it:
        yield element


def filterfalse(function, iterable, /):
    """Return those items of iterable for which function(item) is false. If function is None, return the items that
    are false."""
    for element in iterable:
        if not (element if function is None else function(element)):
            yield element


class _Groups:
    def __init__(self, it, key):
        self.it = it
        self.key = key
        self.value = None
        self.fresh = False   # value is an element that no group handed out
        self.now = _missing
        self.target = _missing
        # target is now's own object, no element read since: equal before == is asked (so a nan key ends)
        self.same = False
        self.id = 0

    def advance(self):
        value = next(self.it, _missing)
        if value is _missing:
            return False
        self.value = value
        self.fresh = True
        self.now = value if self.key is None else self.key(value)
        self.same = False
        return True

    def in_group(self):
        return self.same or self.now in (self.target,)   # (one object equals itself, and a nan one of its bits)


def _grouper(g, id):
    # CPython's _grouper_next: an old group stops before it reads an element
    while g.id == id:
        if not g.fresh and not g.advance():
            return
        if not g.in_group():
            return
        g.fresh = False
        yield g.value


def groupby(iterable, key=None):
    """make an iterator that returns consecutive keys and groups from the iterable

      iterable
        Elements to divide into groups according to the key function.
      key
        A function for computing the group category for each element.
        If the key function is not specified or is None, the element itself
        is used for grouping.
    """
    g = _Groups(iter(iterable), key)
    while True:
        g.id += 1
        # the rest of the group before is passed over (before the first element there is no target)
        while g.now is _missing or (g.target is not _missing and g.in_group()):
            if not g.advance():
                return
        g.target = g.now
        g.same = True
        yield (g.target, _grouper(g, g.id))


def islice(iterable, /, *args):
    """islice(iterable, stop) --> islice object
    islice(iterable, start, stop[, step]) --> islice object

    Return an iterator whose next() method returns selected values from an
    iterable.  If start is specified, will skip all preceding elements;
    otherwise, start defaults to zero.  Step defaults to one.  If
    specified as another value, step determines how many values are
    skipped between successive calls.  Works like a slice() on a list
    but returns an iterator.
    """
    count = len(args)
    if count < 1:
        raise TypeError("islice expected at least 2 arguments, got 1")
    if count > 3:
        raise TypeError(f"islice expected at most 4 arguments, got {count + 1}")
    first = 0 if count == 1 or args[0] is None else _size(args[0])
    last = args[0] if count == 1 else args[1]
    stop = -1 if last is None else _size(last)
    if stop == -1 and last is not None:
        raise ValueError("Stop argument for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
    if first < 0 or stop < -1:
        raise ValueError("Indices for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
    step = 1 if count < 3 or args[2] is None else _size(args[2])
    if step < 1:
        raise ValueError("Step for islice() must be a positive integer or None.")
    return _islice(iter(iterable), first, stop, step)


def _islice(it, start: int, stop: int, step: int):
    # CPython's islice_next: skip to the next position, stop at stop (-1: none)
    taken = 0
    at = start
    while True:
        while taken < at:
            if next(it, _missing) is _missing:
                return
            taken += 1
        if stop != -1 and taken >= stop:
            return
        found = next(it, _missing)
        if found is _missing:
            return
        taken += 1
        at += step
        if stop != -1 and at > stop:
            at = stop
        yield found


def starmap(function, iterable, /):
    """Return an iterator whose values are returned from the function evaluated with an argument tuple taken from the given sequence."""
    return _starmap(function, iterable) or _starred(function, iterable)


def _starred(function, iterable):
    for args in iterable:
        try:
            value = function(*args)
        except StopIteration:
            return
        yield value


class _Read:
    """The elements that tee()'s iterators have read (kept; CPython frees them in links of 57)."""

    def __init__(self, it):
        self.it = it
        self.values = []
        self.done = False
        self.running = False

    def fill(self, i: int) -> bool:
        if i < len(self.values):
            return True
        if self.done:
            return False
        if self.running:
            raise RuntimeError("cannot re-enter the tee iterator")
        self.running = True
        try:
            value = next(self.it, _missing)
        finally:
            self.running = False
        if value is _missing:
            self.done = True
            return False
        self.values.append(value)
        return True


class _tee:
    """Iterator wrapped to make it copyable."""

    def __init__(self, iterable):
        it = iter(iterable)
        if isinstance(it, _tee):
            self._snk_read = it._snk_read
            self._snk_at = it._snk_at
        else:
            self._snk_read = _Read(it)
            self._snk_at = 0

    def __iter__(self):
        return self

    def __next__(self):
        read = self._snk_read
        at = self._snk_at
        if not read.fill(at):
            raise StopIteration
        self._snk_at = at + 1
        return read.values[at]

    def __copy__(self):
        "Returns an independent iterator."
        return _tee(self)


def tee(iterable, n=2, /):
    """Returns a tuple of n independent iterators."""
    if not isinstance(n, int):
        if not hasattr(n, "__index__"):
            raise TypeError(f"'{type(n).__name__}' object cannot be interpreted as an integer")
        n = n.__index__()
    if n < 0:
        raise ValueError("n must be >= 0")
    if n == 0:
        return ()
    first = _tee(iterable)
    return tuple([first] + [_tee(first) for _ in range(n - 1)])


def zip_longest(*iterables, fillvalue=None):
    """Return a zip_longest object whose .__next__() method returns a tuple where
    the i-th element comes from the i-th iterable argument, until all the iterables are exhausted.
    """
    return _zip_longest(iterables, fillvalue) or _longest([iter(it) for it in iterables], fillvalue)


def _longest(its, fillvalue):
    if len(its) == 2:   # (the most asked for)
        a, b = its
        while True:
            x = next(a, _missing)
            if x is _missing:
                for y in b:
                    yield (fillvalue, y)
                return
            y = next(b, _missing)
            if y is _missing:
                yield (x, fillvalue)
                for x in a:
                    yield (x, fillvalue)
                return
            yield (x, y)
    live = len(its)
    over = [False] * live
    while live:
        values = []
        for i in range(len(its)):
            value = fillvalue
            if not over[i]:
                value = next(its[i], _missing)
                if value is _missing:
                    over[i] = True
                    live -= 1
                    value = fillvalue
            values.append(value)
        if live:
            yield tuple(values)


def cycle(iterable, /):
    """Return elements from the iterable until it is exhausted. Then repeat the sequence indefinitely."""
    saved = []
    for element in iterable:
        yield element
        saved.append(element)
    while saved:
        for element in saved:
            yield element


def repeat(object, times=None):
    """repeat(object [,times]) -> create an iterator which returns the object
    for the specified number of times.  If not specified, returns the object
    endlessly."""
    if times is None:
        while True:
            yield object
    if not -sys.maxsize - 1 <= times <= sys.maxsize:
        raise OverflowError("Python int too large to convert to C ssize_t")
    for _ in range(times):
        yield object


def _pairs(iterator):
    a = next(iterator, _pairs)
    if a is _pairs:
        return
    for b in iterator:
        yield a, b
        a = b


def pairwise(iterable, /):
    """Return an iterator of overlapping pairs taken from the input iterator."""
    return _pairs(iter(iterable))


def _products(pools):
    result = [[]]
    for pool in pools[:-1]:
        result = [x + [y] for x in result for y in pool]
    for x in result:
        for y in pools[-1]:
            yield tuple(x + [y])


def product(*iterables, repeat=1):
    """Cartesian product of input iterables.  Equivalent to nested for-loops."""
    if repeat < 0:
        raise ValueError("repeat argument cannot be negative")
    pools = [tuple(pool) for pool in iterables] * repeat
    if not pools:
        return iter([()])
    return _products(pools)
