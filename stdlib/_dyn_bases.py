# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""The base of a class below dict or list in dynamic code (Dynamic.builtin_bases): `class D(dict)` derives from
DictObject, which holds a dict, and `class L(list)` from ListObject. isinstance(x, dict) and isinstance(x, list) are True
of one, which the runtime knows by the two bases. A class below that has an __init__ of its own calls _snk_start() first, as
dict.__new__ makes an empty one.
"""
from typing import Any

from _dyn_collections import DictBase


class DictObject(DictBase):
    def __init__(self, /, *args, **kwds):
        # (assigned on every path: a field of the object, not one that is looked for by its name)
        self._snk_d: dict = self._snk_own()
        self._snk_merge(self._snk_d, "dict", args, kwds)   # (not self.update(), as in CPython)

    def _snk_own(self) -> dict:
        """The dict of an object that has one already, whose __init__ is called again, or a new one"""
        return self._snk_d if hasattr(self, "_snk_d") else {}

    def _snk_start(self):
        self._snk_d = self._snk_own()

    def _snk_raw(self):
        """What dict(x), {**x}, f(**x) and update(x) copy, past a __getitem__ of the class's own"""
        return self._snk_d

    def __repr__(self):
        return repr(self._snk_d)

    def __copy__(self):
        raise TypeError(f"copy.copy() of a {type(self).__name__!r}, a class below dict, is not supported in dynamic code yet")

    def copy(self):
        """Return a shallow copy of the dict."""
        return dict(self._snk_d)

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
        made = dict(self._snk_d)
        made.update(other)
        return made

    def __ror__(self, other):
        if not isinstance(other, dict):
            return NotImplemented
        made = dict(other)
        made.update(self._snk_d)
        return made

    def __ior__(self, other):
        self._snk_merge(self._snk_d, "update", (other,), {})
        return self

    def __ne__(self, other):   # (dict's own, whatever __eq__ the class has)
        if isinstance(other, DictBase):
            return self._snk_d != other._snk_held()
        if isinstance(other, dict):
            return self._snk_d != other
        return NotImplemented


def _items(x):
    """The list that x is or holds, or None"""
    if isinstance(x, ListObject):
        return x._snk_l
    return x if type(x) is list else None


_EMPTY = ()   # (what list() is given where nothing is)


def _extend(items: Any, iterable):
    items.extend(_given(iterable))


def _given(x):
    """What x gives an extend(): the list that it holds is read as it was, where x is the list extended"""
    items = _items(x)
    return x if items is None else items


class ListObject:
    def __init__(self, iterable=_EMPTY, /):
        self._snk_l: list = self._snk_own()   # (as DictObject's)
        if self._snk_l:
            self._snk_l.clear()
        if iterable is not _EMPTY:
            _extend(self._snk_l, iterable)

    def _snk_own(self) -> list:
        return self._snk_l if hasattr(self, "_snk_l") else []

    def _snk_start(self):
        self._snk_l = self._snk_own()

    def _snk_held(self) -> list:
        """What a loop walks and len() asks, of a class with no __iter__ or __len__ of its own (Known_classes.held)"""
        return self._snk_l

    def __repr__(self):
        return repr(self._snk_l)

    def __copy__(self):
        raise TypeError(f"copy.copy() of a {type(self).__name__!r}, a class below list, is not supported in dynamic code yet")

    def __len__(self):
        return len(self._snk_l)

    def __iter__(self):
        return iter(self._snk_l)

    def __reversed__(self):
        return reversed(self._snk_l)

    def __contains__(self, value):
        return value in self._snk_l

    # (an int first; a slice asks the list for its part: stdlib/_dyn_slice.py)
    def __getitem__(self, i):
        if not isinstance(i, int) and hasattr(i, "_snk_get"):
            return i._snk_get(self._snk_l)
        return self._snk_l[i]

    def __setitem__(self, i, value):
        if not isinstance(i, int) and hasattr(i, "_snk_set"):
            i._snk_set(self._snk_l, value)
        else:
            self._snk_l[i] = value

    def __delitem__(self, i):
        if not isinstance(i, int) and hasattr(i, "_snk_del"):
            i._snk_del(self._snk_l)
        else:
            del self._snk_l[i]

    def __eq__(self, other):
        items = _items(other)
        return NotImplemented if items is None else self._snk_l == items

    def __ne__(self, other):   # (list's own, whatever __eq__ the class has)
        items = _items(other)
        return NotImplemented if items is None else self._snk_l != items

    def __lt__(self, other):
        items = _items(other)
        return NotImplemented if items is None else self._snk_l < items

    def __le__(self, other):
        items = _items(other)
        return NotImplemented if items is None else self._snk_l <= items

    def __gt__(self, other):
        items = _items(other)
        return NotImplemented if items is None else self._snk_l > items

    def __ge__(self, other):
        items = _items(other)
        return NotImplemented if items is None else self._snk_l >= items

    def __add__(self, other):
        items = _items(other)
        if items is None:
            raise TypeError(f'can only concatenate list (not "{type(other).__name__}") to list')
        return self._snk_l + items

    def __radd__(self, other):
        items = _items(other)
        return NotImplemented if items is None else items + self._snk_l

    def __iadd__(self, other):
        _extend(self._snk_l, other)
        return self

    def __mul__(self, n):
        return self._snk_l * n

    def __rmul__(self, n):
        return self._snk_l * n

    def __imul__(self, n):
        self._snk_l[:] = self._snk_l * n
        return self

    def append(self, value, /):
        """Append object to the end of the list."""
        self._snk_l.append(value)

    def extend(self, iterable, /):
        """Extend list by appending elements from the iterable."""
        _extend(self._snk_l, iterable)

    def insert(self, index, value, /):
        """Insert object before index."""
        items: Any = self._snk_l   # (an index of any kind, as list's own insert() takes)
        items.insert(index, value)

    def pop(self, index=-1, /):
        """Remove and return item at index (default last).

        Raises IndexError if list is empty or index is out of range.
        """
        if isinstance(index, int) and not isinstance(index, bool):
            return self._snk_l.pop(index)
        items: Any = self._snk_l
        return items.pop(index)

    def remove(self, value, /):
        """Remove first occurrence of value.

        Raises ValueError if the value is not present.
        """
        self._snk_l.remove(value)

    def clear(self):
        """Remove all items from list."""
        self._snk_l.clear()

    def index(self, value, /, *where):
        """Return first index of value.

        Raises ValueError if the value is not present.
        """
        items: Any = self._snk_l
        return items.index(value, *where)

    def count(self, value, /):
        """Return number of occurrences of value."""
        return self._snk_l.count(value)

    def sort(self, *, key=None, reverse=False):
        """Sort the list in ascending order and return None."""
        items: Any = self._snk_l
        items.sort(key=key, reverse=reverse)

    def reverse(self):
        """Reverse *IN PLACE*."""
        self._snk_l.reverse()

    def copy(self):
        """Return a shallow copy of the list."""
        return self._snk_l[:]
