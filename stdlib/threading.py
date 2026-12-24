# SPDX-License-Identifier: MIT AND PSF-2.0
# mypy: disable-error-code="empty-body"
"""threading (SPEC.md 5.3): Thread, Lock, RLock, Condition, Event and Barrier, on real threads.

A program that imports this module runs its threads in parallel: there is no GIL. Each operation of
a list, dict, set or bytearray, and each read or store of a field, is atomic, as in CPython (T7);
an operation of several steps (`n += 1`) is not, there as here: hold a Lock.

Thread(target=f, args=(a, b)) is a call the compiler knows (Syntax.Threads): the arguments are
bound to f by _call0 to _call6 below, which is what gives them their types. args= is a tuple
written at the call; every argument of Thread is passed by keyword. Not yet: group=, daemon=, kwargs=, current_thread(), enumerate(), local, Semaphore,
Timer, excepthook and the trace functions; Lock is a class (CPython's is a type of
_thread's). Not on WebAssembly.

Thread's checks and messages, RLock, Condition, Event and Barrier, with their docstrings, are adapted from
CPython 3.14's Lib/threading.py; Lock's messages from Modules/_threadmodule.c. Copyright (c) 2001
Python Software Foundation; All Rights Reserved. Used under the PSF License Agreement, with the rest
of CPython's LICENSE (stdlib/LICENSE-CPYTHON in this repository). Changes: type annotations; the
target's arguments bound when the Thread is made; a Lock's state a field the runtime waits on; the
condition's waiters a list; no weak references, daemons, hooks or names of the native thread.
"""

from collections.abc import Callable

from snakehead.pragma import cpp

__all__ = ["Barrier", "BrokenBarrierError", "Condition", "Event", "Lock", "RLock", "TIMEOUT_MAX", "Thread", "get_ident",
           "_call0", "_call1", "_call2", "_call3", "_call4", "_call5", "_call6"]

TIMEOUT_MAX: float = 9223372036.0


@cpp("snakehead::threading::get_ident", raises=False, allocates=None)
def get_ident() -> int:
    """Return a non-zero integer that uniquely identifies the current thread
    amongst other threads that exist simultaneously.
    """
    ...


# The runtime's (runtime/include/snakehead/threads.hpp): each works on a field of the object.


@cpp("snakehead::threading::lock_acquire", allocates=None, waits=True)
def _lock_acquire(lock: Lock, blocking: bool, timeout: float) -> bool: ...


@cpp("snakehead::threading::lock_release", allocates=None)
def _lock_release(lock: Lock) -> None: ...


@cpp("snakehead::threading::lock_locked", raises=False, allocates=None)
def _lock_locked(lock: Lock) -> bool: ...


# What Condition.wait() takes its lock back with: a KeyboardInterrupt waits until it has it.
@cpp("snakehead::threading::lock_restore", raises=False, allocates=None, waits=True)
def _lock_restore(lock: Lock) -> None: ...


@cpp("snakehead::threading::thread_start", keeps=True, allocates="allocates a thread")
def _thread_start(thread: Thread, name: str, run: Callable[[], None]) -> None: ...


@cpp("snakehead::threading::thread_join", allocates=None, waits=True)
def _thread_join(thread: Thread, timeout: float) -> bool: ...


@cpp("snakehead::threading::thread_done", raises=False, allocates=None)
def _thread_done(thread: Thread) -> bool: ...


@cpp("snakehead::math::isnan", raises=False, allocates=None)
def _isnan(x: float) -> bool: ...


def _check_range(timeout: float) -> None:
    if _isnan(timeout):  # (not timeout != timeout: math::isnan in modules.hpp says why)
        raise ValueError("Invalid value NaN (not a number)")
    if timeout > TIMEOUT_MAX or timeout < -TIMEOUT_MAX:
        raise OverflowError("timestamp out of range for platform time_t")


def _check_timeout(blocking: bool, timeout: float) -> None:
    _check_range(timeout)
    if not blocking and timeout != -1.0:
        raise ValueError("can't specify a timeout for a non-blocking call")
    if timeout < 0 and timeout != -1.0:
        raise ValueError("timeout value must be a non-negative number")


