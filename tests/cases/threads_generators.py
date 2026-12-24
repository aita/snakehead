"""Generators that other threads hold, pass on and store: each stays whole while something refers to
it, on whichever thread, and only the thread that made it resumes it (SPEC.md 5.3)."""
from collections.abc import Iterator
from threading import Event, Thread


def gen(n: int) -> Iterator[int]:
    word = f"g{n}"
    for i in range(3):
        yield n + i + len(word)


class Holder:
    def __init__(self) -> None:
        self.held: Iterator[int] | None = None


def churn(k: int) -> int:
    xs: list[list[int]] = []
    for i in range(k):
        xs.append([i])
        if len(xs) > 100:
            xs.pop()
    return len(xs)


def make(box: list[Iterator[int]], back: list[Iterator[int]], h: Holder, made: Event, taken: Event, out: list[int]) -> None:
    for i in range(8):
        box.append(gen(i))
    h.held = gen(100)
    made.set()
    taken.wait()
    churn(100000)
    # what the other thread took out and stored again elsewhere is still this thread's to resume
    for g in back:
        out.append(sum(g))
    out.append(next(h.held))


def main() -> None:
    box: list[Iterator[int]] = []
    back: list[Iterator[int]] = []
    h = Holder()
    h2 = Holder()
    out: list[int] = []
    made, taken = Event(), Event()
    t = Thread(target=make, args=(box, back, h, made, taken, out))
    t.start()
    made.wait()
    mine = [box.pop() for _ in range(4)]
    local = box.pop()
    churn(100000)
    for g in mine:
        back.append(g)
    h2.held = local
    mine.clear()
    box.clear()
    churn(100000)
    taken.set()
    churn(100000)
    t.join()
    print(out, len(back), h2.held is not None)


if __name__ == "__main__":
    main()
