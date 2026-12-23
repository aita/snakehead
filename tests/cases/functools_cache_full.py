"""A full lru_cache, and a dict used as a queue: the oldest entry is found at once."""

from functools import lru_cache


@lru_cache(maxsize=10000)
def f(x: int) -> int:
    return x


s = 0
for i in range(80000):
    s += f(i)
print(s, f.cache_info())
print(f(79999), f(70000), f(69999), f.cache_info())

def queue() -> None:
    d = {i: i for i in range(50000)}
    k = -1
    while len(d) > 10:
        for k in d:
            break
        del d[k]
    d[k] = -1
    print(k, d)
    del d[49995]
    del d[49990]
    d.popitem()
    for k in d:
        print(k, end=" ")
    d.clear()
    d[1] = 2
    print(d)


queue()
