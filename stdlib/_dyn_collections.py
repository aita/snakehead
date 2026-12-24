# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""collections for dynamic code: defaultdict, Counter, OrderedDict and ChainMap, whose keys and
values may be anything (compiler/lib/syntax/twins.ml). Each is a class that holds a dict; isinstance(x,
dict) is True of one as in CPython, which the runtime knows by the base class DictBase.

The methods of Counter, OrderedDict and ChainMap are adapted from CPython 3.14's
Lib/collections/__init__.py, which says:
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""


class DictBase:
    """What a dict subclass has of dict: the methods, on the dict held."""

    def __init__(self):
        self._d = {}

    def __len__(self):
        return len(self._d)

    def __iter__(self):
        return iter(self._d)

    def __reversed__(self):
        return reversed(self._d)

    def __contains__(self, key):
        return key in self._d

    def __getitem__(self, key):
        return self._d[key] if key in self._d else getattr(self, "__missing__")(key)

    def __missing__(self, key) -> object:   # (a subclass may give any value)
        raise KeyError(key)

    def __setitem__(self, key, value):
        self._d[key] = value

    def __delitem__(self, key):
        del self._d[key]

    def __eq__(self, other):
        if isinstance(other, DictBase):
            return self._d == other._d
        if isinstance(other, dict):
            return self._d == other
        return NotImplemented

    def keys(self):
        return self._d.keys()

    def values(self):
        return self._d.values()

    def items(self):
        return self._d.items()

    def get(self, key, default=None):
        return self._d.get(key, default)

    def setdefault(self, key, default=None):
        return self._d.setdefault(key, default)

    def pop(self, key, *default):
        if default:
            return self._d.pop(key, default[0])
        return self._d.pop(key)

    def popitem(self):
        return self._d.popitem()

    def clear(self):
        self._d.clear()

    def update(self, other=None, /, **kwds):
        if other is not None:
            _fill(self._d, other)
        for key in kwds:
            self._d[key] = kwds[key]


def _fill(d, other):
    """dict.update()'s part for its positional argument: a mapping, or (key, value) pairs"""
    if isinstance(other, DictBase):
        d.update(other._d)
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
        self._d = {}
        self.default_factory = default_factory
        self._in_repr = False
        if iterable is not None:
            _fill(self._d, iterable)
        for key in kwds:
            self._d[key] = kwds[key]

    def __getitem__(self, key):
        return self._d[key] if key in self._d else getattr(self, "__missing__")(key)

    def __missing__(self, key):
        if self.default_factory is None:
            raise KeyError(key)
        value = self.default_factory()
        self._d[key] = value
        return value

    def __repr__(self):
        if self._in_repr:   # it holds itself
            return f"{type(self).__name__}({self.default_factory!r}, {{...}})"
        self._in_repr = True
        try:
            return f"{type(self).__name__}({self.default_factory!r}, {self._d!r})"
        finally:
            self._in_repr = False

    def copy(self):
        """D.copy() -> a shallow copy of D."""
        return _new(type(self), self.default_factory, self)

    def __copy__(self):
        return self.copy()

    def __or__(self, other):
        if not isinstance(other, dict):
            return NotImplemented
        new = self.copy()
        _fill(new._d, other)
        return new

    def __ror__(self, other):
        if not isinstance(other, dict):
            return NotImplemented
        new = _new(type(self), self.default_factory, other)
        new._d.update(self._d)
        return new

    def __ior__(self, other):
        _fill(self._d, other)
        return self


