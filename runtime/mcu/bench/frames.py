# SPDX-License-Identifier: MIT
"""A game's loop beside a scene that stays: what the collector costs a frame (docs/design/mini-steps.md)."""
from console import collect, collections, cycles, live_bytes


class Node:
    def __init__(self, value: int, next: "Node | None") -> None:
        self.value = value
        self.next = next
        self.shot: Shot | None = None


class Shot:
    def __init__(self, x: int, y: int) -> None:
        self.x = x
        self.y = y


def scene(n: int) -> list[Node]:
    rows: list[Node] = []
    head: Node | None = None
    for i in range(n):
        head = Node(i, head)
        rows.append(head)
    return rows


def play(n: int, frames: int) -> None:
    rows = scene(n)
    collect()
    before = collections()
    total = worst = late = 0
    start = cycles()
    for f in range(frames):
        t = cycles()
        shots = [Shot(f + i, i) for i in range(6)]
        for s in shots:
            total += s.x
        rows[(f * 7) % n].shot = shots[f % 6]
        t = cycles() - t
        if t > worst:
            worst = t
        if t > 1700 * 16:
            late += 1
    all = cycles() - start
    total += sum(r.shot.x for r in rows if r.shot is not None)
    print(f"{n} objects live ({live_bytes()} bytes): longest frame {worst // 17} us, mean {all // frames // 17}, over 1.6 ms {late}, {collections() - before} collections, sum {total}")


def main() -> None:
    for n in (50, 200, 800, 1500):
        play(n, 1500)


if __name__ == "__main__":
    main()
