# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""Implements ThreadPoolExecutor.

Snakehead: submit(f, a, b) and map(f, xs) are calls of _submit2 and _map1 below, which are generic in the
arguments' types, so that they are checked against f's parameters (compiler/ocaml/src/semantic/check.ml): up to six
arguments, by position, and up to three iterables. There is no initializer=, and a map() submits all its calls
at once (no buffersize=). An executor that is not shut down keeps its threads until the program ends, where
CPython lets them end once it is collected.

Adapted from CPython 3.14's Lib/concurrent/futures/thread.py and _base.py.
Copyright 2009 Brian Quinlan. All Rights Reserved. Licensed to PSF under a Contributor Agreement.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; one lock and a condition in place of a queue and a semaphore; the above.
"""

import threading
import time
from collections import deque
from collections.abc import Callable, Iterable, Iterator
from typing import Any, Self

from snakehead import cpp

from ._base import Future

__all__ = ["ThreadPoolExecutor",
           # (what the compiler calls)
           "_done1", "_map1", "_map2", "_map3", "_none0", "_none1", "_none2", "_none3", "_none4", "_none5", "_none6",
           "_submit0", "_submit1", "_submit2", "_submit3", "_submit4", "_submit5", "_submit6"]


@cpp("snakehead::threading::usable_cores", raises=False, allocates=None)
def _usable_cores() -> int: ...


# The program's end, before it waits for its threads: run() on the main thread (threading._register_atexit).
@cpp("snakehead::threading::at_end", keeps=True, allocates="allocates a root")
def _at_end(run: Callable[[], None]) -> None: ...


class _Work:
    """A call to make: its future, whatever its type."""

    def run(self) -> None:
        raise NotImplementedError

    def cancel(self) -> None:
        raise NotImplementedError


class _Call[T](_Work):
    def __init__(self, future: Future[T], call: Callable[[], T]) -> None:
        self.future = future
        self.call = call

    def run(self) -> None:
        if not self.future.set_running_or_notify_cancel():
            return
        try:
            result = self.call()
        except BaseException as e:
            self.future.set_exception(e)
        else:
            self.future.set_result(result)

    def cancel(self) -> None:
        self.future.cancel()


class ThreadPoolExecutor:
    def __init__(self, max_workers: int | None = None, thread_name_prefix: str = "") -> None:
        """Initializes a new ThreadPoolExecutor instance.

        Args:
            max_workers: The maximum number of threads that can be used to
                execute the given calls.
            thread_name_prefix: An optional name prefix to give our threads.
        """
        if max_workers is None:
            max_workers = min(32, _usable_cores() + 4)
        if max_workers <= 0:
            raise ValueError("max_workers must be greater than 0")
        self._max_workers = max_workers
        self._work: deque[_Work] = deque()
        self._changed = threading.Condition(threading.Lock())
        self._idle = 0  # the threads that wait and that no call was given to
        self._threads: list[threading.Thread] = []
        self._shutdown = False
        self._thread_name_prefix = thread_name_prefix or f"ThreadPoolExecutor-{_pools.number()}"

    def _put(self, work: _Work) -> None:
        with self._changed:
            if self._shutdown:
                raise RuntimeError("cannot schedule new futures after shutdown")
            if _pools.ended:
                raise RuntimeError("cannot schedule new futures after interpreter shutdown")
            self._work.append(work)
            if self._idle > 0:
                self._idle -= 1
                self._changed.notify()
            elif len(self._threads) < self._max_workers:
                if len(self._threads) == 0:
                    _pools.opened(self)
                thread = threading.Thread(name=f"{self._thread_name_prefix}_{len(self._threads)}", target=self._worker)
                thread.start()
                self._threads.append(thread)

    def _next(self) -> _Work | None:
        """The next call, waited for; None once there is none and none will come."""
        with self._changed:
            while len(self._work) == 0:
                if self._shutdown or _pools.ended:
                    return None
                self._idle += 1
                self._changed.wait()
            return self._work.popleft()

    def _worker(self) -> None:
        while True:
            work = self._next()
            if work is None:
                return
            work.run()

    def _wake(self) -> None:
        with self._changed:
            self._changed.notify_all()

    def shutdown(self, wait: bool = True, *, cancel_futures: bool = False) -> None:
        """Clean-up the resources associated with the Executor.

        It is safe to call this method several times. Otherwise, no other
        methods can be called after this one.

        Args:
            wait: If True then shutdown will not return until all running
                futures have finished executing and the resources used by
                the executor have been reclaimed.
            cancel_futures: If True then shutdown will cancel all pending
                futures. Futures that are completed or running will not be
                cancelled.
        """
        dropped: list[_Work] = []
        with self._changed:
            self._shutdown = True
            if cancel_futures:
                dropped = list(self._work)
                self._work.clear()
            self._changed.notify_all()
        for work in dropped:
            work.cancel()
        _pools.closed(self)
        if wait:
            for thread in self._threads:
                thread.join()

    def __enter__(self) -> Self:
        return self

    def __exit__(self, exc_type: object, exc_val: object, exc_tb: object) -> None:
        self.shutdown(wait=True)


class _Pools:
    """The executors with threads that are not shut down: the program's end tells them (CPython's _python_exit)."""

    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.open: list[ThreadPoolExecutor] = []
        self.made = 0
        self.told = False
        self.ended = False

    def number(self) -> int:
        with self.lock:
            self.made += 1
            return self.made - 1

    def opened(self, executor: ThreadPoolExecutor) -> None:
        with self.lock:
            self.open.append(executor)
            if not self.told:
                self.told = True
                _at_end(self.end)

    def closed(self, executor: ThreadPoolExecutor) -> None:
        with self.lock:
            if executor in self.open:
                self.open.remove(executor)

    def end(self) -> None:
        with self.lock:
            self.ended = True
            still = list(self.open)
        for executor in still:
            executor._wake()


_pools = _Pools()


def _add[T](executor: ThreadPoolExecutor, call: Callable[[], T]) -> Future[T]:
    future: Future[T] = Future()
    executor._put(_Call(future, call))
    return future


# The function of a call whose function returns nothing: its Future is a Future[Any] that gives None (None is no
# type argument yet).


def _none0(fn: Callable[[], None]) -> Callable[[], Any]:
    def call() -> Any:
        fn()
        return None
    return call


def _none1[A](fn: Callable[[A], None]) -> Callable[[A], Any]:
    def call(a: A) -> Any:
        fn(a)
        return None
    return call


def _none2[A, B](fn: Callable[[A, B], None]) -> Callable[[A, B], Any]:
    def call(a: A, b: B) -> Any:
        fn(a, b)
        return None
    return call


def _none3[A, B, C](fn: Callable[[A, B, C], None]) -> Callable[[A, B, C], Any]:
    def call(a: A, b: B, c: C) -> Any:
        fn(a, b, c)
        return None
    return call


def _none4[A, B, C, D](fn: Callable[[A, B, C, D], None]) -> Callable[[A, B, C, D], Any]:
    def call(a: A, b: B, c: C, d: D) -> Any:
        fn(a, b, c, d)
        return None
    return call


def _none5[A, B, C, D, E](fn: Callable[[A, B, C, D, E], None]) -> Callable[[A, B, C, D, E], Any]:
    def call(a: A, b: B, c: C, d: D, e: E) -> Any:
        fn(a, b, c, d, e)
        return None
    return call


def _none6[A, B, C, D, E, F](fn: Callable[[A, B, C, D, E, F], None]) -> Callable[[A, B, C, D, E, F], Any]:
    def call(a: A, b: B, c: C, d: D, e: E, f: F) -> Any:
        fn(a, b, c, d, e, f)
        return None
    return call


def _submit0[T](executor: ThreadPoolExecutor, fn: Callable[[], T]) -> Future[T]:
    def call() -> T:
        return fn()
    return _add(executor, call)


def _submit1[A, T](executor: ThreadPoolExecutor, fn: Callable[[A], T], a: A) -> Future[T]:
    def call() -> T:
        return fn(a)
    return _add(executor, call)


def _submit2[A, B, T](executor: ThreadPoolExecutor, fn: Callable[[A, B], T], a: A, b: B) -> Future[T]:
    def call() -> T:
        return fn(a, b)
    return _add(executor, call)


def _submit3[A, B, C, T](executor: ThreadPoolExecutor, fn: Callable[[A, B, C], T], a: A, b: B, c: C) -> Future[T]:
    def call() -> T:
        return fn(a, b, c)
    return _add(executor, call)


def _submit4[A, B, C, D, T](executor: ThreadPoolExecutor, fn: Callable[[A, B, C, D], T], a: A, b: B, c: C,
                            d: D) -> Future[T]:
    def call() -> T:
        return fn(a, b, c, d)
    return _add(executor, call)


def _submit5[A, B, C, D, E, T](executor: ThreadPoolExecutor, fn: Callable[[A, B, C, D, E], T], a: A, b: B, c: C,
                               d: D, e: E) -> Future[T]:
    def call() -> T:
        return fn(a, b, c, d, e)
    return _add(executor, call)


def _submit6[A, B, C, D, E, F, T](executor: ThreadPoolExecutor, fn: Callable[[A, B, C, D, E, F], T], a: A, b: B,
                                  c: C, d: D, e: E, f: F) -> Future[T]:
    def call() -> T:
        return fn(a, b, c, d, e, f)
    return _add(executor, call)


def _done1[T, R](future: Future[T], fn: Callable[[Future[T]], R]) -> None:
    def call(ended: Future[T]) -> object:
        fn(ended)
        return None
    future.add_done_callback(call)


def _results[T](futures: list[Future[T]], timeout: float | None, end_time: float) -> Iterator[T]:
    futures.reverse()
    try:
        while len(futures) > 0:
            future = futures.pop()
            try:
                result = future.result(None if timeout is None else end_time - time.monotonic())
            finally:
                future.cancel()
            yield result
    finally:
        for future in futures:
            future.cancel()


def _end_time(timeout: float | None) -> float:
    return 0.0 if timeout is None else timeout + time.monotonic()


def _map1[A, T](executor: ThreadPoolExecutor, fn: Callable[[A], T], xs: Iterable[A], *, timeout: float | None = None,
                chunksize: int = 1) -> Iterator[T]:
    end_time = _end_time(timeout)
    return _results([_submit1(executor, fn, x) for x in xs], timeout, end_time)


def _map2[A, B, T](executor: ThreadPoolExecutor, fn: Callable[[A, B], T], xs: Iterable[A], ys: Iterable[B], *,
                   timeout: float | None = None, chunksize: int = 1) -> Iterator[T]:
    end_time = _end_time(timeout)
    return _results([_submit2(executor, fn, x, y) for x, y in zip(xs, ys)], timeout, end_time)


def _map3[A, B, C, T](executor: ThreadPoolExecutor, fn: Callable[[A, B, C], T], xs: Iterable[A], ys: Iterable[B],
                      zs: Iterable[C], *, timeout: float | None = None, chunksize: int = 1) -> Iterator[T]:
    end_time = _end_time(timeout)
    return _results([_submit3(executor, fn, x, y, z) for x, y, z in zip(xs, ys, zs)], timeout, end_time)
