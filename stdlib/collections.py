# SPDX-License-Identifier: MIT AND PSF-2.0
"""collections: deque, defaultdict, Counter, OrderedDict and ChainMap.

`collections.abc` is the compiler's own (its names are types), not a submodule of this one.

defaultdict, Counter and OrderedDict are dicts in CPython; here each is a class that holds one
(deriving from dict, and overloads of methods, are not supported yet), so none is accepted where a
dict[K, V] is expected: write dict(d). What a dict has and the class does not define is called on
the dict it holds. Every type is typeshed's or narrower. Not yet: deque's < <= > >= (they need an
order of T), namedtuple (typing.NamedTuple is supported), UserDict, UserList, UserString,
fromkeys(), a mapping and keywords in one call, and a class of the program's deriving from one of
these.

A ChainMap is of dicts. get(k, d) is a V | None, pop() takes no default, update() takes one dict,
and the KeyError of del and pop() does not name the key (a K has no repr there).

OrderedDict (its linked list), ChainMap and Counter, and the public docstrings, are adapted from CPython
3.14's Lib/collections/__init__.py (the docstrings of what CPython writes in C from
Modules/_collectionsmodule.c and Objects/odictobject.c). Copyright (c) 2001 Python Software
Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest of CPython's
LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; a dict held
instead of derived from; an iterable and a mapping told apart by the compiler (_mapping); links
with None at the ends instead of a root and weak references, and the C version's check of changes
while iterating; most_common(n) by a sort, without heapq; Counter's __eq__ and orders as loops.
deque is written here: two lists, not CPython's blocks.
"""

import sys
from collections.abc import Callable, Iterable, Iterator

# (the odict_ views are not in CPython's __all__: a program that calls keys(), values() or items()
# names them, which only names in __all__ allow)
__all__ = ["ChainMap", "Counter", "OrderedDict", "chainmap_items", "chainmap_keys", "chainmap_values", "defaultdict", "deque",
           "odict_items", "odict_keys", "odict_values"]


def _size(n: int) -> int:
    """n, which a C integer holds (a Py_ssize_t)"""
    if not -sys.maxsize - 1 <= n <= sys.maxsize:
        raise OverflowError("Python int too large to convert to C ssize_t")
    return n


def _bad_index(i: int) -> IndexError:
    fits = -sys.maxsize - 1 <= i <= sys.maxsize
    return IndexError("deque index out of range" if fits else "cannot fit 'int' into an index-sized integer")


def _deque_items[T](d: "deque[T]", state: int) -> Iterator[T]:
    i = 0
    while True:
        if d._state != state:
            raise RuntimeError("deque mutated during iteration")
        if i >= len(d):
            return
        yield d[i]
        i += 1


def _deque_items_reversed[T](d: "deque[T]", state: int) -> Iterator[T]:
    i = len(d)
    while True:
        if i == 0:   # (looked at before the state, unlike _deque_items, as CPython's does)
            return
        if d._state != state:
            raise RuntimeError("deque mutated during iteration")
        i -= 1
        yield d[i]


def _move[T](a: list[T], b: list[T], n: int) -> None:
    """Pop n items of a, one after another, onto b."""
    for _ in range(n):
        b.append(a.pop())


