# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""collections for dynamic code: deque, defaultdict, Counter, OrderedDict and ChainMap, whose items, keys and
values may be anything (compiler/ocaml/src/syntax/twins.ml). Each but deque is a class that holds a dict; isinstance(x,
dict) is True of one as in CPython, which the runtime knows by the base class DictBase.

The methods of Counter, OrderedDict and ChainMap are adapted from CPython 3.14's
Lib/collections/__init__.py, which says:
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). deque is stdlib/collections.py's.
"""

import sys
from typing import Any

from snakehead.pragma import cpp


# d[key] += n, 0 where d has no key
@cpp("snakehead::dyn::bump", allocates="allocates")
def _bump(d: Any, key: Any, n: Any, /) -> None: ...


class _Nothing:
    pass


_nothing = _Nothing()   # (what no dict of the program's holds)


class DictBase:
    """What a dict subclass has of dict: the methods, on the dict held."""

    def __init__(self):
        self._snk_d = {}

    def _snk_held(self):
        return self._snk_d

    def __len__(self):
        return len(self._snk_d)

    def __iter__(self):
        return iter(self._snk_d)

    def __reversed__(self):
        return reversed(self._snk_d)

    def __contains__(self, key):
        return key in self._snk_d

    def __getitem__(self, key):
        value = self._snk_d.get(key, _nothing)
        return value if value is not _nothing else getattr(self, "__missing__")(key)

    def __missing__(self, key) -> object:   # (a subclass may give any value)
        raise KeyError(key)

    def __setitem__(self, key, value):
        self._snk_d[key] = value

    def __delitem__(self, key):
        del self._snk_d[key]

    def __eq__(self, other):
        if isinstance(other, DictBase):
            return self._snk_d == other._snk_held()
        if isinstance(other, dict):
            return self._snk_d == other
        return NotImplemented

    def keys(self):
        return self._snk_d.keys()

    def values(self):
        return self._snk_d.values()

    def items(self):
        return self._snk_d.items()

    def get(self, key, default=None):
        return self._snk_d.get(key, default)

    def setdefault(self, key, default=None):
        return self._snk_d.setdefault(key, default)

    def pop(self, key, *default):
        if default:
            return self._snk_d.pop(key, default[0])
        return self._snk_d.pop(key)

    def popitem(self):
        return self._snk_d.popitem()

    def clear(self):
        self._snk_d.clear()

    def update(self, /, *args, **kwds):
        self._snk_merge(self._snk_d, "update", args, kwds)

    def _snk_merge(self, d, what, args, kwds):
        """dict.update(*args, **kwds) and dict(*args, **kwds), into d"""
        if len(args) > 1:
            raise TypeError(f"{what} expected at most 1 argument, got {len(args)}")
        for other in args:
            _fill(d, other)
        for key in kwds:
            d[key] = kwds[key]


def _fill(d, other):
    """dict.update()'s part for its positional argument: a mapping, or (key, value) pairs"""
    if isinstance(other, DictBase):
        d.update(other._snk_held())
    else:
        d.update(other)


def _new(cls, *args):
    """cls(*args), cls the class of an object, which may be one derived from those here"""
    return cls(*args)


