# SPDX-License-Identifier: MIT
# heapq with a comparison that raises: every item stays in the heap, where CPython's _heapq leaves it;
# and with one that changes the heap's length.
import heapq


class Job:
    def __init__(self, name: str, pri: int | None) -> None:
        self.name = name
        self.pri = pri

    def __lt__(self, other: "Job") -> bool:
        if self.pri is None or other.pri is None:
            raise ValueError("no priority")
        return self.pri < other.pri


held: list["Grows"] = []


class Grows:
    def __init__(self, n: int, how: str = "") -> None:
        self.n = n
        self.how = how

    def __lt__(self, other: "Grows") -> bool:
        for x in (self, other):
            if x.how == "more":
                held.append(Grows(9))
            elif x.how == "none":
                held.clear()
        return self.n < other.n


def names(heap: list[Job]) -> list[str]:
    return [j.name for j in heap]


def jobs() -> list[Job]:
    return [Job("root", None), Job("b", 4), Job("c", 3), Job("d", 8), Job("e", 5), Job("f", 9)]


def tried(what: str) -> None:
    heap = jobs()
    try:
        if what == "push":
            heapq.heappush(heap, Job("new", 1))
        elif what == "pop":
            heap[0] = Job("first", 0)
            heap[4] = Job("bad", None)
            print(heapq.heappop(heap).name)
        elif what == "replace":
            heap[5] = Job("bad", None)
            print(heapq.heapreplace(heap, Job("new", 7)).name)
        elif what == "pushpop":
            print(heapq.heappushpop(heap, Job("new", 7)).name)
        else:
            heapq.heapify(heap)
    except ValueError as e:
        print(what, e, end=": ")
    print(names(heap))


def grown(how: str, n: int) -> None:
    held[:] = [Grows(k) for k in range(6)]
    try:
        heapq.heappush(held, Grows(n, how))
        print("pushed")
    except (RuntimeError, IndexError) as e:
        print(type(e).__name__, e, len(held))
    held[:] = [Grows(k) for k in range(6)]
    held[1].how = how
    try:
        print(heapq.heappop(held).n)
    except (RuntimeError, IndexError) as e:
        print(type(e).__name__, e, len(held))
    held[:] = [Grows(k) for k in range(6)]
    held[0].how = how
    try:
        print(heapq.heappushpop(held, Grows(n)).n)
    except (RuntimeError, IndexError) as e:
        print(type(e).__name__, e, len(held))


def main() -> None:
    for what in ["push", "pop", "replace", "pushpop", "heapify"]:
        tried(what)
    for how in ["more", "none"]:
        grown(how, 1)
        grown(how, 7)
    good = [Job(str(n), n * 7 % 11) for n in range(11)]
    heapq.heapify(good)
    print(names(good))
    print([heapq.heappop(good).name for _ in range(11)])


main()