class Lock:
    """A lock object is a synchronization primitive.  To create a lock,
    call threading.Lock().
    """

    def __init__(self) -> None:
        self._state: int = 0

    def acquire(self, blocking: bool = True, timeout: float = -1.0) -> bool:
        """Lock the lock.  Without argument, this blocks if the lock is already
        locked (even by the same thread), waiting for another thread to release
        the lock, and return True once the lock is acquired.
        """
        _check_timeout(blocking, timeout)
        return _lock_acquire(self, blocking, timeout)

    def release(self) -> None:
        """Release the lock, allowing another thread that is blocked waiting for
        the lock to acquire the lock.  The lock must be in the locked state,
        but it needn't be locked by the same thread that unlocks it.
        """
        _lock_release(self)

    def locked(self) -> bool:
        """Return whether the lock is in the locked state."""
        return _lock_locked(self)

    def __enter__(self) -> bool:
        return _lock_acquire(self, True, -1.0)

    def __exit__(self, t: type[BaseException] | None, v: BaseException | None, tb: object) -> None:
        _lock_release(self)


class RLock:
    """This class implements reentrant lock objects.

    A reentrant lock must be released by the thread that acquired it. Once a
    thread has acquired a reentrant lock, the same thread may acquire it
    again without blocking; the thread must release it once for each time it
    has acquired it.
    """

    def __init__(self) -> None:
        self._block = Lock()
        self._owner: int = 0
        self._count: int = 0

    def acquire(self, blocking: bool = True, timeout: float = -1.0) -> bool:
        """Acquire a lock, blocking or non-blocking."""
        _check_timeout(blocking, timeout)
        me = get_ident()
        if self._owner == me:
            self._count += 1
            return True
        rc = _lock_acquire(self._block, blocking, timeout)
        if rc:
            self._owner = me
            self._count = 1
        return rc

    def release(self) -> None:
        """Release a lock, decrementing the recursion level."""
        if self._owner != get_ident():
            raise RuntimeError("cannot release un-acquired lock")
        self._count -= 1
        if self._count == 0:
            self._owner = 0
            _lock_release(self._block)

    def locked(self) -> bool:
        """Return whether this object is locked."""
        return _lock_locked(self._block)

    def __enter__(self) -> bool:
        return self.acquire()

    def __exit__(self, t: type[BaseException] | None, v: BaseException | None, tb: object) -> None:
        self.release()

    # Internal methods used by condition variables

    def _acquire_restore(self, count: int, owner: int) -> None:
        _lock_restore(self._block)
        self._count = count
        self._owner = owner

    def _release_save(self) -> int:
        if self._count == 0:
            raise RuntimeError("cannot release un-acquired lock")
        count = self._count
        self._count = 0
        self._owner = 0
        _lock_release(self._block)
        return count

    def _is_owned(self) -> bool:
        return self._owner == get_ident()


