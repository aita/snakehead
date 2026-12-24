"""id(): the same before an object is shared, after, and once the thread that made it has ended; no two
objects of different threads have one number. (A dict keyed by identity rests on it.)"""
from threading import Thread


class Key:
    def __init__(self, n: int) -> None:
        self.n = n


IDS: list[int] = []
KEYS: list[Key] = []


def make(n: int) -> None:
    k = Key(n)
    before = id(k)
    KEYS.append(k)
    IDS.append(before)


def main() -> None:
    ts = [Thread(target=make, args=(i,)) for i in range(4)]
    for t in ts:
        t.start()
        t.join()
    print([id(k) for k in KEYS] == IDS, len(set(IDS)))


main()
