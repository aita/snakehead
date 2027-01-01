# snakehead: mode=python
import traceback
def f(): raise ValueError(1)
def g(): f()
def tbs(e):
    out = []
    for x in [e]:
        t = x.__traceback__
        while t is not None:
            out.append(t.tb_lineno); t = t.tb_next
    return out
kept = {}
try: g()
except ValueError as e: kept["e"] = e
print(tbs(kept["e"]), kept["e"].__traceback__ is kept["e"].__traceback__, type(kept["e"].__traceback__).__name__)
x = kept["e"]
y = TypeError(2)
y.__traceback__ = x.__traceback__
print(y.__traceback__ is x.__traceback__, tbs(y))
print(KeyError().__traceback__, getattr(x, "__traceback__") is not None, hasattr(x, "__traceback__"))
z = [y][0].with_traceback(x.__traceback__.tb_next); print(tbs(z), z is y)
print(len(traceback.format_tb(x.__traceback__)), len(traceback.extract_tb(x.__traceback__)))
z.__traceback__ = None; print(z.__traceback__)
try: z.__traceback__ = 5
except TypeError as q: print(q)
try: x.__traceback__.foo
except AttributeError as q: print(q)
print(getattr(x.__traceback__, "foo", 3), hasattr(x.__traceback__, "tb_next"), hasattr(x.__traceback__, "zz"))
def deco(e, tb): return e.with_traceback(tb)
print(tbs(deco(y, x.__traceback__)))
ff = y.with_traceback; print(ff(None) is y, y.__traceback__)
