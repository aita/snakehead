# SPDX-License-Identifier: MIT
"""The ports of parts of the checker of bodies, each run without the others (docs/design/checker-replay.md):
compiler/ocaml/tests/crossings writes what the compiler's part was asked on the test programs, what it asked the others and what they
answered, and the port (compiler/python/run_replay.py) must ask the same and give the same HIR, or the same error, and leave the
same state. Now: match statements (compiler/python/semantic/check_match.py), on every program with one and on those below.

    python tests/checker_replay_test.py                # the port under CPython
    python tests/checker_replay_test.py --compiled     # and compiled by Snakehead (the release profile)
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Match statements on the parameters of f() below, the most of them errors that no other test program has
PRELUDE = '''from collections.abc import Callable
from dataclasses import dataclass
from enum import Enum, Flag
from typing import Any


class Color(Enum):
    RED = 1
    BLUE = 2


class Bits(Flag):
    A = 1
    B = 2


@dataclass
class A:
    x: int
    y: str


@dataclass
class B(A):
    z: "A | None"


@dataclass(frozen=True)
class Key:
    k: int


class Plain:
    def __init__(self, n: int) -> None:
        self.n = n


class Counted:
    total = 0

    def __init__(self, n: int) -> None:
        self.n = n

    def count(self) -> None:
        self.total = self.n


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item

    def unboxed(self, other: "Box[T]") -> int:
        match other:
            case Box(item=i):
                return 1
        return 0


class Big[T](Box[T]):
    pass


LIMIT = 3


def f(i: int, s: str, b: bool, o: int | None, u: int | str | None, a: A, oa: A | None, ab: A | Plain | None, e: Color, be: Bits | int, xs: list[int], xo: list[int] | dict[str, int],
      ts: tuple[int, ...], t2: tuple[int, str], t3: tuple[int, int, int], d: dict[str, int], du: dict[str, int] | int | None, lu: list[int] | tuple[int, str], anything: Any, p: Plain, c: Counted,
      bx: Box[int], k: Key | int, fl: float | int | None, eu: Color | str, cb: Callable[[int], int]) -> int:
    r = 0
%s
    return r
'''
SNIPPETS = [
    "match i:\n case _:\n  r = 1\n case 2:\n  r = 2", "match i:\n case x | 2:\n  r = 1", "match t2:\n case (x, x):\n  r = 1", "match a:\n case A(x=1, x=2):\n  r = 1",
    "match u:\n case 1.5:\n  r = 1", "match u:\n case 1 | 'a' | None:\n  r = 1", "match u:\n case b'x':\n  r = 1", "match i:\n case None:\n  r = 1", "match o:\n case None:\n  r = 1\n case 3:\n  r = 2\n case x:\n  r = x",
    "match i:\n case True:\n  r = 1", "match b:\n case True:\n  r = 1\n case False:\n  r = 2", "match anything:\n case True | None:\n  r = 1\n case int(x):\n  r = x\n case {'a': 1}:\n  r = 1", "match i:\n case 1j:\n  r = 1", "match i:\n case int(real=1):\n  r = 1",
    "match i:\n case int(x, y):\n  r = 1", "match i:\n case str():\n  r = 1", "match u:\n case float():\n  r = 1", "match lu:\n case list():\n  r = 1", "match lu:\n case [x]:\n  r = 1", "match anything:\n case set():\n  r = 1",
    "match anything:\n case A(x=x) | B(x=x):\n  r = x\n case Plain(n=n):\n  r = n", "match i:\n case Nope():\n  r = 1", "match i:\n case LIMIT():\n  r = 1", "match i:\n case f():\n  r = 1", "match i:\n case Color.RED():\n  r = 1",
    "match e:\n case Color.RED:\n  r = 1\n case Color.BLUE:\n  r = 2", "match e:\n case Color(x):\n  r = 1", "match i:\n case Color():\n  r = 1", "match eu:\n case Color():\n  r = 1\n case str(q):\n  r = 2", "match be:\n case Bits.A:\n  r = 1\n case Bits():\n  r = 2\n case _:\n  r = 3",
    "match i:\n case A():\n  r = 1", "match a:\n case B(1, 'x', None):\n  r = 1\n case A(x, y):\n  r = x", "match a:\n case A(1, 2, 3):\n  r = 1", "match p:\n case Plain(1):\n  r = 1", "match a:\n case A(nope=1):\n  r = 1", "match a:\n case A(1, x=2):\n  r = 1",
    "match c:\n case Counted(total=1):\n  r = 1", "match oa:\n case A(x=x) if x > 2:\n  r = x\n case B(z=A(x=q)):\n  r = q\n case None:\n  r = 1\n case _:\n  r = 3", "match ab:\n case A(x=x):\n  r = x\n case Plain(n=n):\n  r = n\n case None:\n  r = 1",
    "match ab:\n case A(x=1) | Plain(n=2):\n  r = 1\n case A() | None:\n  r = 2\n case z:\n  r = z.n", "match ab:\n case A(x=x, y='a') | Plain(n=x):\n  r = x\n case None:\n  pass\n case _:\n  r = 2", "match ab:\n case B(z=None):\n  r = 1\n case A(y=y) if y:\n  r = 2\n case _:\n  pass",
    "match bx:\n case Box(item=1):\n  r = 1\n case Box(item=v):\n  r = v", "match bx:\n case Big(item=v):\n  r = v", "match k:\n case Key(k=n) | int(n):\n  r = n", "match fl:\n case 1:\n  r = 1\n case float():\n  r = 2\n case int():\n  r = 3\n case None:\n  r = 4",
    "match s:\n case [x]:\n  r = 1", "match i:\n case [x]:\n  r = 1", "match u:\n case [x]:\n  r = 1", "match xs:\n case [*q, *w]:\n  r = 1", "match xs:\n case []:\n  r = 1\n case [x]:\n  r = x\n case [x, *rest, y]:\n  r = len(rest)\n case [*_, y]:\n  r = y",
    "match xs:\n case [*rest]:\n  r = len(rest)", "match xo:\n case [x, *_]:\n  r = x\n case {'a': n, **rest}:\n  r = n + len(rest)\n case _:\n  r = 1", "match ts:\n case (x, *rest):\n  r = x + len(rest)\n case (x,):\n  r = 1", "match t2:\n case (1, 'a'):\n  r = 1\n case (x, _):\n  r = x",
    "match t2:\n case (x, y, z):\n  r = 1", "match t2:\n case (x,):\n  r = 1", "match t3:\n case (x, *rest):\n  r = len(rest)", "match t2:\n case (*rest,):\n  r = len(rest)", "match t2:\n case (x, *rest, y):\n  r = x", "match t3, i:\n case (1, x, *_), 2:\n  r = x\n case (x, y, z), w:\n  r = w",
    "match i, s:\n case 1, 'a':\n  r = 1\n case x, 'b' if x > 1:\n  r = x\n case w:\n  r = w[0]", "match i + 1, u:\n case _, int(q):\n  r = q\n case 3, None:\n  r = 1", "match d:\n case {}:\n  r = 1", "match d:\n case {'a': 1, 'a': 2}:\n  r = 1", "match d:\n case {'a': 1 | 2, 'b': x}:\n  r = x\n case {**rest}:\n  r = len(rest)",
    "match du:\n case {'a': 1}:\n  r = 1", "match i:\n case {'a': 1}:\n  r = 1", "match u:\n case {'a': 1}:\n  r = 1", "match (n := i):\n case 1:\n  r = n", "match i:\n case x if (i := x) > 2:\n  r = i", "match a.x:\n case 1:\n  r = a.x\n case q:\n  r = q",
    "match oa:\n case A(x=1 | 2 as w):\n  r = w\n case A(x=w) | A(x=w, y='q'):\n  r = w", "match u:\n case int(x) | str(x):\n  r = 1\n case None:\n  r = 2", "match u:\n case (int() | str()) as x:\n  r = 1\n case None:\n  r = 2", "match u:\n case int(x) if x > 1:\n  return x\n case int():\n  return 1\n case str(q):\n  return len(q)\n case None:\n  return 0",
    "match xs:\n case [x] if x > 1:\n  return 1\n case _:\n  return 2", "match cb:\n case 1:\n  r = 1", "match u:\n case x if x is None:\n  r = 1\n case int() | str():\n  pass", "match A(1, 'a'):\n case A(x=1, y=y):\n  r = len(y)", "match ab:\n case A(x=x) | Plain(n=x):\n  r = x\n case None:\n  r = 1",
    "match u:\n case str() as q:\n  r = len(q)\n case int(q) | (None as q):\n  r = 1", "match b:\n case True if i > 1:\n  r = 1\n case True | False:\n  r = 2", "g = lambda: 1\nmatch g():\n case 1:\n  r = i", "def h() -> int:\n match u:\n  case int(x):\n   return x\n  case _:\n   return 0\nr = h()",
]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    build = ROOT / "_build" / "default" / "compiler" / "ocaml"
    ap.add_argument("--snakehead", type=Path, default=build / "src" / "cli" / "main.exe")
    ap.add_argument("--crossings", type=Path, default=build / "tests" / "crossings" / "crossings.exe")
    ap.add_argument("--compiled", action="store_true", help="the port compiled by Snakehead as well")
    args = ap.parse_args()
    env = {**os.environ, "PYTHONPATH": str(ROOT / "cpython-compat")}
    port = str(ROOT / "compiler" / "python" / "run_replay.py")
    sides = {"cpython": [sys.executable, port]}
    if args.compiled:
        r = subprocess.run([str(args.snakehead), "build", "--release", '--config=lints.cpython-may-diff="off"', "--build-dir", str(ROOT / "build" / "compiler" / "python"), port],
                           capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print(f"FAIL snakehead build: {r.stdout}{r.stderr}")
            return 1
        sides["compiled"] = [str(ROOT / r.stdout.splitlines()[-1])]

    ok = True
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        dirs = ["tests/cases", "tests/rejects", "tests/infer", "tests/modules", "tests/cycles", "tests/hosts", "tests/ffi", "tests/checker_parts", "tests/analyses"]
        sources = [p for d in dirs for p in sorted((ROOT / d).rglob("*.py")) if re.search(r"^\s*match .*:$", p.read_text(encoding="utf-8", errors="replace"), re.M)]
        # the ports by their programs, which import the files in the directories: none of those is a program
        sources += sorted((ROOT / "compiler" / "python").glob("*.py"))
        for i, snippet in enumerate(SNIPPETS):
            p = out / f"snippet{i}.py"
            p.write_text(PRELUDE % "\n".join("    " + line.replace(" ", "    ", len(line) - len(line.lstrip())) for line in snippet.split("\n")), encoding="utf-8")
            sources.append(p)
        written = [out / f"{i}.json" for i in range(len(sources))]
        jobs = out / "jobs"
        jobs.write_text("".join(f"{s} {w}\n" for s, w in zip(sources, written)), encoding="utf-8")
        r = subprocess.run([str(args.crossings), "match", str(jobs)], capture_output=True, text=True, cwd=ROOT)
        if r.returncode != 0:
            print(f"FAIL crossings: {r.stdout[-1000:]}{r.stderr[-3000:]}")
            return 1
        found = [w for w in written if w.exists()]
        missing = [s for w, s in zip(written, sources) if not w.exists() and "tests/rejects" not in str(s)]
        if missing:
            print(f"FAIL: no program: {' '.join(str(s) for s in missing)}")
            ok = False
        print(f"{len(found)} programs of {len(sources)}, {len(SNIPPETS)} of them written here")
        parts = max(1, os.cpu_count() or 1)

        def replay(cmd: list[str], k: int) -> subprocess.CompletedProcess[str]:
            """Every `parts`-th program: one process takes long."""
            listed = out / f"list.{k}"
            listed.write_text("".join(f"{w}\n" for w in found[k::parts]), encoding="utf-8")
            return subprocess.run([*cmd, str(listed)], capture_output=True, text=True, env=env)

        for side, cmd in sides.items():
            with ThreadPoolExecutor(parts) as pool:
                ends = list(pool.map(lambda k: replay(cmd, k), range(parts)))
            for r in ends:
                for w, s in reversed(list(zip(written, sources))):
                    r.stdout = r.stdout.replace(f"{w}:", f"{s}:")
                print(f"{side}: {r.stdout[-6000:].strip()}{r.stderr[-3000:]}")
                ok &= r.returncode == 0 and re.search(r"\b0 not ported", r.stdout) is not None
    print("checker replay: the same answers" if ok else "checker replay: FAILED")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
