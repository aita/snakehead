# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""Generic (shallow and deep) copying operations.

Interface summary:

        import copy

        x = copy.copy(y)                # make a shallow copy of y
        x = copy.deepcopy(y)            # make a deep copy of y
        x = copy.replace(y, a=1, b=2)   # new object with fields replaced, as defined by `__replace__`

For module specific errors, copy.Error is raised.

The difference between shallow and deep copying is only relevant for
compound objects (objects that contain other objects, like lists or
class instances).

- A shallow copy constructs a new compound object and then (to the
  extent possible) inserts *the same objects* into it that the
  original contains.

- A deep copy constructs a new compound object and then, recursively,
  inserts *copies* into it of the objects found in the original.

Two problems often exist with deep copy operations that don't exist
with shallow copy operations:

 a) recursive objects (compound objects that, directly or indirectly,
    contain a reference to themselves) may cause a recursive loop

 b) because deep copy copies *everything* it may copy too much, e.g.
    administrative data structures that should be shared even between
    copies

Python's deep copy operation avoids these problems by:

 a) keeping a table of objects already copied during the current
    copying pass

 b) letting user-defined classes override the copying operation or the
    set of components copied

This version does not copy types like module, class, function, method,
nor stack trace, stack frame, nor file, socket, window, nor any
similar types.

Classes can define __copy__(), __deepcopy__(memo) and __replace__(**changes), or __reduce_ex__()
and __reduce__().

Snakehead: an object is copied by its fields, with no pickle protocol: a class that defines
__getstate__(), __setstate__() or __getnewargs__() is not copied (Error), nor is an exception
(TypeError). To typed code a copy is of its argument's type; a copy of what dynamic code cannot
hold (a dict[int, int]) is an error when compiling: use its own copy().

Adapted from CPython 3.14's Lib/copy.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (snakehead/stdlib/LICENSE-CPYTHON in
this repository). Changes: dynamic code; objects copied by the runtime, field by field; no
copyreg and no weak references.
"""

from typing import Any

from snakehead.pragma import cpp


@cpp("snakehead::dyn::module_is", raises=False, allocates=None)
def _module_is(cls: Any, name: str, /) -> bool: ...


class Error(Exception):
    pass
error = Error   # backward compatibility

__all__ = ["Error", "copy", "deepcopy", "replace"]


def copy(x: Any) -> Any:
    """Shallow copy operation on arbitrary Python objects.

    See the module's __doc__ string for more info.
    """
    cls = type(x)

    if cls is list or cls is dict or cls is set:
        return x.copy()
    if isinstance(x, BaseException):
        raise TypeError("copying an exception ('%s') is not supported by Snakehead yet" % cls.__name__)
    module = cls.__module__
    if module == "builtins":   # a number, a str, a tuple, a type, a function ...: itself
        return __clone__(x)
    if module == "_dyn_vars":   # y.__dict__: a dict of its own, no longer y's attributes
        return x.copy()

    copier = getattr(x, "__copy__", None)
    if copier is not None:
        return copier()

    rv = _reduced(x, "shallow")
    if rv is None:
        return __clone__(x)
    if isinstance(rv, str):
        return x
    return _reconstruct(x, None, *rv)


def _reduced(x, how):
    """What x's own __reduce_ex__ or __reduce__ gives, None without one"""
    reductor = getattr(x, "__reduce_ex__", None)
    if reductor is not None:
        return reductor(4)
    reductor = getattr(x, "__reduce__", None)
    if reductor is not None:
        return reductor()
    # (getattr(): hasattr() knows the one that every object has; each name is written here: a class that has none is asked once)
    name = ("__getstate__" if getattr(x, "__getstate__", None) is not None
            else "__setstate__" if getattr(x, "__setstate__", None) is not None
            else "__getnewargs__" if getattr(x, "__getnewargs__", None) is not None
            else "__getnewargs_ex__" if getattr(x, "__getnewargs_ex__", None) is not None
            else "__getinitargs__" if getattr(x, "__getinitargs__", None) is not None
            else "__new__" if getattr(x, "_snk_new", None) is not None else None)   # (which CPython's copy calls: Syntax.New_method)
    if name is not None:
        raise Error("un(%s)copyable object of type %s: it defines %s()" % (how, type(x), name))
    return None


def deepcopy(x: Any, memo: Any = None) -> Any:
    """Deep copy operation on arbitrary Python objects.

    See the module's __doc__ string for more info.
    """
    return _deepcopy(x, {} if memo is None else memo)


class _Nothing:
    pass


_nil = _Nothing()   # (what no memo holds; an object of a class, which `is` tells at once)


def _deepcopy(x, memo):
    cls = type(x)

    if cls is int or cls is str or cls is float or cls is bool or cls is type or x is None:
        return x

    d = id(x)
    y = memo.get(d, _nil)
    if y is not _nil:
        return y

    if cls is list:
        y = _deepcopy_list(x, memo)
    elif cls is dict:
        y = _deepcopy_dict(x, memo)
    elif cls is tuple:
        y = _deepcopy_tuple(x, memo)
    elif cls is set:
        y = set([_deepcopy(a, memo) for a in x])
    elif cls is frozenset:
        y = frozenset([_deepcopy(a, memo) for a in x])
    else:
        y = _deepcopy_other(x, cls, memo)

    # If is its own copy, don't memoize.
    if y is not x:
        memo[d] = y
        _keep_alive(x, memo) # Make sure x lives at least as long as d
    return y


