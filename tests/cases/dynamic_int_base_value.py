# snakehead: mode=python
"""int held as a value and called with a base."""
import functools
def f(t, *a, **k): return t(*a, **k)
def e(g):
    try: return g()
    except (TypeError, ValueError) as x: return type(x).__name__, str(x)
b = functools.partial(int, base=2)
print(b("101"), f(int, "ff", 16), f(int, "0x1f", base=0), f(int, b"12", 8), f(int, "7"), f(int), e(lambda: f(int, 5, 2)), e(lambda: f(int, "9", 8)), e(lambda: f(int, "1", 99)))