class defaultdict(DictBase):
    """defaultdict(default_factory=None, /, [...]) --> dict with default factory

    The default factory is called without arguments to produce
    a new value when a key is not present, in __getitem__ only.
    A defaultdict compares equal to a dict with the same items.
    All remaining arguments are treated the same as if they were
    passed to the dict constructor, including keyword arguments.
    """

    def __init__(self, default_factory=None, iterable=None, /, **kwds):
        if default_factory is not None and not callable(default_factory):
            raise TypeError("first argument must be callable or None")
        self._snk_d = {}
        self.default_factory = default_factory
        self._snk_in_repr = False
        if iterable is not None:
            _fill(self._snk_d, iterable)
        for key in kwds:
            self._snk_d[key] = kwds[key]

    def __getitem__(self, key):
        value = self._snk_d.get(key, _nothing)
        return value if value is not _nothing else getattr(self, "__missing__")(key)

    def __missing__(self, key):
        if self.default_factory is None:
            raise KeyError(key)
        # (what the factory itself has set there stays, as in CPython 3.14)
        return self._snk_d.setdefault(key, self.default_factory())

    def update(self, other=None, /, **kwds):
        self._snk_merge(self._snk_d, "update", () if other is None else (other,), kwds)

    def __repr__(self):
        if self._snk_in_repr:   # it holds itself
            return f"{type(self).__name__}({self.default_factory!r}, {{...}})"
        self._snk_in_repr = True
        try:
            return f"{type(self).__name__}({self.default_factory!r}, {self._snk_d!r})"
        finally:
            self._snk_in_repr = False

    def copy(self):
        """D.copy() -> a shallow copy of D."""
        return _new(type(self), self.default_factory, self)

    def __copy__(self):
        return self.copy()

    def __or__(self, other):
        if not isinstance(other, dict):
            return NotImplemented
        new = self.copy()
        _fill(new._snk_d, other)
        return new

    def __ror__(self, other):
        if not isinstance(other, dict):
            return NotImplemented
        new = _new(type(self), self.default_factory, other)
        new._snk_d.update(self._snk_d)
        return new

    def __ior__(self, other):
        _fill(self._snk_d, other)
        return self


class _View:
    """What keys(), values() and items() of a ChainMap or an OrderedDict give: a live view of it."""

    def __init__(self, mapping):
        self._snk_mapping = mapping

    def __len__(self):
        return len(self._snk_mapping)

    def __repr__(self):
        return f"{type(self).__name__}({self._snk_mapping!r})"

    def __contains__(self, item) -> bool:
        raise NotImplementedError

    def __iter__(self):
        return iter(self._snk_mapping)


def _is_set(x):
    name = type(x).__name__
    return isinstance(x, (set, frozenset, _SetView)) or name == "dict_keys" or name == "dict_items"


class _SetView(_View):
    """The operators of collections.abc.Set, which a view of values does not have."""

    def __le__(self, other):
        return set(self) <= set(other) if _is_set(other) else NotImplemented

    def __lt__(self, other):
        return set(self) < set(other) if _is_set(other) else NotImplemented

    def __ge__(self, other):
        return set(self) >= set(other) if _is_set(other) else NotImplemented

    def __gt__(self, other):
        return set(self) > set(other) if _is_set(other) else NotImplemented

    def __eq__(self, other):
        return set(self) == set(other) if _is_set(other) else NotImplemented

    def __and__(self, other):
        return {x for x in other if x in self}

    def __rand__(self, other):
        return {x for x in other if x in self}

    def __or__(self, other):
        return {x for xs in (self, other) for x in xs}

    def __ror__(self, other):
        return {x for xs in (self, other) for x in xs}

    def __sub__(self, other):
        theirs = set(other)
        return {x for x in self if x not in theirs}

    def __rsub__(self, other):
        return {x for x in other if x not in self}

    def __xor__(self, other):
        return (self - other) | (set(other) - self)

    def __rxor__(self, other):
        return (self - other) | (set(other) - self)

    def isdisjoint(self, other):
        "Return True if two sets have a null intersection."
        for x in other:
            if x in self:
                return False
        return True


class odict_keys(_SetView):
    """What an OrderedDict's keys() gives; its _mapping is the held dict's keys()."""

    def __contains__(self, item) -> bool:
        return item in self._snk_mapping

    def __reversed__(self):
        return reversed(self._snk_mapping)

    def __repr__(self):
        return f"{type(self).__name__}({list(self._snk_mapping)!r})"


class odict_items(odict_keys):
    pass


class odict_values(_View):
    def __contains__(self, item) -> bool:
        return item in self._snk_mapping

    def __reversed__(self):
        return reversed(self._snk_mapping)

    def __repr__(self):
        return f"odict_values({list(self._snk_mapping)!r})"


