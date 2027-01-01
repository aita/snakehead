# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""itertools for dynamic code: accumulate, chain, compress, count, cycle, dropwhile, filterfalse, groupby, islice,
pairwise, product, repeat, starmap, takewhile, tee and zip_longest over values of any types (compiler/ocaml/src/syntax/twins.ml); the others are
the typed module's, which take Anys as they are.

Each is a class, as in CPython: what it is over is asked for its iterator when it is made, and an exception of it or of a function
leaves the object as it was, so that the next next() goes on, where a generator would be over.

The docstrings and what each __next__ does are from CPython 3.14's Doc/library/itertools.rst and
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


class accumulate:
    """Return series of accumulated sums (or other binary function results)."""

    def __init__(self, iterable, func=None, *, initial=None):
        self._snk_it = iter(iterable)
        self._snk_func = func
        self._snk_total = _missing
        self._snk_initial = initial

    def __iter__(self):
        return self

    def __next__(self):
        total = self._snk_total
        if total is _missing:
            if self._snk_initial is not None:
                self._snk_total = self._snk_initial
            else:
                self._snk_total = next(self._snk_it)
            return self._snk_total
        for element in self._snk_it:
            func = self._snk_func
            self._snk_total = total = total + element if func is None else func(total, element)
            return total
        raise StopIteration


class chain:
    """Return a chain object whose .__next__() method returns elements from the
    first iterable until it is exhausted, then elements from the next
    iterable, until all of the iterables are exhausted.
    """

    def __init__(self, *iterables):
        self._snk_items = _chain(iterables)
        self._snk_source = iter(iterables) if self._snk_items is None else None
        self._snk_active = None

    @staticmethod
    def from_iterable(iterable, /):
        """Alternative chain() constructor taking a single iterable argument that evaluates lazily."""
        c = chain()
        c._snk_items = _chain(iterable)
        if c._snk_items is None:
            c._snk_source = iter(iterable)
        return c

    def __iter__(self):
        return self if self._snk_items is None else self._snk_items   # (the runtime's own, which goes on where this does)

    def __next__(self):
        if self._snk_items is not None:
            return next(self._snk_items)
        while True:
            active = self._snk_active
            if active is None:
                source = self._snk_source
                self._snk_source = _nothing   # (an error of the iterables' own ends it)
                self._snk_active = active = iter(next(source))
                self._snk_source = source
            for element in active:
                return element
            self._snk_active = None


_nothing = iter(())


def _number(x):
    return not (x is None or isinstance(x, (str, bytes, bytearray, list, tuple, dict, set, frozenset)))


class count:
    """Return a count object whose .__next__() method returns consecutive values."""

    def __init__(self, start=0, step=1):
        if not _number(start) or not _number(step):
            raise TypeError("a number is required")
        self._snk_now = start
        self._snk_step = step

    def __iter__(self):
        return self

    def __next__(self):
        now = self._snk_now
        self._snk_now = now + self._snk_step
        return now

    def __repr__(self):
        if isinstance(self._snk_step, int) and self._snk_step == 1:
            return f"count({self._snk_now!r})"
        return f"count({self._snk_now!r}, {self._snk_step!r})"


class cycle:
    """Return elements from the iterable until it is exhausted. Then repeat the sequence indefinitely."""

    def __init__(self, iterable, /):
        self._snk_it = iter(iterable)
        self._snk_saved = []
        self._snk_index = -1

    def __iter__(self):
        return self

    def __next__(self):
        saved = self._snk_saved
        if self._snk_index < 0:
            for element in self._snk_it:
                saved.append(element)
                return element
            if not saved:
                raise StopIteration
            self._snk_index = 0
        i = self._snk_index
        self._snk_index = i + 1 if i + 1 < len(saved) else 0
        return saved[i]


class compress:
    """Return data elements corresponding to true selector elements."""

    def __init__(self, data, selectors):
        self._snk_data = iter(data)
        self._snk_selectors = iter(selectors)

    def __iter__(self):
        return self

    def __next__(self):
        while True:
            element = next(self._snk_data)
            if next(self._snk_selectors):
                return element


class takewhile:
    """Return successive entries from an iterable as long as the predicate evaluates to true for each entry."""

    def __init__(self, predicate, iterable, /):
        self._snk_predicate = predicate
        self._snk_it = iter(iterable)
        self._snk_stop = False

    def __iter__(self):
        return self

    def __next__(self):
        if not self._snk_stop:
            for element in self._snk_it:
                if self._snk_predicate(element):
                    return element
                self._snk_stop = True
                break
        raise StopIteration


