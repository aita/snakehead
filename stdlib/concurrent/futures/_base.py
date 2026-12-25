# SPDX-License-Identifier: MIT AND PSF-2.0
"""Futures, and what waits for several of them.

Adapted from CPython 3.14's Lib/concurrent/futures/_base.py.
Copyright 2009 Brian Quinlan. All Rights Reserved. Licensed to PSF under a Contributor Agreement.
Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
Agreement, with the rest of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository).
Changes: type annotations; one class of waiters; the futures given to wait() and as_completed() are locked one
after another, not all at once; as_completed() gives those that are done already in the order they were given.
"""

import sys
import threading
import time
import traceback
from collections.abc import Callable, Iterable, Iterator
from typing import Final

FIRST_COMPLETED: Final = "FIRST_COMPLETED"
FIRST_EXCEPTION: Final = "FIRST_EXCEPTION"
ALL_COMPLETED: Final = "ALL_COMPLETED"

# A future's states: _CANCELLED by the user, _NOTIFIED once a worker has told its waiters
_PENDING: Final = 0
_RUNNING: Final = 1
_CANCELLED: Final = 2
_NOTIFIED: Final = 3
_FINISHED: Final = 4
_NAMES: Final = ("PENDING", "RUNNING", "CANCELLED", "CANCELLED_AND_NOTIFIED", "FINISHED")
_SHOWN: Final = ("pending", "running", "cancelled", "cancelled", "finished")


class Error(Exception):
    """Base class for all future-related exceptions."""


class CancelledError(Error):
    """The Future was cancelled."""


class InvalidStateError(Error):
    """The operation is not allowed in this state."""


class BrokenExecutor(RuntimeError):
    """
    Raised when a executor has become non-functional after a severe failure.
    """


class _Waiter[T]:
    """What wait() and as_completed() block on: told of each future as it ends."""

    def __init__(self, awaited: int, first: bool, stop_on_exception: bool) -> None:
        self.event = threading.Event()
        self.lock = threading.Lock()
        self.finished: list[Future[T]] = []
        self.awaited = awaited
        self.first = first  # the first to end is enough
        self.stop_on_exception = stop_on_exception

    def add(self, future: "Future[T]", raised: bool) -> None:
        with self.lock:
            self.finished.append(future)
            self.count(raised)

    def count(self, raised: bool) -> None:
        self.awaited -= 1
        if self.awaited == 0 or self.first or (raised and self.stop_on_exception):
            self.event.set()


