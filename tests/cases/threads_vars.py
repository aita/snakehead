"""Which module variables the first start() publishes (Thread_vars): those that code a thread may run touches, by
whatever way it comes there. A checked build stops when a thread touches one that was left to main."""

from collections.abc import Callable
from threading import Lock, Thread
from typing import Protocol


class Note:
    def __init__(self, text: str) -> None:
        self.text = text


# each touched by a thread, one way each
DIRECT = [Note("direct")]
BY_CALL = [Note("call")]
BY_OVERRIDE = [Note("override")]
BY_EQ = [Note("eq")]
BY_REPR = [Note("repr")]
BY_FIELD = [Note("field")]
BY_ARGUMENT = [Note("argument")]
BY_LAMBDA = [Note("lambda")]
BY_BOUND = [Note("bound")]
BY_RUN = [Note("run")]
BY_PROTOCOL = [Note("protocol")]
BY_PROPERTY = [Note("property")]
BY_WITH = [Note("with")]
BY_LIST = [Note("list")]
BY_HELD = [Note("held")]
BY_KEY = [Note("key")]
BY_GENERATOR = [Note("generator")]
LOCK = Lock()
OUT: list[str] = []
# main's alone
WORLD = [Note(str(i)) for i in range(50)]
TICKS = 0
LAST: Note | None = None


def say(text: str) -> None:
    with LOCK:
        OUT.append(text)


def called() -> None:
    say(BY_CALL[0].text)


class Base:
    def act(self) -> str:
        return "base"


class Below(Base):
    def act(self) -> str:
        BY_OVERRIDE.append(Note("more"))
        return BY_OVERRIDE[0].text


class Key:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        return 1

    def __eq__(self, other: object) -> bool:
        BY_EQ.append(Note("more"))
        return isinstance(other, Key) and self.n == other.n

    def __repr__(self) -> str:
        return BY_REPR[0].text

    @property
    def shown(self) -> str:
        return BY_PROPERTY[0].text

    def __enter__(self) -> "Key":
        BY_WITH.append(Note("more"))
        return self

    def __exit__(self, a: object, b: object, c: object) -> None:
        say(BY_WITH[0].text)


class Holder:
    def __init__(self, act: Callable[[], str]) -> None:
        self.act = act


class Speaks(Protocol):
    def speak(self) -> str: ...


class Dog:
    def speak(self) -> str:
        return BY_PROTOCOL[0].text


class Worker:
    def __init__(self) -> None:
        self.n = 0

    def go(self) -> None:
        self.n += 1
        say(BY_BOUND[0].text)


class Runs(Thread):
    def __init__(self) -> None:
        super().__init__()

    def run(self) -> None:
        say(BY_RUN[0].text)


def by_field() -> str:
    return BY_FIELD[0].text


def by_argument() -> str:
    return BY_ARGUMENT[0].text


def by_list() -> str:
    return BY_LIST[0].text


def by_held() -> str:
    return BY_HELD[0].text


def held(h: Holder) -> None:
    say(h.act())


def direct() -> None:
    say(DIRECT[0].text)
    called()


def objects(b: Base, d: dict[Key, int], k: Key) -> None:
    say(b.act())
    d[Key(2)] = 5
    say(str(d.get(k, 0)))
    say(f"{k}")
    say(k.shown)
    with k:
        pass


def callbacks(h: Holder, f: Callable[[], str], fs: list[Callable[[], str]]) -> None:
    say(h.act())
    say(f())
    for g in fs:
        say(g())


def speaks(s: Speaks) -> None:
    say(s.speak())


def counted() -> int:
    n = 0
    for note in [x for x in BY_GENERATOR]:
        n += len(note.text)
    return n


def sorts() -> None:
    xs = [3, 1, 2]
    xs.sort(key=lambda x: x * len(BY_KEY))
    say(f"{BY_KEY[0].text} {xs} {counted()}")


def tick() -> None:
    global TICKS, LAST
    for note in WORLD:
        TICKS += len(note.text)
        LAST = note
    WORLD.append(Note(str(TICKS)))


def last() -> str:
    note = LAST
    return note.text if note is not None else ""


def main() -> None:
    worker = Worker()
    holder = Holder(by_held)  # a function value made far from the Thread
    for _ in range(3):
        tick()
        threads: list[Thread] = [
            Thread(target=direct),
            Thread(target=objects, args=(Below(), {Key(1): 4}, Key(1))),
            Thread(target=callbacks, args=(Holder(by_field), by_argument, [by_list])),
            Thread(target=lambda: say(BY_LAMBDA[0].text)),
            Thread(target=worker.go),
            Thread(target=speaks, args=(Dog(),)),
            Thread(target=sorts),
            Thread(target=held, args=(holder,)),
            Runs(),
        ]
        for t in threads:
            t.start()
        for _ in range(20):
            tick()
        for t in threads:
            t.join()
        with LOCK:
            print(sorted(OUT))
            OUT.clear()
    print(TICKS, len(WORLD), last(), worker.n)


main()
