# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""collections for dynamic code: defaultdict, Counter, OrderedDict and ChainMap, whose keys and
values may be anything (compiler/ocaml/src/syntax/twins.ml). Each is a class that holds a dict; isinstance(x,
dict) is True of one as in CPython, which the runtime knows by the base class DictBase.

The methods of Counter, OrderedDict and ChainMap are adapted from CPython 3.14's
Lib/collections/__init__.py, which says:
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""


class DictBase:
    """What a dict subclass has of dict: the methods, on the dict held."""

    def __init__(self):
        self._snk_d = {}

    def __len__(self):
        return len(self._snk_d)

    def __iter__(self):
        return iter(self._snk_d)

    def __reversed__(self):
        return reversed(self._snk_d)

    def __contains__(self, key):
        return key in self._snk_d

    def __getitem__(self, key):
        return self._snk_d[key] if key in self._snk_d else getattr(self, "__missing__")(key)

    def __missing__(self, key) -> object:   # (a subclass may give any value)
        raise KeyError(key)

    def __setitem__(self, key, value):
        self._snk_d[key] = value

    def __delitem__(self, key):
        del self._snk_d[key]

    def __eq__(self, other):
        if isinstance(other, DictBase):
            return self._snk_d == other._snk_d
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

    def update(self, other=None, /, **kwds):
        if other is not None:
            _fill(self._snk_d, other)
        for key in kwds:
            self._snk_d[key] = kwds[key]


def _fill(d, other):
    """dict.update()'s part for its positional argument: a mapping, or (key, value) pairs"""
    if isinstance(other, DictBase):
        d.update(other._snk_d)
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
        return self._snk_d[key] if key in self._snk_d else getattr(self, "__missing__")(key)

    def __missing__(self, key):
        if self.default_factory is None:
            raise KeyError(key)
        value = self.default_factory()
        self._snk_d[key] = value
        return value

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


class OrderedDict(DictBase):
    "Dictionary that remembers insertion order"

    def __init__(self, other=None, /, **kwds):
        self._snk_d = {}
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

    def __repr__(self):
        return f"{type(self).__name__}({self._snk_d!r})" if self._snk_d else f"{type(self).__name__}()"

    def __eq__(self, other):
        if isinstance(other, OrderedDict):
            return self._snk_d == other._snk_d and list(self._snk_d) == list(other._snk_d)
        if isinstance(other, DictBase):
            return self._snk_d == other._snk_d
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
        return self._snk_d[key] if key in self._snk_d else getattr(self, "__missing__")(key)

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
        for elem, count in other._snk_d.items():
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
        for elem, count in other._snk_d.items():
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
        for elem, count in other._snk_d.items():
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
            if key in mapping:
                return mapping[key]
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
        return self._snk_merged().keys()

    def values(self):
        return [self[key] for key in self._snk_merged()]

    def items(self):
        return [(key, self[key]) for key in self._snk_merged()]

    def __repr__(self):
        return "ChainMap(" + ", ".join([repr(m) for m in self.maps]) + ")"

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
        return ChainMap(m, *self.maps)

    @property
    def parents(self):
        "New ChainMap from maps[1:]."
        return ChainMap(*self.maps[1:])

    def __setitem__(self, key, value):
        self.maps[0][key] = value

    def __delitem__(self, key):
        if key not in self.maps[0]:
            raise KeyError(f"Key not found in the first mapping: {key!r}")
        del self.maps[0][key]

    def pop(self, key, *args):
        "Remove *key* from maps[0] and return its value. Raise KeyError if *key* not in maps[0]."
        if key in self.maps[0]:
            return self.maps[0].pop(key)
        if args:
            return args[0]
        raise KeyError(f"Key not found in the first mapping: {key!r}")
