"""list.sort(key=) on a list that other threads use, or that its key function makes shared."""
from threading import Lock, Thread


class Item:
    def __init__(self, n: int) -> None:
        self.n = n
        self.word = f"w{n}"


class Shelf:
    def __init__(self) -> None:
        self.items: list[Item] = []
        self.lists: list[list[Item]] = []


def sorts(xs: list[Item], rounds: int) -> None:
    for i in range(rounds):
        try:
            xs.sort(key=lambda x: (x.n * (i + 1)) % 53)
        except ValueError:
            pass  # another thread's change meanwhile, as in CPython


def reads(xs: list[Item], rounds: int, lock: Lock, out: list[int]) -> None:
    wrong = 0
    made: list[str] = []
    for i in range(rounds):
        for x in xs.copy():
            if x.word != f"w{x.n}":
                wrong += 1
        made.append("m" * (i % 50))
    with lock:
        out.append(wrong)


def publishes(shelf: Shelf, xs: list[Item], x: Item) -> int:
    if len(shelf.lists) == 0:
        shelf.lists.append(xs)
    return -x.n


def churn(rounds: int) -> int:
    kept: list[list[int]] = []
    for i in range(rounds):
        kept.append([i, i + 1])
        if len(kept) > 50:
            kept.clear()
    return len(kept)


def own(shelf: Shelf, rounds: int) -> None:
    for _ in range(rounds):
        mine = [Item(i) for i in range(40)]
        shelf.lists.clear()
        mine.sort(key=lambda x: publishes(shelf, mine, x))
        churn(200)


def main() -> None:
    shelf = Shelf()
    shelf.items = [Item(i) for i in range(200)]
    lock = Lock()
    out: list[int] = []
    ts = [Thread(target=sorts, args=(shelf.items, 60)) for _ in range(2)]
    ts += [Thread(target=reads, args=(shelf.items, 60, lock, out)) for _ in range(2)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    print(out, all(x.word == f"w{x.n}" for x in shelf.items))

    other = Shelf()
    t = Thread(target=own, args=(other, 20))
    t.start()
    churn(20000)
    t.join()
    churn(20000)
    last = other.lists[0]
    print(len(last), last[0].word, last[-1].word, all(x.word == f"w{x.n}" for x in last))


if __name__ == "__main__":
    main()
