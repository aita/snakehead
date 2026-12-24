"""A program that synchronises all it shares: also built with --threads=racy (tests/corpus_test.py
--racy), where an operation of a container takes no lock and a field is read as it is, so that a race
ThreadSanitizer finds here is the runtime's or threading.py's own. Lock, RLock (its owner read by
those who do not hold it), Condition, Event (is_set polled), Thread, what join() hands over, and
objects made by one thread and read by others."""
import time
from threading import Condition, Event, Lock, RLock, Thread


class Node:
    def __init__(self, key: int, below: "Node | None") -> None:
        self.key = key
        self.below = below
        self.names: list[str] = [str(key)]


class Account:
    def __init__(self) -> None:
        self.lock = RLock()
        self.total = 0
        self.log: dict[int, int] = {}

    def add(self, n: int) -> None:
        with self.lock:
            self.total += n
            self.note(n)

    def note(self, n: int) -> None:
        with self.lock:
            self.log[n] = self.log.get(n, 0) + 1


class Channel:
    def __init__(self, room: int) -> None:
        self.changed = Condition()
        self.items: list[Node] = []
        self.room = room
        self.closed = False

    def put(self, node: Node) -> None:
        with self.changed:
            while len(self.items) >= self.room:
                self.changed.wait()
            self.items.append(node)
            self.changed.notify_all()

    def take(self) -> Node | None:
        with self.changed:
            while len(self.items) == 0:
                if self.closed:
                    return None
                self.changed.wait()
            node = self.items.pop(0)
            self.changed.notify_all()
            return node

    def close(self) -> None:
        with self.changed:
            self.closed = True
            self.changed.notify_all()


ACCOUNT = Account()
COUNT = 0
COUNT_LOCK = Lock()
WORDS: set[str] = set()


def pay(rounds: int) -> None:
    global COUNT
    for i in range(rounds):
        ACCOUNT.add(i % 7)
        with COUNT_LOCK:
            COUNT += 1
            WORDS.add(str(i % 50))


def produce(ch: Channel, first: int, n: int) -> None:
    node: Node | None = None
    for i in range(first, first + n):
        made = Node(i, node if i % 10 else None)
        made.names.append("made")
        ch.put(made)
        node = made


def consume(ch: Channel, out: list[int]) -> None:
    while True:
        node = ch.take()
        if node is None:
            break
        depth = 0
        at: Node | None = node
        while at is not None:
            depth += len(at.names)
            at = at.below
        out.append(node.key + depth * 0)


def poll(ready: Event, seen: list[int]) -> None:
    while not ready.is_set():
        time.sleep(0)
    seen.append(1)


def main() -> None:
    ts = [Thread(target=pay, args=(700,)) for _ in range(4)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(ACCOUNT.total, sorted(ACCOUNT.log.items()), COUNT, len(WORDS))

    ch = Channel(8)
    outs: list[list[int]] = [[], [], []]
    makers = [Thread(target=produce, args=(ch, k * 1000, 300)) for k in range(3)]
    takers = [Thread(target=consume, args=(ch, out)) for out in outs]
    for t in makers + takers:
        t.start()
    for t in makers:
        t.join()
    ch.close()
    for t in takers:
        t.join()
    got = sorted(outs[0] + outs[1] + outs[2])
    print(len(got), got[0], got[-1], sum(got))

    ready = Event()
    seen: list[list[int]] = [[] for _ in range(3)]
    ts = [Thread(target=poll, args=(ready, s)) for s in seen]
    for t in ts:
        t.start()
    print(all(t.is_alive() for t in ts), ready.is_set())
    ready.set()
    for t in ts:
        t.join()
    print(sum(len(s) for s in seen))


if __name__ == "__main__":
    main()