class OrderedDict(DictBase):
    "Dictionary that remembers insertion order"

    def __init__(self, other=None, /, **kwds):
        self._snk_d = {}
        self._snk_in_repr = False
        self.update(other, **kwds)

    def update(self, other=None, /, **kwds):
        """As MutableMapping's: each item set by self[key] = value, which a subclass may have of its own"""
        if type(self) is OrderedDict:
            if other is not None:
                _fill(self._snk_d, other)
            for key in kwds:
                self._snk_d[key] = kwds[key]
            return
        if isinstance(other, dict):
            for key in other:
                self[key] = other[key]
        elif other is not None:
            for key, value in other:
                self[key] = value
        for key in kwds:
            self[key] = kwds[key]

    def keys(self):
        return odict_keys(self._snk_d.keys())

    def values(self):
        return odict_values(self._snk_d.values())

    def items(self):
        return odict_items(self._snk_d.items())

    def __repr__(self):
        if self._snk_in_repr:   # it holds itself
            return "..."
        self._snk_in_repr = True
        try:
            return f"{type(self).__name__}({self._snk_d!r})" if self._snk_d else f"{type(self).__name__}()"
        finally:
            self._snk_in_repr = False

    def __eq__(self, other):
        if isinstance(other, OrderedDict):
            return self._snk_d == other._snk_held() and list(self._snk_d) == list(other._snk_held())
        if isinstance(other, DictBase):
            return self._snk_d == other._snk_held()
        if isinstance(other, dict):
            return self._snk_d == other
        return NotImplemented

    def popitem(self, last=True):
        """Remove and return a (key, value) pair from the dictionary.

        Pairs are returned in LIFO order if last is true or FIFO order if false.
        """
        if not self._snk_d:
            raise KeyError("dictionary is empty")
        if last:
            return self._snk_d.popitem()
        key = next(iter(self._snk_d))
        return (key, self._snk_d.pop(key))

    def setdefault(self, key, default=None):
        """Insert key with a value of default if key is not in the dictionary.

        Return the value for key if key is in the dictionary, else default.
        """
        if key in self._snk_d:
            return self[key]
        self[key] = default
        return default

    def move_to_end(self, key, last=True):
        """Move an existing element to the end (or beginning if last is false).

        Raise KeyError if the element does not exist.
        """
        value = self._snk_d.pop(key)
        if last:
            self._snk_d[key] = value
        else:
            rest = list(self._snk_d.items())
            self._snk_d.clear()
            self._snk_d[key] = value
            self._snk_d.update(rest)

    def copy(self):
        """od.copy() -> a shallow copy of od"""
        new = _new(type(self))
        new.update(self)
        return new

    def __copy__(self):
        return self.copy()

    def __or__(self, other):
        if not isinstance(other, dict):
            return NotImplemented
        new = self.copy()
        new.update(other)
        return new

    def __ror__(self, other):
        if not isinstance(other, dict):
            return NotImplemented
        new = _new(type(self))
        new.update(other)
        new.update(self)
        return new

    def __ior__(self, other):
        self.update(other)
        return self


def _count_of(item):
    return item[1]