class deque[T]:
    """A list-like sequence optimized for data accesses near its endpoints."""

    # The items are _left's, last first, and then _right's in order: an end is the end of a list.
    # An end whose list is empty takes half of the other's (_fill_left, _fill_right), so that a
    # push and a pop at either end cost O(1) amortised, and neither list ever holds an item the
    # deque does not. _state counts the changes, as CPython's does: an iterator raises when it
    # is not the one it began with.

    def __init__(self, iterable: Iterable[T] | None = None, maxlen: int | None = None) -> None:
        if maxlen is not None and _size(maxlen) < 0:
            raise ValueError("maxlen must be non-negative")
        self._left: list[T] = []
        self._right: list[T] = []
        self._limit = -1 if maxlen is None else maxlen
        self._state = 0
        self._in_repr = False
        if iterable is not None:
            self.extend(iterable)

    @property
    def maxlen(self) -> int | None:
        """maximum size of a deque or None if unbounded"""
        return None if self._limit < 0 else self._limit

    def _fill_left(self) -> None:
        """Move the first half of _right (one item at least) to _left, which is empty."""
        n = (len(self._right) + 1) // 2
        for i in range(n - 1, -1, -1):
            self._left.append(self._right[i])
        del self._right[:n]

    def _fill_right(self) -> None:
        """Move the last half of _left (one item at least) to _right, which is empty."""
        n = (len(self._left) + 1) // 2
        for i in range(n - 1, -1, -1):
            self._right.append(self._left[i])
        del self._left[:n]

    def append(self, x: T, /) -> None:
        """Add an element to the right side of the deque."""
        self._right.append(x)
        self._state += 1
        if self._limit >= 0 and len(self) > self._limit:
            self.popleft()

    def appendleft(self, x: T, /) -> None:
        """Add an element to the left side of the deque."""
        self._left.append(x)
        self._state += 1
        if self._limit >= 0 and len(self) > self._limit:
            self.pop()

    def pop(self) -> T:
        """Remove and return the rightmost element."""
        if not self._right:
            if not self._left:
                raise IndexError("pop from an empty deque")
            self._fill_right()
        self._state += 1
        return self._right.pop()

    def popleft(self) -> T:
        """Remove and return the leftmost element."""
        if not self._left:
            if not self._right:
                raise IndexError("pop from an empty deque")
            self._fill_left()
        self._state += 1
        return self._left.pop()

    def extend(self, iterable: Iterable[T], /) -> None:
        """Extend the right side of the deque with elements from the iterable."""
        for x in iterable:
            self.append(x)

    def extendleft(self, iterable: Iterable[T], /) -> None:
        """Extend the left side of the deque with elements from the iterable."""
        for x in iterable:
            self.appendleft(x)

    def _items(self) -> list[T]:
        items = self._left[::-1]
        items.extend(self._right)
        return items

    def __len__(self) -> int:
        return len(self._left) + len(self._right)

    def __iter__(self) -> Iterator[T]:
        return _deque_items(self, self._state)

    def _iter_of(self, other: "deque[T]") -> Iterator[T]:
        # extend(), extendleft() and += given a deque: this one's own items are those it has now
        # (the compiler calls it for the argument)
        return iter(self._items()) if other is self else iter(other)

    def __reversed__(self) -> Iterator[T]:
        """Return a reverse iterator over the deque."""
        return _deque_items_reversed(self, self._state)

    def __getitem__(self, i: int, /) -> T:
        n = len(self._left)
        if i < 0:
            i += n + len(self._right)
        if i < 0 or i >= n + len(self._right):
            raise _bad_index(i)
        if i < n:
            return self._left[n - 1 - i]
        return self._right[i - n]

    def __setitem__(self, i: int, x: T, /) -> None:
        n = len(self._left)
        if i < 0:
            i += n + len(self._right)
        if i < 0 or i >= n + len(self._right):
            raise _bad_index(i)
        if i < n:
            self._left[n - 1 - i] = x
        else:
            self._right[i - n] = x

    def __delitem__(self, i: int, /) -> None:
        n = len(self._left)
        if i < 0:
            i += n + len(self._right)
        if i < 0 or i >= n + len(self._right):
            raise _bad_index(i)
        if i < n:
            del self._left[n - 1 - i]
        else:
            del self._right[i - n]
        self._state += 1

    def __contains__(self, x: T, /) -> bool:
        state = self._state
        for i in range(len(self)):
            item = (self[i],)
            found = x in item
            if self._state != state:
                raise RuntimeError("deque mutated during iteration")
            if found:
                return True
        return False

    def __repr__(self) -> str:
        if self._in_repr:   # it holds itself, as an item whose repr shows it
            return "[...]"
        self._in_repr = True
        try:
            if self._limit < 0:
                return f"deque({self._items()!r})"
            return f"deque({self._items()!r}, maxlen={self._limit})"
        finally:
            self._in_repr = False

    def clear(self) -> None:
        """Remove all elements from the deque."""
        if len(self) == 0:
            return
        self._left.clear()
        self._right.clear()
        self._state += 1

    def copy(self) -> "deque[T]":
        """Return a shallow copy of a deque."""
        return deque(self._items(), self.maxlen)

    def __copy__(self) -> "deque[T]":
        """Return a shallow copy of a deque."""
        return self.copy()

    def reverse(self) -> None:
        """Reverse *IN PLACE*."""
        self._left, self._right = self._right, self._left

    def rotate(self, n: int = 1, /) -> None:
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
                if not self._right:
                    self._fill_right()
                k = min(n, len(self._right))
                _move(self._right, self._left, k)
            else:
                if not self._left:
                    self._fill_left()
                k = min(n, len(self._left))
                _move(self._left, self._right, k)
            n -= k
        self._state += 1

    def insert(self, i: int, x: T, /) -> None:
        """Insert value before index."""
        _size(i)
        n = len(self._left)
        size = n + len(self._right)
        if size == self._limit:
            raise IndexError("deque already at its maximum size")
        if i < 0:
            i = max(i + size, 0)
        elif i > size:
            i = size
        if i <= n:
            self._left.insert(n - i, x)
        else:
            self._right.insert(i - n, x)
        self._state += 1

    def count(self, x: T, /) -> int:
        """Return number of occurrences of value."""
        state = self._state
        n = 0
        for i in range(len(self)):
            item = (self[i],)
            if x in item:
                n += 1
            if self._state != state:
                raise RuntimeError("deque mutated during iteration")
        return n

    def index(self, x: T, start: int = 0, stop: int | None = None, /) -> int:
        """Return first index of value.

        Raises ValueError if the value is not present.
        """
        size = len(self)
        if start < 0:
            start = max(start + size, 0)
        end = size if stop is None else stop
        if end < 0:
            end += size
        state = self._state
        for i in range(start, min(end, size)):
            item = (self[i],)
            found = x in item
            if self._state != state:
                raise RuntimeError("deque mutated during iteration")
            if found:
                return i
        raise ValueError("deque.index(x): x not in deque")

    def remove(self, value: T, /) -> None:
        """Remove first occurrence of value."""
        state = self._state
        for i in range(len(self)):
            item = (self[i],)
            found = value in item
            if self._state != state:
                raise IndexError("deque mutated during iteration")
            if found:
                del self[i]
                return
        raise ValueError("deque.remove(x): x not in deque")

    def __iadd__(self, value: Iterable[T], /) -> "deque[T]":
        self.extend(value)
        return self

    def __add__(self, value: "deque[T]", /) -> "deque[T]":
        d = self.copy()
        for x in value._items():
            d.append(x)
        return d

    def __mul__(self, value: int, /) -> "deque[T]":
        d = self.copy()
        d *= value
        return d

    def __imul__(self, value: int, /) -> "deque[T]":
        if value <= 0:
            self.clear()
            return self
        items = self._items()
        for _ in range(value - 1):
            for x in items:
                self.append(x)
        return self

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, deque):
            return NotImplemented
        return self._items() == other._items()


