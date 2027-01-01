# snakehead: mode=python
def f(x): return x
def tr():
    VE = ValueError
    TE = TypeError
    a = [(VE, [VE(1), VE(2)], [TE(int)]), ((VE, TE), None, None), ((OSError, VE), [VE(1)], None)]
    for t, l, m in a: print(t, l, m)
tr()
def mk(T, *a): return T(*a)
for T in (ValueError, KeyError, OSError, Exception, TypeError, ExceptionGroup):
    try: print(repr(T("x")) if T is not ExceptionGroup else repr(T("x", [ValueError()])))
    except Exception as e: print(e)
class My(ValueError):
    def __init__(self, a): super().__init__(a, 1)
def g(kind):
    K = ValueError if kind else My
    return repr(K("m"))
print(g(0), g(1))
import traceback
def r(tb):
    return IndexError().with_traceback(tb)
try: raise KeyError(1)
except KeyError as e: tb = e.__traceback__; print(r(tb).__traceback__ is tb)
