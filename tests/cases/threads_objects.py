import threading
import time
from dataclasses import dataclass
from threading import Condition, Event, Lock, RLock, Thread


@dataclass
class Point:
    x: int
    y: float
    name: str


class Account:
    def __init__(self, owner: str) -> None:
        self.owner = owner
        self.balance: int = 0
        self.note: str | None = None
        self.last: Point | None = None
        self.lock = Lock()
        self.history: list[tuple[int, str]] = []

    def pay(self, n: int, who: str) -> None:
        with self.lock:
            self.balance += n
            self.history.append((n, who))
            self.note = who if n % 3 else None
            self.last = Point(n, n / 2, who)
        note = self.note
        if note is not None:
            assert len(note) > 0


class Worker(Thread):
    def __init__(self, account: Account, n: int) -> None:
        super().__init__(name=f"worker-{n}")
        self.account = account
        self.n = n
        self.seen: dict[str, int] = {}

    def run(self) -> None:
        for i in range(500):
            self.account.pay(self.n, self.name)
            self.seen[str(i % 10)] = i


class Queue:
    def __init__(self, size: int) -> None:
        self.items: list[str] = []
        self.size = size
        self.cond = Condition()
        self.closed = False

    def put(self, s: str) -> None:
        with self.cond:
            while len(self.items) >= self.size:
                self.cond.wait()
            self.items.append(s)
            self.cond.notify_all()

    def get(self) -> str | None:
        with self.cond:
            while len(self.items) == 0:
                if self.closed:
                    return None
                self.cond.wait()
            s = self.items.pop(0)
            self.cond.notify_all()
            return s

    def close(self) -> None:
        with self.cond:
            self.closed = True
            self.cond.notify_all()


results: dict[str, int] = {}
results_lock = RLock()
go = Event()
spinning: bool = True
turns: int = 0


def produce(q: Queue, k: int) -> None:
    go.wait()
    for i in range(200):
        q.put(f"{k}:{i}")


def consume(q: Queue, name: str) -> None:
    n = 0
    while True:
        s = q.get()
        if s is None:
            break
        n += int(s.split(":")[1])
    with results_lock:
        with results_lock:
            results[name] = n


def spin() -> None:
    global turns
    while spinning:
        turns += 1


def fail(n: int) -> None:
    raise ValueError(f"no {n}")


def main() -> None:
    global spinning
    a = Account("ada")
    ws = [Worker(a, i) for i in range(1, 5)]
    for w in ws:
        w.start()
    for w in ws:
        w.join()
    print(a.balance, len(a.history), sum(n for n, _ in a.history), [len(w.seen) for w in ws])
    spinner = Thread(target=spin)
    spinner.start()
    q = Queue(5)
    ps = [Thread(target=produce, args=(q, k)) for k in range(3)]
    cs = [Thread(target=consume, args=(q, f"c{k}"), name=f"consumer {k}") for k in range(2)]
    for t in ps + cs:
        t.start()
    time.sleep(0.01)
    go.set()
    for t in ps:
        t.join()
    q.close()
    for t in cs:
        t.join()
    spinning = False
    spinner.join()
    print(sum(results.values()), sorted(results.keys()), turns > 0)
    print(ps[0].name, cs[1].name, threading.Thread(target=main).name)
    lock = Lock()
    print(lock.acquire(), lock.acquire(False), lock.acquire(timeout=0.01), lock.locked())
    lock.release()
    try:
        lock.release()
    except RuntimeError as e:
        print("RuntimeError:", e)
    try:
        ws[0].start()
    except RuntimeError as e:
        print("RuntimeError:", e)
    print(go.wait(0.01), Event().wait(0.01))
    t = Thread(target=fail, args=(3,))
    t.start()
    t.join()
    last = a.last
    assert last is not None
    print("end", last == Point(1, 0.5, "x"), repr(last)[:8], a.owner)


if __name__ == "__main__":
    main()
