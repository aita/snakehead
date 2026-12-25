"""Coroutines as tasks against a mock of the core's scheduler (mockcore, SPEC.md 9.4 C6):
async def and await of the host's awaitables, each typed by its result (a Sleep gives an int,
a Fetch a str, a Task nothing); a nested await of a coroutine, which runs inside the same task;
a waiter of a task that failed gets the task's own exception (SPEC.md 9.4 C6: an Oops, an
IndexError), and of one that was cancelled the TaskCancelled, several waiters one object; a
cancel deferred to the end of the tasks stage, one task catching it, one whose
`except Exception` does not (TaskCancelled is under BaseException); a fetch that fails;
try/finally and with around awaits; a task spawned by a task; awaits inside larger expressions
and in a finally clause; a generic coroutine; the host's exception classes raised by the
script, and a subclass of one.

The driver (tasks_run.cpp; run.py under CPython) resumes the tasks one frame at a time, with
garbage made and the collector run between frames in its test mode: coroutines and what they
wait on are held only by the scheduler's table and the coroutines' own fields."""
from types import TracebackType

from mockcore import FetchError, Task, TaskCancelled, fetch, frame, sleep, spawn


class Oops(Exception):
    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


class Span:
    def __init__(self, name: str) -> None:
        self.name = name

    def __enter__(self) -> None:
        print("enter", self.name, frame())

    def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None,
                 tb: TracebackType | None) -> None:
        print("exit", self.name, frame(), exc is not None)


class Counter:
    def __init__(self) -> None:
        self.ticks: list[int] = []

    async def tick(self, n: int) -> int:
        for _ in range(n):
            woke = await sleep(1)
            self.ticks.append(woke)
        return len(self.ticks)

    async def double[T: (int, float)](self, x: T) -> T:
        # a constrained generic async method: checked once per constraint
        woke = await sleep(1)
        self.ticks.append(woke)
        return x * 2


async def nap(n: int) -> int:
    woke = await sleep(n)
    return woke * 10


async def load_all(names: list[str]) -> list[str]:
    out: list[str] = []
    for n in names:
        text = await fetch(n)
        out.append(text)
    return out


async def child(label: str) -> None:
    print("child", label, "starts", frame())
    await sleep(1)
    print("child", label, "ends", frame())


async def walker() -> None:
    print("walker starts", frame())
    w = await nap(2)
    print("walker woke", w, frame())
    texts = await load_all(["ab", "c"])
    print("walker loaded", texts, frame())
    with Span("walk"):
        await sleep(1)
    c = Counter()
    n = await c.tick(2)
    print("walker ticked", n, c.ticks)
    spawn(child("late"))
    print("walker ends", frame())


async def failing(code: int) -> None:
    await sleep(1)
    raise Oops(code)


async def faulting(xs: list[int]) -> None:
    try:
        await sleep(1)
        print("fault ahead", xs[5])
    finally:
        print("faulting cleanup", frame())
        try:   # (suspended with the IndexError held)
            print("faulting waits", await sleep(1), await twice("f"))
        finally:
            print("faulting inner", frame())


async def waiter(name: str, t: Task) -> None:
    try:
        await t
        print(name, "saw done", frame())
    except Oops as e:
        print(name, "saw Oops", e.code, frame())
    except IndexError:
        print(name, "saw IndexError", frame())
    except TaskCancelled:
        print(name, "saw TaskCancelled", frame())


async def witness(name: str, t: Task, seen: list[BaseException]) -> None:
    # several waiters of one task get one object (9.4 C6)
    try:
        await t
        print(name, "saw done", frame())
    except BaseException as e:
        seen.append(e)
        print(name, "saw", type(e).__name__, frame())
        if len(seen) == 2:
            print(name, "same object", seen[0] is seen[1])


async def sleeper() -> None:
    try:
        while True:
            await sleep(1)
            print("sleeper tick", frame())
    finally:
        print("sleeper cleanup", frame())


async def canceller(t: Task, after: int) -> None:
    await sleep(after)
    print("cancelling", t.number(), frame())
    t.cancel()
    print("cancel asked", t.number(), frame())


async def stubborn() -> None:
    try:
        await sleep(5)
    except TaskCancelled:
        print("stubborn ignores the cancel", frame())
    await sleep(1)
    print("stubborn ends", frame())


async def swallower() -> None:
    # `except Exception` does not catch a cancel: TaskCancelled is under BaseException
    try:
        await sleep(5)
    except Exception:
        print("swallower swallowed the cancel", frame())
    print("swallower ends", frame())