class Counter(DictBase):
    """Dict subclass for counting hashable items.  Sometimes called a bag
    or multiset.  Elements are stored as dictionary keys and their counts
    are stored as dictionary values.
    """

    def __init__(self, iterable=None, /, **kwds):
        self._snk_d = {}
        self.update(iterable, **kwds)

    def __getitem__(self, key):
        value = self._snk_d.get(key, _nothing)
        return value if value is not _nothing else getattr(self, "__missing__")(key)

    # self[key] += n, which the compiler calls for it (lower/known_classes.ml, bump)
    def _snk_bump(self, key, n) -> None:
        _bump(self._snk_d, key, n)

    def __missing__(self, key) -> object:
        "The count of elements not in the Counter is zero."
        return 0   # (and it is not added)

    def __delitem__(self, elem):
        "Like dict.__delitem__() but does not raise KeyError for missing values."
        if elem in self._snk_d:
            del self._snk_d[elem]

    def total(self):
        "Sum of the counts"
        return sum(self._snk_d.values())

    def most_common(self, n=None):
        """List the n most common elements and their counts from the most
        common to the least.  If n is None, then list all element counts.
        """
        items = sorted(self._snk_d.items(), key=_count_of, reverse=True)
        return items if n is None else items[:max(n, 0)]

    def elements(self):
        """Iterator over elements repeating each as many times as its count."""
        for elem, count in self._snk_d.items():
            for _ in range(count):
                yield elem

    def update(self, iterable=None, /, **kwds):
        """Like dict.update() but add counts instead of replacing them."""
        counts = self._snk_d if type(self) is Counter else self   # (a subclass may have a __setitem__ of its own)
        if iterable is not None:
            if isinstance(iterable, dict) and not self._snk_d:
                _fill(self._snk_d, iterable)   # (values that are no numbers too)
            elif isinstance(iterable, dict):
                for elem, count in iterable.items():
                    counts[elem] = count + counts.get(elem, 0)
            else:
                if type(self) is Counter:
                    for elem in iterable:
                        _bump(counts, elem, 1)
                else:
                    for elem in iterable:
                        counts[elem] = counts.get(elem, 0) + 1
        if kwds:
            self.update(kwds)

    def subtract(self, iterable=None, /, **kwds):
        """Like dict.update() but subtracts counts instead of replacing them.
        Counts can be reduced below zero.  Both the inputs and outputs are
        allowed to contain zero and negative counts.
        """
        counts = self._snk_d if type(self) is Counter else self   # (a subclass may have a __setitem__ of its own)
        if iterable is not None:
            if isinstance(iterable, dict):
                for elem, count in iterable.items():
                    counts[elem] = counts.get(elem, 0) - count
            else:
                for elem in iterable:
                    counts[elem] = counts.get(elem, 0) - 1
        for elem in kwds:
            counts[elem] = counts.get(elem, 0) - kwds[elem]

    def copy(self):
        "Return a shallow copy."
        return _new(type(self), self)

    def __copy__(self):
        return self.copy()

    def __repr__(self):
        if not self._snk_d:
            return f"{type(self).__name__}()"
        try:
            d = dict(self.most_common())   # dict() preserves the ordering returned by most_common()
        except TypeError:
            d = self._snk_d                    # handle case where values are not orderable
        return f"{type(self).__name__}({d!r})"

    def __eq__(self, other):
        "True if all counts agree. Missing counts are treated as zero."
        if not isinstance(other, Counter):
            return DictBase.__eq__(self, other)   # (as the dict they both are, which == then asks)
        for c in (self, other):
            for e in c._snk_d:
                if self[e] != other[e]:
                    return False
        return True

    def __le__(self, other):
        "True if all counts in self are a subset of those in other."
        if not isinstance(other, Counter):
            return NotImplemented
        for c in (self, other):
            for e in c._snk_d:
                if self[e] > other[e]:
                    return False
        return True

    def __lt__(self, other):
        "True if all counts in self are a proper subset of those in other."
        if not isinstance(other, Counter):
            return NotImplemented
        return self <= other and self != other

    def __ge__(self, other):
        "True if all counts in self are a superset of those in other."
        if not isinstance(other, Counter):
            return NotImplemented
        return other <= self

    def __gt__(self, other):
        "True if all counts in self are a proper superset of those in other."
        if not isinstance(other, Counter):
            return NotImplemented
        return other <= self and self != other

    def __add__(self, other):
        """Add counts from two counters."""
        if not isinstance(other, Counter):
            return NotImplemented
        result = Counter()
        for elem, count in self._snk_d.items():
            newcount = count + other[elem]
            if newcount > 0:
                result[elem] = newcount
        for elem, count in other._snk_held().items():
            if elem not in self._snk_d and count > 0:
                result[elem] = count
        return result

    def __sub__(self, other):
        """Subtract count, but keep only results with positive counts."""
        if not isinstance(other, Counter):
            return NotImplemented
        result = Counter()
        for elem, count in self._snk_d.items():
            newcount = count - other[elem]
            if newcount > 0:
                result[elem] = newcount
        for elem, count in other._snk_held().items():
            if elem not in self._snk_d and count < 0:
                result[elem] = 0 - count
        return result

    def __or__(self, other):
        """Union is the maximum of value in either of the input counters."""
        if not isinstance(other, Counter):
            return NotImplemented
        result = Counter()
        for elem, count in self._snk_d.items():
            other_count = other[elem]
            newcount = other_count if count < other_count else count
            if newcount > 0:
                result[elem] = newcount
        for elem, count in other._snk_held().items():
            if elem not in self._snk_d and count > 0:
                result[elem] = count
        return result

    def __and__(self, other):
        """Intersection is the minimum of corresponding counts."""
        if not isinstance(other, Counter):
            return NotImplemented
        result = Counter()
        for elem, count in self._snk_d.items():
            other_count = other[elem]
            newcount = count if count < other_count else other_count
            if newcount > 0:
                result[elem] = newcount
        return result

    def __pos__(self):
        "Adds an empty counter, effectively stripping negative and zero counts"
        result = Counter()
        for elem, count in self._snk_d.items():
            if count > 0:
                result[elem] = count
        return result

    def __neg__(self):
        """Subtracts from an empty counter.  Strips positive and zero counts,
        and flips the sign on negative counts.
        """
        result = Counter()
        for elem, count in self._snk_d.items():
            if count < 0:
                result[elem] = 0 - count
        return result

    def _keep_positive(self):
        """Internal method to strip elements with a negative or zero count"""
        for elem in [e for e, count in self._snk_d.items() if not count > 0]:
            del self._snk_d[elem]
        return self

    def __iadd__(self, other):
        "Inplace add from another counter, keeping only positive counts."
        for elem, count in other.items():
            self[elem] += count
        return self._keep_positive()

    def __isub__(self, other):
        "Inplace subtract counter, but keep only results with positive counts."
        for elem, count in other.items():
            self[elem] -= count
        return self._keep_positive()

    def __ior__(self, other):
        "Inplace union is the maximum of value from either counter."
        for elem, other_count in other.items():
            count = self[elem]
            if other_count > count:
                self[elem] = other_count
        return self._keep_positive()

    def __iand__(self, other):
        "Inplace intersection is the minimum of corresponding counts."
        for elem, count in list(self._snk_d.items()):
            other_count = other[elem]
            if other_count < count:
                self[elem] = other_count
        return self._keep_positive()