class Condition:
    """Class that implements a condition variable.

    A condition variable allows one or more threads to wait until they are
    notified by another thread.

    If the lock argument is given and not None, it must be a Lock or RLock
    object, and it is used as the underlying lock. Otherwise, a new RLock object
    is created and used as the underlying lock.
    """

    def __init__(self, lock: Lock | RLock | None = None) -> None:
        # one of the two is the underlying lock
        self._lock: Lock | None = None
        self._rlock: RLock | None = None
        if lock is None:
            self._rlock = RLock()
        elif isinstance(lock, Lock):
            self._lock = lock
        else:
            self._rlock = lock
        self._waiters: list[Lock] = []

    def acquire(self, blocking: bool = True, timeout: float = -1.0) -> bool:
        """Acquire the underlying lock."""
        lock = self._lock
        if lock is not None:
            return lock.acquire(blocking, timeout)
        rlock = self._rlock
        assert rlock is not None
        return rlock.acquire(blocking, timeout)

    def release(self) -> None:
        """Release the underlying lock."""
        lock = self._lock
        if lock is not None:
            lock.release()
            return
        rlock = self._rlock
        assert rlock is not None
        rlock.release()

    def locked(self) -> bool:
        """Return whether the underlying lock is locked."""
        lock = self._lock
        if lock is not None:
            return lock.locked()
        rlock = self._rlock
        assert rlock is not None
        return rlock.locked()

    def __enter__(self) -> bool:
        return self.acquire()

    def __exit__(self, t: type[BaseException] | None, v: BaseException | None, tb: object) -> None:
        self.release()

    def _is_owned(self) -> bool:
        # Return True if lock is owned by current_thread.
        lock = self._lock
        if lock is not None:
            if lock.acquire(False):
                lock.release()
                return False
            return True
        rlock = self._rlock
        assert rlock is not None
        return rlock._is_owned()

    def wait(self, timeout: float | None = None) -> bool:
        """Wait until notified or until a timeout occurs.

        If the calling thread has not acquired the lock when this method is
        called, a RuntimeError is raised.

        This method releases the underlying lock, and then blocks until it is
        awakened by a notify() or notify_all() call for the same condition
        variable in another thread, or until the optional timeout occurs. Once
        awakened or timed out, it re-acquires the lock and returns.
        """
        if not self._is_owned():
            raise RuntimeError("cannot wait on un-acquired lock")
        waiter = Lock()
        waiter.acquire()
        self._waiters.append(waiter)
        rlock = self._rlock
        count = 0
        if rlock is not None:
            count = rlock._release_save()
        else:
            self.release()
        gotit = False
        try:  # restore state no matter what (e.g., KeyboardInterrupt)
            if timeout is None:
                gotit = waiter.acquire()
            elif timeout > 0:
                gotit = waiter.acquire(True, timeout)
            else:
                gotit = waiter.acquire(False)
        finally:
            if rlock is not None:
                rlock._acquire_restore(count, get_ident())
            elif self._lock is not None:
                _lock_restore(self._lock)
            if not gotit and waiter in self._waiters:
                self._waiters.remove(waiter)
        return gotit

    def wait_for(self, predicate: Callable[[], bool], timeout: float | None = None) -> bool:
        """Wait until a condition evaluates to True.

        predicate should be a callable which result will be interpreted as a
        boolean value.  A timeout may be provided giving the maximum time to
        wait.
        """
        waittime = timeout
        endtime = -1.0
        result = predicate()
        while not result:
            if waittime is not None:
                if endtime < 0:
                    endtime = _time() + waittime
                else:
                    waittime = endtime - _time()
                    if waittime <= 0:
                        break
            self.wait(waittime)
            result = predicate()
        return result

    def notify(self, n: int = 1) -> None:
        """Wake up one or more threads waiting on this condition, if any.

        If the calling thread has not acquired the lock when this method is
        called, a RuntimeError is raised.
        """
        if not self._is_owned():
            raise RuntimeError("cannot notify on un-acquired lock")
        waiters = self._waiters
        while len(waiters) > 0 and n > 0:
            waiter = waiters.pop(0)
            waiter.release()
            n -= 1

    def notify_all(self) -> None:
        """Wake up all threads waiting on this condition.

        If the calling thread has not acquired the lock when this method
        is called, a RuntimeError is raised.
        """
        self.notify(len(self._waiters))


@cpp("snakehead::time::perf_counter", raises=False, allocates=None)
def _time() -> float: ...


class Event:
    """Class implementing event objects.

    Events manage a flag that can be set to true with the set() method and reset
    to false with the clear() method. The wait() method blocks until the flag is
    true.  The flag is initially false.
    """

    def __init__(self) -> None:
        self._cond = Condition(Lock())
        self._flag = False

    def is_set(self) -> bool:
        """Return true if and only if the internal flag is true."""
        return self._flag

    def set(self) -> None:
        """Set the internal flag to true.

        All threads waiting for it to become true are awakened. Threads
        that call wait() once the flag is true will not block at all.
        """
        with self._cond:
            self._flag = True
            self._cond.notify_all()

    def clear(self) -> None:
        """Reset the internal flag to false.

        Subsequently, threads calling wait() will block until set() is called to
        set the internal flag to true again.
        """
        with self._cond:
            self._flag = False

    def wait(self, timeout: float | None = None) -> bool:
        """Block until the internal flag is true.

        If the internal flag is true on entry, return immediately. Otherwise,
        block until another thread calls set() to set the flag to true, or until
        the optional timeout occurs.

        This method returns the internal flag on exit.
        """
        with self._cond:
            signaled = self._flag
            if not signaled:
                signaled = self._cond.wait(timeout)
            return signaled


