# SPDX-License-Identifier: MIT
"""What Python's built-ins find in lists of Anys, against CPython (docs/design/any-lists.md).

    python tests/list_builtins_random_test.py [--seeds A:B] [--release] [--python PYTHON] [--shvm EXE]

sum, min, max, sorted, in, index, count, remove, ==, join and list.sort have ways of their own through items of one kind (small ints, floats, strs),
and stop at the first item that is of another. The lists here are of one kind, or nearly: with big ints, bools, None, nan, -0.0, an enum's members,
objects whose == answers anything, raises, or changes the list. Compiled to C++ and on the register VM.
"""
import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SNAKEHEAD = ROOT / "_build" / "default" / "compiler" / "ocaml" / "src" / "cli" / "main.exe"

PROGRAM = '''# snakehead: mode=python
import enum
import random
from typing import Any


class Level(enum.IntEnum):
    LOW = 1
    HIGH = 5


class Word(enum.StrEnum):
    ONE = "b"


class Same:
    """Equal to one number, or to all."""

    def __init__(self, n):
        self.n = n

    def __eq__(self, other):
        return self.n is None or self.n == other

    def __hash__(self):
        return 1

    def __repr__(self):
        return f"Same({self.n})"


class Raises:
    def __eq__(self, other):
        raise ValueError("no ==")

    def __repr__(self):
        return "Raises()"


class Empties:
    """Its == takes all out of a list."""

    def __init__(self, of):
        self.of = of

    def __eq__(self, other):
        del self.of[len(self.of) // 2:]
        return False

    def __repr__(self):
        return "Empties()"


class Pair:
    def __init__(self, a, b):
        self.a = a
        self.b = b

    def __lt__(self, other):
        return self.a < other.a

    def __repr__(self):
        return f"Pair({self.a}, {self.b})"


nan = float("nan")


def kinds(r):
    return [
        lambda: r.randrange(-5, 6),
        lambda: r.choice([0.0, -0.0, 1.0, 2.5, -1.5, 1e300, 5.0]),
        lambda: r.choice(["a", "b", "bb", "", "\\u00e9", "z" * 9, "\\U0001f600", "ab"]),
        lambda: r.randrange(-(2 ** 62), 2 ** 62),
    ]


def odd(r, xs: list[Any]):
    return r.choice([nan, 2 ** 80, -(2 ** 80), 2 ** 47, 2 ** 61, True, False, None, Level.LOW, Level.HIGH, Word.ONE, (1, 2), [1], b"b", Same(2), Same(None), Raises(),
                     Empties(xs), float("inf"), 1, 1.0, "b"])


def attempt(f):
    try:
        return repr(f())
    except Exception as e:
        return f"{type(e).__name__}: {e}"


def removed(xs: list[Any], x):
    ys = xs.copy()
    ys.remove(x)
    return ys


def joined(xs: Any):
    return "-".join(xs)


def in_place(xs: list[Any], down):
    ys = xs.copy()
    ys.sort(reverse=down)
    return ys


def main(seed: int):
    r = random.Random(seed)
    for n in range(1500):
        make = r.choice(kinds(r))
        xs: list[Any] = [make() for _ in range(r.choice([0, 1, 2, 3, 8, 40]))]
        for _ in range(r.choice([0, 0, 0, 1, 2])):
            xs.insert(r.randrange(len(xs) + 1), odd(r, xs))
        x = r.choice(xs) if xs and r.random() < 0.5 else make() if r.random() < 0.6 else odd(r, xs)
        a, b = r.randrange(-3, 5), r.randrange(-3, 9)
        t = tuple(xs)
        print(n, len(xs), attempt(lambda: sum(xs)), attempt(lambda: sum(xs, 0.5)), attempt(lambda: min(xs)), attempt(lambda: max(xs)), attempt(lambda: max(t)))
        print(attempt(lambda: sorted(xs)), attempt(lambda: sorted(xs, reverse=True)), attempt(lambda: in_place(xs, n % 2 == 0)))
        print(attempt(lambda: sorted([Pair(v, i) for i, v in enumerate(xs)])), attempt(lambda: sorted(range(len(xs)), key=lambda i: xs[i])))
        print(attempt(lambda: joined(xs)), attempt(lambda: xs == list(t)), attempt(lambda: t == tuple(xs)), attempt(lambda: xs == [x] * len(xs)), attempt(lambda: xs != xs[:-1] + [x]))
        print(attempt(lambda: xs.index(x, a, b)), attempt(lambda: t.index(x, a)), attempt(lambda: t.count(x)), attempt(lambda: x in t))
        print(attempt(lambda: removed(xs, x)), attempt(lambda: x in xs), len(xs), attempt(lambda: x not in xs), attempt(lambda: xs.count(x)), len(xs), attempt(lambda: xs.index(x)), len(xs))


main(SEED)
'''


def run(cmd, **kw):
    return subprocess.run([str(c) for c in cmd], capture_output=True, text=True, encoding="utf-8", timeout=600, **kw)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--seeds", default="0:2")
    ap.add_argument("--release", action="store_true")
    ap.add_argument("--python", default=sys.executable)
    ap.add_argument("--snakehead", default=str(SNAKEHEAD))
    ap.add_argument("--shvm")
    ap.add_argument("--no-cpp", action="store_true")
    a = ap.parse_args()
    lo, hi = map(int, a.seeds.split(":"))
    env = {**os.environ, "PYTHONIOENCODING": "utf-8"}
    failed = 0
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "program.py"
        text = PROGRAM.replace("main(SEED)", "import sys\n\nmain(int(sys.argv[1]))")
        path.write_text(text, encoding="utf-8")
        engines = {}
        if not a.no_cpp:
            made = run([a.snakehead, "build", path, "--build-dir", tmp, *(["--release"] if a.release else [])])
            if made.returncode != 0:
                sys.exit(made.stdout + made.stderr)
            engines["C++"] = [made.stdout.strip().splitlines()[-1]]
        if a.shvm:
            made = run([a.snakehead, "build", "--vm", path, "-o", path.with_suffix(".shbc")])
            if made.returncode != 0:
                sys.exit(made.stdout + made.stderr)
            engines["VM"] = [a.shvm, path.with_suffix(".shbc")]
        for seed in range(lo, hi):
            want = run([a.python, path, seed], env=env)
            for name, cmd in engines.items():
                got = run([*cmd, seed], env=env)
                same = got.stdout == want.stdout and got.returncode == want.returncode
                failed += not same
                print(f"seed {seed}, {name}: {'ok' if same else 'DIFFERS'}")
                if not same:
                    shown = 0
                    for x, y in zip(want.stdout.splitlines(), got.stdout.splitlines()):
                        if x != y:
                            print(f"  CPython  {x[:600]}\n  Snakehead {y[:600]}")
                            shown += 1
                            if shown == 3:
                                break
                    print(got.stderr[-500:])
    sys.exit(failed != 0)


if __name__ == "__main__":
    main()
