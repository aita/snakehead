# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""itertools for dynamic code: accumulate, chain, groupby, starmap and zip_longest over values of any types,
and the iterators that read what they are given only as far as they are read themselves (islice, tee, takewhile,
...): compiler/ocaml/src/syntax/twins.ml. The others are the typed module's, which is given the values of an
iterable as a list, read before the call.

The docstrings and the shape of the loops are from CPython 3.14's Doc/library/itertools.rst and
Modules/itertoolsmodule.c. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""

import sys

_missing = object()


def _index(x):
    """operator.index(x), or None where x has none."""
    if isinstance(x, int):
        return x
    return x.__index__() if hasattr(x, "__index__") else None


def _count(x):
    """A number argument, as C code reads it."""
    n = _index(x)
    if n is None:
        raise TypeError(f"'{type(x).__name__}' object cannot be interpreted as an integer")
    return n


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
        self._snk_items = _chained(iterables)

    @staticmethod
    def from_iterable(iterable):
        """Alternative chain() constructor taking a single iterable argument that evaluates lazily."""
        c = chain()
        c._snk_items = _chained(iterable)
        return c

    def __iter__(self):
        return self

    def __next__(self):
        return next(self._snk_items)


def _chained(iterables):
    for it in iterables:
        for element in it:
            yield element


class _Groups:
    def __init__(self, it, key):
        self.it = it
        self.key = key
        self.value = None
        self.now = None
        self.target = None
        # target is now's own object, no element read since: equal before == is asked (so a nan key ends)
        self.same = False
        self.id = 0
        self.more = True

    def advance(self):
        value = next(self.it, _missing)
        if value is _missing:
            self.more = False
        else:
            self.value = value
            self.now = value if self.key is None else self.key(value)
            self.same = False

    def in_group(self):
        return self.more and (self.same or self.now in (self.target,))   # (one object equals itself, and a nan one of its bits)


def _grouper(g, id):
    while g.id == id and g.in_group():
        yield g.value
        g.advance()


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
    g.advance()
    while g.more:
        g.id += 1
        g.target = g.now
        g.same = True
        yield (g.target, _grouper(g, g.id))
        while g.in_group():
            g.advance()


def starmap(function, iterable, /):
    """Return an iterator whose values are returned from the function evaluated with an argument tuple taken from the given sequence."""
    for args in iterable:
        yield function(*args)


def zip_longest(*iterables, fillvalue=None):
    """Return a zip_longest object whose .__next__() method returns a tuple where
    the i-th element comes from the i-th iterable argument, until all the iterables are exhausted.
    """
    its = [iter(it) for it in iterables]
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


def _position(x, otherwise):
    """An argument of islice: 0 to sys.maxsize, -1 for another value, `otherwise` for None."""
    if x is None:
        return otherwise
    n = _index(x)
    return n if n is not None and 0 <= n <= sys.maxsize else -1