class defaultdict[K, V]:
    """defaultdict(default_factory=None, /, [...]) --> dict with default factory

    The default factory is called without arguments to produce
    a new value when a key is not present, in __getitem__ only.
    A defaultdict compares equal to a dict with the same items.
    All remaining arguments are treated the same as if they were
    passed to the dict constructor, including keyword arguments.
    """

    # The dict it is in CPython is one it holds: the methods it does not define (get, keys, pop,
    # update...) are that dict's, which the compiler calls through _dict(). _mapping is a dict
    # given where the iterable is, or the keyword arguments; _shown the text of a class given as
    # the default_factory (Check.mapping_args and shown_class).

    def __init__(self, default_factory: Callable[[], V] | None = None, iterable: Iterable[tuple[K, V]] | None = None, /,
                 *, _mapping: dict[K, V] | None = None, _shown: str = "<function>") -> None:
        self.default_factory = default_factory
        self._shown = _shown
        self._in_repr = False
        self._d: dict[K, V] = {}
        if iterable is not None:
            for k, v in iterable:
                self._d[k] = v
        if _mapping is not None:
            self._d.update(_mapping)

    def _dict(self) -> dict[K, V]:
        return self._d

    def _as_dict(self) -> dict[K, V]:
        return self._d

    def __len__(self) -> int:
        return len(self._d)

    def __iter__(self) -> Iterator[K]:
        return iter(self._d.keys())

    def __reversed__(self) -> Iterator[K]:
        return reversed(self._d.keys())

    def __contains__(self, key: K, /) -> bool:
        return key in self._d

    def __getitem__(self, key: K, /) -> V:
        factory = self.default_factory
        if key in self._d or factory is None:
            return self._d[key]
        # (what the factory itself has set there stays, as in CPython 3.14)
        return self._d.setdefault(key, factory())

    def __setitem__(self, key: K, value: V, /) -> None:
        self._d[key] = value

    def __delitem__(self, key: K, /) -> None:
        del self._d[key]

    def __repr__(self) -> str:
        shown = "None" if self.default_factory is None else self._shown
        if self._in_repr:   # it holds itself, as a value whose repr shows it
            return f"defaultdict({shown}, {{...}})"
        self._in_repr = True
        try:
            return f"defaultdict({shown}, {self._d!r})"
        finally:
            self._in_repr = False

    def popitem(self) -> tuple[K, V]:
        """Remove and return a (key, value) pair as a 2-tuple.

        Pairs are returned in LIFO (last-in, first-out) order.
        Raises KeyError if the dict is empty.
        """
        return self._d.popitem()

    def copy(self) -> "defaultdict[K, V]":
        """D.copy() -> a shallow copy of D."""
        return defaultdict(self.default_factory, _mapping=self._d, _shown=self._shown)

    def __copy__(self) -> "defaultdict[K, V]":
        """D.copy() -> a shallow copy of D."""
        return self.copy()

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, defaultdict):
            return NotImplemented
        return self._d == other._d

    def __or__(self, value: dict[K, V], /) -> "defaultdict[K, V]":
        d = self.copy()
        d._d.update(value)
        return d

    def __ior__(self, value: dict[K, V], /) -> "defaultdict[K, V]":
        self._d.update(value)
        return self


