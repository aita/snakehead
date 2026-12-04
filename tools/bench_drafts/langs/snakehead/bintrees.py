"""binary-trees (the Computer Language Benchmarks Game): allocate and walk many small trees.

    python bintrees.py [max_depth]

After the Computer Language Benchmarks Game's program, under its Revised BSD license: Copyright (c)
2004-2008 Brent Fulgham, 2005-2025 Isaac Gouy (snakehead/tools/bench_drafts/langs/LICENSE-BENCHMARKS-GAME).
"""
import sys
import time


class Node:
    def __init__(self, left: "Node | None", right: "Node | None") -> None:
        self.left = left
        self.right = right


def make(d: int) -> Node:
    if d == 0:
        return Node(None, None)
    return Node(make(d - 1), make(d - 1))


def check(n: Node) -> int:
    left = n.left
    right = n.right
    if left is None or right is None:
        return 1
    return 1 + check(left) + check(right)


def main() -> None:
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 10
    min_depth = 4
    max_depth = max(min_depth + 2, n)
    start = time.perf_counter()
    stretch = max_depth + 1
    print(f"stretch tree of depth {stretch}\t check: {check(make(stretch))}")
    long_lived = make(max_depth)
    d = min_depth
    while d <= max_depth:
        iters = 1 << (max_depth - d + min_depth)
        total = 0
        for _ in range(iters):
            total += check(make(d))
        print(f"{iters}\t trees of depth {d}\t check: {total}")
        d += 2
    print(f"long lived tree of depth {max_depth}\t check: {check(long_lived)}")
    print(f"time: {time.perf_counter() - start:.4f} s", file=sys.stderr)


if __name__ == "__main__":
    main()
