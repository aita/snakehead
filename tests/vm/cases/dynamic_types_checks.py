# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Hashable and the types of functions, asked of objects."""
import types
from collections.abc import Hashable
class OnlyEq:
    def __eq__(self, o): return self is o
class No:
    __hash__ = None
class Below(No): pass
class Again(No):
    def __hash__(self): return 3
class Again2(Again): pass
class NoEq:
    __hash__ = None
    def __eq__(self, o): return True
class Back(OnlyEq):
    def __hash__(self): return 4
class M: pass
class D(No, M): pass
class E(M, Again): pass
class G(Again): __hash__ = None
for k in (OnlyEq, No, Below, Again, Again2, NoEq, Back, M, D, E, G, object):
    try: h = hash(k()) and "hashed"
    except TypeError as e: h = str(e)
    print(k.__name__, isinstance(k(), Hashable), h)
print([isinstance(x, Hashable) for x in (1, "a", [], (), {}, len, No)])
class Dict(dict): pass
print(isinstance(Dict(), Hashable))
def g(): yield 1
class Meth:
    def m(self): pass
print([isinstance(x, types.BuiltinMethodType) for x in ("".join, [].append, len, print, Meth().m, g, Meth.m)])
print([isinstance(x, types.BuiltinFunctionType) for x in ("".join, [].append, len, print, Meth().m, g, Meth.m)])
print([isinstance(x, types.FunctionType) for x in ("".join, len, Meth().m, g, Meth.m, lambda: 1, Meth)])
print([isinstance(x, types.LambdaType) for x in ("".join, len, Meth().m, g, Meth.m, lambda: 1, Meth)])
print([isinstance(x, types.GeneratorType) for x in (g, g(), (i for i in []), iter([]))])
print(type("".join), type(len), type([].append) is types.BuiltinMethodType, type(len) is types.BuiltinFunctionType, type(g) is types.FunctionType)
for x in (1, None, [1], (1,), {1}):
    try: print(types.MappingProxyType(x))
    except TypeError as e: print(e)
print(types.MappingProxyType({1: 2}), types.MappingProxyType("ab")[0])


# (a range's three numbers are no methods, and what cannot be hashed has None for its __hash__)
def ranges(r):
    print(r.start, r.stop, r.step, type(r.start), callable(r.start), getattr(r, "stop"), hasattr(r, "step"), hasattr(r, "nothing"))
    print(r.count(2), r.index(2), callable(getattr(r, "count")), type(r.count).__name__)


ranges(range(3))
ranges(range(2, 9, 3))
for value in ([1], {1: 2}, {1}, bytearray(b"a"), {1: 2}.keys(), {1: 2}.items(), {1: 2}.values(), 1, "a", (1,), frozenset(), range(3)):
    print(type(value).__name__, hasattr(value, "__hash__"), getattr(value, "__hash__") is None, value.__hash__ is None, callable(value.__hash__))