class _Link[K]:
    """A key's place in an OrderedDict's order."""

    def __init__(self, key: K) -> None:
        self.key = key
        self.prev: _Link[K] | None = None
        self.next: _Link[K] | None = None


def _links[K, V](od: "OrderedDict[K, V]", curr: _Link[K] | None, state: int) -> Iterator[K]:
    while curr is not None:
        if od._state != state:
            raise RuntimeError("OrderedDict mutated during iteration")
        after = curr.next
        yield curr.key
        curr = after


def _links_reversed[K, V](od: "OrderedDict[K, V]", curr: _Link[K] | None, state: int) -> Iterator[K]:
    while curr is not None:
        if od._state != state:
            raise RuntimeError("OrderedDict mutated during iteration")
        before = curr.prev
        yield curr.key
        curr = before


def _values_of[K, V](od: "OrderedDict[K, V]", keys: Iterator[K]) -> Iterator[V]:
    for key in keys:
        yield od[key]


def _items_of[K, V](od: "OrderedDict[K, V]", keys: Iterator[K]) -> Iterator[tuple[K, V]]:
    for key in keys:
        yield (key, od[key])


class odict_keys[K, V]:
    """What OrderedDict.keys() gives: a live view of its keys."""

    def __init__(self, od: "OrderedDict[K, V]") -> None:
        self._od = od

    def __len__(self) -> int:
        return len(self._od)

    def __iter__(self) -> Iterator[K]:
        return _links(self._od, self._od._first, self._od._state)

    def __reversed__(self) -> Iterator[K]:
        return _links_reversed(self._od, self._od._last, self._od._state)

    def __contains__(self, key: K, /) -> bool:
        return key in self._od

    def __repr__(self) -> str:
        return f"odict_keys({list(self._od._as_dict())!r})"


class odict_values[K, V]:
    """What OrderedDict.values() gives: a live view of its values."""

    def __init__(self, od: "OrderedDict[K, V]") -> None:
        self._od = od

    def __len__(self) -> int:
        return len(self._od)

    def __iter__(self) -> Iterator[V]:
        return _values_of(self._od, _links(self._od, self._od._first, self._od._state))

    def __reversed__(self) -> Iterator[V]:
        return _values_of(self._od, _links_reversed(self._od, self._od._last, self._od._state))

    def __contains__(self, value: V, /) -> bool:
        return value in list(self._od._as_dict().values())

    def __repr__(self) -> str:
        return f"odict_values({list(self._od._as_dict().values())!r})"


class odict_items[K, V]:
    """What OrderedDict.items() gives: a live view of its (key, value) pairs."""

    def __init__(self, od: "OrderedDict[K, V]") -> None:
        self._od = od

    def __len__(self) -> int:
        return len(self._od)

    def __iter__(self) -> Iterator[tuple[K, V]]:
        return _items_of(self._od, _links(self._od, self._od._first, self._od._state))

    def __reversed__(self) -> Iterator[tuple[K, V]]:
        return _items_of(self._od, _links_reversed(self._od, self._od._last, self._od._state))

    def __repr__(self) -> str:
        return f"odict_items({list(self._od._as_dict().items())!r})"


