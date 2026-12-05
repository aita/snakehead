"""Jobs (execution model v5; the design is docs/design/jobs-0.2.md): ``submit(f, *args)`` runs
``f(*args)`` on another thread and gives a :class:`Job`; ``job.result()`` waits for it and gives
what ``f`` returned, or raises what left it.

Compiled by Snakehead, a job runs on a heap of its own: its arguments are *sendable* values
(ints, floats, bools, strs, None, fixed-width numbers, Enums, and tuples and unions of them),
copied into that heap, and the compiler checks that ``f`` and what it calls reach nothing of the
caller's (no module variables, no host API, no ``random``). What the job built is handed to the
caller as it is when the result is taken.

Here, under CPython, jobs run on a pool of threads, as compiled: started on the first submit,
with the machine's cores minus one (at least one), or ``SNAKEHEAD_JOB_THREADS`` where the
environment sets it. ``SNAKEHEAD_JOB_THREADS=0`` is the deterministic mode: each job runs at its
submit, on the caller's thread, so a run prints the same each time. ``result()`` of a job no
thread has taken yet runs it on the caller's thread. The arguments are immutable values, so
passing them as they are is the same as copying them. A program waits for its jobs, the queued
ones too, before it exits; a job submitted once the interpreter has begun to shut down runs at its
submit. Nothing here relies on the GIL: it runs on free-threaded CPython too.
"""
from __future__ import annotations

import os
import threading
from concurrent.futures import Future, ThreadPoolExecutor
from typing import Any, Callable, Generic, TypeVar, TypeVarTuple, Unpack

__all__ = ["Job", "submit"]

R = TypeVar("R")
Ts = TypeVarTuple("Ts")

_MAX_THREADS = 256
_lock = threading.Lock()
_threads: int | None = None
_pool: ThreadPoolExecutor | None = None


def _job_threads() -> int:
    """The pool's size, chosen at the first submit: SNAKEHEAD_JOB_THREADS (a number >= 0), or
    the cores minus one (at least 1). 0: jobs run at their submit."""
    global _threads
    with _lock:
        if _threads is None:
            text = os.environ.get("SNAKEHEAD_JOB_THREADS", "")
            if text.isascii() and text.isdigit() and len(text) <= 4:
                _threads = min(int(text), _MAX_THREADS)
            else:
                count = getattr(os, "process_cpu_count", os.cpu_count)() or 1
                _threads = max(1, min(count - 1, _MAX_THREADS))
        return _threads


def _the_pool(size: int) -> ThreadPoolExecutor:
    global _pool
    with _lock:
        if _pool is None:
            # (concurrent.futures joins its threads at exit, after the work queued)
            _pool = ThreadPoolExecutor(max_workers=size, thread_name_prefix="snakehead-job")
        return _pool


class Job(Generic[R]):
    """A job :func:`submit` started: ``result()`` waits and gives its result."""

    def __init__(self, fn: Callable[..., R], args: tuple[Any, ...]) -> None:
        self._fn = fn
        self._args = args
        self._value: R | None = None
        self._error: BaseException | None = None
        self._future: Future[None] | None = None
        self._taking = threading.Lock()  # one result() at a time takes the job (or runs it)
        threads = _job_threads()
        if threads != 0:
            try:
                self._future = _the_pool(threads).submit(self._run)
                return
            except RuntimeError:  # the interpreter is shutting down: no new threads
                pass
        self._run()

    def _run(self) -> None:
        try:
            self._value = self._fn(*self._args)
        except BaseException as e:  # what left the job is raised again by result()
            self._error = e

    def done(self) -> bool:
        """Whether the job has ended."""
        future = self._future
        return future is None or future.done()

    def result(self) -> R:
        """Waits for the job, then gives what its function returned, or raises what left it
        (each call, the same)."""
        with self._taking:
            future = self._future
            if future is not None:
                if future.cancel():  # no thread took it yet: it runs here
                    self._run()
                else:
                    future.result()
                self._future = None
        if self._error is not None:
            raise self._error
        return self._value  # type: ignore[return-value]


def submit(fn: Callable[[Unpack[Ts]], R], *args: Unpack[Ts]) -> Job[R]:
    """Runs ``fn(*args)`` on the jobs' pool; returns its :class:`Job`."""
    return Job(fn, args)