class islice:
    """islice(iterable, stop) --> islice object
    islice(iterable, start, stop[, step]) --> islice object

    Return an iterator whose next() method returns selected values from an
    iterable.  If start is specified, will skip all preceding elements;
    otherwise, start defaults to zero.  Step defaults to one.  If
    specified as another value, step determines how many values are
    skipped between successive calls.  Works like a slice() on a list
    but returns an iterator.
    """

    def __init__(self, iterable, /, *args):
        n = len(args)
        if n < 1:
            raise TypeError("islice expected at least 2 arguments, got 1")
        if n > 3:
            raise TypeError(f"islice expected at most 4 arguments, got {n + 1}")
        given = args[0] if n == 1 else args[1]
        stop = _position(given, sys.maxsize)
        self._snk_ends = given is not None
        # CPython's texts: its own -1 ("not given") and what is no index say Stop, the others Indices
        number = None if given is None else _index(given)
        if stop < 0 and (number is None or number == -1 or number > sys.maxsize or number < -sys.maxsize - 1):
            raise ValueError("Stop argument for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
        start = _position(None if n == 1 else args[0], 0)
        if start < 0 or stop < 0:
            raise ValueError("Indices for islice() must be None or an integer: 0 <= x <= sys.maxsize.")
        step = _position(args[2] if n == 3 else None, 1)
        if step < 1:
            raise ValueError("Step for islice() must be a positive integer or None.")
        self._snk_it = iter(iterable)
        self._snk_next = start
        self._snk_stop = stop
        self._snk_step = step
        self._snk_taken = 0
        self._snk_done = False

    def __iter__(self):
        return self

    def __next__(self):
        if self._snk_done:
            raise StopIteration
        while self._snk_taken < self._snk_next:
            if next(self._snk_it, _missing) is _missing:
                self._snk_done = True
                raise StopIteration
            self._snk_taken += 1
        if self._snk_ends and self._snk_taken >= self._snk_stop:
            self._snk_done = True
            raise StopIteration
        value = next(self._snk_it, _missing)
        if value is _missing:
            self._snk_done = True
            raise StopIteration
        self._snk_taken += 1
        self._snk_next += self._snk_step
        if self._snk_ends and self._snk_next > self._snk_stop:
            self._snk_next = self._snk_stop
        return value


class takewhile:
    """Return successive entries from an iterable as long as the predicate evaluates to true for each entry."""

    def __init__(self, predicate, iterable, /):
        self._snk_predicate = predicate
        self._snk_it = iter(iterable)
        self._snk_done = False

    def __iter__(self):
        return self

    def __next__(self):
        if self._snk_done:
            raise StopIteration
        value = next(self._snk_it, _missing)
        if value is _missing:
            raise StopIteration
        predicate = self._snk_predicate
        if predicate(value):
            return value
        self._snk_done = True
        raise StopIteration


class dropwhile:
    """Drop items from the iterable while predicate(item) is true.

    Afterwards, return every element until the iterable is exhausted.
    """

    def __init__(self, predicate, iterable, /):
        self._snk_predicate = predicate
        self._snk_it = iter(iterable)
        self._snk_begun = False

    def __iter__(self):
        return self

    def __next__(self):
        predicate = self._snk_predicate
        while True:
            value = next(self._snk_it, _missing)
            if value is _missing:
                raise StopIteration
            if self._snk_begun:
                return value
            if not predicate(value):
                self._snk_begun = True
                return value


class filterfalse:
    """Return those items of iterable for which function(item) is false.

    If function is None, return the items that are false.
    """

    def __init__(self, function, iterable, /):
        self._snk_function = function
        self._snk_it = iter(iterable)

    def __iter__(self):
        return self

    def __next__(self):
        function = self._snk_function
        while True:
            value = next(self._snk_it, _missing)
            if value is _missing:
                raise StopIteration
            if not (value if function is None else function(value)):
                return value


class compress:
    """Return data elements corresponding to true selector elements.

    Forms a shorter iterator from selected data elements using the selectors to
    choose the data elements.
    """

    def __init__(self, data, selectors):
        self._snk_data = iter(data)
        self._snk_selectors = iter(selectors)

    def __iter__(self):
        return self

    def __next__(self):
        while True:
            value = next(self._snk_data, _missing)
            if value is _missing:
                raise StopIteration
            selector = next(self._snk_selectors, _missing)
            if selector is _missing:
                raise StopIteration
            if selector:
                return value


class cycle:
    """Return elements from the iterable until it is exhausted. Then repeat the sequence indefinitely."""

    def __init__(self, iterable, /):
        self._snk_it = iter(iterable)
        self._snk_saved = []
        self._snk_at = -1

    def __iter__(self):
        return self

    def __next__(self):
        if self._snk_at < 0:
            value = next(self._snk_it, _missing)
            if value is not _missing:
                self._snk_saved.append(value)
                return value
            if not self._snk_saved:
                raise StopIteration
            self._snk_at = 0
        value = self._snk_saved[self._snk_at]
        self._snk_at = (self._snk_at + 1) % len(self._snk_saved)
        return value


class pairwise:
    """Return an iterator of overlapping pairs taken from the input iterator.

    s -> (s0,s1), (s1,s2), (s2, s3), ...
    """

    def __init__(self, iterable, /):
        self._snk_it = iter(iterable)
        self._snk_old = _missing

    def __iter__(self):
        return self

    def __next__(self):
        if self._snk_old is _missing:
            self._snk_old = next(self._snk_it, _missing)
            if self._snk_old is _missing:
                raise StopIteration
        value = next(self._snk_it, _missing)
        if value is _missing:
            raise StopIteration
        old = self._snk_old
        self._snk_old = value
        return (old, value)


class batched:
    """Batch data into tuples of length n. The last batch may be shorter than n.

    Loops over the input iterable and accumulates data into tuples up to
    size n.  The input is consumed lazily, just enough to fill a batch.
    The result is yielded as soon as a batch is full or when the input
    iterable is exhausted.

        >>> for batch in batched('ABCDEFG', 3):
        ...     print(batch)
        ...
        ('A', 'B', 'C')
        ('D', 'E', 'F')
        ('G',)

    If "strict" is True, raises a ValueError if the final batch is shorter
    than n.
    """

    def __init__(self, iterable, n, *, strict=False):
        self._snk_n = _count(n)
        if self._snk_n < 1:
            raise ValueError("n must be at least one")
        self._snk_it = iter(iterable)
        self._snk_strict = bool(strict)
        self._snk_done = False

    def __iter__(self):
        return self

    def __next__(self):
        if self._snk_done:
            raise StopIteration
        values = []
        while len(values) < self._snk_n:
            value = next(self._snk_it, _missing)
            if value is _missing:
                self._snk_done = True
                if not values:
                    raise StopIteration
                if self._snk_strict:
                    raise ValueError("batched(): incomplete batch")
                break
            values.append(value)
        return tuple(values)


class _Source:
    """What the iterators of one tee() read from."""

    def __init__(self, it):
        self.it = it
        self.running = False


class _Link:
    """A value one of them has read and the link after it, None before it is read: a value lives until all have it."""

    def __init__(self):
        self.value = None
        self.after = None


class _tee:
    """Iterator wrapped to make it copyable."""

    def __init__(self, iterable, /):
        self._snk_source = _Source(iter(iterable))
        self._snk_link = _Link()

    def __copy__(self):
        """Returns an independent iterator."""
        return _copied(self)

    def __iter__(self):
        return self

    def __next__(self):
        link = self._snk_link
        if link.after is None:
            source = self._snk_source
            if source.running:
                raise RuntimeError("cannot re-enter the tee iterator")
            source.running = True
            try:
                value = next(source.it, _missing)
            finally:
                source.running = False
            if value is _missing:
                raise StopIteration
            link.value = value
            link.after = _Link()
        self._snk_link = link.after
        return link.value


def _copied(t):
    other = _tee(())
    other._snk_source = t._snk_source
    other._snk_link = t._snk_link
    return other


def tee(iterable, n=2, /):
    """Returns a tuple of n independent iterators."""
    n = _count(n)
    if n < 0:
        raise ValueError("n must be >= 0")
    if n == 0:
        return ()
    it = iter(iterable)
    first = _copied(it) if isinstance(it, _tee) else _tee(it)
    return tuple([first] + [_copied(first) for _ in range(n - 1)])