class OrderedDict[K, V]:
    """Dictionary that remembers insertion order"""

    # The items are in _d; the order is that of the links from _first to _last, one per key
    # (_map), so that move_to_end() and popitem() are O(1) at both ends. _state counts the
    # changes of the order, as CPython's od_state does.

    def __init__(self, iterable: Iterable[tuple[K, V]] | None = None, /, *, _mapping: dict[K, V] | None = None) -> None:
        self._d: dict[K, V] = {}
        self._map: dict[K, _Link[K]] = {}
        self._first: _Link[K] | None = None
        self._last: _Link[K] | None = None
        self._state = 0
        self._in_repr = False
        self.update(iterable, _mapping=_mapping)

    def _dict(self) -> dict[K, V]:
        return self._d

    def _as_dict(self) -> dict[K, V]:
        return {key: self._d[key] for key in _links(self, self._first, self._state)}

    def _append(self, link: _Link[K]) -> None:
        last = self._last
        link.prev = last
        link.next = None
        if last is None:
            self._first = link
        else:
            last.next = link
        self._last = link
        self._state += 1

    def _unlink(self, link: _Link[K]) -> None:
        before = link.prev
        after = link.next
        if before is None:
            self._first = after
        else:
            before.next = after
        if after is None:
            self._last = before
        else:
            after.prev = before
        self._state += 1

    def __len__(self) -> int:
        return len(self._d)

    def __iter__(self) -> Iterator[K]:
        return _links(self, self._first, self._state)

    def __reversed__(self) -> Iterator[K]:
        return _links_reversed(self, self._last, self._state)

    def __contains__(self, key: K, /) -> bool:
        return key in self._d

    def __getitem__(self, key: K, /) -> V:
        return self._d[key]

    def __setitem__(self, key: K, value: V, /) -> None:
        if key not in self._d:
            link = _Link(key)
            self._map[key] = link
            self._append(link)
        self._d[key] = value

    def __delitem__(self, key: K, /) -> None:
        del self._d[key]
        self._unlink(self._map.pop(key))

    def __repr__(self) -> str:
        if self._in_repr:   # it holds itself, as a value whose repr shows it
            return "..."
        if not self._d:
            return "OrderedDict()"
        self._in_repr = True
        try:
            return f"OrderedDict({self._as_dict()!r})"
        finally:
            self._in_repr = False

    def keys(self) -> odict_keys[K, V]:
        """D.keys() -> a set-like object providing a view on D's keys"""
        return odict_keys(self)

    def values(self) -> odict_values[K, V]:
        """D.values() -> an object providing a view on D's values"""
        return odict_values(self)

    def items(self) -> odict_items[K, V]:
        """D.items() -> a set-like object providing a view on D's items"""
        return odict_items(self)

    def update(self, iterable: Iterable[tuple[K, V]] | None = None, /, *, _mapping: dict[K, V] | None = None) -> None:
        """D.update([E, ]**F) -> None.  Update D from mapping/iterable E and F."""
        if iterable is not None:
            for key, value in iterable:
                self[key] = value
        if _mapping is not None:
            for key, value in _mapping.items():
                self[key] = value

    def clear(self) -> None:
        """Remove all items from ordered dict."""
        self._d.clear()
        self._map.clear()
        self._first = None
        self._last = None
        self._state += 1

    def pop(self, key: K, /, *default: V) -> V:
        """od.pop(key[,default]) -> v, remove specified key and return the corresponding value.

        If the key is not found, return the default if given; otherwise,
        raise a KeyError.
        """
        if key not in self._d and default:
            return default[0]
        value = self._d.pop(key)
        self._unlink(self._map.pop(key))
        return value

    def _taken(self, key: K, /) -> dict[int, V]:
        # The value taken out, under 0, or nothing: od.pop(key, None) is od._taken(key).get(0)
        # where V has no None of its own (Check.ordered_pop).
        if key not in self._d:
            return {}
        value = self._d.pop(key)
        self._unlink(self._map.pop(key))
        return {0: value}

    def popitem(self, last: bool = True) -> tuple[K, V]:
        """Remove and return a (key, value) pair from the dictionary.

        Pairs are returned in LIFO order if last is true or FIFO order if false.
        """
        link = self._last if last else self._first
        if link is None:
            raise KeyError("dictionary is empty")
        self._unlink(link)
        del self._map[link.key]
        return (link.key, self._d.pop(link.key))

    def move_to_end(self, key: K, last: bool = True) -> None:
        """Move an existing element to the end (or beginning if last is false).

        Raise KeyError if the element does not exist.
        """
        link = self._map[key]
        if link is (self._last if last else self._first):
            return
        self._unlink(link)
        if last:
            self._append(link)
            return
        first = self._first
        link.prev = None
        link.next = first
        if first is None:
            self._last = link
        else:
            first.prev = link
        self._first = link
        self._state += 1

    def setdefault(self, key: K, default: V) -> V:
        """Insert key with a value of default if key is not in the dictionary.

        Return the value for key if key is in the dictionary, else default.
        """
        if key not in self._d:
            self[key] = default
        return self._d[key]

    def copy(self) -> "OrderedDict[K, V]":
        """od.copy() -> a shallow copy of od"""
        return OrderedDict(_mapping=self._as_dict())

    def __copy__(self) -> "OrderedDict[K, V]":
        """od.copy() -> a shallow copy of od"""
        return self.copy()

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, OrderedDict):
            return NotImplemented
        return self._d == other._d and list(self) == list(other)

    def __or__(self, value: dict[K, V], /) -> "OrderedDict[K, V]":
        d = self.copy()
        d.update(_mapping=value)
        return d

    def __ior__(self, value: dict[K, V], /) -> "OrderedDict[K, V]":
        self.update(_mapping=value)
        return self


