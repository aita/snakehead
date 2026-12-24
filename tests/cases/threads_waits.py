"""What a thread waits on lives as long as it waits, also when the waiter had it as a temporary alone: a module
variable's lock, thread, event, condition or future, which main replaces during the wait and nobody else
holds."""

from collections.abc import Callable
from concurrent.futures import Future, InterpreterPoolExecutor
from threading import Condition, Event, Lock, RLock, Thread
from time import sleep


class Node:
    def __init__(self, n: int) -> None:
        self.n = n
        self.pair = (n, [n])


def slow(n: int) -> int:
    sleep(0.2)
    return n * 2


def nap() -> None:
    sleep(0.2)


LOCK = Lock()
RLOCK = RLock()
CONDITION = Condition()
EVENT = Event()
THREAD = Thread(target=nap)
POOL = InterpreterPoolExecutor(2)
FUTURE: Future[int] = POOL.submit(slow, 0)
OUT: list[str] = []
STARTED = Event()


def garbage() -> int:
    """Objects of the sizes that were freed, so that a freed one's place is taken again."""
    kept: list[Node | Lock | Event | Condition] = []
    for i in range(700):
        kept.append(Node(i))
        kept.append(Lock())
        if i % 10 == 0:
            kept.append(Event())
            kept.append(Condition())
    return len(kept)


def on_lock() -> None:
    OUT.append(f"lock {LOCK.acquire(timeout=0.2)}")


def on_with() -> None:
    with LOCK:
        OUT.append("with")


def on_rlock() -> None:
    OUT.append(f"rlock {RLOCK.acquire(timeout=0.2)}")


def on_condition() -> None:
    with CONDITION:
        pass
    CONDITION.acquire()
    OUT.append(f"condition {CONDITION.wait(0.2)}")


def on_event() -> None:
    OUT.append(f"event {EVENT.wait(0.2)}")


def on_join() -> None:
    THREAD.join()
    OUT.append("join")


def on_result() -> None:
    OUT.append(f"result {FUTURE.result()}")


def begin(wait: Callable[[], None]) -> None:
    STARTED.set()
    wait()


def during(wait: Callable[[], None], replace: Callable[[], None]) -> None:
    STARTED.clear()
    waiter = Thread(target=begin, args=(wait,))
    waiter.start()
    STARTED.wait()   # (a loaded machine may start it late)
    sleep(0.05)
    replace()
    n = garbage() + garbage()
    waiter.join()
    print(OUT.pop(), n)


def new_lock() -> None:
    global LOCK
    LOCK = Lock()


def let_go_and_new_lock() -> None:
    global LOCK
    old = LOCK
    LOCK = Lock()
    old.release()


def new_rlock() -> None:
    global RLOCK
    RLOCK = RLock()


def new_condition() -> None:
    global CONDITION
    CONDITION = Condition()


def new_event() -> None:
    global EVENT
    EVENT = Event()


def new_thread() -> None:
    global THREAD
    THREAD = Thread(target=nap)


def new_future() -> None:
    global FUTURE
    FUTURE = POOL.submit(slow, 1)


def main() -> None:
    global FUTURE
    for round_ in range(2):
        LOCK.acquire()
        during(on_lock, new_lock)
        LOCK.acquire()
        during(on_with, let_go_and_new_lock)
        RLOCK.acquire()
        during(on_rlock, new_rlock)
        during(on_condition, new_condition)
        during(on_event, new_event)
        THREAD.start()
        during(on_join, new_thread)
        FUTURE = POOL.submit(slow, round_ + 10)
        during(on_result, new_future)
    POOL.shutdown()


if __name__ == "__main__":
    main()