class OrderedDict(DictBase):
    "Dictionary that remembers insertion order"

    def __init__(self, other=None, /, **kwds):
        self._d = {}
        self.update(other, **kwds)

    def update(self, other=None, /, **kwds):
        """As MutableMapping's: each item set by self[key] = value, which a subclass may have of its own"""
        if type(self) is OrderedDict:
            if other is not None:
                _fill(self._d, other)
            for key in kwds:
                self._d[key] = kwds[key]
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
        return f"{type(self).__name__}({self._d!r})" if self._d else f"{type(self).__name__}()"

    def __eq__(self, other):
        if isinstance(other, OrderedDict):
            return self._d == other._d and list(self._d) == list(other._d)
        if isinstance(other, DictBase):
            return self._d == other._d
        if isinstance(other, dict):
            return self._d == other
        return NotImplemented

    def popitem(self, last=True):
        """Remove and return a (key, value) pair from the dictionary.

        Pairs are returned in LIFO order if last is true or FIFO order if false.
        """
        if not self._d:
            raise KeyError("dictionary is empty")
        if last:
            return self._d.popitem()
        key = next(iter(self._d))
        return (key, self._d.pop(key))

    def setdefault(self, key, default=None):
        """Insert key with a value of default if key is not in the dictionary.

        Return the value for key if key is in the dictionary, else default.
        """
        if key in self._d:
            return self[key]
        self[key] = default
        return default

    def move_to_end(self, key, last=True):
        """Move an existing element to the end (or beginning if last is false).

        Raise KeyError if the element does not exist.
        """
        value = self._d.pop(key)
        if last:
            self._d[key] = value
        else:
            rest = list(self._d.items())
            self._d.clear()
            self._d[key] = value
            self._d.update(rest)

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
        self._d = {}
        self.update(iterable, **kwds)

    def __getitem__(self, key):
        return self._d[key] if key in self._d else getattr(self, "__missing__")(key)

    def __missing__(self, key) -> object:
        "The count of elements not in the Counter is zero."
        return 0   # (and it is not added)

    def __delitem__(self, elem):
        "Like dict.__delitem__() but does not raise KeyError for missing values."
        if elem in self._d:
            del self._d[elem]

    def total(self):
        "Sum of the counts"
        return sum(self._d.values())

    def most_common(self, n=None):
        """List the n most common elements and their counts from the most
        common to the least.  If n is None, then list all element counts.
        """
        items = sorted(self._d.items(), key=_count_of, reverse=True)
        return items if n is None else items[:max(n, 0)]

    def elements(self):
        """Iterator over elements repeating each as many times as its count."""
        for elem, count in self._d.items():
            for _ in range(count):
                yield elem

    def update(self, iterable=None, /, **kwds):
        """Like dict.update() but add counts instead of replacing them."""
        counts = self._d if type(self) is Counter else self   # (a subclass may have a __setitem__ of its own)
        if iterable is not None:
            if isinstance(iterable, dict) and not self._d:
                _fill(self._d, iterable)   # (values that are no numbers too)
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
        counts = self._d if type(self) is Counter else self   # (a subclass may have a __setitem__ of its own)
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
        if not self._d:
            return f"{type(self).__name__}()"
        try:
            d = dict(self.most_common())   # dict() preserves the ordering returned by most_common()
        except TypeError:
            d = self._d                    # handle case where values are not orderable
        return f"{type(self).__name__}({d!r})"

    def __eq__(self, other):
        "True if all counts agree. Missing counts are treated as zero."
        if not isinstance(other, Counter):
            return DictBase.__eq__(self, other)   # (as the dict they both are, which == then asks)
        for c in (self, other):
            for e in c._d:
                if self[e] != other[e]:
                    return False
        return True

    def __le__(self, other):
        "True if all counts in self are a subset of those in other."
        if not isinstance(other, Counter):
            return NotImplemented
        for c in (self, other):
            for e in c._d:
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
        for elem, count in self._d.items():
            newcount = count + other[elem]
            if newcount > 0:
                result[elem] = newcount
        for elem, count in other._d.items():
            if elem not in self._d and count > 0:
                result[elem] = count
        return result

    def __sub__(self, other):
        """Subtract count, but keep only results with positive counts."""
        if not isinstance(other, Counter):
            return NotImplemented
        result = Counter()
        for elem, count in self._d.items():
            newcount = count - other[elem]
            if newcount > 0:
                result[elem] = newcount
        for elem, count in other._d.items():
            if elem not in self._d and count < 0:
                result[elem] = 0 - count
        return result

    def __or__(self, other):
        """Union is the maximum of value in either of the input counters."""
        if not isinstance(other, Counter):
            return NotImplemented
        result = Counter()
        for elem, count in self._d.items():
            other_count = other[elem]
            newcount = other_count if count < other_count else count
            if newcount > 0:
                result[elem] = newcount
        for elem, count in other._d.items():
            if elem not in self._d and count > 0:
                result[elem] = count
        return result

    def __and__(self, other):
        """Intersection is the minimum of corresponding counts."""
        if not isinstance(other, Counter):
            return NotImplemented
        result = Counter()
        for elem, count in self._d.items():
            other_count = other[elem]
            newcount = count if count < other_count else other_count
            if newcount > 0:
                result[elem] = newcount
        return result

    def __pos__(self):
        "Adds an empty counter, effectively stripping negative and zero counts"
        result = Counter()
        for elem, count in self._d.items():
            if count > 0:
                result[elem] = count
        return result

    def __neg__(self):
        """Subtracts from an empty counter.  Strips positive and zero counts,
        and flips the sign on negative counts.
        """
        result = Counter()
        for elem, count in self._d.items():
            if count < 0:
                result[elem] = 0 - count
        return result

    def _keep_positive(self):
        """Internal method to strip elements with a negative or zero count"""
        for elem in [e for e, count in self._d.items() if not count > 0]:
            del self._d[elem]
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
        for elem, count in list(self._d.items()):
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

    def _merged(self):
        d = {}
        for mapping in reversed(self.maps):
            for key in mapping:
                d[key] = None
        return d

    def __len__(self):
        return len(self._merged())

    def __iter__(self):
        return iter(self._merged())

    def __contains__(self, key):
        for mapping in self.maps:
            if key in mapping:
                return True
        return False

    def __bool__(self):
        return any([len(m) > 0 for m in self.maps])

    def keys(self):
        return self._merged().keys()

    def values(self):
        return [self[key] for key in self._merged()]

    def items(self):
        return [(key, self[key]) for key in self._merged()]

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