class Counter[K]:
    """Dict subclass for counting hashable items.  Sometimes called a bag
    or multiset.  Elements are stored as dictionary keys and their counts
    are stored as dictionary values.
    """

    # A dict held, as defaultdict's: the methods it does not define are that dict's.

    def __init__(self, iterable: Iterable[K] | None = None, /, *, _mapping: dict[K, int] | None = None) -> None:
        """Create a new, empty Counter object.  And if given, count elements
        from an input iterable.  Or, initialize the count from another mapping
        of elements to their counts.
        """
        self._d: dict[K, int] = {}
        self.update(iterable, _mapping=_mapping)

    def _dict(self) -> dict[K, int]:
        return self._d

    def _as_dict(self) -> dict[K, int]:
        return self._d

    def __len__(self) -> int:
        return len(self._d)

    def __iter__(self) -> Iterator[K]:
        return iter(self._d.keys())

    def __reversed__(self) -> Iterator[K]:
        return reversed(self._d.keys())

    def __contains__(self, key: K, /) -> bool:
        return key in self._d

    def __getitem__(self, key: K, /) -> int:
        """The count of elements not in the Counter is zero."""
        return self._d.get(key, 0)

    def __setitem__(self, key: K, value: int, /) -> None:
        self._d[key] = value

    def __delitem__(self, elem: K, /) -> None:
        """Like dict.__delitem__() but does not raise KeyError for missing values."""
        if elem in self._d:
            del self._d[elem]

    def total(self) -> int:
        """Sum of the counts"""
        return sum(self._d.values())

    def most_common(self, n: int | None = None) -> list[tuple[K, int]]:
        """List the n most common elements and their counts from the most
        common to the least.  If n is None, then list all element counts.
        """
        items = sorted(self._d.items(), key=lambda item: item[1], reverse=True)
        if n is None:
            return items
        return items[:max(n, 0)]

    def elements(self) -> Iterator[K]:
        """Iterator over elements repeating each as many times as its count."""
        for elem, count in self._d.items():
            for _ in range(count):
                yield elem

    def update(self, iterable: Iterable[K] | None = None, /, *, _mapping: dict[K, int] | None = None) -> None:
        """Like dict.update() but add counts instead of replacing them.

        Source can be an iterable, a dictionary, or another Counter instance.
        """
        if iterable is not None:
            for elem in iterable:
                self._d[elem] = self._d.get(elem, 0) + 1
        if _mapping is not None:
            for elem, count in _mapping.items():
                self._d[elem] = count + self._d.get(elem, 0)

    def subtract(self, iterable: Iterable[K] | None = None, /, *, _mapping: dict[K, int] | None = None) -> None:
        """Like dict.update() but subtracts counts instead of replacing them.
        Counts can be reduced below zero.  Both the inputs and outputs are
        allowed to contain zero and negative counts.

        Source can be an iterable, a dictionary, or another Counter instance.
        """
        if iterable is not None:
            for elem in iterable:
                self._d[elem] = self._d.get(elem, 0) - 1
        if _mapping is not None:
            for elem, count in _mapping.items():
                self._d[elem] = self._d.get(elem, 0) - count

    def popitem(self) -> tuple[K, int]:
        """Remove and return a (key, value) pair as a 2-tuple.

        Pairs are returned in LIFO (last-in, first-out) order.
        Raises KeyError if the dict is empty.
        """
        return self._d.popitem()

    def copy(self) -> "Counter[K]":
        """Return a shallow copy."""
        return Counter(_mapping=self._d)

    def __copy__(self) -> "Counter[K]":
        """Return a shallow copy."""
        return self.copy()

    def __repr__(self) -> str:
        if not self._d:
            return "Counter()"
        shown = {elem: count for elem, count in self.most_common()}
        return f"Counter({shown!r})"

    def __eq__(self, other: object) -> bool:
        """True if all counts agree. Missing counts are treated as zero."""
        if not isinstance(other, Counter):
            return NotImplemented
        return self <= other and other <= self

    def __le__(self, other: "Counter[K]", /) -> bool:
        """True if all counts in self are a subset of those in other."""
        for elem in self._d:
            if self[elem] > other[elem]:
                return False
        for elem in other._d:
            if self[elem] > other[elem]:
                return False
        return True

    def __lt__(self, other: "Counter[K]", /) -> bool:
        """True if all counts in self are a proper subset of those in other."""
        return self <= other and self != other

    def __ge__(self, other: "Counter[K]", /) -> bool:
        """True if all counts in self are a superset of those in other."""
        return other <= self

    def __gt__(self, other: "Counter[K]", /) -> bool:
        """True if all counts in self are a proper superset of those in other."""
        return self >= other and self != other

    def __add__(self, other: "Counter[K]", /) -> "Counter[K]":
        """Add counts from two counters."""
        result: Counter[K] = Counter()
        for elem, count in self._d.items():
            newcount = count + other[elem]
            if newcount > 0:
                result[elem] = newcount
        for elem, count in other._d.items():
            if elem not in self._d and count > 0:
                result[elem] = count
        return result

    def __sub__(self, other: "Counter[K]", /) -> "Counter[K]":
        """Subtract count, but keep only results with positive counts."""
        result: Counter[K] = Counter()
        for elem, count in self._d.items():
            newcount = count - other[elem]
            if newcount > 0:
                result[elem] = newcount
        for elem, count in other._d.items():
            if elem not in self._d and count < 0:
                result[elem] = 0 - count
        return result

    def __or__(self, other: "Counter[K]", /) -> "Counter[K]":
        """Union is the maximum of value in either of the input counters."""
        result: Counter[K] = Counter()
        for elem, count in self._d.items():
            newcount = max(count, other[elem])
            if newcount > 0:
                result[elem] = newcount
        for elem, count in other._d.items():
            if elem not in self._d and count > 0:
                result[elem] = count
        return result

    def __and__(self, other: "Counter[K]", /) -> "Counter[K]":
        """Intersection is the minimum of corresponding counts."""
        result: Counter[K] = Counter()
        for elem, count in self._d.items():
            newcount = min(count, other[elem])
            if newcount > 0:
                result[elem] = newcount
        return result

    def __pos__(self) -> "Counter[K]":
        """Adds an empty counter, effectively stripping negative and zero counts"""
        result: Counter[K] = Counter()
        for elem, count in self._d.items():
            if count > 0:
                result[elem] = count
        return result

    def __neg__(self) -> "Counter[K]":
        """Subtracts from an empty counter.  Strips positive and zero counts,
        and flips the sign on negative counts.
        """
        result: Counter[K] = Counter()
        for elem, count in self._d.items():
            if count < 0:
                result[elem] = 0 - count
        return result

    def _keep_positive(self) -> "Counter[K]":
        """Internal method to strip elements with a negative or zero count"""
        for elem in [elem for elem, count in self._d.items() if not count > 0]:
            del self._d[elem]
        return self

    def __iadd__(self, other: "Counter[K]", /) -> "Counter[K]":
        """Inplace add from another counter, keeping only positive counts."""
        for elem, count in other._d.items():
            self[elem] += count
        return self._keep_positive()

    def __isub__(self, other: "Counter[K]", /) -> "Counter[K]":
        """Inplace subtract counter, but keep only results with positive counts."""
        for elem, count in other._d.items():
            self[elem] -= count
        return self._keep_positive()

    def __ior__(self, other: "Counter[K]", /) -> "Counter[K]":
        """Inplace union is the maximum of value from either counter."""
        for elem, other_count in other._d.items():
            if other_count > self[elem]:
                self[elem] = other_count
        return self._keep_positive()

    def __iand__(self, other: "Counter[K]", /) -> "Counter[K]":
        """Inplace intersection is the minimum of corresponding counts."""
        for elem, count in self._d.items():
            if other[elem] < count:
                self[elem] = other[elem]
        return self._keep_positive()


