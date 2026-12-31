# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""itertools for dynamic code: accumulate, chain, compress, count, cycle, dropwhile, filterfalse, groupby, starmap,
takewhile and zip_longest over values of any types (compiler/ocaml/src/syntax/twins.ml); the others are
the typed module's, which take Anys as they are.

Each is a class, as in CPython: what it is over is asked for its iterator when it is made, and an exception of it or of a function
leaves the object as it was, so that the next next() goes on, where a generator would be over.

The docstrings and what each __next__ does are from CPython 3.14's Doc/library/itertools.rst and
Modules/itertoolsmodule.c. Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""

_missing = object()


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
        self._snk_source = iter(iterables)
        self._snk_active = None

    @staticmethod
    def from_iterable(iterable, /):
        """Alternative chain() constructor taking a single iterable argument that evaluates lazily."""
        c = chain()
        c._snk_source = iter(iterable)
        return c

    def __iter__(self):
        return self

    def __next__(self):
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
        self._snk_function = function
        self._snk_it = iter(iterable)

    def __iter__(self):
        return self

    def __next__(self):
        args = next(self._snk_it)
        return self._snk_function(*args)


class zip_longest:
    """Return a zip_longest object whose .__next__() method returns a tuple where
    the i-th element comes from the i-th iterable argument, until all the iterables are exhausted.
    """

    def __init__(self, *iterables, fillvalue=None):
        self._snk_its = [iter(it) for it in iterables]
        self._snk_live = len(iterables)
        self._snk_fill = fillvalue

    def __iter__(self):
        return self

    def __next__(self):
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