class dropwhile:
    """Drop items from the iterable while predicate(item) is true, afterwards return every element until the iterable
    is exhausted."""

    def __init__(self, predicate, iterable, /):
        self._snk_predicate = predicate
        self._snk_it = iter(iterable)
        self._snk_start = False

    def __iter__(self):
        return self

    def __next__(self):
        for element in self._snk_it:
            if self._snk_start:
                return element
            if not self._snk_predicate(element):
                self._snk_start = True
                return element
        raise StopIteration


class filterfalse:
    """Return those items of iterable for which function(item) is false. If function is None, return the items that
    are false."""

    def __init__(self, function, iterable, /):
        self._snk_function = function
        self._snk_it = iter(iterable)

    def __iter__(self):
        return self

    def __next__(self):
        function = self._snk_function
        for element in self._snk_it:
            if not (element if function is None else function(element)):
                return element
        raise StopIteration


class groupby:
    """make an iterator that returns consecutive keys and groups from the iterable

      iterable
        Elements to divide into groups according to the key function.
      key
        A function for computing the group category for each element.
        If the key function is not specified or is None, the element itself
        is used for grouping.
    """

    def __init__(self, iterable, key=None):
        self._snk_it = iter(iterable)
        self._snk_key = key
        self._snk_target = _missing
        self._snk_now = _missing
        self._snk_value = _missing
        self._snk_group = None

    def __iter__(self):
        return self

    def _snk_step(self):
        value = next(self._snk_it)
        self._snk_now = value if self._snk_key is None else self._snk_key(value)
        self._snk_value = value

    def __next__(self):
        self._snk_group = None
        # (`in` a tuple: one object equals itself; the group's key is asked first)
        while self._snk_now is _missing or (self._snk_target is not _missing and self._snk_now in (self._snk_target,)):
            self._snk_step()
        self._snk_target = self._snk_now
        self._snk_group = group = _grouper(self, self._snk_target)
        return (self._snk_now, group)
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


class _grouper:

    def __init__(self, parent, target):
        self._snk_parent = parent
        self._snk_target = target

    def __iter__(self):
        return self

    def __next__(self):
        parent = self._snk_parent
        if parent._snk_group is not self:
            raise StopIteration
        if parent._snk_value is _missing:
            parent._snk_step()
        if parent._snk_now not in (self._snk_target,):
            raise StopIteration
        value = parent._snk_value
        if value is _missing:   # (the comparison took it)
            raise StopIteration
        parent._snk_value = _missing
        return value


class starmap:
    """Return an iterator whose values are returned from the function evaluated with an argument tuple taken from the given sequence."""

    def __init__(self, function, iterable, /):
        self._snk_items = _starmap(function, iterable)
        self._snk_function = function
        self._snk_it = iter(iterable) if self._snk_items is None else None

    def __iter__(self):
        return self if self._snk_items is None else self._snk_items   # (the runtime's own, which goes on where this does)

    def __next__(self):
        if self._snk_items is not None:
            return next(self._snk_items)
        args = next(self._snk_it)
        return self._snk_function(*args)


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


class zip_longest:
    """Return a zip_longest object whose .__next__() method returns a tuple where
    the i-th element comes from the i-th iterable argument, until all the iterables are exhausted.
    """

    def __init__(self, *iterables, fillvalue=None):
        self._snk_items = _zip_longest(iterables, fillvalue)
        self._snk_its = [iter(it) for it in iterables] if self._snk_items is None else None
        self._snk_live = len(iterables)
        self._snk_fill = fillvalue

    def __iter__(self):
        return self if self._snk_items is None else self._snk_items   # (the runtime's own, which goes on where this does)

    def __next__(self):
        if self._snk_items is not None:
            return next(self._snk_items)
        live = self._snk_live
        if live == 0:
            raise StopIteration
        self._snk_live = 0   # (an exception of an iterable ends it)
        its = self._snk_its
        values = []
        for i in range(len(its)):
            it = its[i]
            value = self._snk_fill
            if it is not None:
                value = next(it, _missing)
                if value is _missing:
                    live -= 1
                    if live == 0:
                        raise StopIteration
                    its[i] = None
                    value = self._snk_fill
            values.append(value)
        self._snk_live = live
        return tuple(values)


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