def _merged[K, V](maps: list[dict[K, V]]) -> dict[K, V]:
    """the keys in CPython's order (the last mapping's first), each with the first mapping's value"""
    d: dict[K, V] = {}
    for mapping in reversed(maps):
        d.update(mapping)
    return d


def _chain_values[K, V](cm: "ChainMap[K, V]", keys: Iterator[K]) -> Iterator[V]:
    for key in keys:
        yield cm[key]


def _chain_items[K, V](cm: "ChainMap[K, V]", keys: Iterator[K]) -> Iterator[tuple[K, V]]:
    for key in keys:
        yield (key, cm[key])


class chainmap_keys[K, V]:
    """What ChainMap.keys() gives: a live view of its keys."""

    def __init__(self, cm: "ChainMap[K, V]") -> None:
        self._cm = cm

    def __len__(self) -> int:
        return len(self._cm)

    def __iter__(self) -> Iterator[K]:
        return iter(self._cm)

    def __contains__(self, key: K, /) -> bool:
        return key in self._cm

    def __repr__(self) -> str:
        text = ""  # (ChainMap's repr, written here: only a __repr__ may show a K or a V)
        for m in self._cm.maps:
            if text:
                text += ", "
            text += repr(m)
        return f"KeysView(ChainMap({text}))"


class chainmap_values[K, V]:
    """What ChainMap.values() gives: a live view of its values."""

    def __init__(self, cm: "ChainMap[K, V]") -> None:
        self._cm = cm

    def __len__(self) -> int:
        return len(self._cm)

    def __iter__(self) -> Iterator[V]:
        return _chain_values(self._cm, iter(self._cm))

    def __contains__(self, value: V, /) -> bool:
        return value in list(_merged(self._cm.maps).values())

    def __repr__(self) -> str:
        text = ""  # (ChainMap's repr, written here: only a __repr__ may show a K or a V)
        for m in self._cm.maps:
            if text:
                text += ", "
            text += repr(m)
        return f"ValuesView(ChainMap({text}))"


class chainmap_items[K, V]:
    """What ChainMap.items() gives: a live view of its (key, value) pairs."""

    def __init__(self, cm: "ChainMap[K, V]") -> None:
        self._cm = cm

    def __len__(self) -> int:
        return len(self._cm)

    def __iter__(self) -> Iterator[tuple[K, V]]:
        return _chain_items(self._cm, iter(self._cm))

    def __contains__(self, item: tuple[K, V], /) -> bool:
        key, value = item
        return key in self._cm and value in [self._cm[key]]

    def __repr__(self) -> str:
        text = ""  # (ChainMap's repr, written here: only a __repr__ may show a K or a V)
        for m in self._cm.maps:
            if text:
                text += ", "
            text += repr(m)
        return f"ItemsView(ChainMap({text}))"


