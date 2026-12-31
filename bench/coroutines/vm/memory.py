"""Coroutines of the register VM that stop beneath calls (frames.patch): what is right, then what it costs.

`co_suspend` and `co_body` are known to the patched VM by their names. Without the patch, and in CPython,
co_suspend is an ordinary function that stops nothing.
"""
import gc
import sys
from collections.abc import Callable, Generator
from time import perf_counter_ns


def co_suspend(v: int) -> int:
    try:   # (a handler: MIR's JIT makes no unit of it and does not take it in, so the patched code is what runs)
        v += 1 if v < 0 else 0
    except KeyError:
        return -1
    return v


def co_body(f: Callable[[int], int], v: int) -> Generator[int, int, int]:
    r = f(v)
    yield r
    return r


class Node:
    def __init__(self, v: int) -> None:
        self.v = v
        self.tail = [v, v + 1]


def walk(d: int, n: Node) -> int:
    if d == 0:
        return co_suspend(n.v)
    m = Node(n.v + 1)
    r = walk(d - 1, m)
    return r + m.tail[0]


def looped(rounds: int, d: int) -> int:
    if d == 0:
        s = 0
        for i in range(rounds):
            s += co_suspend(i)
        return s
    return looped(rounds, d - 1) + 1


def g_looped(rounds: int, d: int) -> Generator[int, int, int]:
    if d == 0:
        s = 0
        for i in range(rounds):
            r = yield i
            s += r
        return s
    t = yield from g_looped(rounds, d - 1)
    return t + 1


def walker(d: int, k: int) -> Callable[[int], int]:
    return lambda v: walk(d, Node(k))


def looper(rounds: int, d: int) -> Callable[[int], int]:
    return lambda v: looped(rounds, d)


def churn(n: int) -> int:
    keep: list[Node] = []
    for i in range(n):
        keep.append(Node(i))
        if len(keep) > 50:
            keep = []
    return len(keep)


def failing(d: int) -> int:
    if d == 0:
        co_suspend(1)
        raise ValueError("deep inside")
    return failing(d - 1)


def guarded(v: int) -> int:
    try:
        return failing(2)
    except ValueError as e:
        co_suspend(100)
        raise KeyError("second") from e


def by_key(v: int) -> int:
    xs = [3, 1, 2]
    xs.sort(key=lambda x: co_suspend(x))
    return xs[0]


def gen(n: int) -> Generator[int, None, None]:
    for i in range(n):
        yield co_suspend(i)


def by_for(v: int) -> int:
    s = 0
    for x in gen(3):
        s += x
    return s


def closing(v: int) -> int:
    try:
        return failing(1)
    finally:
        print("its finally ran")


def checks() -> None:
    fs: list[Generator[int, int, int]] = []
    firsts = 0
    for k in range(200):
        g = co_body(walker(20, k), 0)
        firsts += next(g)
        fs.append(g)
    churn(100_000)
    gc.collect()
    total = 0
    for g in fs:
        total += g.send(7)
    print("deep, collected between:", firsts, total)
    g = co_body(guarded, 0)
    print(next(g), g.send(0))
    try:
        g.send(0)
    except KeyError:
        import traceback
        traceback.print_exc()
    try:
        print(next(co_body(by_key, 0)))
    except RuntimeError as e:
        print("through a sort's key: RuntimeError:", e)
    g = co_body(by_for, 0)
    print("through a generator in a for:", next(g), g.send(10), g.send(20), g.send(30))
    g = co_body(closing, 0)
    print(next(g))
    g.close()


def times() -> None:
    n = 100_000
    for d in (0, 5, 20, 100):
        g = co_body(looper(n + 1, d), 0)
        next(g)
        t = perf_counter_ns()
        for i in range(n):
            g.send(1)
        a = (perf_counter_ns() - t) / n
        k = n // (d // 5 + 1)
        h = g_looped(k + 1, d)
        next(h)
        t = perf_counter_ns()
        for i in range(k):
            h.send(1)
        print("round trip, depth", d, ": frames", round(a, 1), "ns, yield from", round((perf_counter_ns() - t) / k, 1), "ns")
    m = 50_000
    t = perf_counter_ns()
    for i in range(m):
        next(co_body(lambda v: v, 0))
    print("made, run:", round((perf_counter_ns() - t) / m, 1), "ns")
    t = perf_counter_ns()
    for i in range(m // 5):
        g = co_body(looper(1, 20), 0)
        next(g)
        g.send(1)
    print("made, stopped once at depth 20, ended:", round((perf_counter_ns() - t) * 5 / m, 1), "ns")



from snakehead import heap_info

def one(d: int, deep: bool) -> int:
    gc.collect()
    before = heap_info().live_bytes
    held = [co_body(looper(3, d), 0) if deep else g_looped(3, d) for i in range(500)]
    for g in held:
        next(g)
    gc.collect()
    return (heap_info().live_bytes - before) // 500

def flush() -> None:
    churn(1000)
    gc.collect()

for d in (0, 20, 100):
    a = one(d, True)
    flush()
    b = one(d, False)
    flush()
    print("depth", d, "frames", a, "yield from", b)