_counter_lock = Lock()
_counter: int = 0


class BrokenBarrierError(RuntimeError):
    pass


class Barrier:
    """Implements a Barrier.

    Useful for synchronizing a fixed number of threads at known synchronization
    points.  Threads block on 'wait()' and are simultaneously awoken once they
    have all made that call.
    """

    def __init__(self, parties: int, action: Callable[[], None] | None = None, timeout: float | None = None) -> None:
        """Create a barrier, initialised to 'parties' threads.

        'action' is a callable which, when supplied, will be called by one of
        the threads after they have all entered the barrier and just prior to
        releasing them all. If a 'timeout' is provided, it is used as the
        default for all subsequent 'wait()' calls.
        """
        if parties < 1:
            raise ValueError("parties must be >= 1")
        self._cond = Condition(Lock())
        self._action = action
        self._timeout = timeout
        self._parties = parties
        self._state = 0  # 0 filling, 1 draining, -1 resetting, -2 broken
        self._count = 0

    def __repr__(self) -> str:
        cls = type(self)
        if self.broken:
            return f"<{cls.__module__}.{cls.__qualname__} at {id(self):#x}: broken>"
        return (f"<{cls.__module__}.{cls.__qualname__} at {id(self):#x}:"
                f" waiters={self.n_waiting}/{self.parties}>")

    def wait(self, timeout: float | None = None) -> int:
        """Wait for the barrier.

        When the specified number of threads have started waiting, they are all
        simultaneously awoken. If an 'action' was provided for the barrier, one
        of the threads will have executed that callback prior to returning.
        Returns an individual index number from 0 to 'parties-1'.
        """
        if timeout is None:
            timeout = self._timeout
        with self._cond:
            self._enter()  # Block while the barrier drains.
            index = self._count
            self._count += 1
            try:
                if index + 1 == self._parties:
                    # We release the barrier
                    self._release()
                else:
                    # We wait until someone releases us
                    self._wait(timeout)
                return index
            finally:
                self._count -= 1
                # Wake up any threads waiting for barrier to drain.
                self._exit()

    # Block until the barrier is ready for us, or raise an exception
    # if it is broken.
    def _enter(self) -> None:
        while self._state in (-1, 1):
            # It is draining or resetting, wait until done
            self._cond.wait()
        # see if the barrier is in a broken state
        if self._state < 0:
            raise BrokenBarrierError
        assert self._state == 0

    # Optionally run the 'action' and release the threads waiting
    # in the barrier.
    def _release(self) -> None:
        try:
            action = self._action
            if action is not None:
                action()
            # enter draining state
            self._state = 1
            self._cond.notify_all()
        except:
            # an exception during the _action handler.  Break and reraise
            self._break()
            raise

    # Wait in the barrier until we are released.  Raise an exception
    # if the barrier is reset or broken.
    def _wait(self, timeout: float | None) -> None:
        if not self._cond.wait_for(lambda: self._state != 0, timeout):
            # timed out.  Break the barrier
            self._break()
            raise BrokenBarrierError
        if self._state < 0:
            raise BrokenBarrierError
        assert self._state == 1

    # If we are the last thread to exit the barrier, signal any threads
    # waiting for the barrier to drain.
    def _exit(self) -> None:
        if self._count == 0:
            if self._state in (-1, 1):
                # resetting or draining
                self._state = 0
                self._cond.notify_all()

    def reset(self) -> None:
        """Reset the barrier to the initial state.

        Any threads currently waiting will get the BrokenBarrier exception
        raised.
        """
        with self._cond:
            if self._count > 0:
                if self._state == 0:
                    # reset the barrier, waking up threads
                    self._state = -1
                elif self._state == -2:
                    # was broken, set it to reset state
                    # which clears when the last thread exits
                    self._state = -1
            else:
                self._state = 0
            self._cond.notify_all()

    def abort(self) -> None:
        """Place the barrier into a 'broken' state.

        Useful in case of error.  Any currently waiting threads and threads
        attempting to 'wait()' will have BrokenBarrierError raised.
        """
        with self._cond:
            self._break()

    def _break(self) -> None:
        # An internal error was detected.  The barrier is set to
        # a broken state all parties awakened.
        self._state = -2
        self._cond.notify_all()

    @property
    def parties(self) -> int:
        """Return the number of threads required to trip the barrier."""
        return self._parties

    @property
    def n_waiting(self) -> int:
        """Return the number of threads currently waiting at the barrier."""
        # We don't need synchronization here since this is an ephemeral result
        # anyway.  It returns the correct value in the steady state.
        if self._state == 0:
            return self._count
        return 0

    @property
    def broken(self) -> bool:
        """Return True if the barrier is in a broken state."""
        return self._state == -2