async def bad_fetch() -> None:
    try:
        text = await fetch("")
        print("fetched", text)
    except FetchError:
        print("fetch failed", frame())


async def quick(label: str) -> None:
    print("quick", label, "runs", frame())


async def spawner() -> None:
    # spawned in this stage: not resumed before the stage's cancels, so it never starts
    t = spawn(quick("never"))
    t.cancel()
    spawn(waiter("w-never", t))
    await sleep(1)
    print("spawner ends", frame())


class Score:
    def __init__(self) -> None:
        self.points = 0
        self.log: list[str] = []


async def twice[T](x: T) -> list[T]:
    # a generic coroutine
    await sleep(1)
    return [x, x]


async def scaled[T: (int, float)](x: T) -> T:
    # a constrained generic coroutine: checked once per constraint
    await sleep(1)
    return x * 2


async def tagged[T: (int, float), U](x: T, tag: U) -> T:
    # only some type parameters constrained: each combination a partial specialisation
    return x * 2 + len([tag, tag])


async def scorer(sc: Score) -> None:
    # awaits inside larger expressions: operands, arguments, an f-string, an augmented
    # assignment to a field (read before the task waits), a condition
    total = await nap(1) + await nap(1)
    print("scorer total", total, frame())
    sc.log.append(f"fetched {await fetch('xyz')} at {frame()}")
    sc.points += await sleep(1)
    print("scorer points", sc.points, sc.log, frame())
    if len(await load_all(["q"])) == 1:
        print("scorer loaded one", frame())
    while await sleep(1) < 12:
        print("scorer waits", frame())
    try:
        await failing(3)
    except Oops as e:
        print("scorer caught", e.code, frame())
    finally:
        w = await sleep(1)
        print("scorer finally", w, frame())
    print("scorer twice", await twice("ab"), await twice(3), frame())
    print("scorer scaled", await scaled(2), await scaled(1.5), frame())
    print("scorer tagged", await tagged(2, "t"), await tagged(1.5, [0]), frame())
    cc = Counter()
    print("scorer counter", await cc.double(3), await cc.double(2.5), cc.ticks, frame())


async def meddler(sc: Score) -> None:
    await sleep(3)
    sc.points = 100
    print("meddler set points", frame())


class Lost(FetchError):
    """A script's subclass of a host exception class."""

    def __init__(self, code: int) -> None:
        super().__init__()
        self.code = code


def host_exceptions() -> None:
    """The host's exception classes made and raised by the script, a subclass of one caught by
    the host's class, isinstance and type(e).__name__."""
    try:
        raise Lost(3)
    except FetchError as e:
        print("caught", type(e).__name__, isinstance(e, Lost), isinstance(e, Exception))
        if isinstance(e, Lost):
            print("code", e.code)
    try:
        try:
            raise TaskCancelled()
        except Exception:
            print("TaskCancelled caught as an Exception")
    except BaseException as e:
        print("caught", type(e).__name__, isinstance(e, TaskCancelled), isinstance(e, Exception), isinstance(e, FetchError))


def setup() -> None:
    host_exceptions()
    spawn(walker())
    f = spawn(failing(7))
    spawn(waiter("w-fail", f))
    seen_fail: list[BaseException] = []
    spawn(witness("x-fail-1", f, seen_fail))
    spawn(witness("x-fail-2", f, seen_fail))
    g = spawn(faulting([1, 2]))
    spawn(waiter("w-fault", g))
    s = spawn(sleeper())
    spawn(waiter("w-cancel", s))
    seen_cancel: list[BaseException] = []
    spawn(witness("x-cancel-1", s, seen_cancel))
    spawn(witness("x-cancel-2", s, seen_cancel))
    spawn(canceller(s, 2))
    sw = spawn(swallower())
    spawn(waiter("w-swallow", sw))
    spawn(canceller(sw, 1))
    st = spawn(stubborn())
    spawn(canceller(st, 1))
    spawn(bad_fetch())
    q = spawn(quick("first"))
    q.cancel()
    spawn(waiter("w-quick", q))
    spawn(spawner())
    sc = Score()
    spawn(scorer(sc))
    spawn(meddler(sc))


def churn(r: int) -> int:
    """Garbage between frames."""
    junk: list[list[int]] = []
    for i in range(40):
        junk.append([r, i, r * i])
    return len(junk)
