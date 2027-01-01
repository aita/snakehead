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
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"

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

# A thread waits in a with statement while another makes shared objects: the collector goes on meanwhile.
WAITING = '''
import sys
from threading import Condition, Event, Lock, RLock, Thread


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


class Box:
    def __init__(self) -> None:
        self.held: list[Node] = []


GATE = Lock()
AGAIN = RLock()
CHANGED = Condition()
KEEP: list[Box] = []


def held_up(started: Event, size: int, rounds: int) -> None:
    with GATE:
        with AGAIN:
            with CHANGED:
                started.set()
                b = Box()
                KEEP.append(b)
                for i in range(rounds):
                    b.held = [Node(i + j) for j in range(size)]


def main() -> None:
    how = sys.argv[1]
    size = int(sys.argv[2])
    rounds = int(sys.argv[3])
    started = Event()
    t = Thread(target=held_up, args=(started, size, rounds))
    t.start()
    started.wait()
    if how == "acquire":
        GATE.acquire()
        GATE.release()
    elif how == "lock":
        with GATE:
            pass
    elif how == "rlock":
        with AGAIN:
            pass
    else:
        with CHANGED:
            pass
    t.join()
    print(size * rounds)


main()
'''

# (what, size, rounds, the bound in MB)
WAITS = [(how, 200, 20_000, 30) for how in ("acquire", "lock", "rlock", "condition")]

# (the same of SOURCE's)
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
        for name, text, programs in (("rounds", SOURCE, PROGRAMS), ("waits", WAITING, WAITS)):
            source = Path(tmp) / f"{name}.py"
            source.write_text(text, encoding="utf-8")
            built = subprocess.run([str(SNAKEHEAD), "build", str(source), "--cc", args.cc, "--release", '--config=profile.release.debug="none"', "--build-dir", str(Path(tmp) / name)],
                                   capture_output=True, text=True)
            if built.returncode != 0:
                print(built.stderr)
                return 1
            exe = built.stdout.strip().split("\n")[-1]
            for what, size, rounds, bound in programs:
                run = subprocess.Popen([exe, what, str(size), str(rounds)], stdout=subprocess.PIPE, text=True)
                assert run.stdout is not None
                out = run.stdout.read().strip()
                _, status, usage = os.wait4(run.pid, 0)
                peak = usage.ru_maxrss // 1024
                ok = status == 0 and out == str(size * rounds) and peak <= bound
                failed += not ok
                print(f"{'ok' if ok else 'FAIL'}: {what} of {size}, {rounds} rounds: {peak} MB (at most {bound})")
    print(f"{len(PROGRAMS) + len(WAITS) - failed} of {len(PROGRAMS) + len(WAITS)} programs within their bound")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