def _deepcopy_other(x, cls, memo):
    if isinstance(x, BaseException):
        raise TypeError("copying an exception ('%s') is not supported by Snakehead yet" % cls.__name__)
    if _module_is(cls, "builtins"):   # a range, a function ...: itself
        return __clone__(x)
    if _module_is(cls, "_dyn_vars"):   # z.__dict__: a dict of its own, no longer z's attributes
        return _deepcopy_dict(x, memo)
    copier = getattr(x, "__deepcopy__", None)
    if copier is not None:
        return copier(memo)
    rv = _reduced(x, "deep")
    if rv is None:
        return _deepcopy_object(x, memo)
    if isinstance(rv, str):
        return x
    if type(rv) is tuple and len(rv) == 3:   # (a call that takes no tuple apart)
        return _reconstruct(x, memo, rv[0], rv[1], rv[2])
    return _reconstruct(x, memo, *rv)


def _deepcopy_list(x, memo):
    y: list = []
    memo[id(x)] = y
    for a in x:
        cls = type(a)
        # (what is its own copy needs no call)
        y.append(a if cls is int or cls is str or cls is float or cls is bool or a is None else _deepcopy(a, memo))
    return y


def _deepcopy_tuple(x, memo):
    for a in x:
        cls = type(a)
        if not (cls is int or cls is str or cls is float or cls is bool or a is None):
            break
    else:
        return x
    y = [_deepcopy(a, memo) for a in x]
    # We're not going to put the tuple in the memo, but it's still important we
    # check for it, in case the tuple contains recursive mutable structures.
    if id(x) in memo:
        return memo[id(x)]
    for k, j in zip(x, y):
        if k is not j:
            return tuple(y)
    return x


def _deepcopy_dict(x, memo):
    y = {}
    memo[id(x)] = y
    for key, value in x.items():
        y[_deepcopy(key, memo)] = _deepcopy(value, memo)
    return y


def _deepcopy_object(x, memo):
    y = __clone__(x)
    memo[id(x)] = y
    for name in __fields__(y):
        if hasattr(y, name):
            held = getattr(y, name)
            if type(held) is list and __alias__(y, name, y, name):
                # a typed list, of which held is a copy: two fields that hold one list both get
                # the list the first one keeps, there before its items are (they may refer to it)
                key = ("field", id(held))
                first = memo.get(key)
                if first is None:
                    __put__(y, name, [])
                    memo[key] = (y, name)
                    __fill__(y, name, [_deepcopy(value, memo) for value in held])
                else:
                    __alias__(y, name, first[0], first[1])
            else:
                __put__(y, name, _deepcopy(held, memo))
    return y


def _flat_attributes(x):
    """The dict of an x.__dict__ whose values are all their own copies; else None. (Such a dict is made for each read of
    `x.__dict__`, so no other place has it, and the memo needs to know nothing of it.)"""
    if getattr(x, "_snk_of", None) is None:
        return None
    held = x._snk_held()
    for key in held:
        a = held[key]
        cls = type(a)
        if not (cls is int or cls is str or cls is float or cls is bool or a is None):
            return None
    return held


def _keep_alive(x, memo):
    """Keeps a reference to the object x in the memo.

    Because we remember objects by their id, we have
    to assure that possibly temporary objects are kept
    alive by referencing them.
    We store a reference at the id of the memo, which should
    normally not be used unless someone tries to deepcopy
    the memo itself...
    """
    kept = memo.get(id(memo), _nil)
    if kept is not _nil:
        kept.append(x)
    else:
        # aha, this is the first one :-)
        memo[id(memo)]=[x]


def _reconstruct(x, memo, func, args,
                 state=None, listiter=None, dictiter=None):
    deep = memo is not None
    if type(args) is tuple and len(args) == 0:
        y = func()
    else:
        if deep and args:
            args = [_deepcopy(arg, memo) for arg in args]
        y = func(*args)
    if deep:
        memo[id(x)] = y

    if state is not None:
        if deep:
            flat = _flat_attributes(state)
            state = flat if flat is not None else _deepcopy(state, memo)
        if hasattr(y, '__setstate__'):
            y.__setstate__(state)
        else:
            if isinstance(state, tuple) and len(state) == 2:
                state, slotstate = state
            else:
                slotstate = None
            if state is not None:
                for key, value in state.items():
                    __put__(y, key, value)
            if slotstate is not None:
                for key, value in slotstate.items():
                    __put__(y, key, value)

    if listiter is not None:
        if deep:
            for item in listiter:
                item = _deepcopy(item, memo)
                y.append(item)
        else:
            for item in listiter:
                y.append(item)
    if dictiter is not None:
        if deep:
            for key, value in dictiter:
                key = _deepcopy(key, memo)
                value = _deepcopy(value, memo)
                y[key] = value
        else:
            for key, value in dictiter:
                y[key] = value
    return y


def replace(obj: Any, /, **changes: Any) -> Any:
    """Return a new object replacing specified fields with new values.

    This is especially useful for immutable objects, like named tuples or
    frozen dataclasses.
    """
    func = getattr(obj, '__replace__', None)
    if func is None:
        raise TypeError(f"replace() does not support {type(obj).__name__} objects")
    return func(**changes)
