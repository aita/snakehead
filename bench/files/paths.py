# SPDX-License-Identifier: MIT
"""pathlib against CPython: python bench/files/paths.py, or snakehead run --release of it.

Times, in seconds: joining and taking paths apart, and rglob() over 100 directories of 100 files
made in the current directory (removed after).
"""

import shutil
import time
from pathlib import Path

ROOT = Path("bench_paths.tmp")


def pure() -> int:
    n = 0
    for i in range(200_000):
        p = ROOT / "some" / f"file{i}.txt"
        n += len(p.name) + len(p.suffix) + len(str(p.parent)) + len(str(p.with_suffix(".md")))
    return n


def make() -> int:
    for d in range(100):
        place = ROOT / f"dir{d}"
        place.mkdir(parents=True)
        for f in range(100):
            (place / f"file{f}.{'py' if f % 2 else 'txt'}").write_text("x")
    return 10_000


def search() -> int:
    n = 0
    for _ in range(10):
        for p in ROOT.rglob("*.py"):
            n += len(p.name)
    return n


def main() -> None:
    a = time.perf_counter()
    print("pure", pure(), round(time.perf_counter() - a, 3))
    a = time.perf_counter()
    print("make", make(), round(time.perf_counter() - a, 3))
    a = time.perf_counter()
    print("rglob", search(), round(time.perf_counter() - a, 3))
    shutil.rmtree(ROOT)


if __name__ == "__main__":
    main()
