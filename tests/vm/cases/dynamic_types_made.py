# SPDX-License-Identifier: MIT
# snakehead: mode=python
# The names of types that dynamic code has as values
import types
from types import MethodType, NoneType, SimpleNamespace, FunctionType
class C:
    def m(self): return 1
def f(self, x=1): return (type(self).__name__, x)
c = C()
c.g = types.MethodType(f, c)
print(c.g(5), c.g(), isinstance(c.m, MethodType), isinstance(c.g, MethodType), isinstance(f, MethodType), type(c.m) is MethodType)
print(isinstance(None, NoneType), type(None) is types.NoneType, isinstance(..., types.EllipsisType), type(NotImplemented) is types.NotImplementedType)
async def co(): pass
x = co()
print(isinstance(x, types.CoroutineType), type(x) is types.CoroutineType, x.__class__ in {types.GeneratorType, types.CoroutineType}); x.close()
import math
print(isinstance(math, types.ModuleType), isinstance(len, types.BuiltinFunctionType), isinstance([].append, types.BuiltinMethodType))
print(types.MethodType.__name__, types.NoneType, types.FunctionType is FunctionType)
@types.coroutine
def gen(a):
    r = yield a
    return r
async def user(): return await gen(3)
u = user(); print(u.send(None))
try: u.send(8)
except StopIteration as e: print(e.value)
print(isinstance(int | str, types.UnionType), type(int | None) is types.UnionType)
for a in (1, c), (f, None), (f,):
    try: types.MethodType(*a)
    except TypeError as e: print("TE")
m = types.MethodType(f, 5); print(m(), m.__self__, m.__func__ is f)
