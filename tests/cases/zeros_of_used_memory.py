"""[None] * n, [0] * n and [0.0] * n of a length for which the elements have a block of their own: a block whose memory
was another list's, beside one that is still in use, is cleared. (Few objects, and no loop over the items: a build that
collects at every step of a loop marks all that is kept each time.)"""


class Node:
    def __init__(self, value: int) -> None:
        self.value = value


def main() -> None:
    wrong = 0
    total = 0
    kept: list[list[Node]] = []
    for turn in range(48):
        for n in (70, 100, 200):
            for k in range(60):
                nodes = [Node(k + n - 1)] * n
                total += nodes[-1].value
                if k % 5 == 0:
                    kept.append(nodes)
            for k in range(20):
                empty: list[Node | None] = [None] * n
                wrong += n - empty.count(None)
                counts = [0] * n
                wrong += n - counts.count(0)
                parts = [0.0] * n
                wrong += n - parts.count(0.0)
                again: list[Node | None] = [None for _ in range(n)]
                wrong += n - again.count(None)
        if turn % 4 == 3:
            kept = kept[::3]
    print(total, wrong, len(kept))


main()
