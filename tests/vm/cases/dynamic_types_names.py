# SPDX-License-Identifier: MIT
# snakehead: mode=python
import types
from types import SimpleNamespace, MappingProxyType, GeneratorType
def g(): yield 1
def f(): pass
print(isinstance(g(), GeneratorType), isinstance(g, types.FunctionType), type(f) is types.FunctionType, isinstance(3, types.LambdaType), isinstance(lambda: 1, types.LambdaType))
print(isinstance(len, types.BuiltinFunctionType), isinstance(None, types.NoneType))
n = types.SimpleNamespace(a=1, b=2)
n.c = [3]
print(n, n.a, n == SimpleNamespace(a=1, b=2, c=[3]), SimpleNamespace() == 3)
del_ = SimpleNamespace({"x": 1}, y=2)
print(del_, vars(del_), del_.x + del_.y, type(n).__name__, isinstance(n, SimpleNamespace))
try: print(n.zz)
except AttributeError as e: print("no zz")
d = {"a": 1}
m = MappingProxyType(d)
d["b"] = 2
print(m, m["b"], len(m), list(m), "a" in m, m.get("z", 9), dict(m), m == {"a": 1, "b": 2}, list(m.items()), m | {"c": 3})
try: m["x"] = 1
except TypeError as e: print(e)
try: m["zz"]
except KeyError as e: print(repr(e))
print(repr(types.GeneratorType), types.FunctionType.__name__)
print({**m}, sorted(m.keys()))
def h(**k): return k
print(h(**m))
print(type(m).__name__)
def inner():
    import types
    from types import SimpleNamespace as N
    return N(q=types.SimpleNamespace())
print(inner())