def _newname(target: str) -> str:
    global _counter
    with _counter_lock:
        _counter += 1
        n = _counter
    if target != "":
        return f"Thread-{n} ({target})"
    return f"Thread-{n}"


class Thread:
    """A class that represents a thread of control.

    This class can be safely subclassed in a limited fashion. There are two ways
    to specify the activity: by passing a callable object to the constructor, or
    by overriding the run() method in a subclass.
    """

    def __init__(self, *, target: Callable[[], None] | None = None, name: str | None = None,
                 _target_name: str = "") -> None:
        """target is the callable object to be invoked by the run()
        method. Defaults to None, meaning nothing is called.

        name is the thread name. By default, a unique name is constructed of
        the form "Thread-N" where N is a small decimal number.
        """
        self._target = target
        # A string used for identification purposes only. (CPython's property, a field here)
        self.name = _newname(_target_name) if name is None or name == "" else name
        self._ident: int = 0  # set before the thread runs
        self._started: int = 0
        self._done: int = 0

    def start(self) -> None:
        """Start the thread's activity.

        It must be called at most once per thread object. It arranges for the
        object's run() method to be invoked in a separate thread of control.
        """
        _thread_start(self, self.name, self.run)

    def run(self) -> None:
        """Method representing the thread's activity.

        You may override this method in a subclass. The standard run() method
        invokes the callable object passed to the object's constructor as the
        target argument.
        """
        target = self._target
        if target is not None:
            target()

    def join(self, timeout: float | None = None) -> None:
        """Wait until the thread terminates.

        This blocks the calling thread until the thread whose join() method is
        called terminates -- either normally or through an unhandled exception
        or until the optional timeout occurs.
        """
        if self._started == 0:
            raise RuntimeError("cannot join thread before it is started")
        if self._ident == get_ident():
            raise RuntimeError("cannot join current thread")
        if timeout is None:
            _thread_join(self, -1.0)
        else:
            _check_range(timeout)
            _thread_join(self, max(timeout, 0.0))

    @property
    def ident(self) -> int | None:
        """Thread identifier of this thread or None if it has not been started."""
        ident = self._ident
        return ident if ident != 0 else None

    def is_alive(self) -> bool:
        """Return whether the thread is alive."""
        return self._started != 0 and not _thread_done(self)


# A target with its arguments bound (what Thread(target=f, args=(a, b)) is rewritten to). The
# target may return anything: the checker takes one whose result is dropped here.


def _call0[N](function: Callable[[], None], _: N) -> Callable[[], None]:
    def run() -> None:
        function()
    return run


def _call1[A](function: Callable[[A], None], a: A) -> Callable[[], None]:
    def run() -> None:
        function(a)
    return run


def _call2[A, B](function: Callable[[A, B], None], a: A, b: B) -> Callable[[], None]:
    def run() -> None:
        function(a, b)
    return run


def _call3[A, B, C](function: Callable[[A, B, C], None], a: A, b: B, c: C) -> Callable[[], None]:
    def run() -> None:
        function(a, b, c)
    return run


def _call4[A, B, C, D](function: Callable[[A, B, C, D], None], a: A, b: B, c: C, d: D) -> Callable[[], None]:
    def run() -> None:
        function(a, b, c, d)
    return run


def _call5[A, B, C, D, E](function: Callable[[A, B, C, D, E], None], a: A, b: B, c: C, d: D, e: E) -> Callable[[], None]:
    def run() -> None:
        function(a, b, c, d, e)
    return run


def _call6[A, B, C, D, E, F](function: Callable[[A, B, C, D, E, F], None], a: A, b: B, c: C, d: D, e: E,
                                f: F) -> Callable[[], None]:
    def run() -> None:
        function(a, b, c, d, e, f)
    return run
