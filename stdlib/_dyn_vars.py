# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""vars(x) and x.__dict__ in dynamic code (Dynamic.built_in_values): a dict of x's attributes that reads and
writes them where they are, in the object's fields.
"""

from _dyn_collections import DictBase


class ObjectDict(DictBase):
    def __init__(self, of):
        self._of = of
        self._d = {}

    def _held(self):
        d = vars(self._of)
        # (a cached_property's value by its own name; without the dict or the list that a class below one holds)
        held = "_d" if isinstance(self._of, dict) else "_l" if isinstance(self._of, list) else ""
        return {name.removeprefix("_snk_cached_"): d[name] for name in d if name != held}

    def __len__(self):
        return len(self._held())

    def __iter__(self):
        return iter(self._held())

    def __reversed__(self):
        return reversed(self._held())

    def __contains__(self, key):
        return key in self._held()

    def __eq__(self, other):
        return self._held() == (other._held() if isinstance(other, DictBase) else other)

    def keys(self):
        return self._held().keys()

    def values(self):
        return self._held().values()

    def items(self):
        return self._held().items()

    def get(self, key, default=None):
        return self._held().get(key, default)

    def __setitem__(self, key, value):
        setattr(self._of, key, value)

    def __delitem__(self, key):
        if key not in self._held():
            raise KeyError(key)
        raise TypeError("removing an attribute through __dict__ is not supported by Snakehead yet: del x.name")

    def __getitem__(self, key):
        return self._held()[key]

    def __repr__(self):
        return repr(self._held())

    def __or__(self, other):
        return self._held() | (other._held() if isinstance(other, DictBase) else other)

    def __ror__(self, other):
        return other | self._held()

    def __ior__(self, other):
        self.update(other)
        return self

    def copy(self):
        return self._held()

    def setdefault(self, key, default=None):
        d = self._held()
        if key not in d:
            self[key] = default
            return default
        return d[key]

    def pop(self, key, *default):
        d = self._held()
        if key not in d:
            if default:
                return default[0]
            raise KeyError(key)
        del self[key]
        return d[key]

    def popitem(self):
        d = self._held()
        key, value = d.popitem()
        del self[key]
        return key, value

    def clear(self):
        for key in self._held():
            del self[key]

    def update(self, other=None, /, **kwds):
        d = {}
        if other is not None:
            d.update(other._held() if isinstance(other, DictBase) else other)
        d.update(kwds)
        for key in d:
            self[key] = d[key]


def object_dict(of):
    if isinstance(of, type):
        raise TypeError("the __dict__ of a class is not supported by Snakehead yet")
    vars(of)   # (or its TypeError)
    if hasattr(type(of), "__slots__"):
        raise TypeError(f"the attributes of a '{type(of).__name__}' object, whose class has __slots__, as a dict are not supported by Snakehead yet")
    return ObjectDict(of)


def object_dict_or(of, default, /):
    """getattr(of, "__dict__", default)"""
    return object_dict(of) if hasattr(of, "__dict__") else default
