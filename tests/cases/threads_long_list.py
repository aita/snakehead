# SPDX-License-Identifier: MIT
"""A list that threads share, longer than the collector traces in one piece, changed while it is partway through
it: elements taken out and moved, its order turned, slices of it replaced and all of it dropped. Every
element that was ever taken out is looked at again after others were made."""

from threading import Lock, Thread


class Node:
    def __init__(self, n: int, other: "Node | None") -> None:
        self.n = n
        self.other = other


SIZE = 600
MIDDLE: list[Node] = []
OWN: list[list[Node]] = []
PAIRS: list[list[tuple[int, Node]]] = []
TOTAL: list[int] = []
LOCK = Lock()


def fresh(n: int) -> Node:
    return Node(n, Node(n + 1, None))


def whole(x: Node) -> int:
    other = x.other
    assert other is not None and other.n == x.n + 1
    return x.n


def churn(k: int) -> Node:
    last = fresh(k)
    for i in range(6):
        last = Node(i, last)
    return last


def moves(k: int) -> None:
    """One list, every thread: each takes elements out of it, holds them for a while and puts them back."""
    held: list[Node] = []
    for i in range(250):
        op = (i + k) % 7
        if op == 4 and i % 3 != 0:
            op = 0
        if op < 3:
            held.append(MIDDLE.pop((i * 37 + k) % 100))
        elif op == 3:
            held.append(MIDDLE.pop())
        elif op == 4:
            MIDDLE.reverse()
        else:
            for x in held:
                whole(x)
            while held:
                MIDDLE.insert((i * 13) % 90, held.pop())
        churn(i)
    MIDDLE.extend(held)


def slices(k: int) -> None:
    """A list that the others can reach and this thread changes."""
    mine = OWN[k]
    pairs = PAIRS[k]
    total = 0
    for i in range(60):
        cut = mine[10:40]
        del mine[10:40]
        churn(i)
        total += sum([whole(x) for x in cut])
        mine[5:5] = cut
        mine[20:22] = [mine[21], mine[20], fresh(i)]
        # (from the end, which the trace comes to last: the thread's own variables were looked at by then)
        gone = mine[580]
        mine[570:590] = mine[570:580] + mine[581:589]
        churn(i)
        total += whole(gone)
        last = mine[-1]
        del mine[-1:-61:-2]
        churn(i)
        total += whole(last)
        mine[1::50] = [fresh(j) for j in range(len(mine[1::50]))]
        for j in range(32):
            mine.append(fresh(j + i))
        mine.remove(mine[7])
        # (a sort by a key has its list traced whole first: of the other list alone)
        pairs.sort(reverse=i % 2 == 0, key=lambda p: p[0])
        pairs.append((i, fresh(i)))
        total += whole(pairs.pop(3)[1])
        if i % 4 == 3:
            kept = mine[-1]
            again = mine[:]
            mine.clear()
            churn(i)
            total += whole(kept)
            mine.extend(again)
    for x in mine:
        total += whole(x)
    for p in pairs:
        total += whole(p[1])
    with LOCK:
        TOTAL.append(total)


def main() -> None:
    for i in range(SIZE):
        MIDDLE.append(fresh(i))
    for k in range(3):
        OWN.append([fresh(i) for i in range(SIZE)])
        PAIRS.append([(i * 7 % 50, fresh(i)) for i in range(50)])
    threads = [Thread(target=moves, args=(k,)) for k in range(3)]
    threads += [Thread(target=slices, args=(k,)) for k in range(3)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    print(len(MIDDLE), sorted([whole(x) for x in MIDDLE]) == list(range(SIZE)))
    print(len(TOTAL), len(set(TOTAL)), TOTAL[0], [len(x) for x in OWN])


main()
