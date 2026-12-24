"""Functions that something keeps and a thread calls later: each one's module variables are any thread's."""

import queue
from collections.abc import Callable
from dataclasses import dataclass, field
from threading import Barrier, Condition, Lock, Thread

from snakehead import log

lock = Lock()
at_barrier: list[int] = []
at_wait: list[int] = []
at_log: list[str] = []
in_field: list[int] = []
in_default: list[int] = []
in_closure: list[int] = []
in_queue: list[int] = []
in_list: list[int] = []
at_key: list[int] = []
ready = [False]
main_only: list[int] = []


def tick() -> None:
    at_barrier.append(len(at_barrier))


def is_ready() -> bool:
    at_wait.append(1)
    return ready[0]


def sink(r: log.Record) -> None:
    at_log.append(r.msg)


def by_field() -> None:
    in_field.append(1)


@dataclass
class Holder:
    then: Callable[[], None]
    more: list[Callable[[], None]] = field(default_factory=lambda: [by_default])


def by_default() -> None:
    in_default.append(1)


def keeps(f: Callable[[], None]) -> Callable[[], None]:
    def run() -> None:
        with lock:
            f()

    return run


def by_closure() -> None:
    in_closure.append(1)


def by_queue() -> None:
    in_queue.append(1)


def by_list() -> None:
    in_list.append(1)


def by_key(n: int) -> int:
    at_key.append(n)
    return -n


class Work:
    def __init__(self) -> None:
        self.barrier = Barrier(2, action=tick)
        self.cond = Condition()
        self.predicate = is_ready
        self.holder = Holder(by_field)
        self.closure = keeps(by_closure)
        self.queue: queue.Queue[Callable[[], None]] = queue.Queue()
        self.calls = [by_list, by_list]
        self.key = by_key


def work(w: Work) -> None:
    w.barrier.wait()
    with w.cond:
        w.cond.wait_for(w.predicate)
    log.warning("from a thread")
    with lock:
        w.holder.then()
        for f in w.holder.more:
            f()
        for f in w.calls:
            f()
        sorted([1, 2], key=w.key)
    w.closure()
    w.queue.get()()


def main() -> None:
    log.configure(sink=sink)
    w = Work()
    for _ in range(2):
        w.queue.put(keeps(by_queue))
    threads = [Thread(target=work, args=(w,)) for _ in range(2)]
    for t in threads:
        t.start()
    with w.cond:
        ready[0] = True
        w.cond.notify_all()
    for t in threads:
        t.join()
    main_only.append(1)
    print(at_barrier, len(at_wait) >= 2, at_log, in_field, in_default, in_closure)
    print(in_queue, in_list, at_key, main_only)


main()
