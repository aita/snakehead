# SPDX-License-Identifier: MIT
"""Lists longer than a collector's mark stack, in one another past the depth that it traces in pieces."""
import gc


class Item:
    def __init__(self, value: int, held: "list[Item]") -> None:
        self.value = value
        self.held = held


def total(items: list[Item]) -> int:
    return sum(i.value + total(i.held) for i in items)


NONE: list[Item] = []


def nest(depth: int, width: int) -> list[Item]:
    held = NONE
    for d in range(depth):
        # (what a list holds goes on in the middle of it, with elements still to trace on both sides)
        row = [Item(d * 1000 + i, NONE) for i in range(width)]
        row[width // 2].held = held
        held = row
    return held


def main() -> None:
    deep = nest(7, 520)
    texts = [[str(i * 1000 + j) for j in range(3)] for i in range(40)]
    for turn in range(3):
        gc.collect()
        junk = [Item(i, NONE) for i in range(300)]   # (takes the place of what was freed by mistake)
        print(turn, len(junk), total(deep), sum(len(t) for row in texts for t in row))
        deep.append(Item(turn, NONE))


main()
