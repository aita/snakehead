# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""functools for dynamic code: cache, lru_cache, partial, reduce, cmp_to_key,
update_wrapper, wraps and singledispatch
(compiler/ocaml/src/syntax/twins.ml).

Adapted from CPython 3.14's Lib/functools.py (written by Nick Coghlan, Raymond Hettinger and Łukasz
Langa; Copyright (C) 2006 Python Software Foundation). Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: lru_cache is a class that holds the results in a dict, the oldest use first; partial has no
Placeholder; update_wrapper keeps the wrapped function, and the names are read from it; singledispatch is
a class, and takes the implementation of the class nearest to the argument's by issubclass().
"""

from _dyn_class_parts import attributes as _attributes
from _dyn_docs import doc_of as _doc_of

_missing = object()


def reduce(function, iterable, /, *more, initial=_missing):
    """Apply a function of two arguments cumulatively to the items of an iterable, from left to right."""
    if more:
        if len(more) > 1:
            raise TypeError(f"reduce() takes at most 3 arguments ({len(more) + 2} given)")
        initial = more[0]
    try:
        it = iter(iterable)
    except TypeError:
        raise TypeError("reduce() arg 2 must support iteration") from None
    if initial is _missing:
        value = next(it, _missing)
        if value is _missing:
            raise TypeError("reduce() of empty iterable with no initial value")
    else:
        value = initial
    for element in it:
        value = function(value, element)
    return value


_kwd_mark = (object(),)


class CacheInfo:
    def __init__(self, hits, misses, maxsize, currsize):
        self.hits = hits
        self.misses = misses
        self.maxsize = maxsize
        self.currsize = currsize

    def __repr__(self):
        return f"CacheInfo(hits={self.hits}, misses={self.misses}, maxsize={self.maxsize}, currsize={self.currsize})"


class _lru_cache_wrapper:
    def __init__(self, function, maxsize, typed):
        self.__wrapped__ = function
        self.__name__ = function.__name__
        self._snk_maxsize = maxsize
        self._snk_typed = typed
        self._snk_results = {}
        self._snk_hits = 0
        self._snk_misses = 0
        _copy_attributes(self, function)

    def __call__(self, *args, **kwds):
        # (_make_key: a call's arguments one after the other, a mark before those by keyword)
        key = args
        if kwds:
            key = key + _kwd_mark
            for item in kwds.items():
                key = key + item
        if self._snk_typed:
            key = key + tuple([type(a) for a in args])
            if kwds:
                key = key + tuple([type(v) for v in kwds.values()])
        elif len(key) == 1 and (type(key[0]) is int or type(key[0]) is str):
            key = key[0]
        results = self._snk_results
        result = results.get(key, _missing)
        if result is not _missing:
            self._snk_hits += 1
            if self._snk_maxsize is not None:   # the last used is the last in the dict
                del results[key]
                results[key] = result
            return result
        self._snk_misses += 1
        result = self.__wrapped__(*args, **kwds)
        if self._snk_maxsize is None:
            results[key] = result
        elif self._snk_maxsize > 0:
            if key not in results and len(results) >= self._snk_maxsize:
                del results[next(iter(results))]
            results[key] = result
        return result

    def cache_info(self):
        """Report cache statistics"""
        return CacheInfo(self._snk_hits, self._snk_misses, self._snk_maxsize, len(self._snk_results))

    def cache_clear(self):
        """Clear the cache and cache statistics"""
        self._snk_results.clear()
        self._snk_hits = 0
        self._snk_misses = 0

    def cache_parameters(self):
        return {"maxsize": self._snk_maxsize, "typed": self._snk_typed}


def lru_cache(maxsize=128, typed=False):
    """Least-recently-used cache decorator.

    If *maxsize* is set to None, the LRU features are disabled and the cache
    can grow without bound.
    """
    if isinstance(maxsize, int):
        maxsize = max(maxsize, 0)
    elif maxsize is not None:
        if not callable(maxsize):
            raise TypeError("Expected first argument to be an integer, a callable, or None")
        return _lru_cache_wrapper(maxsize, 128, False)   # @lru_cache without parentheses

    def decorating_function(user_function):
        return _lru_cache_wrapper(user_function, maxsize, typed)

    return decorating_function


def cache(user_function, /):
    'Simple lightweight unbounded cache.  Sometimes called "memoize".'
    return _lru_cache_wrapper(user_function, None, False)


class partial:
    """Create a new function with partial application of the given arguments
    and keywords.
    """

    def __init__(self, func, /, *args, **keywords):
        if not callable(func):
            raise TypeError("the first argument must be callable")
        if isinstance(func, partial):
            args = func.args + args
            merged = dict(func.keywords)
            merged.update(keywords)
            keywords = merged
            func = func.func
        self.func = func
        self.args = args
        self.keywords = keywords

    def __call__(self, /, *args, **keywords):
        if not self.keywords:
            func = self.func
            given = self.args + args if args else self.args
            if not keywords:
                return func(*given)
            return func(*given, **keywords)
        given = dict(self.keywords)
        given.update(keywords)
        return self.func(*self.args, *args, **given)

    def __repr__(self):
        args = [repr(self.func)]
        args.extend([repr(x) for x in self.args])
        args.extend([f"{k}={v!r}" for (k, v) in self.keywords.items()])
        return f"functools.partial({', '.join(args)})"


class singledispatch:
    """Transforms a function into a generic function, which can have different behaviours depending upon the
    type of its first argument."""

    def __init__(self, func):
        self.__wrapped__ = func
        self.__name__ = func.__name__
        self.registry = {object: func}
        self._snk_found = {}

    def dispatch(self, cls):
        """The implementation for a class: that registered for it, or for the nearest class above it."""
        if cls in self._snk_found:
            return self._snk_found[cls]
        best = object
        for t in self.registry:
            if t is not object and issubclass(cls, t):
                if issubclass(t, best):
                    best = t
                elif not issubclass(best, t):
                    raise RuntimeError(f"Ambiguous dispatch: {best} or {t}")
        self._snk_found[cls] = self.registry[best]
        return self.registry[best]

    def register(self, cls, func=None):
        """Registers an implementation for the class: register(cls, func), or the decorator @register(cls)."""
        if not isinstance(cls, type):
            if func is None:
                raise TypeError(f"Invalid first argument to `register()`: {cls!r}. Use either `@register(some_class)` or plain `@register` on an annotated function.")
            raise TypeError(f"Invalid first argument to `register()`. {cls!r} is not a class or union type.")
        if func is None:
            return lambda f: self.register(cls, f)
        self.registry[cls] = func
        self._snk_found.clear()
        return func

    def __call__(self, *args, **kw):
        if not args:
            raise TypeError(f"{self.__name__} requires at least 1 positional argument")
        return self.dispatch(type(args[0]))(*args, **kw)

    def __repr__(self):
        return repr(self.__wrapped__)


class _Key:
    def __init__(self, compare, obj):
        self._snk_compare = compare
        self.obj = obj

    def _snk_other(self, other):
        if type(other) is not _Key:
            raise TypeError("other argument must be K instance")
        return other.obj

    def __lt__(self, other):
        return self._snk_compare(self.obj, self._snk_other(other)) < 0

    def __gt__(self, other):
        return self._snk_compare(self.obj, self._snk_other(other)) > 0

    def __eq__(self, other):
        return self._snk_compare(self.obj, self._snk_other(other)) == 0

    def __le__(self, other):
        return self._snk_compare(self.obj, self._snk_other(other)) <= 0

    def __ge__(self, other):
        return self._snk_compare(self.obj, self._snk_other(other)) >= 0


def cmp_to_key(mycmp):
    """Convert a cmp= function into a key= function"""
    return lambda obj: _Key(mycmp, obj)


def update_wrapper(wrapper, wrapped, assigned=None, updated=None):
    """Update a wrapper function to look like the wrapped function

    wrapper is the function to be updated
    wrapped is the original function"""
    if assigned is WRAPPER_ASSIGNMENTS:
        assigned = None
    if updated is WRAPPER_UPDATES:
        updated = None
    if (
        assigned is None
        and type(wrapper).__name__ == "function"
        and hasattr(wrapped, "__name__")
    ):
        _function_wraps(wrapper, wrapped)
        if updated is None:
            return wrapper
    else:
        for attr in _ASSIGNED if assigned is None else assigned:
            if attr == "__doc__":
                try:
                    setattr(wrapper, attr, _doc_of(wrapped))
                except TypeError:
                    pass  # (nothing of the program reads a __doc__)
            elif attr in _NOT_SET:
                pass  # (a function's own here)
            elif hasattr(wrapped, attr):
                setattr(wrapper, attr, getattr(wrapped, attr))
        wrapper.__wrapped__ = wrapped
    for attr in ("__dict__",) if updated is None else updated:
        if attr == "__dict__":
            _copy_attributes(wrapper, wrapped)
        else:
            getattr(wrapper, attr).update(getattr(wrapped, attr, {}))
    return wrapper


def _copy_attributes(wrapper, wrapped):
    """wrapper.__dict__.update(wrapped.__dict__), of a function's attributes"""
    theirs = _attributes(wrapped)
    if theirs is not None:
        for name in theirs:
            setattr(wrapper, name, theirs[name])


_ASSIGNED = ("__name__", "__qualname__", "__doc__")
_NOT_SET = ("__module__", "__annotate__", "__type_params__")
WRAPPER_ASSIGNMENTS = ("__module__", "__name__", "__qualname__", "__doc__", "__annotate__", "__type_params__")
WRAPPER_UPDATES = ("__dict__",)


def wraps(wrapped, assigned=WRAPPER_ASSIGNMENTS, updated=WRAPPER_UPDATES):
    """Decorator factory to apply update_wrapper() to a wrapper function"""
    return lambda wrapper: update_wrapper(wrapper, wrapped, assigned, updated)