class ChainMap[K, V]:
    """A ChainMap groups multiple dicts (or other mappings) together
    to create a single, updateable view.

    The underlying mappings are stored in a list.  That list is public and can
    be accessed or updated using the *maps* attribute.  There is no other
    state.

    Lookups search the underlying mappings successively until a key is found.
    In contrast, writes, updates, and deletions only operate on the first
    mapping.
    """

    def __init__(self, *maps: dict[K, V]) -> None:
        """Initialize a ChainMap by setting *maps* to the given mappings.
        If no mappings are provided, a single empty dictionary is used.
        """
        self.maps: list[dict[K, V]] = [m for m in maps]
        if not self.maps:
            empty: dict[K, V] = {}
            self.maps.append(empty)

    def _dict(self) -> dict[K, V]:
        return _merged(self.maps)

    def _as_dict(self) -> dict[K, V]:
        return _merged(self.maps)

    def __getitem__(self, key: K, /) -> V:
        for mapping in self.maps:
            if key in mapping:
                return mapping[key]
        return self.maps[0][key]  # not there: the dict's own KeyError, as CPython's __missing__ raises

    def get(self, key: K, default: V | None = None) -> V | None:
        for mapping in self.maps:
            if key in mapping:
                return mapping[key]
        return default

    def __len__(self) -> int:
        return len(_merged(self.maps))

    def __iter__(self) -> Iterator[K]:
        return iter(list(_merged(self.maps)))

    def __contains__(self, key: K, /) -> bool:
        for mapping in self.maps:
            if key in mapping:
                return True
        return False

    def __bool__(self) -> bool:
        for mapping in self.maps:
            if mapping:
                return True
        return False

    def __repr__(self) -> str:
        text = ""
        for m in self.maps:
            if text:
                text += ", "
            text += repr(m)
        return f"ChainMap({text})"

    def keys(self) -> chainmap_keys[K, V]:
        return chainmap_keys(self)

    def values(self) -> chainmap_values[K, V]:
        return chainmap_values(self)

    def items(self) -> chainmap_items[K, V]:
        return chainmap_items(self)

    def _with(self, maps: list[dict[K, V]]) -> "ChainMap[K, V]":
        """a ChainMap of the list's mappings, themselves"""
        made = ChainMap(maps[0])
        made.maps = maps
        return made

    def copy(self) -> "ChainMap[K, V]":
        """New ChainMap or subclass with a new copy of maps[0] and refs to maps[1:]"""
        maps = list(self.maps)
        maps[0] = dict(maps[0])
        return self._with(maps)

    def __copy__(self) -> "ChainMap[K, V]":
        return self.copy()

    def new_child(self, m: dict[K, V] | None = None) -> "ChainMap[K, V]":
        """New ChainMap with a new map followed by all previous maps.
        If no map is provided, an empty dict is used.
        """
        first: dict[K, V] = {}
        if m is not None:
            first = m
        return self._with([first] + self.maps)

    @property
    def parents(self) -> "ChainMap[K, V]":
        """New ChainMap from maps[1:]."""
        rest = self.maps[1:]
        if not rest:
            empty: dict[K, V] = {}
            rest.append(empty)
        return self._with(rest)

    def __setitem__(self, key: K, value: V, /) -> None:
        self.maps[0][key] = value

    def __delitem__(self, key: K, /) -> None:
        if key not in self.maps[0]:
            raise KeyError("Key not found in the first mapping")  # (without the key: a K has no repr here)
        del self.maps[0][key]

    def popitem(self) -> tuple[K, V]:
        """Remove and return an item pair from maps[0]. Raise KeyError if maps[0] is empty."""
        if not self.maps[0]:
            raise KeyError("No keys found in the first mapping.")
        return self.maps[0].popitem()

    def pop(self, key: K, /) -> V:
        """Remove *key* from maps[0] and return its value."""
        if key not in self.maps[0]:
            raise KeyError("Key not found in the first mapping")  # (without the key: a K has no repr here)
        return self.maps[0].pop(key)

    def setdefault(self, key: K, default: V, /) -> V:
        if key in self:
            return self[key]
        self.maps[0][key] = default
        return default

    def update(self, other: dict[K, V], /) -> None:
        self.maps[0].update(other)

    def clear(self) -> None:
        """Clear maps[0], leaving maps[1:] intact."""
        self.maps[0].clear()

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, ChainMap):
            return NotImplemented
        return _merged(self.maps) == _merged(other.maps)

    def __or__(self, value: dict[K, V], /) -> "ChainMap[K, V]":
        m = self.copy()
        m.maps[0].update(value)
        return m

    def __ior__(self, value: dict[K, V], /) -> "ChainMap[K, V]":
        self.maps[0].update(value)
        return self