def _items_of(mapping):
    for key in mapping:
        yield (key, mapping[key])


def _values_of(mapping):
    for key in mapping:
        yield mapping[key]


class KeysView(_SetView):
    def __contains__(self, key):
        return key in self._snk_mapping


class ItemsView(_SetView):
    def __contains__(self, item):
        key, value = item
        try:
            v = self._snk_mapping[key]
        except KeyError:
            return False
        return v is value or v == value

    def __iter__(self):
        return _items_of(self._snk_mapping)


class ValuesView(_View):
    def __contains__(self, value):
        for key in self._snk_mapping:
            v = self._snk_mapping[key]
            if v is value or v == value:
                return True
        return False

    def __iter__(self):
        return _values_of(self._snk_mapping)


class ChainMap:
    """A ChainMap groups multiple dicts (or other mappings) together
    to create a single, updateable view.

    Lookups search the underlying mappings successively until a key is found.
    In contrast, writes, updates, and deletions only operate on the first
    mapping.
    """

    def __init__(self, *maps):
        self.maps = list(maps) or [{}]

    def __getitem__(self, key):
        for mapping in self.maps:
            try:
                return mapping[key]   # (not `key in mapping`: a defaultdict makes one)
            except KeyError:
                pass
        return getattr(self, "__missing__")(key)

    def __missing__(self, key) -> object:   # (a subclass may give any value)
        raise KeyError(key)

    def get(self, key, default=None):
        return self[key] if key in self else default

    def _snk_merged(self):
        d = {}
        for mapping in reversed(self.maps):
            for key in mapping:
                d[key] = None
        return d

    def __len__(self):
        return len(self._snk_merged())

    def __iter__(self):
        return iter(self._snk_merged())

    def __contains__(self, key):
        for mapping in self.maps:
            if key in mapping:
                return True
        return False

    def __bool__(self):
        return any([len(m) > 0 for m in self.maps])

    def keys(self):
        return KeysView(self)

    def values(self):
        return ValuesView(self)

    def items(self):
        return ItemsView(self)

    def __repr__(self):
        return type(self).__name__ + "(" + ", ".join([repr(m) for m in self.maps]) + ")"

    def __eq__(self, other):
        if isinstance(other, ChainMap):
            return dict(self.items()) == dict(other.items())
        if isinstance(other, dict):
            return dict(self.items()) == other
        return NotImplemented

    def new_child(self, m=None, **kwargs):
        """New ChainMap with a new map followed by all previous maps.
        If no map is provided, an empty dict is used.
        """
        if m is None:
            m = kwargs
        elif kwargs:
            m.update(kwargs)
        return type(self)(m, *self.maps)

    @classmethod
    def fromkeys(cls, iterable, value=None, /):
        "Create a new ChainMap with keys from iterable and values set to value."
        return cls(dict.fromkeys(iterable, value))

    def copy(self):
        "New ChainMap or subclass with a new copy of maps[0] and refs to maps[1:]"
        return type(self)(self.maps[0].copy(), *self.maps[1:])

    def __copy__(self):
        return self.copy()

    @property
    def parents(self):
        "New ChainMap from maps[1:]."
        return type(self)(*self.maps[1:])

    def __setitem__(self, key, value):
        self.maps[0][key] = value

    def __delitem__(self, key):
        if key not in self.maps[0]:
            raise KeyError(f"Key not found in the first mapping: {key!r}")
        del self.maps[0][key]

    def popitem(self):
        "Remove and return an item pair from maps[0]. Raise KeyError is maps[0] is empty."
        try:
            return self.maps[0].popitem()
        except KeyError:
            raise KeyError("No keys found in the first mapping.")

    def pop(self, key, *args):
        "Remove *key* from maps[0] and return its value. Raise KeyError if *key* not in maps[0]."
        try:
            return self.maps[0].pop(key, *args)
        except KeyError:
            raise KeyError(f"Key not found in the first mapping: {key!r}")

    def clear(self):
        "Clear maps[0], leaving maps[1:] intact."
        self.maps[0].clear()

    def setdefault(self, key, default=None):
        "D.setdefault(k[,d]) -> D.get(k,d), also set D[k]=d if k not in D"
        try:
            return self[key]
        except KeyError:
            self[key] = default
        return default

    def update(self, other=(), /, **kwds):
        """D.update([E, ]**F) -> None.  Update D from mapping/iterable E and F."""
        if hasattr(other, "keys"):
            for key in other.keys():
                self[key] = other[key]
        else:
            for key, value in other:
                self[key] = value
        for key, value in kwds.items():
            self[key] = value

    def __ior__(self, other):
        self.maps[0].update(other)
        return self

    def __or__(self, other):
        if not isinstance(other, (dict, ChainMap)):
            return NotImplemented
        m = self.copy()
        m.maps[0].update(other)
        return m

    def __ror__(self, other):
        if not isinstance(other, (dict, ChainMap)):
            return NotImplemented
        m = dict(other)
        for child in reversed(self.maps):
            m.update(child)
        return type(self)(m)


