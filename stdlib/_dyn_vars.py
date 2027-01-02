# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""vars(x) and x.__dict__ in dynamic code (Dynamic.built_in_values): a dict of x's attributes that reads and
writes them where they are, in the object's fields.
"""

from typing import Any

from _dyn_class_parts import attributes
from _dyn_collections import DictBase
from snakehead.pragma import cpp


# whether of's class was found to give its objects a __dict__, and that it was
@cpp("snakehead::dyn::has_vars", raises=False, allocates=None)
def _has_vars(of: Any, /) -> bool: ...
@cpp("snakehead::dyn::note_vars", raises=False, allocates=None)
def _note_vars(of: Any, /) -> None: ...


# vars(of) of an object whose class was found to have its attributes in a known order (_note_ordered); None of another
@cpp("snakehead::dyn::known_vars", allocates="allocates")
def _known_vars(of: Any, /) -> Any: ...
@cpp("snakehead::dyn::note_ordered", raises=False, allocates=None)
def _note_ordered(of: Any, /) -> None: ...


# setattr(of, key, d[key]) for each key of a dict; False where that has to be done one by one
@cpp("snakehead::dyn::set_vars", allocates="allocates")
def _set_vars(of: Any, d: Any, /) -> bool: ...


# whether a key of vars() is not the attribute's name: a cached_property's value, what a class below dict holds
@cpp("snakehead::dyn::own_names", raises=False, allocates=None)
def _own_names(d: Any, /) -> bool: ...


_no_items = {}   # (what the base holds, which nothing here reads: one for all)


class ObjectDict(DictBase):
    def __init__(self, of):
        self._snk_of = of
        self._snk_d = _no_items

    def _snk_held(self):
        known = _known_vars(self._snk_of)
        if known is not None:
            return known
        d = vars(self._snk_of)   # (a TypeError where the order of the attributes is not known)
        if not _own_names(d):
            _note_ordered(self._snk_of)
            return d
        # (a cached_property's value by its own name; without the dict or the list that a class below one holds)
        held = (
            "_snk_d"
            if isinstance(self._snk_of, dict)
            else "_snk_l"
            if isinstance(self._snk_of, list)
            else ""
        )
        return {
            name.removeprefix("_snk_cached_"): d[name] for name in d if name != held
        }

    def _snk_named(self):
        """The same for what does not show their order."""
        return attributes_to_sort(self._snk_of)

    def __len__(self):
        return len(self._snk_named())

    def __iter__(self):
        return iter(self._snk_held())

    def __reversed__(self):
        return reversed(self._snk_held())

    def __contains__(self, key):
        return key in self._snk_named()

    def __eq__(self, other):
        if isinstance(other, ObjectDict):
            return self._snk_named() == other._snk_named()
        if type(other) is dict:
            return self._snk_named() == other
        return self._snk_held() == (
            other._snk_held() if isinstance(other, DictBase) else other
        )  # (its own == may show the order)

    def keys(self):
        return self._snk_held().keys()

    def values(self):
        return self._snk_held().values()

    def items(self):
        return self._snk_held().items()

    def get(self, key, default=None):
        return self._snk_named().get(key, default)

    def __setitem__(self, key, value):
        # (what a descriptor of the class, or the class's __setattr__, does not see: _dyn_descriptors.py)
        if isinstance(key, str) and hasattr(type(self._snk_of), "_snk_descr_" + key):
            key = "_snk_cached_" + key
        setattr(self._snk_of, key, value)

    def __delitem__(self, key):
        if key not in self._snk_named():
            raise KeyError(key)
        raise TypeError(
            "removing an attribute through __dict__ is not supported by Snakehead yet: del x.name"
        )

    def __getitem__(self, key):
        return self._snk_named()[key]

    def __repr__(self):
        return repr(self._snk_held())

    def __or__(self, other):
        return self._snk_held() | (
            other._snk_held() if isinstance(other, DictBase) else other
        )

    def __ror__(self, other):
        return other | self._snk_held()

    def __ior__(self, other):
        self.update(other)
        return self

    def copy(self):
        return self._snk_held()

    def setdefault(self, key, default=None):
        d = self._snk_named()
        if key not in d:
            self[key] = default
            return default
        return d[key]

    def pop(self, key, *default):
        d = self._snk_named()
        if key not in d:
            if default:
                return default[0]
            raise KeyError(key)
        del self[key]
        return d[key]

    def popitem(self):
        d = self._snk_held()
        key, value = d.popitem()
        del self[key]
        return key, value

    def clear(self):
        for key in self._snk_named():
            del self[key]

    def update(self, /, *args, **kwds):
        if len(args) == 1 and not kwds and type(args[0]) is dict and _set_vars(self._snk_of, args[0]):
            return
        d = {}
        self._snk_merge(d, "update", args, kwds)
        for key in d:
            self[key] = d[key]


def attributes_to_sort(of):
    """The dict of x's attributes in some order: what `sorted(vars(x))` goes over (Dynamic.built_in_values)."""
    d = _vars_in_any_order(of)
    return {name.removeprefix("_snk_cached_"): d[name] for name in d}


def object_dict(of):
    if _has_vars(of):
        return ObjectDict(of)
    if isinstance(of, type):
        raise TypeError("the __dict__ of a class is not supported by Snakehead yet")
    own = attributes(of)
    if own is not None:  # (a function's)
        return own
    _vars_in_any_order(of)  # (or its TypeError)
    if hasattr(type(of), "__slots__"):
        raise TypeError(f"the attributes of a '{type(of).__name__}' object, whose class has __slots__, as a dict are not supported by Snakehead yet")
    _note_vars(of)
    return ObjectDict(of)


def object_dict_or(of, default, /):
    """getattr(of, "__dict__", default)"""
    return object_dict(of) if hasattr(of, "__dict__") else default


def locals_of(variables):
    """locals(): the function's variables that have a value, each with a function that reads it"""
    values = {}
    for name, read in variables:
        try:
            values[name] = read()
        except NameError:
            pass
    return values
