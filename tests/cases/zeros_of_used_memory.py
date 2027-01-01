"""[None] * n, [0] * n and [0.0] * n of a length for which the elements have a block of their own: a block whose memory
was another list's, beside one that is still in use, is cleared."""


class Node:
    def __init__(self, value: int) -> None:
        self.value = value


def main() -> None:
    wrong = 0
    total = 0
    kept: list[list[Node]] = []
    for turn in range(40):
        for n in (70, 100, 200):
            for k in range(60):
                nodes = [Node(k + j) for j in range(n)]
                total += nodes[-1].value
                if k % 5 == 0:
                    kept.append(nodes)
            for k in range(20):
                empty: list[Node | None] = [None] * n
                for x in empty:
                    if x is not None:
                        wrong += 1
                counts = [0] * n
                for c in counts:
                    if c != 0:
                        wrong += 1
                parts = [0.0] * n
                for p in parts:
                    if p != 0.0:
                        wrong += 1
                again: list[Node | None] = [None for _ in range(n)]
                for x in again:
                    if x is not None:
                        wrong += 1
        if turn % 8 == 7:
            kept = kept[::3]
    print(total, wrong, len(kept))


main()
