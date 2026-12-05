"""The CPython twin of mockcore.cppm (mockcore.pyi describes both): the same scheduler, which
drives the coroutines with send() and throw(), without asyncio. A waiter of a task that faulted
gets TaskFailed with the original exception as its cause (decision D6). TaskFailed and
TaskCancelled are this host's own exceptions, as in mockcore.cppm."""
from __future__ import annotations

from collections.abc import Coroutine, Generator
from typing import Any

# what compiled code reports as faults (SPEC.md 4.1)
FAULTS = (IndexError, KeyError, ZeroDivisionError, OverflowError, AssertionError, RecursionError,
          MemoryError, ValueError, TypeError, RuntimeError)

_now = 0


class TaskFailed(Exception):
    """What a waiter gets at its suspension when the task it waits on faulted."""


class TaskCancelled(Exception):
    """What a cancelled task gets where it waits, and what its waiters get."""


class _Awaitable:
    def __init__(self) -> None:
        self.error: BaseException | None = None

    def ready(self) -> bool:
        raise NotImplementedError

    def result(self) -> Any:
        return None

    def __await__(self) -> Generator[Any, None, Any]:
        # the coroutine yields what it waits on to the scheduler, as compiled code does
        if not self.ready():
            yield self
        if self.error is not None:
            raise self.error
        return self.result()


class Sleep(_Awaitable):
    def __init__(self, due: int) -> None:
        super().__init__()
        self.due = due

    def ready(self) -> bool:
        return _now >= self.due

    def result(self) -> int:
        return self.due


class Fetch(_Awaitable):
    def __init__(self, due: int, text: str) -> None:
        super().__init__()
        self.due = due
        self.text = text

    def ready(self) -> bool:
        return self.error is not None or _now >= self.due

    def result(self) -> str:
        return self.text


class Task(_Awaitable):
    def __init__(self, id: int) -> None:
        super().__init__()
        self.id = id
        self.state = 0
        self.cancel_requested = False

    def ready(self) -> bool:
        return self.state != 0

    def cancel(self) -> None:
        self.cancel_requested = True

    def number(self) -> int:
        return self.id


class _Entry:
    def __init__(self, task: Task, coroutine: Coroutine[Any, Any, None]) -> None:
        self.task = task
        self.coroutine = coroutine
        self.waiting: _Awaitable | None = None
        self.started = False


_entries: list[_Entry] = []


def spawn(coroutine: Coroutine[Any, Any, None]) -> Task:
    t = Task(len(_entries) + 1)
    _entries.append(_Entry(t, coroutine))
    return t


def sleep(frames: int) -> Sleep:
    return Sleep(_now + frames)


def fetch(name: str) -> Fetch:
    f = Fetch(_now + len(name), name + "!")
    if name == "":
        f.error = TaskFailed()
    return f


def frame() -> int:
    return _now


_STATES = {1: "done", 2: "failed", 3: "faulted", 4: "cancelled"}


def _finish(e: _Entry, state: int, error: BaseException | None, detail: str | None) -> None:
    e.task.state = state
    e.task.error = error
    e.waiting = None
    if detail is not None:
        print("task", e.task.id, _STATES[state], detail)
    else:
        print("task", e.task.id, _STATES[state])


def _resume(e: _Entry, cancelling: bool) -> None:
    if cancelling and not e.started:
        e.coroutine.close()
        _finish(e, 4, TaskCancelled(), None)
        return
    e.started = True
    try:
        if cancelling:
            w = e.coroutine.throw(TaskCancelled())
        else:
            w = e.coroutine.send(None)
        e.waiting = w
    except StopIteration:
        _finish(e, 1, None, None)
    except FAULTS as x:
        err = TaskFailed()
        err.__cause__ = x
        _finish(e, 3, err, type(x).__name__)
    except TaskCancelled as x:
        _finish(e, 4, x, None)
    except Exception as x:
        _finish(e, 2, x, type(x).__name__)


def run_frame() -> bool:
    global _now
    n = len(_entries)
    for e in _entries[:n]:
        if e.task.state != 0 or (e.waiting is not None and not e.waiting.ready()):
            continue
        _resume(e, False)
    for e in _entries:
        if e.task.state == 0 and e.task.cancel_requested:
            e.task.cancel_requested = False
            _resume(e, True)
    _now += 1
    return any(e.task.state == 0 for e in _entries)


def install() -> None:
    pass
