"""What a `for` or a `with` takes from a field, a module variable or a conditional, kept while its body
runs, though another thread (or the body itself) stores another there."""
from threading import Lock, Thread
from types import TracebackType


class Item:
    def __init__(self, n: int) -> None:
        self.n = n
        self.word = f"w{n}"


class Gate:
    def __init__(self, n: int) -> None:
        self.word = f"g{n}"
        self.n = n
        self.inside = 0

    def __enter__(self) -> int:
        self.inside += 1
        return self.n

    def __exit__(self, t: type[BaseException] | None, e: BaseException | None, tb: TracebackType | None) -> None:
        self.inside -= 1
        assert self.word == f"g{self.n}"


def items(k: int) -> list[Item]:
    return [Item(i + k) for i in range(4)]


class State:
    def __init__(self) -> None:
        self.xs = items(0)
        self.a = items(1)
        self.cm = Gate(0)
        self.stop = False
        self.lock = Lock()


gx: list[Item] = items(0)
s = State()


def churn(k: int) -> int:
    kept: list[str] = []
    for i in range(k):
        kept.append(f"{i}")
        if len(kept) > 20:
            kept.clear()
    return len(kept)


def check(x: Item) -> int:
    assert x.word == f"w{x.n}"
    return 1


def replaces(rounds: int) -> None:
    global gx
    for i in range(rounds):
        with s.lock:
            s.xs = items(i)
            s.a = items(i + 1)
            s.cm = Gate(i)
            gx = items(i + 2)
        churn(5)


def reads(rounds: int, out: list[int]) -> None:
    n = 0
    for i in range(rounds):
        even = i % 2 == 0
        for x in s.xs if even else gx:
            n += check(x)
            churn(3)
        for x in s.a if even else s.a + s.a:
            n += check(x) * (2 if even else 1)
            churn(3)
        for x in gx:
            n += check(x)
        for k, x in enumerate(s.xs):
            n += check(x) + k * 0
        with s.cm:
            churn(3)
        with s.cm as got:
            n += 1 if got >= 0 else 0
            churn(3)
    with s.lock:
        out.append(n)


def own() -> int:
    n = 0
    for x in s.a:
        s.a = []
        churn(30)
        n += check(x)
    with s.cm:
        s.cm = Gate(9)
        churn(30)
    return n


def main() -> None:
    out: list[int] = []
    ts = [Thread(target=reads, args=(150, out)) for _ in range(3)] + [Thread(target=replaces, args=(400,))]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(out, own(), s.cm.n, s.cm.inside)


if __name__ == "__main__":
    main()
