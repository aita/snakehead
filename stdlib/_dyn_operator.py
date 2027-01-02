# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: mode=python
"""operator for dynamic code: the operators as functions of any values, itemgetter, attrgetter and
methodcaller (compiler/ocaml/src/syntax/twins.ml).

itemgetter, attrgetter and methodcaller are adapted from CPython 3.14's Lib/operator.py.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
"""

from _dyn_builtins import abs_ as _abs  # (the built-in, whose name this module's own function has)


def lt(a, b, /):
    "Same as a < b."
    return a < b


def le(a, b, /):
    "Same as a <= b."
    return a <= b


def eq(a, b, /):
    "Same as a == b."
    return a == b


def ne(a, b, /):
    "Same as a != b."
    return a != b


def ge(a, b, /):
    "Same as a >= b."
    return a >= b


def gt(a, b, /):
    "Same as a > b."
    return a > b


def is_(a, b, /):
    "Same as a is b."
    return a is b


def is_not(a, b, /):
    "Same as a is not b."
    return a is not b


def add(a, b, /):
    "Same as a + b."
    return a + b


def sub(a, b, /):
    "Same as a - b."
    return a - b


def mul(a, b, /):
    "Same as a * b."
    return a * b


def truediv(a, b, /):
    "Same as a / b."
    return a / b


def floordiv(a, b, /):
    "Same as a // b."
    return a // b


def mod(a, b, /):
    "Same as a % b."
    return a % b


def and_(a, b, /):
    "Same as a & b."
    return a & b


def or_(a, b, /):
    "Same as a | b."
    return a | b


def xor(a, b, /):
    "Same as a ^ b."
    return a ^ b


def pow(a, b, /):
    "Same as a ** b."
    return a ** b


def lshift(a, b, /):
    "Same as a << b."
    return a << b


def rshift(a, b, /):
    "Same as a >> b."
    return a >> b


def concat(a, b, /):
    "Same as a + b, for a and b sequences."
    if not hasattr(a, "__getitem__"):
        raise TypeError(f"'{type(a).__name__}' object can't be concatenated")
    return a + b


def neg(a, /):
    "Same as -a."
    return -a


def pos(a, /):
    "Same as +a."
    return +a


def invert(a, /):
    "Same as ~a."
    return ~a


def inv(a, /):
    "Same as ~a."
    return ~a


def index(a, /):
    "Same as a.__index__()"
    if isinstance(a, int):
        return +a
    if not hasattr(a, "__index__"):
        raise TypeError(f"'{type(a).__name__}' object cannot be interpreted as an integer")
    return a.__index__()


def is_none(a, /):
    "Same as a is None."
    return a is None


def is_not_none(a, /):
    "Same as a is not None."
    return a is not None


def not_(a, /):
    "Same as not a."
    return not a


def truth(a, /):
    "Return True if a is true, False otherwise."
    return True if a else False


def abs(a, /):
    "Same as abs(a)."
    return _abs(a)


def contains(a, b, /):
    "Same as b in a (note reversed operands)."
    return b in a


def countOf(a, b, /):
    "Return the number of items in a which are, or which equal, b."
    count = 0
    for i in a:
        if i is b or i == b:
            count += 1
    return count


def indexOf(a, b, /):
    "Return the first index of b in a."
    for i, j in enumerate(a):
        if j is b or j == b:
            return i
    raise ValueError("sequence.index(x): x not in sequence")


def getitem(a, b, /):
    "Same as a[b]."
    return a[b]


def setitem(a, b, c, /):
    "Same as a[b] = c."
    a[b] = c


def delitem(a, b, /):
    "Same as del a[b]."
    del a[b]


def iadd(a, b, /):
    "Same as a += b."
    a += b
    return a


def isub(a, b, /):
    "Same as a -= b."
    a -= b
    return a


def imul(a, b, /):
    "Same as a *= b."
    a *= b
    return a


def itruediv(a, b, /):
    "Same as a /= b."
    a /= b
    return a


def ifloordiv(a, b, /):
    "Same as a //= b."
    a //= b
    return a


def imod(a, b, /):
    "Same as a %= b."
    a %= b
    return a


def ipow(a, b, /):
    "Same as a **= b."
    a **= b
    return a


def ilshift(a, b, /):
    "Same as a <<= b."
    a <<= b
    return a


def irshift(a, b, /):
    "Same as a >>= b."
    a >>= b
    return a


def iand(a, b, /):
    "Same as a &= b."
    a &= b
    return a


def ior(a, b, /):
    "Same as a |= b."
    a |= b
    return a


def ixor(a, b, /):
    "Same as a ^= b."
    a ^= b
    return a


def iconcat(a, b, /):
    "Same as a += b, for a and b sequences."
    if not hasattr(a, "__getitem__"):
        raise TypeError(f"'{type(a).__name__}' object can't be concatenated")
    a += b
    return a


class itemgetter:
    """
    Return a callable object that fetches the given item(s) from its operand.
    After f = itemgetter(2), the call f(r) returns r[2].
    After g = itemgetter(2, 5, 3), the call g(r) returns (r[2], r[5], r[3])
    """

    def __init__(self, item, /, *items):
        self._snk_items = (item,) + items

    def __call__(self, obj, /):
        if len(self._snk_items) == 1:
            return obj[self._snk_items[0]]
        return tuple([obj[i] for i in self._snk_items])

    def __repr__(self):
        return f"operator.itemgetter({', '.join([repr(i) for i in self._snk_items])})"


def _resolve(obj, attr):
    for name in attr.split("."):
        obj = getattr(obj, name)
    return obj


class attrgetter:
    """
    Return a callable object that fetches the given attribute(s) from its operand.
    After f = attrgetter('name'), the call f(r) returns r.name.
    After g = attrgetter('name', 'date'), the call g(r) returns (r.name, r.date).
    After h = attrgetter('name.first', 'name.last'), the call h(r) returns
    (r.name.first, r.name.last).
    """

    def __init__(self, attr, /, *attrs):
        self._snk_attrs = (attr,) + attrs
        for name in self._snk_attrs:
            if not isinstance(name, str):
                raise TypeError("attribute name must be a string")
        self._snk_name = attr if not attrs and "." not in attr else None   # (the one plain name)

    def __call__(self, obj, /):
        if self._snk_name is not None:
            return getattr(obj, self._snk_name)
        if len(self._snk_attrs) == 1:
            return _resolve(obj, self._snk_attrs[0])
        return tuple([_resolve(obj, a) for a in self._snk_attrs])

    def __repr__(self):
        return f"operator.attrgetter({', '.join([repr(a) for a in self._snk_attrs])})"


class methodcaller:
    """
    Return a callable object that calls the given method on its operand.
    After f = methodcaller('name'), the call f(r) returns r.name().
    After g = methodcaller('name', 'date', foo=1), the call g(r) returns
    r.name('date', foo=1).
    """

    def __init__(self, name, /, *args, **kwargs):
        self._snk_name = name
        if not isinstance(self._snk_name, str):
            raise TypeError("method name must be a string")
        self._snk_args = args
        self._snk_kwargs = kwargs

    def __call__(self, obj, /):
        return getattr(obj, self._snk_name)(*self._snk_args, **self._snk_kwargs)

    def __repr__(self):
        args = [repr(self._snk_name)]
        args.extend([repr(a) for a in self._snk_args])
        args.extend([f"{k}={v!r}" for k, v in self._snk_kwargs.items()])
        return f"operator.methodcaller({', '.join(args)})"
