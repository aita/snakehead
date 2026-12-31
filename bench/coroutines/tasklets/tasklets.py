"""EXPERIMENT (docs/design/coroutines.md, section 8): Stackless Python's tasklets, channels and scheduler over one small
module, `coro`: `start`, `resume`, `suspend`. That one is a stack for each coroutine on the C++ path (cpp/coro.py)
and frames put aside in the register VM (vm/coro.py).

The main tasklet is the program itself. It is also the hub: another tasklet that gives up its turn goes back to it, and
it resumes the next one.
"""
from collections import deque
from collections.abc import Callable
from typing import Generic, TypeVar

from coro import Coro, resume, start, suspend

T = TypeVar("T")


class TaskletExit(Exception):
    """Raised in a tasklet that is killed; it may be caught."""


class tasklet:
    def __init__(self, func: Callable[[], None] | None = None) -> None:
        self.func = func
        self.alive = False
        self.blocked = 0                         # 1 waiting to send, -1 to receive
        self.bomb: BaseException | None = None   # raised where it goes on
        self.coro: Coro | None = None
        self.killed = False

    def __call__(self) -> "tasklet":
        f = self.func
        if f is None:
            raise TypeError("the tasklet has no function")
        self.func = None
        body = f

        def begin() -> None:
            try:
                go_on(self)
                body()
            except TaskletExit:
                pass

        self.coro = start(begin)
        self.alive = True
        state.queue.append(self)
        return self

    def insert(self) -> None:
        if self.blocked != 0:
            raise RuntimeError("You cannot run a blocked tasklet")
        if not self.alive:
            raise RuntimeError("You cannot run an unbound(dead) tasklet")
        if self not in state.queue:
            state.queue.append(self)

    def remove(self) -> None:
        if self.blocked != 0:
            raise RuntimeError("You cannot remove a blocked tasklet.")
        if self in state.queue:
            state.queue.remove(self)

    def run(self) -> None:
        """At once; whoever calls goes behind the others."""
        self.insert()
        state.queue.remove(self)
        state.queue.append(state.current)
        switch_to(self)

    def throw(self, e: BaseException) -> None:
        """Raises e where the tasklet waits, at once; the caller is next after it."""
        if not self.alive:
            return
        if self is state.current:
            raise e
        self.bomb = e
        self.killed = self.blocked != 0
        self.blocked = 0
        if self in state.queue:
            state.queue.remove(self)
        state.queue.appendleft(state.current)
        switch_to(self)

    def kill(self) -> None:
        self.throw(TaskletExit())


class State:
    def __init__(self) -> None:
        self.main = tasklet()
        self.main.alive = True
        self.current = self.main
        self.next = self.main
        self.queue: deque[tasklet] = deque()     # who can run, but the current one
        self.runs: list[tasklet] = []            # who waits in run() for the queue to be empty


state = State()


def go_on(me: tasklet) -> None:
    e = me.bomb
    if e is not None:
        me.bomb = None
        raise e


def pick() -> tasklet:
    if len(state.queue) > 0:
        return state.queue.popleft()
    if len(state.runs) > 0:
        return state.runs.pop()
    raise RuntimeError("No runnable tasklets left.")


def switch_to(to: tasklet) -> None:
    """From the current tasklet to another; it returns when the current one's turn comes."""
    me = state.current
    if to is me:
        go_on(me)
        return
    state.next = to
    if me is not state.main:
        try:
            suspend()
        except RuntimeError:                     # C++ lies between: as if it had not been asked
            if me in state.queue:
                state.queue.remove(me)
            state.queue.appendleft(to)
            raise
        go_on(me)
        return
    while True:
        to = state.next
        state.current = to
        if to is me:
            break
        c = to.coro
        assert c is not None
        try:
            if resume(c):                        # (it ended; otherwise it said who is next)
                to.alive = False
                state.next = pick()
        except BaseException:                    # one that nobody caught shows in the main tasklet
            to.alive = False
            state.current = me
            if me in state.queue:
                state.queue.remove(me)
            if me in state.runs:
                state.runs.remove(me)
            me.blocked = 0
            raise
    go_on(me)


def getcurrent() -> tasklet:
    return state.current


def getmain() -> tasklet:
    return state.main


def getruncount() -> int:
    return len(state.queue) + 1


def schedule() -> None:
    state.queue.append(state.current)
    switch_to(state.queue.popleft())


def schedule_remove() -> None:
    switch_to(pick())


def run() -> None:
    """The others until none can run."""
    if len(state.queue) == 0:
        return
    state.runs.append(state.current)
    switch_to(state.queue.popleft())


class Waiting(Generic[T]):
    """A tasklet in a channel's queue, and what it sends or gets."""
    def __init__(self, who: tasklet, value: T | None) -> None:
        self.who = who
        self.value = value
        self.error: BaseException | None = None


class channel(Generic[T]):
    def __init__(self) -> None:
        self.waiting: deque[Waiting[T]] = deque()
        self.sending = False                     # whether those wait to send
        self.preference = -1                     # -1: a receiver runs first, 1: a sender, 0: whoever runs

    @property
    def balance(self) -> int:
        self.drop_killed()
        return len(self.waiting) if self.sending else -len(self.waiting)

    def drop_killed(self) -> None:
        while len(self.waiting) > 0 and self.waiting[0].who.killed:
            self.waiting.popleft()

    def meet(self, d: int, mine: Waiting[T]) -> None:
        """d: 1 to send, -1 to receive."""
        self.drop_killed()
        me = state.current
        if len(self.waiting) > 0 and self.sending == (d < 0):
            other = self.waiting.popleft()
            if d > 0:
                other.value, other.error = mine.value, mine.error
            else:
                mine.value, mine.error = other.value, other.error
            other.who.blocked = 0
            if self.preference == -d:
                state.queue.append(me)
                switch_to(other.who)
            else:
                state.queue.append(other.who)
            return
        to = pick()                              # (raises where nobody could wake it)
        self.sending = d > 0
        self.waiting.append(mine)
        me.blocked = d
        me.killed = False
        switch_to(to)

    def send(self, value: T) -> None:
        self.meet(1, Waiting(state.current, value))

    def send_exception(self, e: BaseException) -> None:
        w: Waiting[T] = Waiting(state.current, None)
        w.error = e
        self.meet(1, w)

    def receive(self) -> T:
        w: Waiting[T] = Waiting(state.current, None)
        self.meet(-1, w)
        e = w.error
        if e is not None:
            raise e
        got = w.value
        assert got is not None
        return got
