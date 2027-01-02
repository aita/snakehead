# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""dataclasses for dynamic code: asdict, astuple, fields, replace and is_dataclass of an object of any class
(compiler/ocaml/src/syntax/twins.ml). The runtime knows each class's fields.

Adapted from CPython 3.14's Lib/dataclasses.py. Copyright (c) 2001 Python Software Foundation; All Rights Reserved.
Used under the PSF License Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: a Field has its name, init, repr, compare and kw_only alone; replace() of a class with an InitVar is the
constructor's TypeError; __replace__ is not asked.
"""

import copy


def _found(x):
    """The names and the options of the fields by turns, or None: also of a class of a loaded module that @dataclass
    is on and that derives from the program's (_snakehead_data)"""
    cls = x if isinstance(x, type) else type(x)
    every = getattr(cls, "_snk_data_all", None)
    return _dataclass_fields(x) if every is None else every(cls)


class Field:
    def __init__(self, name, options):
        self.name = name
        self.init = options & 8 != 0
        self.repr = options & 1 != 0
        self.compare = options & 2 != 0
        self.kw_only = options & 16 != 0

    def __repr__(self):
        raise TypeError("the text of a dataclasses.Field is not supported by Snakehead yet")


def _names(obj):
    """The names of the fields of an object of a dataclass, or None"""
    if isinstance(obj, type):
        return None
    found = _found(obj)
    return None if found is None else found[::2]


def is_dataclass(obj):
    """Returns True if obj is a dataclass or an instance of a
    dataclass."""
    return _found(obj) is not None


def fields(class_or_instance):
    """Return a tuple describing the fields of this dataclass.

    Accepts a dataclass or an instance of one. Tuple elements are of
    type Field.
    """
    found = _found(class_or_instance)
    if found is None:
        raise TypeError("must be called with a dataclass type or instance")
    return tuple([Field(found[i], found[i + 1]) for i in range(0, len(found), 2)])


def _asdict_inner(obj, dict_factory):
    if obj is None or isinstance(obj, (bool, int, float, str, bytes)):
        return obj
    names = _names(obj)
    if names is not None:
        if dict_factory is dict:
            return {name: _asdict_inner(getattr(obj, name), dict) for name in names}
        return dict_factory([(name, _asdict_inner(getattr(obj, name), dict_factory)) for name in names])
    if isinstance(obj, tuple) and hasattr(obj, "_fields"):
        return type(obj)(*[_asdict_inner(v, dict_factory) for v in obj])
    if isinstance(obj, list):
        return [_asdict_inner(v, dict_factory) for v in obj]
    if isinstance(obj, tuple):
        return tuple([_asdict_inner(v, dict_factory) for v in obj])
    if isinstance(obj, dict):
        if hasattr(obj, "default_factory"):
            result = type(obj)(obj.default_factory)
            for k, v in obj.items():
                result[_asdict_inner(k, dict_factory)] = _asdict_inner(v, dict_factory)
            return result
        if type(obj) is dict:
            return {_asdict_inner(k, dict_factory): _asdict_inner(v, dict_factory) for k, v in obj.items()}
        # (of its pairs, as CPython: a Counter counts them)
        return type(obj)([(_asdict_inner(k, dict_factory), _asdict_inner(v, dict_factory)) for k, v in obj.items()])
    return copy.deepcopy(obj)


def asdict(obj, *, dict_factory=dict):
    """Return the fields of a dataclass instance as a new dictionary mapping
    field names to field values.

    If given, 'dict_factory' will be used instead of built-in dict.
    The function applies recursively to field values that are
    dataclass instances. This will also look into built-in containers:
    tuples, lists, and dicts. Other objects are copied with 'copy.deepcopy()'.
    """
    if _names(obj) is None:
        raise TypeError("asdict() should be called on dataclass instances")
    return _asdict_inner(obj, dict_factory)


def _astuple_inner(obj, tuple_factory):
    if obj is None or isinstance(obj, (bool, int, float, str, bytes)):
        return obj
    names = _names(obj)
    if names is not None:
        return tuple_factory([_astuple_inner(getattr(obj, name), tuple_factory) for name in names])
    if isinstance(obj, tuple) and hasattr(obj, "_fields"):
        return type(obj)(*[_astuple_inner(v, tuple_factory) for v in obj])
    if isinstance(obj, list):
        return [_astuple_inner(v, tuple_factory) for v in obj]
    if isinstance(obj, tuple):
        return tuple([_astuple_inner(v, tuple_factory) for v in obj])
    if isinstance(obj, dict):
        if hasattr(obj, "default_factory"):
            result = type(obj)(obj.default_factory)
            for k, v in obj.items():
                result[_astuple_inner(k, tuple_factory)] = _astuple_inner(v, tuple_factory)
            return result
        if type(obj) is dict:
            return {_astuple_inner(k, tuple_factory): _astuple_inner(v, tuple_factory) for k, v in obj.items()}
        # (of its pairs, as CPython: a Counter counts them)
        return type(obj)([(_astuple_inner(k, tuple_factory), _astuple_inner(v, tuple_factory)) for k, v in obj.items()])
    return copy.deepcopy(obj)


def astuple(obj, *, tuple_factory=tuple):
    """Return the fields of a dataclass instance as a new tuple of field values.

    If given, 'tuple_factory' will be used instead of built-in tuple.
    The function applies recursively to field values that are
    dataclass instances. This will also look into built-in containers:
    tuples, lists, and dicts. Other objects are copied with 'copy.deepcopy()'.
    """
    if _names(obj) is None:
        raise TypeError("astuple() should be called on dataclass instances")
    return _astuple_inner(obj, tuple_factory)


def replace(obj, /, **changes):
    """Return a new object replacing specified fields with new values.

    This is especially useful for frozen classes.
    """
    found = None if isinstance(obj, type) else _found(obj)
    if found is None:
        raise TypeError("replace() should be called on dataclass instances")
    for i in range(0, len(found), 2):
        name = found[i]
        if found[i + 1] & 8 == 0:
            # Error if this field is specified in changes.
            if name in changes:
                raise TypeError(f"field {name} is declared with "
                                f"init=False, it cannot be specified with "
                                f"replace()")
            continue
        if name not in changes:
            changes[name] = getattr(obj, name)
    return type(obj)(**changes)


def _order(a, b, op):
    """The comparison `op` that @dataclass(order=True) gives a class with a base (compiler/ocaml/src/syntax/plain_hints.ml)."""
    if type(a) is not type(b):
        return NotImplemented
    names = [f.name for f in fields(a) if f.compare]
    x = tuple(getattr(a, n) for n in names)
    y = tuple(getattr(b, n) for n in names)
    if op == "__lt__":
        return x < y
    if op == "__le__":
        return x <= y
    return x > y if op == "__gt__" else x >= y
