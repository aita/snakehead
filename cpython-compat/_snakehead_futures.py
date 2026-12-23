# SPDX-License-Identifier: MIT
"""The jobs of a Snakehead program under CPython (SPEC.md 5.3, J1 and J2):
``concurrent.futures.InterpreterPoolExecutor`` as Snakehead runs it, on threads.

Compiled by Snakehead, ``InterpreterPoolExecutor(max_workers).submit(f, *args)`` runs ``f(*args)``
on another thread, on a heap of its own: its arguments are *sendable* values (ints, floats,
bools, strs, None, fixed-width numbers, Enums, and tuples and unions of them), copied into that
heap, and the compiler checks that ``f`` and what it calls reach nothing of the caller's (no
module variables, no host API, no ``random``). What the job built, of any type, is handed to the
caller as it is when the result is taken.

CPython 3.14's own class runs each job in a sub-interpreter, which can return only values it can
share or pickle (an instance of a class of ``__main__`` is neither) and which CPython before 3.14
does not have. So :func:`install` puts this class in its place, on every version: a
``ThreadPoolExecutor`` with the same constructor, whose ``max_workers=None`` follows Snakehead's
default (``SNAKEHEAD_MAX_WORKERS``, a number >= 0, else the machine's cores minus one, at least
one), and where ``SNAKEHEAD_MAX_WORKERS=0`` runs each job at its submit, on the caller's thread,
so a run prints the same each time. ``max_workers <= 0`` is CPython's ValueError. ``result()`` of a
job no thread has taken yet runs it on the caller's thread. A program waits for its jobs, the
queued ones too, before it exits. The arguments are immutable values, so passing them as they are
is the same as copying them. Nothing here relies on the GIL: it runs on free-threaded CPython too.

``cpython-compat/sitecustomize.py`` puts the class in place when the support package is on
``PYTHONPATH`` (each time the standard ``concurrent.futures`` is loaded); a program may also call
:func:`install` itself before it imports the class.

This module is the support package's ``snakehead.futures`` (which re-exports it) under a private
top-level name, so that sitecustomize.py can load it by its path: a program's own ``snakehead.py``
or ``concurrent`` package does not stand in for it.
"""
from __future__ import annotations

import concurrent.futures
import os
import threading
from collections.abc import Callable
from concurrent.futures import Future, ThreadPoolExecutor
from typing import Any, ParamSpec, TypeVar

__all__ = ["InterpreterPoolExecutor", "default_max_workers", "install"]

R = TypeVar("R")
P = ParamSpec("P")

_MAX_THREADS = 256


def default_max_workers() -> int:
    """The workers of an executor made with max_workers=None: SNAKEHEAD_MAX_WORKERS (a number
    >= 0), or the cores minus one (at least 1). 0: each job runs at its submit."""
    text = os.environ.get("SNAKEHEAD_MAX_WORKERS", "")
    if text.isascii() and text.isdigit() and len(text) <= 4:
        return min(int(text), _MAX_THREADS)
    count = getattr(os, "process_cpu_count", os.cpu_count)() or 1
    return max(1, min(count - 1, _MAX_THREADS))


class _Job(Future[Any]):
    """A Future whose job may still be queued: result() of one no thread has taken runs it here."""

    def __init__(self) -> None:
        super().__init__()
        self._call: Callable[[], Any] | None = None
        self._taking = threading.Lock()   # the call is taken once: by a thread, or by result()

    def _run(self) -> None:
        with self._taking:
            call = self._call
            self._call = None
        if call is None or not self.set_running_or_notify_cancel():
            return
        try:
            value = call()
        except BaseException as e:  # what left the job is raised again by result()
            self.set_exception(e)
        else:
            self.set_result(value)

    def result(self, timeout: float | None = None) -> Any:
        if not self.done() and timeout is None:
            self._run()   # (does nothing if a thread took it)
        return super().result(timeout)


class InterpreterPoolExecutor(ThreadPoolExecutor):
    """concurrent.futures.InterpreterPoolExecutor as Snakehead runs it: jobs on threads."""

    def __init__(self, max_workers: int | None = None, thread_name_prefix: str = "",
                 initializer: Callable[..., object] | None = None, initargs: tuple[Any, ...] = ()) -> None:
        if max_workers is not None and max_workers <= 0:
            raise ValueError("max_workers must be greater than 0")
        workers = default_max_workers() if max_workers is None else min(max_workers, _MAX_THREADS)
        self._snakehead_inline = workers == 0
        self._snakehead_shut = False
        super().__init__(max_workers=max(workers, 1), thread_name_prefix=thread_name_prefix or "snakehead-job",
                         initializer=initializer, initargs=initargs)

    def submit(self, fn: Callable[P, R], /, *args: P.args, **kwargs: P.kwargs) -> Future[R]:
        if self._snakehead_shut:
            raise RuntimeError("cannot schedule new futures after shutdown")
        job = _Job()
        job._call = lambda: fn(*args, **kwargs)
        if not self._snakehead_inline:
            try:
                super().submit(job._run)
                return job
            except RuntimeError:
                if self._snakehead_shut:
                    raise
                # the interpreter is shutting down: no new threads; it runs here
        job._run()
        return job

    def shutdown(self, wait: bool = True, *, cancel_futures: bool = False) -> None:
        self._snakehead_shut = True
        super().shutdown(wait=wait, cancel_futures=cancel_futures)


_installed = threading.Lock()


def install() -> None:
    """Puts InterpreterPoolExecutor in concurrent.futures in place of CPython's (or where CPython
    before 3.14 has none)."""
    with _installed:
        concurrent.futures.InterpreterPoolExecutor = InterpreterPoolExecutor  # type: ignore[misc, assignment]
