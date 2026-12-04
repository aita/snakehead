"""Jobs (execution model v5; the engine's docs/design/jobs-0.2.md): ``submit(f, *args)`` runs
``f(*args)`` on another thread and gives a :class:`Job`; ``job.result()`` waits for it and gives
what ``f`` returned, or raises what left it.

Compiled by Snakehead, a job runs on a heap of its own: its arguments are *sendable* values
(ints, floats, bools, strs, None, fixed-width numbers, Enums, and tuples and unions of them),
copied into that heap, and the compiler checks that ``f`` and what it calls reach nothing of the
caller's (no module variables, no host API, no ``random``). What the job built is handed to the
caller as it is when the result is taken.

Here, under CPython, a job is a thread. The arguments are immutable values, so passing them
as they are is the same as copying them. A program waits for its jobs before it exits.
"""
from __future__ import annotations

import threading
from typing import Any, Callable, Generic, TypeVar, TypeVarTuple, Unpack

__all__ = ["Job", "submit"]

R = TypeVar("R")
Ts = TypeVarTuple("Ts")


class Job(Generic[R]):
    """A job :func:`submit` started: ``result()`` waits and gives its result."""

    def __init__(self, fn: Callable[..., R], args: tuple[Any, ...]) -> None:
        self._fn = fn
        self._args = args
        self._value: R | None = None
        self._error: BaseException | None = None
        self._thread = threading.Thread(target=self._run, name=getattr(fn, "__name__", "job"))
        self._thread.start()

    def _run(self) -> None:
        try:
            self._value = self._fn(*self._args)
        except BaseException as e:  # what left the job is raised again by result()
            self._error = e

    def done(self) -> bool:
        """Whether the job has ended."""
        return not self._thread.is_alive()

    def result(self) -> R:
        """Waits for the job, then gives what its function returned, or raises what left it
        (each call, the same)."""
        self._thread.join()
        if self._error is not None:
            raise self._error
        return self._value  # type: ignore[return-value]


def submit(fn: Callable[[Unpack[Ts]], R], *args: Unpack[Ts]) -> Job[R]:
    """Runs ``fn(*args)`` on another thread; returns its :class:`Job`."""
    return Job(fn, args)
