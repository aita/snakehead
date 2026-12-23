# SPDX-License-Identifier: MIT
"""The memory of programs that make one large object after another (docs/memory.md, "How long a step is"):
the collector's steps are short, and still a program does not outrun them. Each program of
PROGRAMS is built in release and run; its peak has to stay below its bound, about three times what is
live, for any number of rounds.

    python tests/memory_rounds_test.py [--cc clang|gcc]

Linux only (the peak is getrusage's).
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "bin" / "main.exe"

SOURCE = '''
import sys


class Node:
    def __init__(self, key: int) -> None:
        self.key = key


def main() -> None:
    what = sys.argv[1]
    size = int(sys.argv[2])
    rounds = int(sys.argv[3])
    t = 0
    if what == "copy":
        xs = [Node(i) for i in range(size)]
        for _ in range(rounds):
            ys = xs[:]
            t += len(ys)
    elif what == "split":
        text = " ".join([f"a word of its own:{i}".replace(" ", "_") for i in range(size)])
        for _ in range(rounds):
            t += len(text.split())
    elif what == "dict":
        d = {i: Node(i) for i in range(size)}
        for _ in range(rounds):
            e = d.copy()
            t += len(e)
    print(t)


main()
'''

# (what, size, rounds, the bound in MB)
PROGRAMS = [
    ("copy", 100_000, 4000, 40),
    ("copy", 2_000_000, 100, 350),
    ("split", 1_000_000, 40, 400),
    ("dict", 500_000, 40, 400),
]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cc", default="clang", choices=["clang", "gcc"])
    args = ap.parse_args()
    if not sys.platform.startswith("linux"):
        print("skipped: Linux only")
        return 0
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        source = Path(tmp) / "rounds.py"
        source.write_text(SOURCE, encoding="utf-8")
        built = subprocess.run([str(SNAKEHEAD), "build", str(source), "--cc", args.cc, "--release", "--no-debug", "-o", tmp],
                               capture_output=True, text=True)
        if built.returncode != 0:
            print(built.stderr)
            return 1
        exe = built.stdout.strip().split("\n")[-1]
        for what, size, rounds, bound in PROGRAMS:
            run = subprocess.Popen([exe, what, str(size), str(rounds)], stdout=subprocess.PIPE, text=True)
            assert run.stdout is not None
            out = run.stdout.read().strip()
            _, status, usage = os.wait4(run.pid, 0)
            peak = usage.ru_maxrss // 1024
            ok = status == 0 and out == str(size * rounds) and peak <= bound
            failed += not ok
            print(f"{'ok' if ok else 'FAIL'}: {what} of {size}, {rounds} rounds: {peak} MB (at most {bound})")
    print(f"{len(PROGRAMS) - failed} of {len(PROGRAMS)} programs within their bound")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