def _size(n):
    """n, which a C integer holds (a Py_ssize_t)"""
    if not -sys.maxsize - 1 <= n <= sys.maxsize:
        raise OverflowError("Python int too large to convert to C ssize_t")
    return n


def _place(i):
    """i, an index of a deque"""
    if not isinstance(i, int):
        raise TypeError(f"sequence index must be integer, not '{type(i).__name__}'")
    return i


def _bad_index(i):
    fits = -sys.maxsize - 1 <= i <= sys.maxsize
    return IndexError("deque index out of range" if fits else "cannot fit 'int' into an index-sized integer")


def _deque_items(d, state):
    i = 0
    while True:
        if d._snk_state != state:
            raise RuntimeError("deque mutated during iteration")
        if i >= len(d):
            return
        yield d[i]
        i += 1


def _deque_items_reversed(d, state):
    i = len(d)
    while True:
        if i == 0:   # (looked at before the state, unlike _deque_items, as CPython's does)
            return
        if d._snk_state != state:
            raise RuntimeError("deque mutated during iteration")
        i -= 1
        yield d[i]


def _move(a, b, n):
    """Pop n items of a, one after another, onto b."""
    for _ in range(n):
        b.append(a.pop())


class deque:
    """A list-like sequence optimized for data accesses near its endpoints."""

    # The items are _left's, last first, and then _right's in order: an end is the end of a list.
    # An end whose list is empty takes half of the other's (_fill_left, _fill_right), so that a
    # push and a pop at either end cost O(1) amortised, and neither list ever holds an item the
    # deque does not. _state counts the changes, as CPython's does: an iterator raises when it
    # is not the one it began with.

    def __init__(self, iterable=None, maxlen=None):
        if maxlen is not None:
            if not isinstance(maxlen, int):
                raise TypeError("an integer is required")
            if _size(maxlen) < 0:
                raise ValueError("maxlen must be non-negative")
        self._snk_left = []
        self._snk_right = []
        self._snk_limit: int = -1 if maxlen is None else maxlen
        self._snk_state: int = 0
        self._snk_in_repr = False
        if iterable is not None:
            self.extend(iterable)

    @property
    def maxlen(self):
        """maximum size of a deque or None if unbounded"""
        return None if self._snk_limit < 0 else self._snk_limit

    def _snk_fill_left(self):
        """Move the first half of _right (one item at least) to _left, which is empty."""
        n = (len(self._snk_right) + 1) // 2
        for i in range(n - 1, -1, -1):
            self._snk_left.append(self._snk_right[i])
        del self._snk_right[:n]

    def _snk_fill_right(self):
        """Move the last half of _left (one item at least) to _right, which is empty."""
        n = (len(self._snk_left) + 1) // 2
        for i in range(n - 1, -1, -1):
            self._snk_right.append(self._snk_left[i])
        del self._snk_left[:n]

    def append(self, x, /):
        """Add an element to the right side of the deque."""
        self._snk_right.append(x)
        self._snk_state += 1
        if self._snk_limit >= 0 and len(self) > self._snk_limit:
            self.popleft()

    def appendleft(self, x, /):
        """Add an element to the left side of the deque."""
        self._snk_left.append(x)
        self._snk_state += 1
        if self._snk_limit >= 0 and len(self) > self._snk_limit:
            self.pop()

    def pop(self):
        """Remove and return the rightmost element."""
        if not self._snk_right:
            if not self._snk_left:
                raise IndexError("pop from an empty deque")
            self._snk_fill_right()
        self._snk_state += 1
        return self._snk_right.pop()

    def popleft(self):
        """Remove and return the leftmost element."""
        if not self._snk_left:
            if not self._snk_right:
                raise IndexError("pop from an empty deque")
            self._snk_fill_left()
        self._snk_state += 1
        return self._snk_left.pop()

    def extend(self, iterable, /):
        """Extend the right side of the deque with elements from the iterable."""
        for x in self._snk_items() if iterable is self else iterable:
            self.append(x)

    def extendleft(self, iterable, /):
        """Extend the left side of the deque with elements from the iterable."""
        for x in self._snk_items() if iterable is self else iterable:
            self.appendleft(x)

    def _snk_items(self):
        items = self._snk_left[::-1]
        items.extend(self._snk_right)
        return items

    def __len__(self):
        return len(self._snk_left) + len(self._snk_right)

    def __iter__(self):
        return _deque_items(self, self._snk_state)

    def __reversed__(self):
        """Return a reverse iterator over the deque."""
        return _deque_items_reversed(self, self._snk_state)

    def __getitem__(self, i, /):
        n = len(self._snk_left)
        i = _place(i)
        if i < 0:
            i += n + len(self._snk_right)
        if i < 0 or i >= n + len(self._snk_right):
            raise _bad_index(i)
        if i < n:
            return self._snk_left[n - 1 - i]
        return self._snk_right[i - n]

    def __setitem__(self, i, x, /):
        n = len(self._snk_left)
        i = _place(i)
        if i < 0:
            i += n + len(self._snk_right)
        if i < 0 or i >= n + len(self._snk_right):
            raise _bad_index(i)
        if i < n:
            self._snk_left[n - 1 - i] = x
        else:
            self._snk_right[i - n] = x

    def __delitem__(self, i, /):
        n = len(self._snk_left)
        i = _place(i)
        if i < 0:
            i += n + len(self._snk_right)
        if i < 0 or i >= n + len(self._snk_right):
            raise _bad_index(i)
        if i < n:
            del self._snk_left[n - 1 - i]
        else:
            del self._snk_right[i - n]
        self._snk_state += 1

    def __contains__(self, x, /):
        state = self._snk_state
        for i in range(len(self)):
            item = (self[i],)
            found = x in item
            if self._snk_state != state:
                raise RuntimeError("deque mutated during iteration")
            if found:
                return True
        return False

    def __repr__(self):
        if self._snk_in_repr:   # it holds itself, as an item whose repr shows it
            return "[...]"
        self._snk_in_repr = True
        try:
            if self._snk_limit < 0:
                return f"{type(self).__name__}({self._snk_items()!r})"
            return f"{type(self).__name__}({self._snk_items()!r}, maxlen={self._snk_limit})"
        finally:
            self._snk_in_repr = False

    def clear(self):
        """Remove all elements from the deque."""
        if len(self) == 0:
            return
        self._snk_left.clear()
        self._snk_right.clear()
        self._snk_state += 1

    def copy(self):
        """Return a shallow copy of a deque."""
        return _new(type(self), self._snk_items(), self.maxlen)

    def __copy__(self):
        """Return a shallow copy of a deque."""
        return self.copy()

    def reverse(self):
        """Reverse *IN PLACE*."""
        self._snk_left, self._snk_right = self._snk_right, self._snk_left

    def rotate(self, n=1, /):
        """Rotate the deque n steps to the right.  If n is negative, rotates left."""
        size = len(self)
        _size(n)
        if size <= 1:
            return
        n %= size
        right = n <= size // 2
        if not right:
            n = size - n
        while n > 0:   # as many items at a time as one end's list has
            if right:
                if not self._snk_right:
                    self._snk_fill_right()
                k = min(n, len(self._snk_right))
                _move(self._snk_right, self._snk_left, k)
            else:
                if not self._snk_left:
                    self._snk_fill_left()
                k = min(n, len(self._snk_left))
                _move(self._snk_left, self._snk_right, k)
            n -= k
        self._snk_state += 1

    def insert(self, i, x, /):
        """Insert value before index."""
        _size(i)
        n = len(self._snk_left)
        size = n + len(self._snk_right)
        if size == self._snk_limit:
            raise IndexError("deque already at its maximum size")
        if i < 0:
            i = max(i + size, 0)
        elif i > size:
            i = size
        if i <= n:
            self._snk_left.insert(n - i, x)
        else:
            self._snk_right.insert(i - n, x)
        self._snk_state += 1

    def count(self, x, /):
        """Return number of occurrences of value."""
        state = self._snk_state
        n = 0
        for i in range(len(self)):
            item = (self[i],)
            if x in item:
                n += 1
            if self._snk_state != state:
                raise RuntimeError("deque mutated during iteration")
        return n

    def index(self, x, start=0, stop=None, /):
        """Return first index of value.

        Raises ValueError if the value is not present.
        """
        size = len(self)
        if start < 0:
            start = max(start + size, 0)
        end = size if stop is None else stop
        if end < 0:
            end += size
        state = self._snk_state
        for i in range(start, min(end, size)):
            item = (self[i],)
            found = x in item
            if self._snk_state != state:
                raise RuntimeError("deque mutated during iteration")
            if found:
                return i
        raise ValueError("deque.index(x): x not in deque")

    def remove(self, value, /):
        """Remove first occurrence of value."""
        state = self._snk_state
        for i in range(len(self)):
            item = (self[i],)
            found = value in item
            if self._snk_state != state:
                raise IndexError("deque mutated during iteration")
            if found:
                del self[i]
                return
        raise ValueError("deque.remove(x): x not in deque")

    def __iadd__(self, value, /):
        self.extend(value)
        return self

    def __add__(self, value, /):
        if not isinstance(value, deque):
            raise TypeError(f'can only concatenate deque (not "{type(value).__name__}") to deque')
        d = self.copy()
        for x in value._snk_items():
            d.append(x)
        return d

    def __mul__(self, value, /):
        d = self.copy()
        d *= value
        return d

    def __rmul__(self, value, /):
        return self * value

    def __imul__(self, value, /):
        if value <= 0:
            self.clear()
            return self
        items = self._snk_items()
        for _ in range(value - 1):
            for x in items:
                self.append(x)
        return self

    def __eq__(self, other):
        if not isinstance(other, deque):
            return NotImplemented
        return self._snk_items() == other._snk_items()

    def __lt__(self, other):
        return self._snk_items() < other._snk_items() if isinstance(other, deque) else NotImplemented

    def __le__(self, other):
        return self._snk_items() <= other._snk_items() if isinstance(other, deque) else NotImplemented

    def __gt__(self, other):
        return self._snk_items() > other._snk_items() if isinstance(other, deque) else NotImplemented

    def __ge__(self, other):
        return self._snk_items() >= other._snk_items() if isinstance(other, deque) else NotImplemented
