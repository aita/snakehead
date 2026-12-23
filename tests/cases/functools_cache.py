"""functools.cache and lru_cache: what is one key, maxsize, cache_info() and cache_clear()."""

import functools
from functools import cache, lru_cache


@cache
def fib(n: int) -> int:
    return n if n < 2 else fib(n - 1) + fib(n - 2)


@lru_cache(maxsize=2)
def small(x: int, y: str = "a", *, z: float = 1.0) -> str:
    print("small", x, y, z)
    return f"{x}{y}{z}"


@functools.lru_cache
def say(s: str) -> None:
    print("say", s)


@lru_cache(maxsize=0)
def zero(x: int) -> int:
    print("zero")
    return x


@cache
def bad(x: float) -> float:
    print("bad", x)
    if x < 0:
        raise ValueError(x)
    return x * 2


print(fib(90), fib.cache_info())
fib.cache_clear()
print(fib.cache_info())
print(
    small(1),
    small(1),
    small(x=1),
    small(1, "a"),
    small(1, "a", z=1.0),
    small(1, z=1.0, y="a"),
    small(1, y="a", z=1.0),
)
print(small.cache_info())
for i in [1, 2, 1, 3, 1, 2]:
    small(i)
print(small.cache_info())
say("a")
say("a")
say(s="a")
print(say.cache_info())
zero(1)
zero(1)
print(zero.cache_info())
for f in [-1.0, -1.0, 2.0, 2.0, -0.0, 0.0]:
    try:
        print(bad(f))
    except ValueError as e:
        print("ValueError", e)
print(bad.cache_info())
g = fib
print(g(10), list(map(fib, [5, 6])), fib.cache_info())
print([fib(i) for i in range(5)], fib(1), fib.cache_info())
print(bad(1.0), bad(1.0), bad.cache_info())
print(bad.cache_info().misses, bad.cache_info()[0])
