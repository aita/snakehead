# snakehead: mode=python
# An if and its else with a function each of one name and one signature, which calls itself, goes on as a value or is made in a loop.
import sys


def pick(k: int) -> int:
    if k > 1:
        def go(n: int) -> int:
            return 0 if n == 0 else 1 + go(n - 1)
    else:
        def go(n: int) -> int:
            return 0 if n == 0 else 2 + go(n - 1)
    f = go
    return go(3) + f(1)


def loop(k: int) -> list[int]:
    out: list[int] = []
    fs = []
    for i in range(k):
        if i % 2:
            def h(n: int) -> int:
                return n + i
        else:
            def h(n: int) -> int:
                return n * 100
        out.append(h(1))
        fs.append(h)
    return out + [f(1) for f in fs]


def signed(k):
    if k:
        def w(n: int) -> int:
            return n
    else:
        def w(n: int) -> int:
            return -n
    return w(2), w


if len(sys.argv) > 5:
    def top(a: int) -> str:
        return "many"
else:
    def top(a: int) -> str:
        return "few"

print(pick(1), pick(2), loop(4), signed(1)[0], signed(0)[1](7), top(1))