class NamedTupleBase:
    """The base of a NamedTuple and of what namedtuple() makes (Dynamic.named_tuples): a tuple of its
    fields, which `_fields` names. isinstance(p, tuple) is True of one, which the runtime knows by this
    class, and its fields cannot be set."""

    _fields = ()

    def _values(self):
        return tuple([getattr(self, name) for name in self._fields])

    def __len__(self):
        return len(self._fields)

    def __iter__(self):
        return iter(self._values())

    def __getitem__(self, i):
        return self._values()[i]

    def __contains__(self, value):
        return value in self._values()

    def __repr__(self):
        return type(self).__name__ + "(" + ", ".join([f"{name}={getattr(self, name)!r}" for name in self._fields]) + ")"

    def __hash__(self):
        return hash(self._values())

    def __eq__(self, other):
        if not isinstance(other, tuple):
            return NotImplemented
        return self._values() == tuple(other)

    def __lt__(self, other):
        if not isinstance(other, tuple):
            return NotImplemented
        return self._values() < tuple(other)

    def __le__(self, other):
        if not isinstance(other, tuple):
            return NotImplemented
        return self._values() <= tuple(other)

    def __gt__(self, other):
        if not isinstance(other, tuple):
            return NotImplemented
        return self._values() > tuple(other)

    def __ge__(self, other):
        if not isinstance(other, tuple):
            return NotImplemented
        return self._values() >= tuple(other)

    def __add__(self, other):
        if not isinstance(other, tuple):
            return NotImplemented
        return self._values() + tuple(other)

    def __radd__(self, other):
        if not isinstance(other, tuple):
            return NotImplemented
        return tuple(other) + self._values()

    def __mul__(self, n):
        return self._values() * n

    def __rmul__(self, n):
        return self._values() * n

    def index(self, value, *where):
        return self._values().index(value, *where)

    def count(self, value):
        return self._values().count(value)

    @classmethod
    def _make(cls, iterable):
        "Make a new object from a sequence or iterable"
        made = cls
        return made(*iterable)

    def _asdict(self):
        "Return a new dict which maps field names to their values."
        return {name: getattr(self, name) for name in self._fields}

    def _replace(self, /, **kwds):
        "Return a new object replacing specified fields with new values"
        values = self._asdict()
        for name in kwds:
            if name not in values:
                raise TypeError(f"Got unexpected field names: {[k for k in kwds if k not in values]!r}")
            values[name] = kwds[name]
        cls = type(self)
        return cls(**values)

    def __copy__(self):
        return self
