"""A module variable tested not None, and set to None by another thread before it is read again:
CPython's AttributeError where its attribute is read, never a read through None."""
from threading import Thread


class Node:
    def __init__(self, n: int) -> None:
        self.n = n

    def twice(self) -> int:
        return self.n * 2


cur: Node | None = None
stop = False


def flips(rounds: int) -> None:
    global cur
    for i in range(rounds):
        cur = Node(7)
        cur = None


def reads(kinds: set[str], wrong: list[int]) -> None:
    global cur
    if cur is None:
        cur = Node(7)
    while not stop:
        try:
            if cur is not None:
                if cur.n != 7:
                    wrong.append(1)
            if cur is not None:
                if cur.twice() != 14:
                    wrong.append(2)
            if cur is not None:
                cur.n = 7
        except AttributeError as e:
            kinds.add(str(e))


def main() -> None:
    global stop
    kinds: set[str] = set()
    wrong: list[int] = []
    known = {"'NoneType' object has no attribute 'n'", "'NoneType' object has no attribute 'twice'",
             "'NoneType' object has no attribute 'n' and no __dict__ for setting new attributes"}
    readers = [Thread(target=reads, args=(kinds, wrong)) for _ in range(2)]
    writer = Thread(target=flips, args=(20000,))
    for t in readers:
        t.start()
    writer.start()
    writer.join()
    stop = True
    for t in readers:
        t.join()
    print(len(wrong), len(kinds - known))


if __name__ == "__main__":
    main()
