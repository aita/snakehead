# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""The base of a class below dict or list in dynamic code (Dynamic.builtin_bases): `class D(dict)` derives from
DictObject, which holds a dict, and `class L(list)` from ListObject. isinstance(x, dict) and isinstance(x, list) are True
of one, which the runtime knows by the two bases. A class below that has an __init__ of its own calls _snk_start() first, as
dict.__new__ makes an empty one.
"""
from _dyn_collections import DictBase


class DictObject(DictBase):
    def __init__(self, other=None, /, **kwds):
        if not hasattr(self, "_d"):
            self._d = {}
        self.update(other, **kwds)

    def _snk_start(self):
        self._d = {}

    def __repr__(self):
        return repr(self._d)

    def __copy__(self):
        raise TypeError(f"copy.copy() of a {type(self).__name__!r}, a class below dict, is not supported in dynamic code yet")

    def copy(self):
        """Return a shallow copy of the dict."""
        return dict(self._d)

    @classmethod
    def fromkeys(cls, iterable, value=None, /):
        """Create a new dictionary with keys from iterable and values set to value."""
        made = cls()
        for key in iterable:
            made[key] = value
        return made

    def __or__(self, other):
        if not isinstance(other, dict):
            return NotImplemented
        made = dict(self._d)
        made.update(other)
        return made

    def __ror__(self, other):
        if not isinstance(other, dict):
            return NotImplemented
        made = dict(other)
        made.update(self._d)
        return made

    def __ior__(self, other):
        self.update(other)
        return self


def _items(x):
    """The list that x is or holds, or None"""
    if isinstance(x, ListObject):
        return x._l
    return x if type(x) is list else None


class ListObject:
    def __init__(self, iterable=(), /):
        if hasattr(self, "_l"):
            self._l.clear()
        else:
            self._l = []
        self._l.extend(iterable)

    def _snk_start(self):
        self._l = []

    def __repr__(self):
        return repr(self._l)

    def __copy__(self):
        raise TypeError(f"copy.copy() of a {type(self).__name__!r}, a class below list, is not supported in dynamic code yet")

    def __len__(self):
        return len(self._l)

    def __iter__(self):
        return iter(self._l)

    def __reversed__(self):
        return reversed(self._l)

    def __contains__(self, value):
        return value in self._l

    def __getitem__(self, i):
        return self._l[i]

    def __setitem__(self, i, value):
        self._l[i] = value

    def __delitem__(self, i):
        del self._l[i]

    def __eq__(self, other):
        items = _items(other)
        return NotImplemented if items is None else self._l == items

    def __lt__(self, other):
        items = _items(other)
        return NotImplemented if items is None else self._l < items

    def __le__(self, other):
        items = _items(other)
        return NotImplemented if items is None else self._l <= items

    def __gt__(self, other):
        items = _items(other)
        return NotImplemented if items is None else self._l > items

    def __ge__(self, other):
        items = _items(other)
        return NotImplemented if items is None else self._l >= items

    def __add__(self, other):
        items = _items(other)
        if items is None:
            raise TypeError(f'can only concatenate list (not "{type(other).__name__}") to list')
        return self._l + items

    def __radd__(self, other):
        items = _items(other)
        return NotImplemented if items is None else items + self._l

    def __iadd__(self, other):
        self._l.extend(other)
        return self

    def __mul__(self, n):
        return self._l * n

    def __rmul__(self, n):
        return self._l * n

    def __imul__(self, n):
        self._l *= n
        return self

    def append(self, value, /):
        """Append object to the end of the list."""
        self._l.append(value)

    def extend(self, iterable, /):
        """Extend list by appending elements from the iterable."""
        self._l.extend(iterable)

    def insert(self, index, value, /):
        """Insert object before index."""
        self._l.insert(index, value)

    def pop(self, index=-1, /):
        """Remove and return item at index (default last).

        Raises IndexError if list is empty or index is out of range.
        """
        return self._l.pop(index)

    def remove(self, value, /):
        """Remove first occurrence of value.

        Raises ValueError if the value is not present.
        """
        self._l.remove(value)

    def clear(self):
        """Remove all items from list."""
        self._l.clear()

    def index(self, value, /, *where):
        """Return first index of value.

        Raises ValueError if the value is not present.
        """
        return self._l.index(value, *where)

    def count(self, value, /):
        """Return number of occurrences of value."""
        return self._l.count(value)

    def sort(self, *, key=None, reverse=False):
        """Sort the list in ascending order and return None."""
        self._l.sort(key=key, reverse=reverse)

    def reverse(self):
        """Reverse *IN PLACE*."""
        self._l.reverse()

    def copy(self):
        """Return a shallow copy of the list."""
        return self._l[:]