class Future[T]:
    """Represents the result of an asynchronous computation."""

    def __init__(self) -> None:
        """Initializes the future. Should not be called by clients."""
        self._condition = threading.Condition()
        self._state = _PENDING
        self._result: list[T] = []  # (the one there is)
        self._exception: BaseException | None = None
        self._waiters: list[_Waiter[T]] = []
        self._done_callbacks: list[Callable[[Future[T]], object]] = []

    def _call_back(self, fn: "Callable[[Future[T]], object]") -> None:
        try:
            fn(self)
        except Exception as e:
            # (what CPython's logger prints of it where the program set up no logging)
            sys.stderr.write(f"exception calling callback for {self!r}\n" + "".join(traceback.format_exception(e)))

    def _invoke_callbacks(self) -> None:
        for callback in self._done_callbacks:
            self._call_back(callback)

    def __repr__(self) -> str:
        with self._condition:
            shown = f"<Future at {id(self):#x} state={_SHOWN[self._state]}"
            if self._state != _FINISHED:
                return shown + ">"
            if self._exception is not None:
                return f"{shown} raised {type(self._exception).__name__}>"
            return shown + ">"  # (CPython names the result's type too: type() of a T is not supported yet)

    def cancel(self) -> bool:
        """Cancel the future if possible.

        Returns True if the future was cancelled, False otherwise. A future
        cannot be cancelled if it is running or has already completed.
        """
        with self._condition:
            if self._state == _RUNNING or self._state == _FINISHED:
                return False
            if self._state != _PENDING:
                return True
            self._state = _CANCELLED
            self._condition.notify_all()
        self._invoke_callbacks()
        return True

    def cancelled(self) -> bool:
        """Return True if the future was cancelled."""
        with self._condition:
            return self._state == _CANCELLED or self._state == _NOTIFIED

    def running(self) -> bool:
        """Return True if the future is currently executing."""
        with self._condition:
            return self._state == _RUNNING

    def done(self) -> bool:
        """Return True if the future was cancelled or finished executing."""
        with self._condition:
            return self._state >= _CANCELLED

    def add_done_callback(self, fn: "Callable[[Future[T]], object]") -> None:
        """Attaches a callable that will be called when the future finishes.

        Args:
            fn: A callable that will be called with this future as its only
                argument when the future completes or is cancelled.  The
                callable will always be called by a thread in the same
                process in which it was added.  If the future has already
                completed or been cancelled then the callable will be
                called immediately.  These callables are called in the
                order that they were added.
        """
        with self._condition:
            if self._state < _CANCELLED:
                self._done_callbacks.append(fn)
                return
        self._call_back(fn)

    def _wait(self, timeout: float | None) -> None:
        """Until it ended, the lock held: CancelledError if it was cancelled, TimeoutError if it did not end."""
        if self._state < _CANCELLED:
            self._condition.wait(timeout)
        if self._state == _CANCELLED or self._state == _NOTIFIED:
            raise CancelledError()
        if self._state != _FINISHED:
            raise TimeoutError()

    def result(self, timeout: float | None = None) -> T:
        """Return the result of the call that the future represents.

        Args:
            timeout: The number of seconds to wait for the result if the
                future isn't done.  If None, then there is no limit on the
                wait time.

        Returns:
            The result of the call that the future represents.

        Raises:
            CancelledError: If the future was cancelled.
            TimeoutError: If the future didn't finish executing before the
                given timeout.
            Exception: If the call raised then that exception will be
                raised.
        """
        with self._condition:
            self._wait(timeout)
            if self._exception is not None:
                raise self._exception
            return self._result[0]

    def exception(self, timeout: float | None = None) -> BaseException | None:
        """Return the exception raised by the call that the future represents.

        Args:
            timeout: The number of seconds to wait for the exception if the
                future isn't done.  If None, then there is no limit on the
                wait time.

        Returns:
            The exception raised by the call that the future represents or
            None if the call completed without raising.

        Raises:
            CancelledError: If the future was cancelled.
            TimeoutError: If the future didn't finish executing before the
                given timeout.
        """
        with self._condition:
            self._wait(timeout)
            return self._exception

    # The following methods should only be used by Executors and in tests.
    def set_running_or_notify_cancel(self) -> bool:
        """Mark the future as running or process any cancel notifications.

        Should only be used by Executor implementations and unit tests.

        Returns:
            False if the Future was cancelled, True otherwise.

        Raises:
            RuntimeError: if this method was already called or if
                set_result() or set_exception() was called.
        """
        with self._condition:
            if self._state == _CANCELLED:
                self._state = _NOTIFIED
                for waiter in self._waiters:
                    waiter.add(self, False)
                return False
            if self._state == _PENDING:
                self._state = _RUNNING
                return True
            sys.stderr.write(f"Future {id(self)} in unexpected state: {_NAMES[self._state]}\n")
            raise RuntimeError("Future in unexpected state")

    def _end(self, raised: bool) -> None:
        self._state = _FINISHED
        for waiter in self._waiters:
            waiter.add(self, raised)
        self._condition.notify_all()

    def set_result(self, result: T) -> None:
        """Sets the return value of work associated with the future.

        Should only be used by Executor implementations and unit tests.
        """
        with self._condition:
            if self._state >= _CANCELLED:
                raise InvalidStateError(f"{_NAMES[self._state]}: {self!r}")
            self._result.append(result)
            self._end(False)
        self._invoke_callbacks()

    def set_exception(self, exception: BaseException | None) -> None:
        """Sets the result of the future as being the given exception.

        Should only be used by Executor implementations and unit tests.
        """
        with self._condition:
            if self._state >= _CANCELLED:
                raise InvalidStateError(f"{_NAMES[self._state]}: {self!r}")
            self._exception = exception
            self._end(True)
        self._invoke_callbacks()


def _install[T](fs: list[Future[T]], waiter: _Waiter[T]) -> list[Future[T]]:
    """The waiter told of each of them that ends from now on. Gives those that ended before."""
    ended: list[Future[T]] = []
    for f in fs:
        with f._condition:
            if f._state >= _NOTIFIED:
                ended.append(f)
            else:
                f._waiters.append(waiter)
    return ended


def _remove[T](fs: list[Future[T]], waiter: _Waiter[T]) -> None:
    for f in fs:
        with f._condition:
            if waiter in f._waiters:
                f._waiters.remove(waiter)


