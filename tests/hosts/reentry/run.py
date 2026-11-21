"""The program's driver under CPython (reentry_run.cpp is the compiled one).

    python run.py [count] [frames]
"""
import sys
import time

import engine
from host import Node
from reentry import Mover


def main() -> None:
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 1000
    frames = int(sys.argv[2]) if len(sys.argv) > 2 else 60
    movers: list[Node] = [Mover(i) for i in range(count)]
    start = time.perf_counter()
    for _ in range(frames):
        engine.frame(movers, 1.0 / 60.0)
    elapsed = time.perf_counter() - start
    sx = 0.0
    hits = 0
    for n in movers:
        assert isinstance(n, Mover)
        sx += n.x + n.y
        hits += n.hits
    print(f"{count} movers, {frames} frames")
    print(sx, hits)
    print("faults", engine.faults(), engine.first_fault())
    print(f"frame: {elapsed / frames * 1e3:.3f} ms", file=sys.stderr)


if __name__ == "__main__":
    main()
