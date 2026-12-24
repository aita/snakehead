"""Sets that several threads change at once: each operation is one, with elements the runtime compares and
with elements whose own __eq__ and __hash__ run; a set's order is CPython's after them."""

from threading import Thread


class Key:
    def __init__(self, n: int) -> None:
        self.n = n
        self.word = f"k{n}"

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Key):
            return False
        made = [self.word, other.word]  # (allocates: a collection may run here)
        return made[0] == made[1]

    def __hash__(self) -> int:
        return self.n % 7


class Shared:
    def __init__(self) -> None:
        self.ints: set[int] = set()
        self.words: set[str] = set()
        self.keys: set[Key] = set()
        self.pairs: set[tuple[int, str]] = set()
        self.updated: set[int] = set()
        self.marks: set[Key] = set()


def adds(s: Shared, who: int, rounds: int, lost: list[int]) -> None:
    for i in range(rounds):
        mine = who * 10000 + i % 50
        s.ints.add(mine)
        s.words.add(f"w{mine}")
        s.keys.add(Key(mine))
        s.pairs.add((mine, f"p{mine}"))
        ok = (
            mine in s.ints
            and f"w{mine}" in s.words
            and Key(mine) in s.keys
            and (mine, f"p{mine}") in s.pairs
        )
        if i % 3 == 0:
            s.ints.remove(mine)
            s.words.discard(f"w{mine}")
            s.keys.remove(Key(mine))
            s.pairs.discard((mine, f"p{mine}"))
            ok = ok and mine not in s.ints and Key(mine) not in s.keys
        if not ok:
            lost.append(mine)
        s.updated |= {mine, mine + 5000}
        s.updated -= {mine + 5000}
        s.marks |= {Key(mine)}


def reads(s: Shared, rounds: int, lost: list[int]) -> None:
    for _ in range(rounds):
        both = s.ints | s.updated
        some = s.ints & both
        if len(some - both) != 0:
            lost.append(-1)
        if len(sorted(s.words)) > 200 or len(s.ints ^ s.ints) != 0:
            lost.append(-2)
        k = s.keys | s.marks
        if len(k) > 200 or len(str(s.ints)) < 2:
            lost.append(-3)


def main() -> None:
    s = Shared()
    lost: list[int] = []
    ts = [Thread(target=adds, args=(s, k, 300, lost)) for k in range(3)] + [
        Thread(target=reads, args=(s, 60, lost))
    ]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    # (the last round of each number of 0 to 49 is one of 250 to 299: a third of them removed)
    left = [k * 10000 + i for k in range(3) for i in range(50) if (250 + i) % 3 != 0]
    print(
        lost,
        sorted(s.ints) == left,
        len(s.keys) == len(left),
        len(s.pairs) == len(left),
    )
    print(
        sorted(s.updated) == [k * 10000 + i for k in range(3) for i in range(50)],
        len(s.marks),
    )

    order = {i * 37 % 101 for i in range(40)}
    box = Shared()
    box.ints = order

    def changes() -> None:
        for i in range(0, 101, 3):
            box.ints.discard(i)
        box.ints |= {200 + i for i in range(20)}
        box.ints -= {5, 7, 11, 210}
        box.ints ^= {1, 2, 3, 500}
        box.ints &= {i for i in range(600) if i % 5 != 0}

    t = Thread(target=changes)
    t.start()
    t.join()
    print(box.ints)
    print(box.ints | {1000, 1001}, box.ints - {1, 2}, box.ints ^ {2, 3})


if __name__ == "__main__":
    main()