def _distinct[T](fs: Iterable[Future[T]]) -> list[Future[T]]:
    seen: set[Future[T]] = set()
    out: list[Future[T]] = []
    for f in fs:
        if f not in seen:
            seen.add(f)
            out.append(f)
    return out


def as_completed[T](fs: Iterable[Future[T]], timeout: float | None = None) -> Iterator[Future[T]]:
    """An iterator over the given futures that yields each as it completes.

    Args:
        fs: The sequence of Futures (possibly created by different
            Executors) to iterate over.
        timeout: The maximum number of seconds to wait.  If None, then
            there is no limit on the wait time.

    Returns:
        An iterator that yields the given Futures as they complete
        (finished or cancelled).  If any given Futures are duplicated,
        they will be returned once.

    Raises:
        TimeoutError: If the entire result iterator could not be generated
            before the given timeout.
    """
    end_time = 0.0 if timeout is None else timeout + time.monotonic()
    futures = _distinct(fs)
    pending = len(futures)
    waiter: _Waiter[T] = _Waiter(-1, True, False)
    try:
        for f in _install(futures, waiter):
            pending -= 1
            yield f
        while pending > 0:
            wait_timeout: float | None = None
            if timeout is not None:
                wait_timeout = end_time - time.monotonic()
                if wait_timeout < 0:
                    raise TimeoutError(f"{pending} (of {len(futures)}) futures unfinished")
            waiter.event.wait(wait_timeout)
            with waiter.lock:
                finished = waiter.finished
                waiter.finished = []
                waiter.event.clear()
            for f in finished:
                pending -= 1
                yield f
    finally:
        _remove(futures, waiter)


class DoneAndNotDoneFutures[T]:
    """What wait() gives. (CPython's is a named tuple; a generic one is not supported yet: this one is unpacked and
    indexed as that is.)"""

    def __init__(self, done: set[Future[T]], not_done: set[Future[T]]) -> None:
        self.done = done
        self.not_done = not_done

    def _pair(self) -> tuple[set[Future[T]], set[Future[T]]]:
        """What `done, not_done = wait(fs)` unpacks (compiler/ocaml/src/semantic/check.ml)."""
        return (self.done, self.not_done)

    def __iter__(self) -> Iterator[set[Future[T]]]:
        yield self.done
        yield self.not_done

    def __len__(self) -> int:
        return 2

    def __getitem__(self, i: int) -> set[Future[T]]:
        return [self.done, self.not_done][i]


def wait[T](fs: Iterable[Future[T]], timeout: float | None = None,
            return_when: str = ALL_COMPLETED) -> DoneAndNotDoneFutures[T]:
    """Wait for the futures in the given sequence to complete.

    Args:
        fs: The sequence of Futures (possibly created by different
            Executors) to wait upon.
        timeout: The maximum number of seconds to wait.  If None, then
            there is no limit on the wait time.
        return_when: Indicates when this function should return.
            The options are:

            FIRST_COMPLETED - Return when any future finishes or is
                              cancelled.
            FIRST_EXCEPTION - Return when any future finishes by raising an
                              exception.  If no future raises an exception
                              then it is equivalent to ALL_COMPLETED.
            ALL_COMPLETED -   Return when all futures finish or are
                              cancelled.

    Returns:
        A named 2-tuple of sets. The first set, named 'done', contains the
        futures that completed (is finished or cancelled) before the wait
        completed. The second set, named 'not_done', contains uncompleted
        futures. Duplicate futures given to *fs* are removed and will be
        returned only once.
    """
    futures = _distinct(fs)
    waiter: _Waiter[T] = _Waiter(len(futures), return_when == FIRST_COMPLETED, return_when == FIRST_EXCEPTION)
    done = _install(futures, waiter)
    with waiter.lock:
        for f in done:
            waiter.count(f._exception is not None)
    if len(done) < len(futures):
        if return_when != FIRST_COMPLETED and return_when != FIRST_EXCEPTION and return_when != ALL_COMPLETED:
            _remove(futures, waiter)
            raise ValueError(f"Invalid return condition: {return_when!r}")
        waiter.event.wait(timeout)
        _remove(futures, waiter)
    with waiter.lock:
        ended = set(done + waiter.finished)
    return DoneAndNotDoneFutures(ended, {f for f in futures if f not in ended})
