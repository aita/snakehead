"""Stackful coroutines on the C++ path: what is right, then what it costs (docs/design/coroutines.md)."""
import gc
import sys
from collections.abc import Callable, Iterator
from time import perf_counter_ns


from co import Fiber, done, rss_kb, start
from co import resume as co_resume, suspend as co_suspend


def resume(f: Fiber, v: int) -> int:
    r = co_resume(f, v)
    return r


def suspend(v: int) -> int:
    r = co_suspend(v)
    return r


class Node:
    def __init__(self, v: int) -> None:
        self.v = v
        self.tail = [v, v + 1]


def walk(d: int, n: Node) -> int:
    """d calls deep, each with an object of its own that lives across the suspension."""
    if d == 0:
        return suspend(n.v)
    m = Node(n.v + 1)
    r = walk(d - 1, m)
    return r + m.tail[0]


def looped(rounds: int, d: int) -> int:
    if d == 0:
        s = 0
        for i in range(rounds):
            s += suspend(i)
        return s
    return looped(rounds, d - 1) + 1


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
        suspend(1)
        raise ValueError("deep inside")
    return failing(d - 1)


def guarded(v: int) -> int:
    try:
        return failing(2)
    except ValueError as e:
        got = suspend(100)   # suspended while an exception is handled
        raise KeyError("second") from e


def by_key(v: int) -> int:
    xs = [3, 1, 2]
    xs.sort(key=lambda x: suspend(x))
    return xs[0]


class Odd:
    """Its hash and == are code of the program that a set calls from C++."""
    def __init__(self, v: int) -> None:
        self.v = v

    def __hash__(self) -> int:
        return 1

    def __eq__(self, other: object) -> bool:
        return suspend(self.v) == 0


def by_set(v: int) -> int:
    return len({Odd(1), Odd(2)})


def gen(n: int) -> Iterator[int]:
    for i in range(n):
        yield suspend(i)


def by_for(v: int) -> int:
    s = 0
    for x in gen(3):
        s += x
    return s


def by_next(v: int) -> int:
    return next(gen(3))


def endless(n: int) -> int:
    return endless(n + 1) + 1


def checks() -> None:
    fs: list[Fiber] = []
    for k in range(200):
        fs.append(start(walker(20, k)))
    firsts = 0
    for f in fs:
        firsts += resume(f, 0)
    churn(200_000)
    gc.collect()
    total = 0
    for i in range(len(fs)):
        total += resume(fs[i], 7)
    print("deep, collected between:", firsts, total, all([done(f) for f in fs]))

    g = start(guarded)
    print(resume(g, 0), resume(g, 0))
    try:
        resume(g, 0)
    except KeyError as e:
        import traceback
        traceback.print_exc()
    try:
        resume(g, 0)
    except ValueError as e:
        print("ValueError:", e)
    for name, body in (("a sort's key", by_key), ("a set's __eq__", by_set), ("a generator in a for", by_for), ("next(generator)", by_next)):
        try:
            print("through", name, ":", resume(start(body), 0))
        except RuntimeError as e:
            print("through", name, ": RuntimeError:", e)
    try:
        suspend(1)
    except RuntimeError as e:
        print("RuntimeError:", e)
    try:
        resume(start(endless), 0)
    except RecursionError as e:
        print("RecursionError:", e)
    inner = start(lambda v: walk(3, Node(5)))
    outer = start(lambda v: resume(inner, 0) + suspend(-1))
    print("nested:", resume(outer, 0), resume(outer, 10), resume(inner, 1))


def times() -> None:
    n = 200_000
    for d in (0, 5, 20, 100):
        f = start(looper(n + 1, d))
        resume(f, 0)
        t = perf_counter_ns()
        for i in range(n):
            resume(f, 1)
        print("round trip, depth", d, (perf_counter_ns() - t) / n, "ns")
    m = 100_000
    t = perf_counter_ns()
    for i in range(m):
        resume(start(lambda v: v), 0)
    print("made, run, ended (stack from the pool)", (perf_counter_ns() - t) / m, "ns")


def memory(d: int, k: int) -> None:
    """k of them suspended at depth d at once, none of the stacks used before (a process of its own)."""
    before = rss_kb()
    many: list[Fiber] = []
    t = perf_counter_ns()
    for i in range(k):
        try:
            f = start(walker(d, 1))
        except RuntimeError as e:
            print("after", i, "of them:", e)
            break
        resume(f, 0)
        many.append(f)
    n = len(many)
    print("depth", d, ":", n, "suspended, each", (rss_kb() - before) * 1024 // n, "bytes resident,", (perf_counter_ns() - t) // n, "ns to make and stop")


if len(sys.argv) > 2:
    memory(int(sys.argv[1]), int(sys.argv[2]))
else:
    checks()
    times()
