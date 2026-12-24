# SPDX-License-Identifier: MIT AND PSF-2.0
# snakehead: dynamic
"""operator for dynamic code: what `import operator` means in a module of dynamic code
(Semantic.Dyn_operator), where each function takes and gives any values. Typed code has
operator.py's, typed. In CPython too _operator is the module that operator takes its functions from.

The functions' docstrings are CPython 3.14's Modules/_operator.c (also Lib/operator.py, which
itemgetter, attrgetter and methodcaller follow).
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: functions for the three classes, whose results are functions.
"""

__all__ = [
    "lt", "le", "eq", "ne", "ge", "gt", "not_", "truth", "is_", "is_not", "is_none",
    "is_not_none", "add", "sub", "mul", "truediv", "floordiv", "mod", "pow", "lshift", "rshift",
    "and_", "or_", "xor", "neg", "pos", "invert", "inv", "abs", "index", "concat", "contains",
    "countOf", "indexOf", "getitem", "setitem", "delitem", "iadd", "isub", "imul", "itruediv",
    "ifloordiv", "imod", "ipow", "ilshift", "irshift", "iand", "ior", "ixor", "iconcat",
    "itemgetter", "attrgetter", "methodcaller",
]


def lt(a, b, /):
    """Same as a < b."""
    return a < b


def le(a, b, /):
    """Same as a <= b."""
    return a <= b


def eq(a, b, /):
    """Same as a == b."""
    return a == b


def ne(a, b, /):
    """Same as a != b."""
    return a != b


def ge(a, b, /):
    """Same as a >= b."""
    return a >= b


def gt(a, b, /):
    """Same as a > b."""
    return a > b


def not_(a, /):
    """Same as not a."""
    return not a


def truth(a, /):
    """Return True if a is true, False otherwise."""
    return True if a else False


def is_(a, b, /):
    """Same as a is b."""
    return a is b


def is_not(a, b, /):
    """Same as a is not b."""
    return a is not b


def is_none(a, /):
    """Same as a is None."""
    return a is None


def is_not_none(a, /):
    """Same as a is not None."""
    return a is not None


def add(a, b, /):
    """Same as a + b."""
    return a + b


def sub(a, b, /):
    """Same as a - b."""
    return a - b


def mul(a, b, /):
    """Same as a * b."""
    return a * b


def truediv(a, b, /):
    """Same as a / b."""
    return a / b


def floordiv(a, b, /):
    """Same as a // b."""
    return a // b


def mod(a, b, /):
    """Same as a % b."""
    return a % b


def pow(a, b, /):
    """Same as a ** b."""
    return a ** b


def lshift(a, b, /):
    """Same as a << b."""
    return a << b


def rshift(a, b, /):
    """Same as a >> b."""
    return a >> b


def and_(a, b, /):
    """Same as a & b."""
    return a & b


def or_(a, b, /):
    """Same as a | b."""
    return a | b


def xor(a, b, /):
    """Same as a ^ b."""
    return a ^ b


def neg(a, /):
    """Same as -a."""
    return -a


def pos(a, /):
    """Same as +a."""
    return +a


def invert(a, /):
    """Same as ~a."""
    return ~a


def inv(a, /):
    """Same as ~a."""
    return ~a


def abs(a, /):
    """Same as abs(a)."""
    # (abs(a), whose name is this function's here; 0 - a, not -a: abs(0.0) is 0.0)
    if isinstance(a, (int, float)):
        return +a if a > 0 else 0 - a
    if not hasattr(a, "__abs__"):
        raise TypeError(f"bad operand type for abs(): '{type(a).__name__}'")
    return a.__abs__()


def index(a, /):
    """Same as a.__index__()"""
    if isinstance(a, int):
        return int(a)
    if not hasattr(a, "__index__"):
        raise TypeError(f"'{type(a).__name__}' object cannot be interpreted as an integer")
    return a.__index__()


def concat(a, b, /):
    """Same as a + b, for a and b sequences."""
    if not hasattr(a, "__getitem__"):
        raise TypeError(f"'{type(a).__name__}' object can't be concatenated")
    return a + b


def contains(a, b, /):
    """Same as b in a (note reversed operands)."""
    return b in a


def countOf(a, b, /):
    """Return the number of items in a which are, or which equal, b."""
    n = 0
    for x in a:
        if x is b or x == b:
            n += 1
    return n


def indexOf(a, b, /):
    """Return the first index of b in a."""
    i = 0
    for x in a:
        if x is b or x == b:
            return i
        i += 1
    raise ValueError("sequence.index(x): x not in sequence")


def getitem(a, b, /):
    """Same as a[b]."""
    return a[b]


def setitem(a, b, c, /):
    """Same as a[b] = c."""
    a[b] = c


def delitem(a, b, /):
    """Same as del a[b]."""
    del a[b]


def iadd(a, b, /):
    """Same as a += b."""
    a += b
    return a


def isub(a, b, /):
    """Same as a -= b."""
    a -= b
    return a


def imul(a, b, /):
    """Same as a *= b."""
    a *= b
    return a


def itruediv(a, b, /):
    """Same as a /= b."""
    a /= b
    return a


def ifloordiv(a, b, /):
    """Same as a //= b."""
    a //= b
    return a


def imod(a, b, /):
    """Same as a %= b."""
    a %= b
    return a


def ipow(a, b, /):
    """Same as a **= b."""
    a **= b
    return a


def ilshift(a, b, /):
    """Same as a <<= b."""
    a <<= b
    return a


def irshift(a, b, /):
    """Same as a >>= b."""
    a >>= b
    return a


def iand(a, b, /):
    """Same as a &= b."""
    a &= b
    return a


def ior(a, b, /):
    """Same as a |= b."""
    a |= b
    return a


def ixor(a, b, /):
    """Same as a ^= b."""
    a ^= b
    return a


def iconcat(a, b, /):
    """Same as a += b, for a and b sequences."""
    if not hasattr(a, "__getitem__"):
        raise TypeError(f"'{type(a).__name__}' object can't be concatenated")
    a += b
    return a


def itemgetter(item, /, *items):
    """Return a callable object that fetches the given item(s) from its operand."""
    if not items:
        return lambda obj: obj[item]
    all_items = (item,) + items
    return lambda obj: tuple([obj[i] for i in all_items])


def _resolve(obj, path):
    for name in path:
        obj = getattr(obj, name)
    return obj


def attrgetter(attr, /, *attrs):
    """Return a callable object that fetches the given attribute(s) from its operand."""
    paths = []
    for a in (attr,) + attrs:
        if not isinstance(a, str):
            raise TypeError("attribute name must be a string")
        paths.append(a.split("."))
    if not attrs:
        path = paths[0]
        return lambda obj: _resolve(obj, path)
    return lambda obj: tuple([_resolve(obj, p) for p in paths])


def methodcaller(name, /, *args):
    """Return a callable object that calls the given method on its operand."""
    if not isinstance(name, str):
        raise TypeError("method name must be a string")
    return lambda obj: getattr(obj, name)(*args)
