"""One program for all: under PyPy with its own stackless (pypy/), here compiled (cpp/) and on the VM (vm/)."""
import sys
from collections.abc import Callable
from time import perf_counter

from tasklets import TaskletExit, channel, getcurrent, getmain, getruncount, run, schedule, tasklet


def order() -> None:
    def w(n: str) -> Callable[[], None]:
        def f() -> None:
            for i in range(3):
                print(n, i, end=" ")
                schedule()
        return f
    for n in ("a", "b", "c"):
        tasklet(w(n))()
    print("count", getruncount(), end=" ")
    run()
    print("| count", getruncount(), getcurrent() is getmain())


def preferences() -> None:
    for p in (-1, 0, 1):
        ch: channel[int] = channel()
        ch.preference = p

        def r() -> None:
            for i in range(3):
                print("r%d" % ch.receive(), end=" ")

        def s() -> None:
            for i in range(3):
                ch.send(i + 1)
                print("s%d" % (i + 1), end=" ")

        tasklet(r)()
        tasklet(s)()
        run()
        print("| preference", p, "balance", ch.balance)


def ring() -> None:
    """Values through a chain of tasklets, each deep in calls."""
    first: channel[int] = channel()

    def adder(a: "channel[int]", b: "channel[int]") -> Callable[[], None]:
        def deep(k: int) -> int:
            return deep(k - 1) + 1 if k > 0 else a.receive()

        def f() -> None:
            for i in range(3):
                b.send(deep(10))
        return f

    a = first
    for i in range(20):
        b: channel[int] = channel()
        tasklet(adder(a, b))()
        a = b
    got: list[int] = []

    def feed() -> None:
        for i in range(3):
            first.send(i)

    tasklet(feed)()
    for i in range(3):
        got.append(a.receive())
    run()
    print("ring", got)


def killed() -> None:
    ch: channel[int] = channel()

    def f() -> None:
        try:
            ch.receive()
        except TaskletExit:
            print("exit", end=" ")
            raise
        finally:
            print("finally", end=" ")

    t = tasklet(f)()
    run()
    print(t.alive, t.blocked, ch.balance, end=" ")
    t.kill()
    print("then", t.alive)


def errors() -> None:
    ch: channel[int] = channel()

    def f() -> None:
        try:
            ch.receive()
        except KeyError as e:
            print("in the receiver:", repr(e))

    tasklet(f)()
    run()
    ch.send_exception(KeyError("k"))
    run()
    try:
        ch.receive()
    except RuntimeError as e:
        print("nobody left: RuntimeError:", e)


def uncaught() -> None:
    def deep(k: int) -> None:
        if k == 0:
            schedule()
            raise ValueError("in a tasklet")
        deep(k - 1)

    tasklet(lambda: deep(3))()
    try:
        run()
    except ValueError as e:
        print("in main:", e)


def yields(n: int, d: int) -> int:
    if d > 0:
        return yields(n, d - 1) + 1
    for i in range(n):
        schedule()
    return 0


def yielder(n: int, d: int) -> Callable[[], None]:
    def f() -> None:
        yields(n, d)
    return f


def nothing() -> None:
    pass


def times() -> None:
    n = 50_000
    for d in (0, 20):
        best = 1e9
        for k in range(3):
            tasklet(yielder(n, d))()
            tasklet(yielder(n, d))()
            t = perf_counter()
            run()
            best = min(best, (perf_counter() - t) / (2 * n) * 1e9)
        print("schedule, depth", d, ":", round(best), "ns")
    ch: channel[int] = channel()

    def s() -> None:
        for i in range(n):
            ch.send(1)

    def r() -> None:
        for i in range(n):
            ch.receive()

    tasklet(r)()
    tasklet(s)()
    t = perf_counter()
    run()
    print("a value through a channel:", round((perf_counter() - t) / n * 1e9), "ns")
    t = perf_counter()
    for k in range(n // 100):
        for i in range(100):
            tasklet(nothing)()
        run()
    print("made, run, ended:", round((perf_counter() - t) / n * 1e9), "ns")


if len(sys.argv) > 1:
    times()
else:
    order()
    preferences()
    ring()
    killed()
    errors()
    uncaught()
