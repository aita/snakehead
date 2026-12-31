# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""itertools for dynamic code: accumulate, chain, compress, count, dropwhile, filterfalse, groupby, starmap,
takewhile and zip_longest over values of any types (compiler/ocaml/src/syntax/twins.ml); the others are
the typed module's, which take Anys as they are.

The docstrings and the shape of the loops are from CPython 3.14's Doc/library/itertools.rst and
Modules/itertoolsmodule.c. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""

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
